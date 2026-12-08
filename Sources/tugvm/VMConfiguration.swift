import Foundation
import TugCore
import Virtualization

enum VMConfiguration {
    static func make(for vm: DesktopVM, displayPixels: CGSize) throws -> VZVirtualMachineConfiguration {
        let settings = try vm.settings()
        let configuration = VZVirtualMachineConfiguration()
        configuration.cpuCount = settings.cpus
        configuration.memorySize = UInt64(settings.memoryMiB) << 20

        let loader = VZEFIBootLoader()
        loader.variableStore = FileManager.default.fileExists(atPath: vm.efiVariables.path)
            ? VZEFIVariableStore(url: vm.efiVariables)
            : try VZEFIVariableStore(creatingVariableStoreAt: vm.efiVariables)
        configuration.bootLoader = loader

        let platform = VZGenericPlatformConfiguration()
        platform.machineIdentifier = try machineIdentifier(of: vm)
        configuration.platform = platform

        let disk = try VZDiskImageStorageDeviceAttachment(url: vm.disk, readOnly: false, cachingMode: .automatic, synchronizationMode: .fsync)
        configuration.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: disk)]
        // A virtio disk, not USB storage: a VM with a USB disk attached saves its state but fails to restore it.
        if let installer = settings.installer, vm.needsInstaller {
            let image = try VZDiskImageStorageDeviceAttachment(url: URL(filePath: installer), readOnly: true)
            configuration.storageDevices.append(VZVirtioBlockDeviceConfiguration(attachment: image))
        }

        let graphics = VZVirtioGraphicsDeviceConfiguration()
        graphics.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: Int(displayPixels.width), heightInPixels: Int(displayPixels.height))]
        configuration.graphicsDevices = [graphics]
        configuration.keyboards = [VZUSBKeyboardConfiguration()]
        configuration.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]

        let speaker = VZVirtioSoundDeviceOutputStreamConfiguration()
        speaker.sink = VZHostAudioOutputStreamSink()
        let sound = VZVirtioSoundDeviceConfiguration()
        sound.streams = [speaker]
        configuration.audioDevices = [sound]

        let clipboard = VZVirtioConsolePortConfiguration()
        clipboard.name = VZSpiceAgentPortAttachment.spiceAgentPortName
        clipboard.attachment = VZSpiceAgentPortAttachment()
        let console = VZVirtioConsoleDeviceConfiguration()
        console.ports[0] = clipboard
        configuration.consoleDevices = [console]

        guard let address = VZMACAddress(string: settings.macAddress) else { throw VMError.refused("\(vm.settingsFile.path) has a broken macAddress") }
        let network = VZVirtioNetworkDeviceConfiguration()
        network.macAddress = address
        network.attachment = VZNATNetworkDeviceAttachment()
        configuration.networkDevices = [network]

        let mac = VZVirtioFileSystemDeviceConfiguration(tag: "mac")
        mac.share = VZSingleDirectoryShare(directory: VZSharedDirectory(url: URL.homeDirectory, readOnly: false))
        configuration.directorySharingDevices = [mac]
        if VZLinuxRosettaDirectoryShare.availability == .installed {
            let rosetta = VZVirtioFileSystemDeviceConfiguration(tag: "rosetta")
            rosetta.share = try VZLinuxRosettaDirectoryShare()
            configuration.directorySharingDevices.append(rosetta)
        }

        configuration.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        configuration.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]
        configuration.socketDevices = [VZVirtioSocketDeviceConfiguration()]
        try configuration.validate()
        return configuration
    }

    private static func machineIdentifier(of vm: DesktopVM) throws -> VZGenericMachineIdentifier {
        if let data = try? Data(contentsOf: vm.machineIdentifier), let identifier = VZGenericMachineIdentifier(dataRepresentation: data) {
            return identifier
        }
        let identifier = VZGenericMachineIdentifier()
        try identifier.dataRepresentation.write(to: vm.machineIdentifier)
        return identifier
    }
}
