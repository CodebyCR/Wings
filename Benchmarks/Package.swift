// swift-tools-version: 6.2
// Benchmarks after Tauri's (bench/tests in tauri-apps/tauri): one app per scenario that quits itself,
// timed from start to exit with hyperfine. Run with Scripts/run-benchmarks.sh (#25).
import PackageDescription

let app = { (name: String) in
    Target.executableTarget(name: name, dependencies: [.product(name: "Wings", package: "Wings")], resources: [.copy("web")])
}

let package = Package(
    name: "WingsBenchmarks",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Wings", path: "..")],
    targets: [app("bench_helloworld"), app("bench_cpu_intensive"), app("bench_3mb_transfer"), app("bench_ipc")]
)
