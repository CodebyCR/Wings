// swift-tools-version: 6.4
// Frontend of the ElementaryCounter example, in Swift: built for WebAssembly with the swift.org
// toolchain from .swift-version and the Swift SDK for WebAssembly (Scripts/build-elementary-example.sh).
import PackageDescription

let package = Package(
    name: "CounterFrontend",
    dependencies: [
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"),
        .package(url: "https://github.com/elementary-swift/elementary-ui", from: "0.10.0"),
    ],
    targets: [
        .executableTarget(
            name: "CounterFrontend",
            dependencies: [
                .product(name: "ElementaryUI", package: "elementary-ui"),
                .product(name: "JavaScriptKit", package: "JavaScriptKit"),
            ]
        )
    ]
)
