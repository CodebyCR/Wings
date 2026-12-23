# Commands and events

Call Swift from the page, send events both ways, and stream values.

## Describe commands once

A protocol with `@WingsAPI` in a module shared by host and frontend is the source for everything else: the registration in
the host, a typed client for Swift frontends, and TypeScript types.

```swift
import WingsAPI

@WingsAPI
public protocol GreeterAPI: Sendable {
    func greet(name: String) async throws -> String
}
```

```swift
struct Greeter: GreeterAPI {
    func greet(name: String) async throws -> String { "Hello \(name)" }
}
GreeterAPICommands.register(Greeter(), on: app.commands)
```

```js
const text = await wings.invoke("greet", { name: "Ada" });
```

Without a shared module, register commands by name with ``WingsApp/commands``. Those are not in `wings.d.ts`.

## Report errors

Throw ``CommandError``. The page gets a rejected promise with the same `code` and `message`:

```swift
throw CommandError(code: "empty_name", message: "Please enter a name.")
```

## Send events

```swift
app.emit("tick", Date.now.description)                 // to every window
app.window("settings")?.emit("refresh", data)          // to one
app.events.listen("saved") { (doc: Doc) in … }         // from the page
```

```js
const stop = wings.listen("tick", (time) => console.log(time));
await wings.emit("saved", { id: 1 });
```

Event names use `A-Za-z0-9-/:_`. Swift handles the events of a window one after another, in the order the page sent them. A
slow listener holds up the next event, so start long work in a `Task`.

## Stream values

An `AsyncSequence` becomes an async iterator in the page:

```swift
app.commands.registerStream("progress") { (job: Job) in progress(of: job) }
```

```js
for await (const step of wings.stream("progress", { id: 1 })) { … }
```

Each step fetches one element, so nothing piles up for a slow page. Leaving the loop, reloading the page or closing the
window cancels the sequence in Swift.

## Move bytes

Binary commands skip JSON. They are faster from about 256 KB; for small data `invoke` is.

```swift
app.commands.registerBinary("thumbnail") { (args: Size, body: BinaryPayload) in … }
```

```js
const png = await wings.invokeBinary("thumbnail", file, { size: 256 });   // a Blob
```

## Find out who called

All windows share commands and listeners. ``WingsApp/callingWindow`` is the window whose page called:

```swift
app.commands.register("closeMe") { @MainActor in app.callingWindow?.close() }
```
