import CKrun
import Foundation
import TugCore

enum Machine {
    static let agentPort: UInt32 = 1024
    static let guiPort: UInt32 = 1025
    static let soundPort: UInt32 = 1026

    static func boot(settings: Settings, network: Network, guestFiles: URL) throws {
        try prepareDisks(guestFiles: guestFiles)
        // libkrun refuses to listen on a socket path left over from an earlier run.
        unlink(Paths.agentSocket.path)
        unlink(Paths.guiSocket.path)
        unlink(Paths.soundSocket.path)

        // rcu_expedited takes about 0.1 s off every container start, which waits on network namespace setup.
        // Free memory is reported in 128 KiB blocks, the size libkrun gives back (vendor/libkrun patch 0012).
        // virtio devices need no bounce buffer, and the kernel would zero 64 MiB for one at boot.
        // Per-CPU free page lists stay at the kernel's floor of 4 x batch: grown by the kernel's own tuning they held
        // 190 MiB of free pages on 4 CPUs, which never merge into blocks to report (bench/android-phase1d.md, section 7).
        let commandLine = "console=hvc0 root=/dev/vda rw rootfstype=ext4 loglevel=4 rcupdate.rcu_expedited=1 "
            + "page_reporting.page_reporting_order=5 swiotlb=noforce sysctl.vm.percpu_pagelist_high_fraction=10000 "
            + "tug.address=\(network.guestAddress)/\(network.prefixLength) tug.gateway=\(network.gateway)"
            + (settings.portsOnAllAddresses ? " tug.ports=all" : "")
            + " tug.x86=\(settings.x86.rawValue)"
        let flush = switch settings.diskFlush {
        case .none: KRUN_SYNC_NONE
        case .fsync: KRUN_SYNC_RELAXED
        case .barrier: KRUN_SYNC_BARRIER
        case .full: KRUN_SYNC_FULL
        }
        var mac: [UInt8] = [0x5a, 0x94, 0xef, 0x75, 0x67, 0x01]
        let networkFeatures = UInt32(NET_FEATURE_CSUM | NET_FEATURE_GUEST_CSUM | NET_FEATURE_GUEST_TSO4 | NET_FEATURE_HOST_TSO4)

        let context = UInt32(bitPattern: krun_create_ctx())
        try check(krun_set_vm_config(context, UInt8(settings.cpus), UInt32(settings.memoryMiB)), "vm config")
        try check(krun_set_kernel(context, guestFiles.appending(path: "kernel").path, UInt32(KRUN_KERNEL_FORMAT_RAW), nil, commandLine), "kernel")
        for (name, disk) in [("root", Paths.rootDisk), ("data", Paths.dataDisk)] {
            try check(krun_add_disk3(context, name, disk.path, UInt32(KRUN_DISK_FORMAT_RAW), false, false, UInt32(flush)), "\(name) disk")
        }
        try check(krun_add_virtiofs(context, "users", SharedFolders.users), "\(SharedFolders.users) share")
        try prepareFrames()
        try check(krun_add_virtiofs2(context, "frames", Paths.frames.path, 1 << 30), "frames share")
        if FileManager.default.fileExists(atPath: Paths.androidTree.path) {
            try check(krun_add_virtiofs2(context, "android", Paths.androidTree.path, 4 << 30), "android share")
        }
        try check(krun_add_net_unixgram(context, nil, network.guestSocket, &mac, networkFeatures, 0), "network")
        try check(krun_disable_implicit_vsock(context), "vsock")
        try check(krun_add_vsock(context, 0), "vsock")
        try check(krun_add_vsock_port2(context, agentPort, Paths.agentSocket.path, true), "agent socket")
        try check(krun_add_vsock_port2(context, guiPort, Paths.guiSocket.path, true), "GUI socket")
        try check(krun_add_vsock_port2(context, soundPort, Paths.soundSocket.path, true), "sound socket")
        // shortcut: Venus only on a dev tugd started with TUG_GPU=venus and a GPU libkrun; a setting once Tug ships the GPU stack.
        if ProcessInfo.processInfo.environment["TUG_GPU"] == "venus" {
            try check(krun_set_gpu_options2(context, UInt32(VIRGLRENDERER_VENUS | VIRGLRENDERER_NO_VIRGL), 8 << 30), "gpu")
        }
        try check(krun_set_balloon_free_page_reporting_mode(context, UInt32(KRUN_FREE_PAGE_REPORTING_MODE_REPLACE)), "free page reporting")
        try check(krun_set_console_output(context, Paths.consoleLog.path), "console")

        Thread.detachNewThread {
            let result = krun_start_enter(context)
            log("VM did not start: \(String(cString: strerror(-result)))")
            exit(1)
        }
    }

    // Sessions do not outlive the VM, so neither do their pixels.
    private static func prepareFrames() throws {
        try? FileManager.default.removeItem(at: Paths.frames)
        try FileManager.default.createDirectory(at: Paths.frames, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // A fresh copy of the root disk each boot, so a crash never leaves it half written.
    private static func prepareDisks(guestFiles: URL) throws {
        unlink(Paths.rootDisk.path)
        guard clonefile(guestFiles.appending(path: "rootfs.img").path, Paths.rootDisk.path, 0) == 0 else { throw POSIXError.current }
        if !FileManager.default.fileExists(atPath: Paths.dataDisk.path) {
            FileManager.default.createFile(atPath: Paths.dataDisk.path, contents: nil)
            let file = try FileHandle(forWritingTo: Paths.dataDisk)
            try file.truncate(atOffset: 64 << 30)
            try file.close()
        }
    }

    private static func check(_ result: Int32, _ step: String) throws {
        guard result >= 0 else { throw MachineError(step: step, code: -result) }
    }
}

struct MachineError: Error, CustomStringConvertible {
    let step: String
    let code: Int32
    var description: String { "\(step): \(String(cString: strerror(code)))" }
}
