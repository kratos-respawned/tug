import CKrun
import Foundation

enum Machine {
    static var ctx: UInt32 = 0
    static var backend = DisplayBackend.make()

    static func start(folder: String, width: UInt32, height: UInt32) {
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
        check("display backend", krun_set_display_backend(ctx, &backend, MemoryLayout<krun_display_backend>.size))
        check("keyboard", InputDevice.keyboard.attach(to: ctx))
        check("pointer", InputDevice.pointer.attach(to: ctx))
        check("console", krun_set_console_output(ctx, file("console.log")))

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
