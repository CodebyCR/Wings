//
//  Templates.swift
//  WingsCLI
//
//  `wings new`: the JavaScript template (frontend served as written). {{Name}} is the project name.
//

import Foundation

public enum WingsDependency: Equatable, Sendable {
    /// The release this CLI belongs to: `.package(url: …, .upToNextMinor(from: "0.1.0"))`
    case github
    /// A local checkout (`--wings-path`).
    case path(String)

    static let url = "https://github.com/CodebyCR/Wings"

    /// A local checkout, written as the system writes paths (`C:\…` on Windows).
    public static func local(_ folder: URL) -> WingsDependency {
        .path(HostSystem.nativePath(folder))
    }

    var packageLine: String {
        switch self {
        case .github: #".package(url: "\#(Self.url)", .upToNextMinor(from: "\#(WingsVersion.current)"))"#
        case .path(let path): #".package(path: "\#(HostSystem.swiftStringLiteral(path))")"#
        }
    }

    /// The package identity products refer to: the last path component of the URL or folder.
    var packageName: String {
        switch self {
        case .github: "Wings"
        case .path(let path): URL(fileURLWithPath: path).lastPathComponent
        }
    }
}

enum Templates {
    /// Files both templates share (same API, host and page spec; the DOM ids match).
    static let common: [String: String] = [
        "Sources/{{Name}}Shared/{{Name}}API.swift": javaScript["Sources/{{Name}}Shared/{{Name}}API.swift"]!,
        "Tests/PageSpecs/app.js": """
            // Runs in the real webview: WINGS_SELFTEST=1 swift run {{Name}}
            const text = (id) => document.getElementById(id).textContent;
            const greet = async (name) => {
              const input = await eventually(() => document.getElementById("name"), { timeout: 10000 });
              input.value = name;
              input.dispatchEvent(new Event("input", { bubbles: true })); // for frameworks that bind on input
              document.getElementById("greet").click();
            };

            test("greets through the Swift host", async () => {
              await greet("Ada");
              await eventually(() => text("greeting") === "Hello Ada, from Swift! (#1)", { timeout: 5000 });
            });

            test("shows the host's error code", async () => {
              await greet("  ");
              await eventually(() => text("error") === "empty_name", { timeout: 5000 });
            });

            """,
        ".gitignore": javaScript[".gitignore"]!,
    ]

    /// The Swift template: ElementaryUI frontend compiled to WebAssembly (Frontend/), WingsClient,
    /// the same shared API. Needs the swift.org toolchain in .swift-version and the Wasm SDK.
    static let swift: [String: String] = [
        "Package.swift": """
            // swift-tools-version: 6.2
            // {{Name}}: a Wings app with a Swift frontend (created with `wings new --template swift`).
            // The host builds with the Swift on PATH; the frontend (Frontend/) with the toolchain in .swift-version.
            import PackageDescription

            let package = Package(
                name: "{{Name}}",
                platforms: [.macOS(.v15)],
                products: [
                    // Used by the frontend package too.
                    .library(name: "{{Name}}Shared", targets: ["{{Name}}Shared"]),
                ],
                dependencies: [
                    {{WingsPackage}},
                ],
                targets: [
                    .target(name: "{{Name}}Shared", dependencies: [.product(name: "WingsAPI", package: "{{WingsPackageName}}")]),
                    .executableTarget(
                        name: "{{Name}}",
                        dependencies: ["{{Name}}Shared", .product(name: "Wings", package: "{{WingsPackageName}}")],
                        resources: [.copy("Web")]
                    ),
                ]
            )

            """,
        ".swift-version": "{{SwiftVersion}}\n",
        "Sources/{{Name}}/main.swift": javaScript["Sources/{{Name}}/main.swift"]!
            .replacingOccurrences(of: "forResource: \"Frontend\"", with: "forResource: \"Web\""),
        "Sources/{{Name}}/Web/index.html": """
            <!doctype html>
            <html lang="en">
            <head>
              <meta charset="utf-8">
              <title>{{Name}}</title>
              <link rel="stylesheet" href="style.css">
            </head>
            <body>
              <!-- The Swift frontend (Frontend/, built into app/ by `wings dev` / `wings build`) mounts here. -->
              <script type="module" src="main.js"></script>
            </body>
            </html>

            """,
        "Sources/{{Name}}/Web/main.js": """
            // Loads the Swift frontend. A file, not an inline script: the Wings CSP blocks inline scripts.
            import { init } from "./app/index.js";

            await init();

            """,
        "Sources/{{Name}}/Web/style.css": javaScript["Sources/{{Name}}/Frontend/style.css"]!,
        "Sources/{{Name}}/Web/.gitignore": """
            # Built by wings dev / wings build from Frontend/.
            app/
            app.new/

            """,
        "Frontend/Package.swift": """
            // swift-tools-version: 6.4
            // The frontend of {{Name}}, in Swift (ElementaryUI), compiled to WebAssembly by `wings dev` and
            // `wings build` with the toolchain in ../.swift-version and the full Swift SDK for WebAssembly.
            import PackageDescription

            let package = Package(
                name: "{{Name}}Frontend",
                dependencies: [
                    // Also provides the `swift package js` build plugin (must be a direct dependency).
                    .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"),
                    .package(url: "https://github.com/elementary-swift/elementary-ui", from: "0.10.0"),
                    {{WingsPackage}},
                    .package(name: "{{Name}}", path: ".."),
                ],
                targets: [
                    .executableTarget(
                        name: "{{Name}}Frontend",
                        dependencies: [
                            .product(name: "ElementaryUI", package: "elementary-ui"),
                            .product(name: "WingsClient", package: "{{WingsPackageName}}"),
                            .product(name: "{{Name}}Shared", package: "{{Name}}"),
                        ]
                    )
                ]
            )

            """,
        "Frontend/Sources/{{Name}}Frontend/main.swift": """
            import ElementaryUI
            import {{Name}}Shared
            import WingsClient

            /// The host's commands, typed (generated by @WingsAPI in {{Name}}Shared).
            let api = {{Name}}APICommands.Client(Wings.invoker)

            /// Click handlers are synchronous; requests are queued and worked off in `.task`.
            let requests = AsyncStream<String>.makeStream()

            @View
            struct App {
                @State var name = ""
                @State var greeting = ""
                @State var error = ""

                var body: some View {
                    div {
                        h1 { "{{Name}}" }
                        input(.type(.text), .id("name"))
                            .bindValue($name)
                        button(.id("greet")) { "Greet" }
                            .onClick { requests.continuation.yield(name) }
                        p(.id("greeting")) { greeting }
                        p(.id("error")) { error }
                    }
                    .task {
                        for await name in requests.stream { await greet(name) }
                    }
                }

                func greet(_ name: String) async {
                    do {
                        let result = try await api.greet(name: name)
                        greeting = "\\(result.text) (#\\(result.count))"
                        error = ""
                    } catch {
                        self.error = (error as? WingsError)?.code ?? "\\(error)"
                    }
                }
            }

            Wings.installEventLoop()
            Application(App()).mount(in: .body)

            """,
        "README.md": """
            # {{Name}}

            A [Wings](https://github.com/CodebyCR/Wings) app with a frontend in Swift: ElementaryUI compiled to
            WebAssembly, calling the Swift host with typed commands.

            ```sh
            wings dev          # build the frontend, run with live reload (Swift changes rebuild in seconds)
            wings build        # release build (optimized frontend + host)
            wings bundle       # signed {{Name}}.app in dist/ (Windows: folder dist/{{Name}}/)
            wings build --debug                  # debug build (on Windows also puts WebView2Loader.dll next to the .exe)
            WINGS_SELFTEST=1 swift run {{Name}}   # page tests in the real webview (after a build)
            ```

            The frontend needs the swift.org toolchain from `.swift-version` (via [swiftly](https://www.swift.org/swiftly/))
            and the Swift SDK for WebAssembly; `wings dev` says what to install if something is missing.
            Commands are declared once in `Sources/{{Name}}Shared` (`@WingsAPI` protocol).

            """,
    ]

    /// Files of the JavaScript template, path → contents (placeholders not yet replaced).
    static let javaScript: [String: String] = [
        "Package.swift": """
            // swift-tools-version: 6.2
            // {{Name}}: a Wings app (created with `wings new`). Commands are declared once in {{Name}}Shared.
            import PackageDescription

            let package = Package(
                name: "{{Name}}",
                platforms: [.macOS(.v15)],
                dependencies: [
                    {{WingsPackage}},
                ],
                targets: [
                    // Commands and events shared by host and frontend; `wings types` turns it into wings.d.ts.
                    .target(name: "{{Name}}Shared", dependencies: [.product(name: "WingsAPI", package: "{{WingsPackageName}}")]),
                    .executableTarget(
                        name: "{{Name}}",
                        dependencies: ["{{Name}}Shared", .product(name: "Wings", package: "{{WingsPackageName}}")],
                        resources: [.copy("Frontend")]
                    ),
                ]
            )

            """,
        "Sources/{{Name}}Shared/{{Name}}API.swift": """
            import WingsAPI

            /// The commands of {{Name}}. Each method is a command with the same name:
            /// `wings.invoke("greet", { name: "Ada" })` in the frontend.
            @WingsAPI
            public protocol {{Name}}API: Sendable {
                func greet(name: String) async throws -> Greeting
            }

            public struct Greeting: Codable, Sendable, Equatable {
                public var text: String
                public var count: Int

                public init(text: String, count: Int) {
                    self.text = text
                    self.count = count
                }
            }

            """,
        "Sources/{{Name}}/main.swift": """
            import Foundation
            import {{Name}}Shared
            import Wings

            /// The host's implementation of {{Name}}API.
            actor {{Name}}Service: {{Name}}API {
                private var greetings = 0

                func greet(name: String) async throws -> Greeting {
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else {
                        throw CommandError(code: "empty_name", message: "Please enter a name.")
                    }
                    greetings += 1
                    return Greeting(text: "Hello \\(trimmed), from Swift!", count: greetings)
                }
            }

            let frontend = Bundle.module.url(forResource: "Frontend", withExtension: nil)!

            MainActor.assumeIsolated {
                let app = WingsApp(frontend: frontend, options: WindowOptions(title: "{{Name}}", width: 640, height: 420))
                {{Name}}APICommands.register({{Name}}Service(), on: app.commands)
                app.run()
            }

            """,
        "Sources/{{Name}}/Frontend/index.html": """
            <!doctype html>
            <html lang="en">
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>{{Name}}</title>
              <link rel="stylesheet" href="style.css">
            </head>
            <body>
              <main>
                <h1>{{Name}}</h1>
                <input id="name" placeholder="Your name" autocomplete="off">
                <button id="greet">Greet</button>
                <p id="greeting"></p>
                <p id="error"></p>
              </main>
              <!-- A file, not an inline script: the Wings CSP blocks inline scripts. -->
              <script type="module" src="app.js"></script>
            </body>
            </html>

            """,
        "Sources/{{Name}}/Frontend/app.js": """
            // @ts-check – checked against wings.d.ts (`wings types` regenerates it from {{Name}}Shared).
            /// <reference path="./wings.d.ts" />

            const input = /** @type {HTMLInputElement} */ (document.getElementById("name"));
            const button = /** @type {HTMLButtonElement} */ (document.getElementById("greet"));
            const greeting = /** @type {HTMLElement} */ (document.getElementById("greeting"));
            const error = /** @type {HTMLElement} */ (document.getElementById("error"));

            button.addEventListener("click", async () => {
              try {
                const result = await wings.invoke("greet", { name: input.value });
                greeting.textContent = `${result.text} (#${result.count})`;
                error.textContent = "";
              } catch (e) {
                error.textContent = /** @type {{ code: string }} */ (e).code;
              }
            });

            """,
        "Sources/{{Name}}/Frontend/style.css": """
            :root { color-scheme: light dark; font-family: -apple-system, system-ui, sans-serif; }
            body { margin: 2rem; }
            input, button { font-size: 1rem; padding: 0.3rem 0.6rem; }
            #error { color: #c33; }

            """,
        "Tests/Frontend/package.json": """
            {
              "private": true,
              "type": "module",
              "scripts": { "test": "node --test 'app.test.mjs'" },
              "devDependencies": { "happy-dom": "21.0.4" }
            }

            """,
        "Tests/Frontend/app.test.mjs": """
            // The frontend without the host: happy-dom for the page, wings-mocks.js for the host.
            //   cd Tests/Frontend && npm install && npm test
            import { test, before } from "node:test";
            import assert from "node:assert/strict";
            import { readFileSync } from "node:fs";
            import { Window } from "happy-dom";
            import { mockInvoke } from "./wings-mocks.js";

            const html = readFileSync(new URL("../../Sources/{{Name}}/Frontend/index.html", import.meta.url), "utf8");
            const window = new Window();
            window.document.write(html.replace(/<script[^>]*><\\/script>/, ""));
            Object.assign(globalThis, { window, document: window.document });

            let mock;
            before(async () => {
              let count = 0;
              mock = mockInvoke({
                greet: ({ name }) => {
                  if (!name.trim()) throw { code: "empty_name", message: "Please enter a name." };
                  return { text: `Hello ${name}, from Swift!`, count: ++count };
                },
              });
              await import("../../Sources/{{Name}}/Frontend/app.js");
            });

            const eventually = async (check) => {
              for (let i = 0; i < 200 && !check(); i++) await new Promise((r) => setTimeout(r, 5));
              assert.ok(check(), "condition not met");
            };
            const submit = (name) => {
              document.getElementById("name").value = name;
              document.getElementById("greet").click();
            };

            test("greets", async () => {
              submit("Ada");
              await eventually(() => document.getElementById("greeting").textContent === "Hello Ada, from Swift! (#1)");
              assert.deepEqual(mock.calls[0].args, { name: "Ada" });
            });

            test("shows the error code", async () => {
              submit(" ");
              await eventually(() => document.getElementById("error").textContent === "empty_name");
            });

            """,
        ".gitignore": """
            .build/
            .swiftpm/
            node_modules/
            dist/
            .DS_Store

            """,
        "README.md": """
            # {{Name}}

            A [Wings](https://github.com/CodebyCR/Wings) app: HTML/JS frontend in the system webview, logic in Swift.

            ```sh
            wings dev          # run with live reload (frontend: reload; Swift: rebuild + restart)
            wings types        # regenerate Sources/{{Name}}/Frontend/wings.d.ts from {{Name}}Shared
            wings build        # release build
            wings bundle       # signed {{Name}}.app in dist/ (Windows: folder dist/{{Name}}/; settings in wings.json)
            wings build --debug                            # debug build (Windows: also WebView2Loader.dll next to the .exe)
            WINGS_SELFTEST=1 swift run {{Name}}              # page tests in the real webview (Tests/PageSpecs)
            cd Tests/Frontend && npm install && npm test     # frontend tests without the host (wings-mocks.js)
            ```

            Commands are declared once in `Sources/{{Name}}Shared` (`@WingsAPI` protocol); the host implements
            them in `Sources/{{Name}}/main.swift`, the frontend calls them with `wings.invoke`.

            """,
    ]
}
