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
                                              UInt32(environment["SPIKE_MEMORY_MIB"].flatMap(Int.init) ?? 4096)))
        check("kernel", krun_set_kernel(ctx, file("kernel"), UInt32(KRUN_KERNEL_FORMAT_RAW), nil,
                                        "console=hvc0 root=/dev/vda rw rootfstype=ext4 loglevel=4 swiotlb=noforce"))
        check("root disk", krun_add_disk3(ctx, "root", file("rootfs.img"), UInt32(KRUN_DISK_FORMAT_RAW), false, false, UInt32(KRUN_SYNC_RELAXED)))
        check("data disk", krun_add_disk3(ctx, "data", file("data.img"), UInt32(KRUN_DISK_FORMAT_RAW), false, false, UInt32(KRUN_SYNC_RELAXED)))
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
        check("sound", krun_set_snd_device(ctx, true))
        check("sound tap", krun_snd_set_playback_tap(ctx, Sound.tap, nil))
        // libkrun's virtio-snd has no mixer controls for the guest, so the low volume is set here.
        check("volume", krun_snd_set_volume(ctx, Float(environment["SPIKE_VOLUME"].flatMap(Double.init) ?? 0.2), false))

        Thread {
            let result = krun_start_enter(ctx)
            log("krun_start_enter returned \(result)")
            exit(result < 0 ? 1 : 0)
        }.start()
    }

    static func resize(width: Int, height: Int) {
        let result = krun_display_resize(ctx, 0, UInt32(width), UInt32(height), 0, 0)
        log("resize \(width)x\(height): \(result)")
    }
}
