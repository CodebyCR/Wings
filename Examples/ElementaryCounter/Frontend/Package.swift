// swift-tools-version: 6.4
// Frontend of the ElementaryCounter example, in Swift: built for WebAssembly with the swift.org
// toolchain from .swift-version and the full Swift SDK for WebAssembly (Scripts/build-elementary-example.sh).
import PackageDescription

let package = Package(
    name: "CounterFrontend",
    dependencies: [
        // Also provides the `swift package js` (PackageToJS) build plugin, which must be a direct dependency.
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"),
        .package(url: "https://github.com/elementary-swift/elementary-ui", from: "0.10.0"),
        .package(name: "CounterShared", path: "../Shared"),
        .package(name: "WingsClient", path: "../../../WingsClient"),
    ],
    targets: [
        .executableTarget(
            name: "CounterFrontend",
            dependencies: [
                .product(name: "ElementaryUI", package: "elementary-ui"),
                .product(name: "CounterShared", package: "CounterShared"),
                .product(name: "WingsClient", package: "WingsClient"),
            ]
        )
    ]
)
