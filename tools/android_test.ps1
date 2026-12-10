# Build the debug APK, install it on the USB-connected phone, run the determinism
# suite on-device and print the report. Exit code 0 = PASS.
#
#   .\tools\android_test.ps1            # export + install + test
#   .\tools\android_test.ps1 -NoBuild   # reuse build/android/CompJoust.apk
#
# Needs: Android export set up (see README "Android"), USB debugging on, `adb devices` lists the phone.
# Override paths with $env:GODOT / $env:ANDROID_HOME if yours differ.
param([switch]$NoBuild)
# Not "Stop": Windows PowerShell 5.1 turns any stderr line from godot/adb into a terminating error.
$ErrorActionPreference = "Continue"

$root = Split-Path -Parent $PSScriptRoot
$godot = if ($env:GODOT) { $env:GODOT } else { "$env:USERPROFILE\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" }
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { "$env:LOCALAPPDATA\Android\Sdk" }
$adb = "$sdk\platform-tools\adb.exe"
$pkg = "com.compjoust.prototype"
$apk = "$root\build\android\CompJoust.apk"

$devices = & $adb devices 2>$null | Select-String "\tdevice$"
if (-not $devices) {
    Write-Host "No phone connected. Plug it in (data cable), unlock it, check USB debugging is on, then run: $adb devices"
    exit 2
}

if (-not $NoBuild) {
    New-Item -ItemType Directory -Force "$root\build\android" | Out-Null
    Write-Host "Exporting debug APK..."
    & $godot --headless --path $root --export-debug "Android" $apk 2>&1 | Out-Null
    if (-not (Test-Path $apk)) { throw "Export failed - open the project in the editor: Project > Export shows the error." }
}

Write-Host "Installing..."
& $adb install -r $apk | Select-Object -Last 1
# A dozing screen pauses the app and the suite never reports: wake it first.
& $adb shell input keyevent KEYCODE_WAKEUP
& $adb shell am force-stop $pkg
& $adb shell run-as $pkg rm -f files/determinism_report.txt
& $adb shell run-as $pkg touch files/autotest
& $adb shell monkey -p $pkg -c android.intent.category.LAUNCHER 1 | Out-Null

Write-Host "Running suite on device..."
$report = $null
for ($i = 0; $i -lt 120; $i++) {
    Start-Sleep 1
    $r = & $adb shell run-as $pkg cat files/determinism_report.txt 2>$null
    if ($LASTEXITCODE -eq 0 -and ($r -join "`n") -match "RESULT:") { $report = $r; break }
}
if (-not $report) { throw "No report after 120 s. Check: $adb logcat -s godot" }
$report | ForEach-Object { Write-Host $_ }
if (($report -join "`n") -match "RESULT: PASS") { exit 0 } else { exit 1 }
