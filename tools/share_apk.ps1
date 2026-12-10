# Build an APK to send to a tester (Discord, Google Drive, email ...).
#
#   .\tools\share_apk.ps1
#
# Writes build\share\CompJoust-<commit>.apk. The tester opens it on their phone and allows
# "install unknown apps" for the app they opened it from (Chrome, Files, Discord ...).
# It is debug-signed, which is fine for testing; a Play Store build needs a release key.
# The server and the APK must come from the same commit, or the server rejects the phone.
$ErrorActionPreference = "Continue"

$root = Split-Path -Parent $PSScriptRoot
$godot = if ($env:GODOT) { $env:GODOT } else { "$env:USERPROFILE\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" }
$commit = (git -C $root rev-parse --short HEAD).Trim()
if (git -C $root status --porcelain) { $commit += "-dirty" }
$out = "$root\build\share"
$apk = "$out\CompJoust-$commit.apk"
New-Item -ItemType Directory -Force $out | Out-Null
Remove-Item $apk -ErrorAction SilentlyContinue

Write-Host "Exporting $apk ..."
& $godot --headless --path $root --export-debug "Android" $apk 2>&1 | Out-Null
if (-not (Test-Path $apk)) { throw "Export failed - open the project in the editor: Project > Export shows the error." }

$mb = [math]::Round((Get-Item $apk).Length / 1MB, 1)
Write-Host "APK: $apk ($mb MB)"
$public = Select-String -Path "$root\net\net_protocol.gd" -Pattern '^const PUBLIC_SERVER := "(.*)"' | ForEach-Object { $_.Matches[0].Groups[1].Value }
if ($public) {
    Write-Host "Play Online uses the internet server $public (or a server on the same Wi-Fi, if one is running)."
} else {
    Write-Host "Note: no internet server is built in (NetProtocol.PUBLIC_SERVER is empty), so this APK can only find a server on the same Wi-Fi."
}
