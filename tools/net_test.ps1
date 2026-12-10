# End-to-end network test on one PC: a headless server plus two headless bot clients,
# with the network simulator on. Passes if both clients finish on the server's exact
# tick and hash, with no desync.
#
#   .\tools\net_test.ps1                       # 50 ms each way, ±15 ms jitter, 5% loss
#   .\tools\net_test.ps1 -NetSim "100,30,10"   # latency,jitter,loss% (per client, each way)
#   .\tools\net_test.ps1 -Delay 1
param(
    [string]$NetSim = "50,15,5",
    [int]$Delay = 2,
    [int]$Port = 7790,
    [int]$TimeoutSec = 180
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$godot = $env:GODOT
if (-not $godot) { $godot = "C:\Users\antho\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" }
$out = Join-Path $env:TEMP "compjoust_net_test"
New-Item -ItemType Directory -Force $out | Out-Null
Remove-Item "$out\*.log" -ErrorAction SilentlyContinue

$common = @("--headless", "--path", $root)
$srv = Start-Process $godot -ArgumentList ($common + @("--", "--server", "--port=$Port", "--short")) `
    -RedirectStandardOutput "$out\server.log" -RedirectStandardError "$out\server.err.log" -PassThru -NoNewWindow
Start-Sleep -Seconds 2
$clients = @()
foreach ($i in 1, 2) {
    $clients += Start-Process $godot -ArgumentList ($common + @("--", "--online=127.0.0.1:$Port", "--bot", "--netsim=$NetSim", "--delay=$Delay")) `
        -RedirectStandardOutput "$out\client$i.log" -RedirectStandardError "$out\client$i.err.log" -PassThru -NoNewWindow
    Start-Sleep -Milliseconds 300
}
$deadline = (Get-Date).AddSeconds($TimeoutSec)
while ((Get-Date) -lt $deadline -and ($clients | Where-Object { -not $_.HasExited })) { Start-Sleep -Milliseconds 500 }
foreach ($c in $clients) { if (-not $c.HasExited) { Stop-Process -Id $c.Id -Force } }
Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue

Write-Host "--- server"
Get-Content "$out\server.log" | Select-String "match|DESYNC|listening" | ForEach-Object { $_.Line }
$results = @()
foreach ($i in 1, 2) {
    $line = Get-Content "$out\client$i.log" | Select-String "^NETRESULT" | Select-Object -Last 1
    Write-Host "--- client $i"
    if ($line) { Write-Host $line.Line; $results += $line.Line } else { Write-Host "(no result)"; Get-Content "$out\client$i.log" -Tail 15 }
}
$ok = $results.Count -eq 2
foreach ($r in $results) { if ($r -notmatch "match=yes" -or $r -notmatch "desync=none") { $ok = $false } }
if ($ok) {
    $h = $results | ForEach-Object { ($_ -split " " | Where-Object { $_ -like "hash=*" }) }
    if ($h[0] -ne $h[1]) { $ok = $false }
}
Write-Host ("RESULT: " + $(if ($ok) { "PASS" } else { "FAIL  (logs in $out)" }))
exit $(if ($ok) { 0 } else { 1 })
