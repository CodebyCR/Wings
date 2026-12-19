# Fetches the Microsoft Edge WebView2 SDK (NuGet, BSD-3-Clause) for the Windows host:
#   loader   -> WebView2Loader.dll into each folder given with -Copy (next to the executable)
#   headers  -> Sources/CWingsWebView2/vendor/ with -Headers (checked in; only when updating the SDK)
# Usage: pwsh Scripts/windows/fetch-webview2.ps1 [-Copy .build/debug] [-Headers]
# `wings dev` / `wings build` put the loader next to a project's executable themselves.
param([string[]]$Copy = @(), [switch]$Headers)
$ErrorActionPreference = 'Stop'
$Version = '1.0.4402.50'
$Sha256 = 'ce932a5fc2e49a050839434eec3d31f8ff0b7cb8e2ffcc79cb541b256f4b1f2b'

$root = Resolve-Path (Join-Path $PSScriptRoot '../..')
$cache = Join-Path $root ".build/webview2-$Version"
$package = Join-Path $cache 'webview2.nupkg'
if (-not (Test-Path (Join-Path $cache 'build'))) {
    New-Item -ItemType Directory -Force -Path $cache | Out-Null
    Invoke-WebRequest -Uri "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$Version/microsoft.web.webview2.$Version.nupkg" -OutFile $package
    $actual = (Get-FileHash -Algorithm SHA256 $package).Hash.ToLower()
    if ($actual -ne $Sha256) { throw "WebView2 SDK checksum mismatch: $actual" }
    Expand-Archive -Path $package -DestinationPath $cache -Force
}

if ($Headers) {
    $vendor = Join-Path $root 'Sources/CWingsWebView2/vendor'
    Copy-Item (Join-Path $cache 'build/native/include/*.h') $vendor -Force
    Copy-Item (Join-Path $cache 'LICENSE.txt') $vendor -Force
    Write-Host "WebView2 SDK $Version`: headers in $vendor"
}

$arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
foreach ($folder in $Copy) {
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    Copy-Item (Join-Path $cache "build/native/$arch/WebView2Loader.dll") $folder -Force
    Write-Host "WebView2Loader.dll ($arch) -> $folder"
}
