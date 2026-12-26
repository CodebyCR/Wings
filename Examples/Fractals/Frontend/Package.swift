// swift-tools-version: 6.4
// The page of Fractals, in Swift (ElementaryUI), compiled to WebAssembly by `wings dev`, `wings build` or
// Scripts/build-wasm-frontend.sh with the full Swift SDK for WebAssembly.
import PackageDescription

let package = Package(
    name: "FractalsFrontend",
    dependencies: [
        // Also provides the `swift package js` build plugin, which must be a direct dependency.
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"),
        .package(url: "https://github.com/elementary-swift/elementary-ui", from: "0.10.0"),
        .package(name: "Wings", path: "../../.."),
        .package(name: "Fractals", path: ".."),
    ],
    targets: [
        .executableTarget(
            name: "FractalsFrontend",
            dependencies: [
                .product(name: "ElementaryUI", package: "elementary-ui"),
                .product(name: "JavaScriptKit", package: "JavaScriptKit"),
                .product(name: "WingsClient", package: "Wings"),
                .product(name: "FractalCore", package: "Fractals"),
            ]
        )
    ]
)
