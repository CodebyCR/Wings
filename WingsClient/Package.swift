// swift-tools-version: 6.4
// Tests of WingsClient (a product of the Wings package one folder up), run in WebAssembly under Node:
// Scripts/test-wings-client.sh. Builds with the full Swift SDK for WebAssembly.
import PackageDescription

let package = Package(
    name: "WingsClientTests",
    dependencies: [
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"), // the `js` plugin
        .package(name: "Wings", path: ".."),
    ],
    targets: [
        .testTarget(
            name: "WingsClientTests",
            dependencies: [
                .product(name: "WingsClient", package: "Wings"),
                .product(name: "JavaScriptKit", package: "JavaScriptKit"),
            ]
        )
    ]
)
