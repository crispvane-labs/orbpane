// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OrbPane",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "OrbPaneCore", targets: ["OrbPaneCore"]),
        .executable(name: "OrbPane", targets: ["OrbPaneApp"])
    ],
    targets: [
        .target(
            name: "OrbPaneCore",
            path: "Sources/OrbPaneCore"
        ),
        .executableTarget(
            name: "OrbPaneApp",
            dependencies: ["OrbPaneCore"],
            path: "Sources/OrbPaneApp"
        ),
        .testTarget(
            name: "OrbPaneCoreTests",
            dependencies: ["OrbPaneCore"],
            path: "Tests/OrbPaneCoreTests"
        )
    ]
)
