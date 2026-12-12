# Collects the built packages into releases\ and writes SHA256SUMS.txt.
# Run after scripts\build_windows.bat, scripts\package_windows.ps1,
# scripts\build_android.bat and scripts\build_web_core.ps1.
#
# 1.8.0: SHA256SUMS.txt is signed with the release key (SHA256SUMS.txt.sig):
# HomeOps installs updates only from a signed list. The key file is never in
# the repository: -SigningKey <file> or the HOMEOPS_RELEASE_KEY variable.
# Without it nothing is signed and the script fails.
param([string]$SigningKey = $env:HOMEOPS_RELEASE_KEY)
$ErrorActionPreference = 'Stop'
$proj = Split-Path -Parent $PSScriptRoot
$releases = Join-Path $proj 'releases'
$version = (Select-String -Path (Join-Path $proj 'pubspec.yaml') -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value
New-Item -ItemType Directory -Force -Path $releases | Out-Null

$apk = Join-Path $proj 'build\app\outputs\flutter-apk\app-release.apk'
if (Test-Path $apk) {
  # The release APK is ARM-only; an APK with x86_64 code is the emulator
  # test build (scripts\build_android.bat x64test) and must not be released.
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [IO.Compression.ZipFile]::OpenRead($apk)
  $abis = @($zip.Entries | Where-Object { $_.FullName -like 'lib/*/*.so' } | ForEach-Object { $_.FullName.Split('/')[1] } | Select-Object -Unique)
  $zip.Dispose()
  if ($abis -contains 'x86_64' -or $abis -notcontains 'arm64-v8a' -or $abis -notcontains 'armeabi-v7a') {
    Write-Output "APK has CPU parts: $($abis -join ', ') - expected arm64-v8a + armeabi-v7a only. Run scripts\build_android.bat (release) again."
    exit 1
  }
  # Named with its version since 1.4.0, like the Windows files.
  Get-ChildItem $releases -Filter 'HomeOps-Android*.apk' | Remove-Item -Force
  Copy-Item $apk (Join-Path $releases "HomeOps-Android-$version.apk") -Force
  Write-Output "APK copied as HomeOps-Android-$version.apk ($($abis -join ', '))"
} else {
  Write-Output "APK not found at $apk (skipped)"
}

# 1.8.0: the website (HomeOps Web) for the app's "Update HomeOps Web".
$webCore = Join-Path $proj 'build\web_core\homeops-web-core'
$webSite = Join-Path $proj 'build\web_core\homeops-web-site.tar.gz'
Get-ChildItem $releases -Filter 'HomeOps-Web-*' | Remove-Item -Force
if ((Test-Path $webCore) -and (Test-Path $webSite)) {
  Copy-Item $webCore (Join-Path $releases "HomeOps-Web-$version-core") -Force
  Copy-Item $webSite (Join-Path $releases "HomeOps-Web-$version-site.tar.gz") -Force
  Write-Output 'website copied (core and site)'
} else {
  Write-Output 'website not built (scripts\build_web_core.ps1): not in this release'
}

# Setup guide and the Home Assistant compose file (1.3), next to the packages.
$extra = [ordered]@{
  'docs\SETUP_1.8.md'                     = 'SETUP_1.8.md'
  'docs\SETUP_1.7.md'                     = 'SETUP_1.7.md'
  'docs\SETUP_1.6.md'                     = 'SETUP_1.6.md'
  'docs\SETUP_1.5.md'                     = 'SETUP_1.5.md'
  'docs\SETUP_1.3.md'                     = 'SETUP_1.3.md'
  'docs\CONNECT_HOME_DEVICES.md'          = 'CONNECT_HOME_DEVICES.md'
  'docs\homeassistant\docker-compose.yml' = 'homeassistant-docker-compose.yml'
}
foreach ($k in $extra.Keys) {
  $src = Join-Path $proj $k
  if (Test-Path $src) { Copy-Item $src (Join-Path $releases $extra[$k]) -Force; Write-Output "copied $($extra[$k])" }
}

$files = @(
  "HomeOps-Windows-$version-Setup.exe",
  "HomeOps-Windows-$version-portable.zip",
  "HomeOps-Android-$version.apk",
  "HomeOps-iOS-$version-unsigned.ipa",
  "HomeOps-iOS-$version-health-test.ipa",
  "HomeOps-Web-$version-core",
  "HomeOps-Web-$version-site.tar.gz"
) | Where-Object { Test-Path (Join-Path $releases $_) }

$lines = foreach ($f in $files) {
  $h = (Get-FileHash -Algorithm SHA256 (Join-Path $releases $f)).Hash.ToLower()
  "$h  $f"
}
# sha256sum-compatible format: "<hash>  <file>" (check with: sha256sum -c SHA256SUMS.txt)
$lines | Out-File -Encoding ascii (Join-Path $releases 'SHA256SUMS.txt')
$lines | ForEach-Object { Write-Output $_ }

# 1.8.0: the signature of the list (tool\release_key.dart; dart on PATH).
$sig = Join-Path $releases 'SHA256SUMS.txt.sig'
if (Test-Path $sig) { Remove-Item $sig -Force }
if (-not $SigningKey -or -not (Test-Path $SigningKey)) {
  Write-Output 'No release key (-SigningKey or HOMEOPS_RELEASE_KEY): SHA256SUMS.txt is NOT signed.'
  exit 1
}
Push-Location $proj
$ErrorActionPreference = 'Continue'
$signed = & dart run tool\release_key.dart sign $SigningKey (Join-Path $releases 'SHA256SUMS.txt') 2>&1 | ForEach-Object { "$_" }
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
Pop-Location
$signed | ForEach-Object { Write-Output $_ }
if ($code -ne 0 -or -not (Test-Path $sig) -or -not ($signed -match 'SIGN_OK')) {
  Write-Output 'Signing failed: the release must not be published.'
  exit 1
}
Get-ChildItem $releases | ForEach-Object { Write-Output ('{0,12:N0}  {1}' -f $_.Length, $_.Name) }
Write-Output 'MAKE_RELEASE_OK'
