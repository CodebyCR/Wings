// swift-tools-version: 6.4
// The viewer's page a second time, in Swift: compiled to WebAssembly with the toolchain from .swift-version
// and the full Swift SDK for WebAssembly (Scripts/build-wasm-frontend.sh).
import PackageDescription

let package = Package(
    name: "MarkdownViewerFrontend",
    dependencies: [
        // Also provides the `swift package js` build plugin, which must be a direct dependency.
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"),
        .package(url: "https://github.com/elementary-swift/elementary-ui", from: "0.10.0"),
        .package(name: "Wings", path: "../../.."),
        .package(name: "MarkdownViewer", path: ".."),
    ],
    targets: [
        .executableTarget(
            name: "MarkdownViewerFrontend",
            dependencies: [
                .product(name: "ElementaryUI", package: "elementary-ui"),
                .product(name: "JavaScriptKit", package: "JavaScriptKit"),
                .product(name: "WingsClient", package: "Wings"),
                .product(name: "MarkdownViewerShared", package: "MarkdownViewer"),
            ]
        )
    ]
)
