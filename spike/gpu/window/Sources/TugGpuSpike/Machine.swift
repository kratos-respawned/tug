import CKrun
import Foundation
import os

/// What the guest played in the last second, as seen by libkrun's playback tap before host gain.
enum Sound {
    private static var lock = os_unfair_lock()
    private static var frames = 0
    private static var peak: Float = 0
    private static var rate: UInt32 = 0
    private static var channels: UInt32 = 0

    static let tap: krun_snd_playback_tap = { samples, count, sampleRate, channelCount, _, _ in
        guard let samples else { return }
        var loudest: Float = 0
        for i in 0..<Int(count * channelCount) { loudest = max(loudest, abs(samples[i])) }
        os_unfair_lock_lock(&Sound.lock)
        Sound.frames += Int(count)
        Sound.peak = max(Sound.peak, loudest)
        Sound.rate = sampleRate
        Sound.channels = channelCount
        os_unfair_lock_unlock(&Sound.lock)
    }

    static func takeReport() -> String? {
        os_unfair_lock_lock(&lock)
        defer { frames = 0; peak = 0; os_unfair_lock_unlock(&lock) }
        guard frames > 0 else { return nil }
        return String(format: "sound %d frames at %u Hz x%u, peak %.3f", frames, rate, channels, peak)
    }
}

enum Machine {
    static var ctx: UInt32 = 0
    static var backend = DisplayBackend.make()
    static var folder = ""
    static var network: Network?
    private static var gameSizeRead = Date.distantPast
    private static var cachedGameWidth: Int?

    /// The width STK renders at (game_size in share/game.env), which gamescope scales to the output; read at most once a second.
    static var gameWidth: Int? {
        if Date().timeIntervalSince(gameSizeRead) > 1 {
            gameSizeRead = Date()
            let settings = (try? String(contentsOfFile: "\(folder)/share/game.env", encoding: .utf8)) ?? ""
            cachedGameWidth = settings.split(separator: "\n").first { $0.hasPrefix("game_size=") }
                .flatMap { Int($0.dropFirst("game_size=".count).split(separator: "x").first ?? "") } ?? 2880
        }
        return cachedGameWidth
    }

    static func start(folder: String, width: UInt32, height: UInt32, refresh: UInt32) {
        Machine.folder = folder
        func check(_ what: String, _ result: Int32) {
            guard result < 0 else { return }
            log("\(what): \(String(cString: strerror(-result)))")
            exit(1)
        }
        func file(_ name: String) -> String { "\(folder)/\(name)" }

        check("log level", krun_set_log_level(UInt32(ProcessInfo.processInfo.environment["SPIKE_LOG_LEVEL"].flatMap(Int.init) ?? 2)))
        let created = krun_create_ctx()
        check("create ctx", created)
        ctx = UInt32(created)
        let environment = ProcessInfo.processInfo.environment
        check("vm config", krun_set_vm_config(ctx, UInt8(environment["SPIKE_CPUS"].flatMap(Int.init) ?? 4),
                                              UInt32(environment["SPIKE_MEMORY_MIB"].flatMap(Int.init) ?? 2048)))
        if let disk = environment["SPIKE_DISK"] {
            // A distro's own disk: EFI firmware, then its boot loader, kernel and root.
            if let firmware = environment["SPIKE_FIRMWARE"] {
                check("firmware", krun_set_firmware(ctx, firmware))
            } else {
                check("kernel", krun_set_kernel(ctx, file("kernel"), UInt32(KRUN_KERNEL_FORMAT_RAW), nil, environment["SPIKE_CMDLINE"] ?? ""))
            }
            check("disk", krun_add_disk3(ctx, "disk", disk, UInt32(KRUN_DISK_FORMAT_RAW), false, false, UInt32(KRUN_SYNC_FULL)))
        } else {
            check("kernel", krun_set_kernel(ctx, file("kernel"), UInt32(KRUN_KERNEL_FORMAT_RAW), nil,
                                            "console=hvc0 root=/dev/vda rw rootfstype=ext4 loglevel=4 page_reporting.page_reporting_order=5 swiotlb=noforce"))
            check("root disk", krun_add_disk3(ctx, "root", file("rootfs.img"), UInt32(KRUN_DISK_FORMAT_RAW), false, false, UInt32(KRUN_SYNC_RELAXED)))
            check("data disk", krun_add_disk3(ctx, "data", file("data.img"), UInt32(KRUN_DISK_FORMAT_RAW), false, false, UInt32(KRUN_SYNC_RELAXED)))
        }
        if let subnet = environment["SPIKE_NETWORK"] {
            guard let network = Network.start(subnet: subnet) else { exit(1) }
            Machine.network = network
            var mac: [UInt8] = [0x5a, 0x94, 0xef, 0x75, 0x67, 0x44]
            let features = UInt32(NET_FEATURE_CSUM | NET_FEATURE_GUEST_CSUM | NET_FEATURE_GUEST_TSO4 | NET_FEATURE_HOST_TSO4)
            check("network", krun_add_net_unixgram(ctx, nil, network.guestSocket, &mac, features, 0))
        }
        check("share", krun_add_virtiofs(ctx, "users", file("share")))
        check("vsock", krun_disable_implicit_vsock(ctx))
        check("gpu", krun_set_gpu_options2(ctx, UInt32(VIRGLRENDERER_VENUS | VIRGLRENDERER_NO_VIRGL), 8 << 30))
        check("display", krun_add_display(ctx, width, height))
        check("refresh", krun_display_set_refresh_rate(ctx, 0, refresh))
        check("display backend", krun_set_display_backend(ctx, &backend, MemoryLayout<krun_display_backend>.size))
        check("keyboard", InputDevice.keyboard.attach(to: ctx))
        check("pointer", InputDevice.pointer.attach(to: ctx))
        if InputDevice.relativePointer { check("touch", InputDevice.touch.attach(to: ctx)) }
        check("console", krun_set_console_output(ctx, file("console.log")))
        // As in tugd: free guest memory goes back to the Mac in 128 KiB blocks (Tug's libkrun patch 0012), and guest RAM is
        // mapped as purgeable blocks that XNU charges once each (patch 0015) instead of once per address space that maps them.
        check("free page reporting", krun_set_balloon_free_page_reporting_mode(ctx, UInt32(KRUN_FREE_PAGE_REPORTING_MODE_REPLACE)))
        check("sound", krun_set_snd_device(ctx, true))
        check("sound tap", krun_snd_set_playback_tap(ctx, Sound.tap, nil))
        // libkrun's virtio-snd has no mixer controls for the guest, so the low volume is set here.
        check("volume", krun_snd_set_volume(ctx, Float(environment["SPIKE_VOLUME"].flatMap(Double.init) ?? 0.2), false))

        Thread {
            let result = krun_start_enter(ctx)
            log("krun_start_enter returned \(result)")
            Machine.network?.stop()
            exit(result < 0 ? 1 : 0)
        }.start()
    }

    /// The kernel's own account of this process: what Activity Monitor shows, guest RAM blocks (purgeable, charged once
    /// each), Metal memory (the graphics ledger) and the rest, in MB.
    static func memoryReport() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return "memory unknown" }
        func mb<T: BinaryInteger>(_ bytes: T) -> Int64 { Int64(bytes) >> 20 }
        let guest = info.ledger_purgeable_nonvolatile + info.ledger_purgeable_novolatile_compressed
        let graphics = info.ledger_tag_graphics_footprint + info.ledger_tag_graphics_footprint_compressed
        return "memory footprint \(mb(info.phys_footprint)) MB: guest blocks \(mb(guest)), graphics \(mb(graphics)), "
            + "internal \(mb(info.internal)), compressed \(mb(info.compressed)), peak \(mb(info.ledger_phys_footprint_peak))"
    }

    static func resize(width: Int, height: Int) {
        let result = krun_display_resize(ctx, 0, UInt32(width), UInt32(height), 0, 0)
        log("resize \(width)x\(height): \(result)")
    }
}
