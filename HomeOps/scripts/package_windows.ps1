# Packages the Windows release build (scripts\build_windows.bat) into
#   releases\HomeOps-Windows-<version>-Setup.exe     (per-user Inno Setup installer)
#   releases\HomeOps-Windows-<version>-portable.zip  (unzip and run HomeOps.exe)
# Requires Inno Setup (ISCC.exe); set $env:ISCC to override its location.
$ErrorActionPreference = 'Stop'
$proj = Split-Path -Parent $PSScriptRoot
$version = (Select-String -Path (Join-Path $proj 'pubspec.yaml') -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value
$runner = Join-Path $proj 'build\windows\ninja-x64\runner'
$stage = Join-Path $proj 'build\windows\stage\HomeOps'
$releases = Join-Path $proj 'releases'
$iscc = if ($env:ISCC) { $env:ISCC } else { Join-Path $env:USERPROFILE 'homeops-toolchain\innosetup\ISCC.exe' }

if (-not (Test-Path (Join-Path $runner 'HomeOps.exe'))) { throw "Build output not found in $runner. Run scripts\build_windows.bat first." }

# Stage only what the app needs (the Ninja build folder also holds CMake files).
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force -Path $stage | Out-Null
Copy-Item (Join-Path $runner 'HomeOps.exe') $stage
Get-ChildItem $runner -Filter '*.dll' | Copy-Item -Destination $stage
Copy-Item -Recurse (Join-Path $runner 'data') (Join-Path $stage 'data')
foreach ($required in 'flutter_windows.dll', 'sqlite3.dll', 'vcruntime140.dll', 'vcruntime140_1.dll', 'msvcp140.dll', 'data\app.so', 'data\icudtl.dat') {
  if (-not (Test-Path (Join-Path $stage $required))) { throw "Missing $required in staged build" }
}
New-Item -ItemType Directory -Force -Path $releases | Out-Null

$zip = Join-Path $releases "HomeOps-Windows-$version-portable.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path $stage -DestinationPath $zip -CompressionLevel Optimal
Write-Output "PORTABLE_ZIP $zip"

& $iscc /Qp "/DAppVersion=$version" "/DStageDir=$stage" "/DOutputDir=$releases" (Join-Path $proj 'installer\homeops.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC failed with exit code $LASTEXITCODE" }
Write-Output "INSTALLER $(Join-Path $releases "HomeOps-Windows-$version-Setup.exe")"
Write-Output 'PACKAGE_WINDOWS_OK'
