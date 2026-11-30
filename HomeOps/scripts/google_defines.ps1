# Creates the build settings for Google sign-in from the OAuth client file
# that Google Cloud Console downloads (Desktop app client, "installed" type).
#
#   powershell -File scripts\google_defines.ps1 [-SigningDir <folder>]
#
# Reads   <SigningDir>\client_secret_*.json   (the one with an "installed"
#         client that has a client_secret = the Desktop client)
# Writes  <SigningDir>\google-defines.json    used by build_windows.bat and
#         build_android.bat as --dart-define-from-file.
#
# Both files stay in the signing folder, outside the project, so they never
# end up in the source code or on GitHub. Nothing secret is printed.
param([string]$SigningDir = (Join-Path $env:USERPROFILE 'homeops-signing'))
$ErrorActionPreference = 'Stop'
$desktop = $null
foreach ($f in Get-ChildItem $SigningDir -Filter 'client_secret_*.json' -File) {
  try {
    $j = Get-Content $f.FullName -Raw | ConvertFrom-Json
    if ($j.installed -and $j.installed.client_secret) { $desktop = $j.installed; break }
  } catch {}
}
if (-not $desktop) {
  Write-Output "No Desktop OAuth client file (client_secret_*.json with an 'installed' client) in $SigningDir"
  exit 1
}
$out = Join-Path $SigningDir 'google-defines.json'
$defines = [ordered]@{
  HOMEOPS_GOOGLE_CLIENT_ID     = $desktop.client_id
  HOMEOPS_GOOGLE_CLIENT_SECRET = $desktop.client_secret
}
$defines | ConvertTo-Json | Out-File -Encoding ascii $out
Write-Output "GOOGLE_DEFINES_OK client_id=$($desktop.client_id) -> $out"
