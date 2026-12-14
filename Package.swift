// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Wings",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Wings", targets: ["Wings"]),
        // Command/event protocols shared by host and Swift frontends (no dependencies, Wasm-friendly).
        .library(name: "WingsShared", targets: ["WingsShared"]),
        .executable(name: "WingsDemo", targets: ["WingsDemo"])
    ],
    targets: [
        .target(name: "WingsShared"),
        .target(
            name: "Wings",
            dependencies: ["WingsShared"],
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
