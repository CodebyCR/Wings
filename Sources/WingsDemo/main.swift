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
    // prints the results and quits. Exit code 0 means every check passed.
    if ProcessInfo.processInfo.environment["WINGS_SELFTEST"] == "1" {
        var opened: [String] = []
        app.openExternally = { opened.append($0.absoluteString) } // record instead of opening a browser
        var started = false
        app.onLoad = { app in
            guard !started else { return }
            started = true
            Task { @MainActor in
                do {
                    let result = try await app.evaluate(SelfTest.script)
                    let expected = ["https://example.com/selftest", "https://example.org/popup"]
                    guard opened == expected else {
                        throw CommandError(code: "selftest", message: "opened externally: \(opened), expected \(expected); page: \(result ?? "nil")")
                    }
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

/// Runs in the page (`callAsyncJavaScript`). Throws on the first failed expectation.
/// A `static let` because top-level globals in main.swift are initialized in order.
enum SelfTest {
    static let script = """
    const expect = (label, actual, expected) => {
        if (actual !== expected) throw new Error(`${label}: got ${JSON.stringify(actual)}, expected ${JSON.stringify(expected)}`);
        return actual;
    };
    const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
    const report = {};

    // Bridge round trips.
    report.greeting = expect("greet", await wings.invoke("greet", { name: "Self-Test" }), "Hello Self-Test, from Swift! 🪽");
    report.cores = (await wings.invoke("systemInfo")).processorCount;
    try { await wings.invoke("doesNotExist"); } catch (e) { report.unknown = expect("unknown command", e.code, "unknown_command"); }

    // Bypassing wings.invoke: the page reaches the message handler but not the invoke key.
    const raw = window.webkit.messageHandlers.wings;
    const call = async (handler, body) => JSON.parse(await handler.postMessage(body)).error?.code ?? "ok";
    report.noKey = expect("no key", await call(raw, { command: "greet", arguments: "{}" }), "invalid_invoke_key");
    expect("wrong key", await call(raw, { command: "greet", arguments: "{}", key: "guess" }), "invalid_invoke_key");

    // An iframe (same origin, empty) can't invoke, even through its own message handler.
    const frame = document.createElement("iframe");
    document.body.append(frame);
    const frameHandler = frame.contentWindow.webkit?.messageHandlers?.wings;
    report.iframe = frameHandler ? await call(frameHandler, { command: "greet", arguments: "{}" }) : "no_handler";
    if (report.iframe !== "no_handler") expect("iframe invoke", report.iframe, "forbidden_frame");
    expect("no bridge in iframes", frame.contentWindow.wings, undefined);

    // A foreign page can't load in an iframe (it stays empty and readable, i.e. same origin).
    const foreign = document.createElement("iframe");
    foreign.src = "https://example.com/";
    document.body.append(foreign);
    await sleep(500);
    report.foreignFrame = expect("foreign iframe blocked", foreign.contentWindow.location.href, "about:blank");

    // Navigating away or opening a window hands the link to the browser; the app stays.
    // One at a time: a new location assignment replaces a pending one.
    location.href = "https://example.com/selftest";
    await sleep(300);
    const link = Object.assign(document.createElement("a"), { href: "https://example.org/popup", target: "_blank" });
    document.body.append(link);
    link.click();
    await sleep(300);
    location.href = "file:///etc/hosts";
    await sleep(300);
    report.stayed = expect("main frame stays", location.origin, "wings://app");

    // Content-Security-Policy: no eval, no inline scripts.
    try { eval("1"); report.eval = "allowed"; } catch (e) { report.eval = "blocked"; }
    expect("eval", report.eval, "blocked");
    const inline = document.createElement("script");
    inline.textContent = "window.inlineRan = true;";
    document.body.append(inline);
    await sleep(50);
    report.inlineScript = expect("inline script", window.inlineRan, undefined) === undefined ? "blocked" : "ran";

    report.tick = await new Promise(resolve => wings.listen("tick", resolve));
    return JSON.stringify(report);
    """
}
