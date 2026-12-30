# Getting started

Create a project, run it with live reload, and add a command.

## What you need

- **macOS 15 or newer**: Xcode 26, or Swift 6.2 or newer.
- **Linux** (for example Ubuntu 24.04): Swift 6.2 or newer and `libwebkitgtk-6.0-dev`. SwiftPM warns about
  "prohibited flag(s)" in its pkg-config file; that is harmless.
- **Windows 11** (early): Swift 6.2 or newer with Visual Studio 2022.

## Install the command line

With [Homebrew](https://brew.sh), on macOS and Linux:

```sh
brew install codebycr/tap/wings     # update later with: brew upgrade wings
```

With apt, on Debian 12 or later and Ubuntu 22.04 or later:

```sh
sudo mkdir -p /etc/apt/keyrings
sudo curl -fsSL -o /etc/apt/keyrings/wings.gpg https://codebycr.github.io/apt/wings.gpg
echo "deb [signed-by=/etc/apt/keyrings/wings.gpg] https://codebycr.github.io/apt stable main" | sudo tee /etc/apt/sources.list.d/wings.list
sudo apt update && sudo apt install wings
```

Otherwise, and on Windows: download `wings` for your system from the
[latest release](https://github.com/CodebyCR/Wings/releases/latest), unpack it and put it on your `PATH`. On macOS, a browser
download is blocked at first; `xattr -d com.apple.quarantine wings` allows it.
On Windows it needs the Microsoft Visual C++ runtime, which comes with Visual Studio.

Or build it from a checkout:

```sh
git clone https://github.com/CodebyCR/Wings.git && cd Wings
swift build --product wings
export PATH="$(swift build --show-bin-path):$PATH"
```

On Windows, `'stdlib.h' file not found` means that your newest Visual Studio instance has no C++ tools, for example
SQL Server Management Studio ([swift-build#2120](https://github.com/swiftlang/swift-build/issues/2120)). Add
`--build-system native` to both `swift build` commands. `wings` does this by itself when it builds your project,
but may still fail with `could not build C module 'SwiftShims'`. Then run `wings` and `swift` from the
"x64 Native Tools Command Prompt for VS 2022", which loads `vcvars64.bat`.

## Create a project

```sh
wings new NoteTaker
cd NoteTaker
wings dev
```

`wings dev` opens the app. Saving a file of the frontend reloads the page; saving Swift code rebuilds and restarts the app.

| Path | What |
|---|---|
| `Sources/NoteTaker/main.swift` | The app: window and commands |
| `Sources/NoteTaker/Frontend` | The page: HTML, CSS, JavaScript |
| `Sources/NoteTakerShared` | Commands and types that both sides use |
| `Tests` | Page specs for the real web view, frontend tests for Node |
| `wings.json` | Settings of the `wings` command, for example the app's identifier |

## Add a command

1. Declare it in `Sources/NoteTakerShared/NoteTakerAPI.swift`:

   ```swift
   func shout(text: String) async throws -> String
   ```

2. Implement it in `main.swift`:

   ```swift
   func shout(text: String) async throws -> String { text.uppercased() + "!" }
   ```

3. Call it from the page:

   ```js
   const loud = await wings.invoke("shout", { text: "hello" });
   ```

`wings dev` and `wings types` write `wings.d.ts` from the shared module, so an editor with TypeScript support knows the
command, its arguments and its result.

## Add Wings to an existing package

```swift
dependencies: [.package(url: "https://github.com/CodebyCR/Wings", .upToNextMinor(from: "0.1.0"))],
// in the target:
.product(name: "Wings", package: "Wings")
```

Before 1.0, a minor version (0.2) may change the API.

## Use a dev server

To load the frontend from Vite or another dev server, name it in ``WindowOptions/devServerURL`` or start the app with
`WINGS_DEV_URL=http://localhost:5173`. Only debug builds do this.
