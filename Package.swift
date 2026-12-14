// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Wings",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Wings", targets: ["Wings"]),
        .executable(name: "WingsDemo", targets: ["WingsDemo"])
    ],
    targets: [
        .target(
            name: "Wings",
            resources: [.copy("Bridge/wings-bridge.js"), .copy("Testing/page-test-harness.js")]
        ),
        .executableTarget(
            name: "WingsDemo",
            dependencies: ["Wings"],
            resources: [.copy("Frontend")]
        ),
        .testTarget(name: "WingsTests", dependencies: ["Wings"])
    ]
)
