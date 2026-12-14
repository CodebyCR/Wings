// swift-tools-version: 6.2
// Types shared by the host (macOS, Xcode toolchain) and the frontend (Embedded Swift → WebAssembly) of
// the ElementaryCounter example (#8). No dependencies, so it compiles everywhere.
import PackageDescription

let package = Package(
    name: "CounterShared",
    products: [.library(name: "CounterShared", targets: ["CounterShared"])],
    targets: [
        .target(name: "CounterShared"),
        .testTarget(name: "CounterSharedTests", dependencies: ["CounterShared"]),
    ]
)
