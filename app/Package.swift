// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TugApp",
    platforms: [.macOS("26.0")],
    dependencies: [.package(name: "tug", path: "..")],
    targets: [
        .executableTarget(
            name: "Tug",
            dependencies: [.product(name: "TugCore", package: "tug")],
            swiftSettings: [.defaultIsolation(MainActor.self), .enableUpcomingFeature("NonisolatedNonsendingByDefault")]
        ),
        .testTarget(
            name: "TugTests",
            dependencies: ["Tug"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ]
)
