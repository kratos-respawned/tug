import Foundation

public enum Paths {
    public static let home = URL.homeDirectory.appending(path: ".tug")
    public static let dockerSocket = home.appending(path: "docker.sock")
    public static let controlSocket = home.appending(path: "control.sock")
    public static let settings = home.appending(path: "config.json")
    public static let dataDisk = home.appending(path: "data.img")
    public static let rootDisk = home.appending(path: "rootfs.img")
    public static let consoleLog = home.appending(path: "console.log")
    public static let daemonLog = home.appending(path: "tugd.log")
    public static let daemonLock = home.appending(path: "tugd.pid")

    public static let agentSocket = home.appending(path: "run/agent.sock")

    public static let launchAgentLabel = "dev.tug.daemon"
    public static let launchAgent = URL.homeDirectory.appending(path: "Library/LaunchAgents/\(launchAgentLabel).plist")
}
