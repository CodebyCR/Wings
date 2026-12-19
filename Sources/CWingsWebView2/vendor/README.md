# WebView2 SDK headers

`WebView2.h` and `WebView2EnvironmentOptions.h` from the NuGet package
[Microsoft.Web.WebView2](https://www.nuget.org/packages/Microsoft.Web.WebView2) **1.0.4402.50**
(`build/native/include`, unchanged), under the BSD-3-Clause license in `LICENSE.txt`.

They are checked in so that projects depending on Wings build on Windows without an extra step.
`WebView2Loader.dll` is not: `wings dev`/`wings build` (or `Scripts/windows/fetch-webview2.ps1 -Copy <folder>`)
puts it next to the executable.

To update: change the version and SHA-256 in `Scripts/windows/fetch-webview2.ps1` and
`Sources/WingsCLI/WebView2Loader.swift`, run `Scripts/windows/fetch-webview2.ps1 -Headers`, commit the headers.
