# Runs the headless determinism suite.
#   .\tools\run_tests.ps1            verify
#   .\tools\run_tests.ps1 -Record    re-record golden replays, then verify
# Set $env:GODOT to your Godot console executable if it is not the default below.
param([switch]$Record)

$godot = $env:GODOT
if (-not $godot) {
    $godot = "$env:USERPROFILE\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
}
$root = Split-Path -Parent $PSScriptRoot

# Make sure the class cache exists (fresh clones have no .godot folder).
& $godot --headless --path $root --import | Out-Null

$extra = @()
if ($Record) { $extra = @("--", "--record") }
& $godot --headless --path $root -s res://tests/run_determinism.gd @extra
exit $LASTEXITCODE
