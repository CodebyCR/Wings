// swift-tools-version: 6.4
// WingsClient: the Swift side of a Wings frontend compiled to WebAssembly. Typed calls into the host:
// `try await Wings.invoke(Greet(name: "Chris"))`. Build with the full Swift SDK for WebAssembly
// (not Embedded, see the board card about Embedded blockers).
import PackageDescription

let package = Package(
    name: "WingsClient",
    products: [.library(name: "WingsClient", targets: ["WingsClient"])],
    dependencies: [
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"),
        .package(name: "Wings", path: ".."),
    ],
    targets: [
        .target(
            name: "WingsClient",
            dependencies: [
                .product(name: "JavaScriptKit", package: "JavaScriptKit"),
                .product(name: "JavaScriptEventLoop", package: "JavaScriptKit"),
                .product(name: "WingsShared", package: "Wings"),
            ]
        ),
        // Runs in WebAssembly under Node: swift package --swift-sdk <wasm sdk> js test
        .testTarget(name: "WingsClientTests", dependencies: ["WingsClient"]),
    ]
)
