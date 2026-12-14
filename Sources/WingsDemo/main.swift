//
//  WingsDemo
//
//  Minimal Wings app: two commands, one event, a plain HTML frontend.
//  Run with `swift run WingsDemo`.
//

import Foundation
import Wings

struct GreetArguments: Codable, Sendable {
    var name: String
}

struct SystemInfo: Codable, Sendable {
    var hostName: String
    var osVersion: String
    var processorCount: Int
}

let frontend = Bundle.module.url(forResource: "Frontend", withExtension: nil)!

MainActor.assumeIsolated {
    let app = WingsApp(frontend: frontend, options: WindowOptions(title: "Wings Demo", width: 720, height: 520))

    app.commands.register("greet") { (arguments: GreetArguments) in
        let name = arguments.name.trimmingCharacters(in: .whitespaces)
        return "Hello \(name.isEmpty ? "stranger" : name), from Swift! 🪽"
    }

    app.commands.register("systemInfo") {
        let info = ProcessInfo.processInfo
        return SystemInfo(
            hostName: info.hostName,
            osVersion: info.operatingSystemVersionString,
            processorCount: info.activeProcessorCount
        )
    }

    // Swift → JS: a clock event every second.
    Task { @MainActor in
        while true {
            try? await Task.sleep(for: .seconds(1))
            app.emit("tick", Date.now.formatted(date: .omitted, time: .standard))
        }
    }

    // `WINGS_SELFTEST=1 swift run WingsDemo`: drives the bridge from real page JavaScript,
    // prints the results and quits. Exit code 0 means every round trip worked.
    if ProcessInfo.processInfo.environment["WINGS_SELFTEST"] == "1" {
        app.onLoad = { app in
            Task { @MainActor in
                do {
                    let result = try await app.evaluate("""
                        const greeting = await wings.invoke("greet", { name: "Self-Test" });
                        const info = await wings.invoke("systemInfo");
                        let error = null;
                        try { await wings.invoke("doesNotExist"); } catch (e) { error = e.code; }
                        // Bypassing wings.invoke: the page can reach the message handler but not
                        // the invoke key, so the host must refuse these calls.
                        const raw = window.webkit.messageHandlers.wings;
                        const noKey = JSON.parse(await raw.postMessage({ command: "greet", arguments: "{}" }));
                        const wrongKey = JSON.parse(await raw.postMessage({ command: "greet", arguments: "{}", key: "guess" }));
                        if (noKey.error?.code !== "invalid_invoke_key" || wrongKey.error?.code !== "invalid_invoke_key") {
                            throw new Error("call without invoke key was not refused: " + JSON.stringify({ noKey, wrongKey }));
                        }
                        const tick = await new Promise(resolve => wings.listen("tick", resolve));
                        return JSON.stringify({ greeting, cores: info.processorCount, error, tick,
                                                keyCheck: noKey.error.code, title: document.title });
                        """)
                    print("SELFTEST OK", result ?? "nil")
                    exit(0)
                } catch {
                    print("SELFTEST FAILED", error)
                    exit(1)
                }
            }
        }
    }

    app.run()
}
