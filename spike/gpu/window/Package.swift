// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TugGpuSpike",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "CKrun", path: "Sources/CKrun"),
        .executableTarget(name: "TugGpuSpike", dependencies: ["CKrun"]),
    ]
)
