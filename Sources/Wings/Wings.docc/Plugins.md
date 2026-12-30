# Plugins

Give pages access to files, dialogs, the clipboard and notifications.

## Install what you need

Nothing is available until you install it, and a window's ``Capabilities`` apply to plugin commands too.

```swift
app.install(
    FileSystemPlugin(folders: [.init("notes", at: notesFolder, access: .readWrite)]),
    DialogPlugin(), ClipboardPlugin(), NotificationPlugin()
)
```

```js
await wings.invoke("fs.writeText", { path: "$notes/todo.md", contents: "…" });
const [path] = await wings.invoke("dialog.open", { filters: [{ name: "Text", extensions: ["md", "txt"] }] });
if (path) console.log(await wings.invoke("fs.readText", { path }));   // the user picked it, so it is open now
```

| Plugin | Commands |
|---|---|
| ``FileSystemPlugin`` | `fs.readText`, `fs.writeText`, `fs.list`, `fs.exists`, `fs.makeDirectory`, `fs.remove`, `fs.rename`; binary: `fs.read`, `fs.write` |
| ``DialogPlugin`` | `dialog.open` (`multiple`, `folder`, `filters`), `dialog.save`, `dialog.message`, `dialog.confirm` |
| ``ClipboardPlugin`` | `clipboard.readText`, `clipboard.writeText` |
| ``NotificationPlugin`` | `notification.show` (on macOS only from a bundled app, see <doc:Shipping>) |

On Windows, notifications carry the app's name. For that, the first one adds
`HKCU\Software\Classes\AppUserModelId\Wings.<executable name>`; an uninstaller of yours should remove it.
Clicking a notification does nothing yet.

For TypeScript, copy `JavaScript/wings-plugins.d.ts` from the repository next to your `wings.d.ts`.

## Use them from Swift

Dialogs belong to a window and don't need the plugin:

```swift
let files = await window.chooseFiles(FileDialog(.openFile, filters: [.init("Markdown", ["md"])]))
await window.show(MessageDialog(title: "Saved"))
```

Often this is the better way: the page asks for "open a document" and never sees a path.

## Write your own

A plugin is a type that registers commands on the app:

```swift
struct BatteryPlugin: WingsPlugin {
    func install(in app: WingsApp) {
        app.commands.register("battery.level") { readBatteryLevel() }
    }
}
```
