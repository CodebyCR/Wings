# Contributing to Wings

Thanks for helping. Wings is early: until 1.0 a minor version may change the API.

## Issues

Bug reports and ideas are welcome as [issues](https://github.com/CodebyCR/Wings/issues). Many are written in German;
English is fine. For a bug, say what you did, what you expected, what happened, and which OS, Swift version and web view
you used.

Labels:

- `Mac`, `Linux`, `Windows`: the operating systems an issue affects.
- `M1` … `M5`: the milestone in the [roadmap](ROADMAP.md).

Please report security problems privately to the maintainer, not as a public issue.

## Setup

You need Swift 6.2 or newer.

| OS | Also needed |
|---|---|
| macOS 15+ | Xcode 26 |
| Linux | GTK 4 and WebKitGTK 6.0 (`libwebkitgtk-6.0-dev`) |
| Windows | Visual Studio 2022 with the C++ tools; build from its developer shell |

On Windows, run `Scripts/windows/fetch-webview2.ps1 -Copy .build/debug` after the first build, so that
`WebView2Loader.dll` sits next to the executables.

```sh
swift build
swift test
swift run WingsDemo
WINGS_SELFTEST=1 swift run WingsDemo    # page tests in the real web view, exit 0 = ok
```

In PowerShell, set the variable first: `$env:WINGS_SELFTEST=1; swift run WingsDemo`.

## Pull requests

1. Branch from `main` (`issue-<number>-<short-name>`). `main` only takes pull requests.
2. Add tests. A change to the bridge, the `wings://` scheme or security needs a unit test **and** a page spec; see
   [`docs/TESTING.md`](docs/TESTING.md). Tests use Swift Testing (`@Test`, `#expect`), not XCTest.
3. Native dialogs, notifications and the tray menu are not covered by tests: try them by hand and say on which OS.
4. A new feature also gets a note in the guides under `Sources/Wings/Wings.docc`.
5. Link the issue (`Closes #<number>`). The macOS, Linux and Windows checks have to pass.

Code, comments, commit messages and pull requests are in English.

## License

Contributions are licensed under the [Apache License 2.0](LICENSE).
