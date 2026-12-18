import Foundation

public enum Paths {
    private static let installedHome = URL.homeDirectory.appending(path: ".tug")
    // TUG_HOME runs a second, hand-started tugd for development next to the installed one.
    public static let home = ProcessInfo.processInfo.environment["TUG_HOME"].map { URL(filePath: $0) } ?? installedHome
    public static let isInstalledHome = home.standardizedFileURL.path == installedHome.path
    public static let dockerSocket = home.appending(path: "docker.sock")
    public static let controlSocket = home.appending(path: "control.sock")
    public static let settings = home.appending(path: "config.json")
    public static let dataDisk = home.appending(path: "data.img")
    public static let rootDisk = home.appending(path: "rootfs.img")
    public static let consoleLog = home.appending(path: "console.log")
    public static let daemonLog = home.appending(path: "tugd.log")
    public static let daemonLock = home.appending(path: "tugd.pid")
    // Present while tugd is down because nothing used it, absent after tug stop or a crash.
    public static let idleStopMark = home.appending(path: "idle-stopped")
    // Desktop VMs see the Mac's home through their mac share, and install tug-guest from here.
    public static let guestTools = home.appending(path: "guest-tools")
    public static let knownMachines = home.appending(path: "machines.json")
    // A hand-started tugd keeps its launchers out of the Mac's own Applications folder.
    public static let appLaunchers = (isInstalledHome ? URL.homeDirectory : home).appending(path: "Applications/Tug Apps")

    public static let agentSocket = home.appending(path: "run/agent.sock")
    public static let guiSocket = home.appending(path: "run/gui.sock")
    public static let soundSocket = home.appending(path: "run/sound.sock")
    // App windows' pixels: the guest maps these files through the frames share, the window host maps them too. In
    // the user's private temporary folder, because containers can mount anything under /Users.
    public static let frames = FileManager.default.temporaryDirectory
        .appending(path: isInstalledHome ? "tug-frames" : "tug-frames-\(home.lastPathComponent.trimmingPrefix("."))")

    // Android's system and vendor trees, which the guest maps through a DAX share so their pages stay in the Mac's
    // file cache instead of guest memory.
    public static let androidTree = home.appending(path: "android")

    // A hand-started home installs as its own agent and context, named after its folder, beside the installed ones.
    public static let dockerContext = isInstalledHome ? "tug" : String(home.lastPathComponent.trimmingPrefix("."))
    public static let launchAgentLabel = isInstalledHome ? "dev.tug.daemon" : "dev.tug.daemon.\(dockerContext)"
    public static let launchAgent = URL.homeDirectory.appending(path: "Library/LaunchAgents/\(launchAgentLabel).plist")
}
