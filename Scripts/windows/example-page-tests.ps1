# Page specs of the examples in WebView2, like Scripts/linux/example-page-tests.sh. The pages written in Swift have to
# be built first (Scripts/build-wasm-frontend.sh, on macOS or Linux); WebAssembly runs everywhere.
# Usage: pwsh Scripts/windows/example-page-tests.ps1 counter|viewer|viewer-js|fractals
param([Parameter(Mandatory)][ValidateSet('counter', 'viewer', 'viewer-js', 'fractals')][string]$Example)
$ErrorActionPreference = 'Stop'

$root = Resolve-Path (Join-Path $PSScriptRoot '../..')
$folder, $app, $variables = switch ($Example) {
    'counter'   { 'Examples/ElementaryCounter/Host', 'ElementaryCounter', @{ WINGS_PAGE_TESTS = '../PageSpecs' } }
    'viewer'    { 'Examples/MarkdownViewer', 'MarkdownViewer', @{ WINGS_SELFTEST = '1'; VIEWER_FRONTEND = 'swift' } }
    'viewer-js' { 'Examples/MarkdownViewer', 'MarkdownViewer', @{ WINGS_SELFTEST = '1' } }
    'fractals'  { 'Examples/Fractals', 'Fractals', @{ WINGS_SELFTEST = '1' } }
}

# Leave nothing behind in the caller's shell: the next example must not see these variables.
$names = 'WINGS_PAGE_TESTS', 'WINGS_SELFTEST', 'VIEWER_FRONTEND'
$names | ForEach-Object { Remove-Item "Env:$_" -ErrorAction SilentlyContinue }
Push-Location (Join-Path $root $folder)
try {
    swift build --product $app
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    $bin = swift build --show-bin-path
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    & (Join-Path $PSScriptRoot 'fetch-webview2.ps1') -Copy $bin
    $variables.GetEnumerator() | ForEach-Object { Set-Item "Env:$($_.Key)" $_.Value }
    & (Join-Path $bin "$app.exe")
    $code = $LASTEXITCODE
} finally {
    $names | ForEach-Object { Remove-Item "Env:$_" -ErrorAction SilentlyContinue }
    Pop-Location
}
exit $code
