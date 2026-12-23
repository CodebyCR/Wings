# ``Wings``

Desktop apps with a web UI and a Swift core.

## Overview

Wings shows your HTML, CSS and JavaScript – or Swift compiled to WebAssembly – in the system's web view and lets the page
call typed Swift commands. It uses WKWebView on macOS, WebKitGTK on Linux and WebView2 on Windows, so no browser ships
with your app.

```swift
import Wings

MainActor.assumeIsolated {
    let app = WingsApp(frontend: frontendFolder, options: WindowOptions(title: "My App"))
    app.commands.register("greet") { (args: Greet) in "Hello \(args.name)" }
    app.run()
}
```

```js
const text = await wings.invoke("greet", { name: "Ada" });
```

Start with <doc:GettingStarted>. `Examples/MarkdownViewer` in the repository is a small, complete app.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:CommandsAndEvents>
- <doc:Security>
- ``WingsApp``
- ``WindowOptions``

### Building an app

- <doc:WindowsMenusAndTray>
- <doc:Plugins>
- <doc:SwiftFrontends>
- <doc:Testing>
- <doc:Shipping>
