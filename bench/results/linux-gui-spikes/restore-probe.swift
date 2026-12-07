import Foundation
import Virtualization

// Usage: rprobe <dir> <iso> <features...>   features: usb sound fs rosetta spice gpu net
let dir = URL(filePath: CommandLine.arguments[1])
let iso = URL(filePath: CommandLine.arguments[2])
let f = Set(CommandLine.arguments.dropFirst(3))
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
func config() throws -> VZVirtualMachineConfiguration {
  let c = VZVirtualMachineConfiguration()
  c.cpuCount = 2; c.memorySize = 2 << 30
  let l = VZEFIBootLoader()
  let vars = dir.appending(path: "vars")
  l.variableStore = FileManager.default.fileExists(atPath: vars.path) ? VZEFIVariableStore(url: vars) : try VZEFIVariableStore(creatingVariableStoreAt: vars)
  c.bootLoader = l
  let p = VZGenericPlatformConfiguration()
  let idf = dir.appending(path: "id")
  if let d = try? Data(contentsOf: idf), let i = VZGenericMachineIdentifier(dataRepresentation: d) { p.machineIdentifier = i } else { try p.machineIdentifier.dataRepresentation.write(to: idf) }
  c.platform = p
  let img = try VZDiskImageStorageDeviceAttachment(url: iso, readOnly: true)
  if f.contains("usb") { let x = VZXHCIControllerConfiguration(); x.usbDevices = [VZUSBMassStorageDeviceConfiguration(attachment: img)]; c.usbControllers = [x] }
  else { c.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: img)] }
  if f.contains("gpu") { let g = VZVirtioGraphicsDeviceConfiguration(); g.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: Int(ProcessInfo.processInfo.environment["W"] ?? "1920")!, heightInPixels: 1200)]; c.graphicsDevices = [g]; c.keyboards = [VZUSBKeyboardConfiguration()]; c.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()] }
  if f.contains("sound") { let o = VZVirtioSoundDeviceOutputStreamConfiguration(); o.sink = VZHostAudioOutputStreamSink(); let s = VZVirtioSoundDeviceConfiguration(); s.streams = [o]; c.audioDevices = [s] }
  if f.contains("spice") { let p = VZVirtioConsolePortConfiguration(); p.name = VZSpiceAgentPortAttachment.spiceAgentPortName; p.attachment = VZSpiceAgentPortAttachment(); let d = VZVirtioConsoleDeviceConfiguration(); d.ports[0] = p; c.consoleDevices = [d] }
  if f.contains("net") { let n = VZVirtioNetworkDeviceConfiguration(); n.attachment = VZNATNetworkDeviceAttachment(); n.macAddress = VZMACAddress(string: "02:11:22:33:44:55")!; c.networkDevices = [n] }
  if f.contains("fs") { let m = VZVirtioFileSystemDeviceConfiguration(tag: "mac"); m.share = VZSingleDirectoryShare(directory: VZSharedDirectory(url: URL.homeDirectory, readOnly: false)); c.directorySharingDevices = [m] }
  if f.contains("rosetta") { let r = VZVirtioFileSystemDeviceConfiguration(tag: "rosetta"); r.share = try VZLinuxRosettaDirectoryShare(); c.directorySharingDevices.append(r) }
  if f.contains("misc") { c.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]; c.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]; c.socketDevices = [VZVirtioSocketDeviceConfiguration()] }
  try c.validate(); try c.validateSaveRestoreSupport()
  return c
}
Task { @MainActor in
  do {
    let state = dir.appending(path: "state")
    try? FileManager.default.removeItem(at: state)
    let vm = VZVirtualMachine(configuration: try config())
    try await vm.start()
    try await Task.sleep(for: .seconds(8))
    try await vm.pause()
    try await vm.saveMachineStateTo(url: state)
    try await vm.stop()
    setenv("W", "2880", 1)
    let vm2 = VZVirtualMachine(configuration: try config())
    try await vm2.restoreMachineStateFrom(url: state)
    try await vm2.resume()
    print("OK", f.sorted())
    try await vm2.stop()
  } catch { print("FAIL", f.sorted(), error.localizedDescription) }
  exit(0)
}
RunLoop.main.run()
