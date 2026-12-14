// swift-tools-version: 6.2
// Types shared by the host (macOS, Xcode toolchain) and the frontend (Embedded Swift → WebAssembly) of
// the ElementaryCounter example (#8, #9). Only depends on WingsShared, so it compiles everywhere.
import PackageDescription

let package = Package(
    name: "CounterShared",
    platforms: [.macOS(.v15)],
    products: [.library(name: "CounterShared", targets: ["CounterShared"])],
    dependencies: [.package(name: "Wings", path: "../../..")],
    targets: [
        .target(name: "CounterShared", dependencies: [.product(name: "WingsShared", package: "Wings")]),
        .testTarget(name: "CounterSharedTests", dependencies: ["CounterShared"]),
    ]
)
