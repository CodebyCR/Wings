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

A Markdown file can come from anywhere, so the window may call only its two commands, the page never gets a path, HTML in
the file is shown as text, and only web, mail and `#` links work. Images are shown as their description.
