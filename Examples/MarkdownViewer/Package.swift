// swift-tools-version: 6.2
// Markdown Viewer: a small but complete Wings app. Same layout as a project from `wings new`, plus MarkdownCore.
import PackageDescription

let package = Package(
    name: "MarkdownViewer",
    platforms: [.macOS(.v15)],
    products: [
        // Used by the Swift page (SwiftFrontend/) too.
        .library(name: "MarkdownViewerShared", targets: ["MarkdownViewerShared"]),
    ],
    dependencies: [
        // Your own project says: .package(url: "https://github.com/CodebyCR/Wings", …)
        .package(name: "Wings", path: "../.."),
        .package(url: "https://github.com/swiftlang/swift-markdown", from: "0.9.0"),
    ],
    targets: [
        // Commands and events shared by host and frontend; `wings types` turns it into wings.d.ts.
        .target(name: "MarkdownViewerShared", dependencies: [.product(name: "WingsAPI", package: "Wings")]),
        // Markdown → HTML and the open file. Knows nothing about windows, so plain unit tests cover it.
        .target(
            name: "MarkdownCore",
            dependencies: ["MarkdownViewerShared", .product(name: "Markdown", package: "swift-markdown")]
        ),
        .executableTarget(
            name: "MarkdownViewer",
            dependencies: ["MarkdownCore", "MarkdownViewerShared", .product(name: "Wings", package: "Wings")],
            resources: [.copy("Frontend"), .copy("FrontendSwift"), .copy("Welcome.md")]
        ),
        .testTarget(name: "MarkdownCoreTests", dependencies: ["MarkdownCore"]),
    ]
)
