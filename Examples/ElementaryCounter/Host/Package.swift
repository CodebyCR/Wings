// swift-tools-version: 6.2
// Host of the ElementaryCounter example: a Wings window whose frontend is Swift compiled to WebAssembly
// (../Frontend). Build the frontend first: Scripts/build-elementary-example.sh (from the repo root).
import PackageDescription

let package = Package(
    name: "ElementaryCounterHost",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "Wings", path: "../../.."),
        .package(name: "CounterShared", path: "../Shared"),
    ],
    targets: [
        .executableTarget(
            name: "ElementaryCounter",
            dependencies: [
                .product(name: "Wings", package: "Wings"),
                .product(name: "CounterShared", package: "CounterShared"),
            ],
            resources: [.copy("Web"), .copy("WebJS")]
        )
    ]
)
