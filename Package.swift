// swift-tools-version: 6.2
import CompilerPluginSupport
import PackageDescription

// Linux host: WebKitGTK 6.0 (GTK 4) via pkg-config, plus C glue for macros and the main queue. Declared on
// Linux only: elsewhere every build would warn that webkitgtk-6.0.pc is missing.
#if os(Linux)
let webKitGTK: [Target.Dependency] = [.target(name: "CWebKitGTK")]
let linuxHost: [Target.Dependency] = webKitGTK + [.target(name: "CWingsGTK")]
let linuxTargets: [Target] = [
    .systemLibrary(name: "CWebKitGTK", pkgConfig: "webkitgtk-6.0", providers: [.apt(["libwebkitgtk-6.0-dev"])]),
    .target(name: "CWingsGTK", dependencies: webKitGTK),
]
// Ed25519 for the updater; macOS has CryptoKit.
let linuxPackages: [Package.Dependency] = [.package(url: "https://github.com/apple/swift-crypto", "3.0.0"..<"5.0.0")]
let crypto: [Target.Dependency] = [.product(name: "Crypto", package: "swift-crypto")]
#else
let webKitGTK: [Target.Dependency] = []
let linuxHost: [Target.Dependency] = []
let linuxTargets: [Target] = []
let linuxPackages: [Package.Dependency] = []
let crypto: [Target.Dependency] = []
#endif

let package = Package(
    name: "Wings",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Wings", targets: ["Wings"]),
        // Command/event protocols shared by host and Swift frontends (no dependencies, Wasm-friendly).
        .library(name: "WingsShared", targets: ["WingsShared"]),
        // @WingsAPI: describe commands once as a protocol in a shared module (re-exports WingsShared).
        .library(name: "WingsAPI", targets: ["WingsAPI"]),
        // Swift frontends (WebAssembly): typed calls into the host. Empty on other platforms.
        .library(name: "WingsClient", targets: ["WingsClient"]),
        // Signed updates for apps outside of an app store.
        .library(name: "WingsUpdater", targets: ["WingsUpdater"]),
        .executable(name: "WingsDemo", targets: ["WingsDemo"]),
        // wings.d.ts from a shared module's sources (@WingsAPI protocols, WingsEvent types).
        .executable(name: "wings-typegen", targets: ["wings-typegen"]),
        // The `wings` command line: new, dev, types, build.
        .executable(name: "wings", targets: ["WingsCommandLine"])
    ],
    // Only for the @WingsAPI macro; the same range as ElementaryUI and JavaScriptKit, so a Swift
    // frontend resolves one version. Host builds use SwiftPM's prebuilt swift-syntax.
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax", "600.0.0"..<"605.0.0"),
        // Only for WingsClient, and only when building for WebAssembly (see the target).
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"),
    ] + linuxPackages,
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
        // Part of the root package so apps can use it from GitHub (SwiftPM can't fetch a package from a
        // subfolder of a repository). JavaScriptKit is only built for WebAssembly.
        .target(
            name: "WingsClient",
            dependencies: [
                "WingsShared",
                .product(name: "JavaScriptKit", package: "JavaScriptKit", condition: .when(platforms: [.wasi])),
                .product(name: "JavaScriptEventLoop", package: "JavaScriptKit", condition: .when(platforms: [.wasi])),
            ]
        ),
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
            dependencies: ["WingsTypeGen", "WingsUpdateFormat"],
            // Copies of JavaScript/wings-mocks.* for new projects (WingsCLITests checks they match). In the
            // code, not in a bundle: package managers install `wings` as a single file.
            resources: [.embedInCode("Resources/wings-mocks.js"), .embedInCode("Resources/wings-mocks.d.ts")]
        ),
        // Target name differs from the product: "wings" would clash with Sources/Wings on
        // case-insensitive file systems (macOS default).
        .executableTarget(name: "WingsCommandLine", dependencies: ["WingsCLI", "CWingsSupport"]),
        // stdio helpers Swift 6 can't express portably (Glibc's `stdout` is a mutable C global).
        .target(name: "CWingsSupport"),
        // Windows host: Win32 + WebView2 in C++ behind a C API. SDK headers checked in under vendor/ (BSD-3,
        // see vendor/README.md); WebView2Loader.dll is loaded at runtime from next to the executable.
        .target(
            name: "CWingsWebView2",
            exclude: ["vendor/README.md", "vendor/LICENSE.txt"],
            cxxSettings: [
                // Swift's clang may be older than the one the installed MSVC STL expects (VS 2026 wants Clang 22).
                .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", .when(platforms: [.windows])),
            ],
            linkerSettings: [
                .linkedLibrary("ole32", .when(platforms: [.windows])),
                .linkedLibrary("user32", .when(platforms: [.windows])),
                .linkedLibrary("shell32", .when(platforms: [.windows])),
                .linkedLibrary("shlwapi", .when(platforms: [.windows])),
                .linkedLibrary("advapi32", .when(platforms: [.windows])),
                .linkedLibrary("runtimeobject", .when(platforms: [.windows])),
            ]
        ),
        .target(
            name: "Wings",
            dependencies: [
                "WingsShared", "CWingsSupport",
                .target(name: "CWingsWebView2", condition: .when(platforms: [.windows])),
            ] + linuxHost,
            resources: [.copy("Bridge/wings-bridge.js"), .copy("Testing/page-test-harness.js")]
        ),
        // update.json, shared by the CLI (writes) and the updater (reads).
        .target(name: "WingsUpdateFormat", dependencies: crypto),
        .target(name: "WingsUpdater", dependencies: ["Wings", "WingsUpdateFormat"]),
        .executableTarget(
            name: "WingsDemo",
            dependencies: ["Wings"] + webKitGTK,
            resources: [.copy("Frontend")]
        ),
        .testTarget(name: "WingsTests", dependencies: ["Wings", "WingsAPI"]),
        .testTarget(name: "WingsTypeGenTests", dependencies: ["WingsTypeGen"]),
        .testTarget(name: "WingsCLITests", dependencies: ["WingsCLI"]),
        .testTarget(name: "WingsUpdaterTests", dependencies: ["WingsUpdater", "WingsUpdateFormat", "WingsCLI"]),
        .testTarget(
            name: "WingsAPIMacrosTests",
            dependencies: [
                "WingsAPIMacros",
                .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
            ]
        )
    ] + linuxTargets,
    cxxLanguageStandard: .cxx17
)
