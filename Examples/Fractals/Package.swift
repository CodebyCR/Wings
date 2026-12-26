// swift-tools-version: 6.2
// Fractals: a Wings app written entirely in Swift. The same renderer (FractalCore) runs in the page as
// WebAssembly and in the host as native code. The page is its own package: Frontend/.
import PackageDescription

let package = Package(
    name: "Fractals",
    platforms: [.macOS(.v15)],
    products: [
        // Used by the page too.
        .library(name: "FractalCore", targets: ["FractalCore"]),
    ],
    dependencies: [
        // Your own project says: .package(url: "https://github.com/CodebyCR/Wings", …)
        .package(name: "Wings", path: "../.."),
    ],
    targets: [
        // The mathematics and the types both sides exchange. No dependencies, so it compiles everywhere.
        .target(name: "FractalCore"),
        .executableTarget(
            name: "Fractals",
            dependencies: ["FractalCore", .product(name: "Wings", package: "Wings")],
            resources: [.copy("Web")]
        ),
        .testTarget(name: "FractalCoreTests", dependencies: ["FractalCore"]),
    ]
)
