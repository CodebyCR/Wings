// swift-tools-version: 6.2
// Smallest possible check that the Swift SDK for WebAssembly works (#6). Built with the swift.org
// toolchain from .swift-version, run by Scripts/wasm-check.sh under Node's WASI runtime.
import PackageDescription

let package = Package(
    name: "WasmProbe",
    targets: [
        .executableTarget(name: "WasmProbe")
    ]
)
