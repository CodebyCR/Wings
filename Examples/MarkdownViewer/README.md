# Markdown Viewer

A small, complete [Wings](../../README.md) app: opens a Markdown file, shows it with an outline, and updates the page when
you save the file in your editor.

```sh
swift run MarkdownViewer                          # the welcome document
swift run MarkdownViewer ../../README.md          # any file
swift test                                        # rendering and file handling
WINGS_SELFTEST=1 swift run MarkdownViewer         # page specs in the real web view
wings dev                                         # live reload, with the wings command line
```

| Path | What |
|---|---|
| `Sources/MarkdownViewerShared` | Commands, types and the event, used by both sides |
| `Sources/MarkdownCore` | Markdown → HTML with [swift-markdown](https://github.com/swiftlang/swift-markdown), and the open file |
| `Sources/MarkdownViewer` | Window, menu, file dialog, and the page in `Frontend/` |
| `SwiftFrontend` | The same page in Swift, for comparison (below) |

A Markdown file can come from anywhere, so the window may call only its two commands, the page never gets a path, HTML in
the file is shown as text, and only web, mail and `#` links work. Images are shown as their description.

## The page in JavaScript and in Swift

The page exists twice: in JavaScript (`Sources/MarkdownViewer/Frontend/app.js`) and in Swift, compiled to WebAssembly
(`SwiftFrontend`). Host, commands and style are the same, and both pass the same page specs.

```sh
../../Scripts/build-wasm-frontend.sh viewer                # needs the WebAssembly toolchain
VIEWER_FRONTEND=swift swift run MarkdownViewer             # the Swift page
VIEWER_FRONTEND=swift WINGS_SELFTEST=1 swift run MarkdownViewer
../../Scripts/measure-viewer.sh                            # the numbers below
```

| | JavaScript | Swift | Swift, Embedded (experiment) |
|---|---|---|---|
| Size of the page | 4 KB | 5.9 MB (2.1 MB gzipped) | 454 KB (166 KB gzipped) |
| Start until the document shows | 6 ms | 50 ms | 14 ms |
| Show a changed document, 20 sections | 3 ms | 5 ms | 4 ms |
| Show a changed document, 1000 sections (755 KB) | 64 ms | 72 ms | 68 ms |
| Build after a change | none | about 10 s | not measured |
| Commands and types | `wings.d.ts`, generated, checked by TypeScript | the shared module itself, checked by the compiler | decoded by hand |

Apple M4, release build, median of 9 starts.

**Most of the Swift page's size is today's toolchain, not the page.** It doesn't contain Foundation; the 5.9 MB are mainly
the full Swift standard library and runtime. Embedded Swift leaves most of that out, but `WingsClient` can't use it yet: it
needs `Codable`, which Embedded Swift doesn't have, and a `Task` doesn't start there. The last column is a throwaway page
(not in this repository) with the same elements that calls the bridge through JavaScript promises and reads the results by
hand. It passes the same page specs and shows what to expect once the new `Codable`
([swift-serialization](https://github.com/swiftlang/swift-serialization)) and concurrency work in Embedded Swift.

Today JavaScript is the lighter choice for a page like this one, which mostly shows what the host sends. Swift pays off when
the page has logic of its own that the host shares: see [Fractals](../Fractals).
