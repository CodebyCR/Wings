# Welcome

This is **Markdown Viewer**, an example app for [Wings](https://github.com/CodebyCR/Wings): the page is plain
HTML, CSS and JavaScript, reading and rendering happens in Swift.

## Try it

1. Open a Markdown file with the button above.
2. Change the file in your editor and save it.
3. The page follows, and stays where you scrolled to.

## What it shows

| Part | Where |
|---|---|
| Typed commands and an event | `MarkdownViewerShared` |
| A native file dialog | `main.swift` |
| Rendering with unit tests | `MarkdownCore` |
| Page specs in the real webview | `Tests/PageSpecs` |

- [x] Headings, lists, tables, code
- [ ] Images (their description is shown instead)

## HTML in a file is text

> A Markdown file can come from anywhere, so nothing in it runs.

<script>document.title = "hacked"</script>

```swift
let greeting = "Hello from a <code> block"
```
