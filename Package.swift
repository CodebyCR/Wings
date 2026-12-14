// swift-tools-version: 6.2
import CompilerPluginSupport
import PackageDescription

let package = Package(
    name: "Wings",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Wings", targets: ["Wings"]),
        // Command/event protocols shared by host and Swift frontends (no dependencies, Wasm-friendly).
        .library(name: "WingsShared", targets: ["WingsShared"]),
        // @WingsAPI: describe commands once as a protocol in a shared module (re-exports WingsShared).
        .library(name: "WingsAPI", targets: ["WingsAPI"]),
        .executable(name: "WingsDemo", targets: ["WingsDemo"]),
        // wings.d.ts from a shared module's sources (@WingsAPI protocols, WingsEvent types).
        .executable(name: "wings-typegen", targets: ["wings-typegen"]),
        // The `wings` command line: new, dev, types, build.
        .executable(name: "wings", targets: ["WingsCommandLine"])
    ],
    // Only for the @WingsAPI macro; the same range as ElementaryUI and JavaScriptKit, so a Swift
    // frontend resolves one version. Host builds use SwiftPM's prebuilt swift-syntax.
    dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax", "600.0.0"..<"605.0.0")],
    targets: [
        .target(name: "WingsShared"),
        .macro(
            name: "WingsAPIMacros",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftDiagnostics", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ]
        ),
        .target(name: "WingsAPI", dependencies: ["WingsShared", "WingsAPIMacros"]),
        .target(
            name: "WingsTypeGen",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        ),
        .executableTarget(name: "wings-typegen", dependencies: ["WingsTypeGen"]),
        .target(
            name: "WingsCLI",
            dependencies: ["WingsTypeGen"],
            // Copies of JavaScript/wings-mocks.* for new projects (WingsCLITests checks they match).
            resources: [.copy("Resources/wings-mocks.js"), .copy("Resources/wings-mocks.d.ts")]
        ),
        // Target name differs from the product: "wings" would clash with Sources/Wings on
        // case-insensitive file systems (macOS default).
        .executableTarget(name: "WingsCommandLine", dependencies: ["WingsCLI"]),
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
        .testTarget(name: "WingsTests", dependencies: ["Wings", "WingsAPI"]),
        .testTarget(name: "WingsTypeGenTests", dependencies: ["WingsTypeGen"]),
        .testTarget(name: "WingsCLITests", dependencies: ["WingsCLI"]),
        .testTarget(
            name: "WingsAPIMacrosTests",
            dependencies: [
                "WingsAPIMacros",
                .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
            ]
        )
    ]
)
