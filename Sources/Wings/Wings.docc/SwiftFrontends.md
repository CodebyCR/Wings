# Frontends in Swift

Write the page in Swift too, compiled to WebAssembly.

## Create a project

```sh
wings new NoteTaker --template swift
```

The page uses [ElementaryUI](https://github.com/elementary-swift/elementary-ui). It calls commands through a client that
`@WingsAPI` generates, so host and page share the same types:

```swift
let api = NoteTakerAPICommands.Client(Wings.invoker)
let greeting = try await api.greet(name: "Ada")
```

## Install the toolchain

Swift frontends are built on macOS or Linux. On Windows this doesn't work yet: linking WebAssembly fails in the Swift
toolchain, and `wings` says so. JavaScript frontends work on all three systems.

Xcode's Swift can't build WebAssembly. You need [swiftly](https://www.swift.org/swiftly/), the Swift version in the project's
`.swift-version` and the matching Swift SDK for WebAssembly. `wings dev` tells you what is missing.

## What to expect

- The first build takes a few minutes. Later changes show up in about 4 seconds.
- If a build fails in `wings dev`, the window keeps the last working page and shows the compiler's errors over it.
- Import `FoundationEssentials` instead of `Foundation`: a hello world is 12 MB instead of 51 MB.

Two examples in the repository show both sides of the choice. `Examples/MarkdownViewer` has the same page in JavaScript and in
Swift, with measurements. `Examples/Fractals` runs one renderer in the page and in the host.

JavaScript frontends are smaller and reload faster. Choose Swift if sharing code and types matters more to you.
