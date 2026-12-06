// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TugApp",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Tug",
            swiftSettings: [.defaultIsolation(MainActor.self), .enableUpcomingFeature("NonisolatedNonsendingByDefault")]
        ),
        .testTarget(
            name: "TugTests",
            dependencies: ["Tug"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ]
)
