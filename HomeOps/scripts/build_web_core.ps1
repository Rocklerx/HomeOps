# HomeOps Web (1.7.0): builds the website and its core for the home server.
#
#   powershell -File scripts\build_web_core.ps1          (flutter and dart on PATH)
#
# Makes
#   build\web\                                 the HomeOps app built for browsers
#   build\web_core\homeops-web-core            the core for a Linux x86_64 server
#                                              (dart compile exe, cross-compiled)
#   build\web_core\homeops-web-site.tar.gz     build\web packed for the server
#   build\web_core\SHA256SUMS.txt
#
# The web build has no Google client inside: in the browser the Google
# tokens come from the core, which got the sign-in from the app's "Connect"
# (Settings > Accounts > HomeOps Web). The core binary and the site hold no
# settings either: the app writes them to ~/.homeops-web/config.json.
$ErrorActionPreference = 'Stop'
$proj = Split-Path -Parent $PSScriptRoot
Set-Location $proj
$out = Join-Path $proj 'build\web_core'
New-Item -ItemType Directory -Force -Path $out | Out-Null
function Step([string]$text) { Write-Output "[$(Get-Date -Format HH:mm:ss)] $text" }

Step 'flutter build web (release, CanvasKit from the site itself, no CDN)'
& flutter build web --release --no-web-resources-cdn --no-wasm-dry-run
if ($LASTEXITCODE -ne 0) { throw "flutter build web failed ($LASTEXITCODE)" }
foreach ($f in 'index.html', 'main.dart.js', 'flutter_bootstrap.js', 'sqlite3.wasm', 'canvaskit\canvaskit.wasm', 'favicon.png', 'manifest.json') {
  if (-not (Test-Path (Join-Path $proj "build\web\$f"))) { throw "build\web\$f is missing" }
}

Step 'dart compile exe lib\web_core\main.dart for Linux x64'
$exe = Join-Path $out 'homeops-web-core'
& dart compile exe --target-os linux --target-arch x64 lib\web_core\main.dart -o $exe
if ($LASTEXITCODE -ne 0) { throw "dart compile exe failed ($LASTEXITCODE)" }

Step 'packing build\web'
$tgz = Join-Path $out 'homeops-web-site.tar.gz'
if (Test-Path $tgz) { Remove-Item $tgz -Force }
& "$env:SystemRoot\System32\tar.exe" -czf $tgz -C (Join-Path $proj 'build\web') .
if ($LASTEXITCODE -ne 0) { throw "tar failed ($LASTEXITCODE)" }

$sums = foreach ($f in $exe, $tgz) {
  '{0}  {1}' -f (Get-FileHash $f -Algorithm SHA256).Hash.ToLower(), (Split-Path -Leaf $f)
}
# Unix line ends: "sha256sum -c SHA256SUMS.txt" runs on the server.
[IO.File]::WriteAllText((Join-Path $out 'SHA256SUMS.txt'), (($sums -join "`n") + "`n"))
foreach ($f in $exe, $tgz) { Step ('{0}  {1:N0} bytes' -f (Split-Path -Leaf $f), (Get-Item $f).Length) }
Step 'WEB_CORE_BUILD_OK'
