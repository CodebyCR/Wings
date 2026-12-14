//
//  Templates.swift
//  WingsCLI
//
//  `wings new`: the JavaScript template (frontend served as written). {{Name}} is the project name.
//

import Foundation

public enum WingsDependency: Equatable, Sendable {
    /// `.package(url: "https://github.com/CodebyCR/Wings", branch: "main")`
    case github
    /// A local checkout (`--wings-path`).
    case path(String)

    static let url = "https://github.com/CodebyCR/Wings"

    var packageLine: String {
        switch self {
        case .github: #".package(url: "\#(Self.url)", branch: "main")"#
        case .path(let path): #".package(path: "\#(path)")"#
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
                <form id="greet">
                  <input id="name" placeholder="Your name" autocomplete="off">
                  <button>Greet</button>
                </form>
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

            const form = /** @type {HTMLFormElement} */ (document.getElementById("greet"));
            const input = /** @type {HTMLInputElement} */ (document.getElementById("name"));
            const greeting = /** @type {HTMLElement} */ (document.getElementById("greeting"));
            const error = /** @type {HTMLElement} */ (document.getElementById("error"));

            form.addEventListener("submit", async (event) => {
              event.preventDefault();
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
        "Tests/PageSpecs/app.js": """
            // Runs in the real webview: WINGS_SELFTEST=1 swift run {{Name}}
            const text = (id) => document.getElementById(id).textContent;
            const submit = (name) => {
              document.getElementById("name").value = name;
              document.getElementById("greet").requestSubmit();
            };

            test("greets through the Swift host", async () => {
              submit("Ada");
              await eventually(() => text("greeting") === "Hello Ada, from Swift! (#1)");
            });

            test("shows the host's error code", async () => {
              submit("  ");
              await eventually(() => text("error") === "empty_name");
            });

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
              document.getElementById("greet").requestSubmit();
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
            .DS_Store

            """,
        "README.md": """
            # {{Name}}

            A [Wings](https://github.com/CodebyCR/Wings) app: HTML/JS frontend in the system webview, logic in Swift.

            ```sh
            wings dev          # run with live reload (frontend: reload; Swift: rebuild + restart)
            wings types        # regenerate Sources/{{Name}}/Frontend/wings.d.ts from {{Name}}Shared
            wings build        # release build
            WINGS_SELFTEST=1 swift run {{Name}}              # page tests in the real webview (Tests/PageSpecs)
            cd Tests/Frontend && npm install && npm test     # frontend tests without the host (wings-mocks.js)
            ```

            Commands are declared once in `Sources/{{Name}}Shared` (`@WingsAPI` protocol); the host implements
            them in `Sources/{{Name}}/main.swift`, the frontend calls them with `wings.invoke`.

            """,
    ]
}
