# End-to-end network test on one PC: a headless server plus two headless bot clients,
# with the network simulator on. Passes if both clients finish on the server's exact
# tick and hash, with no desync.
#
#   .\tools\net_test.ps1                       # 50 ms each way, ±15 ms jitter, 5% loss
#   .\tools\net_test.ps1 -NetSim "100,30,10"   # latency,jitter,loss% (per client, each way)
#   .\tools\net_test.ps1 -Delay 1
#   .\tools\net_test.ps1 -KillAfterSec 12      # kill client 2 mid-match: client 1 must still
#                                              # finish on the server's hash (the leaver plays on as no inputs)
#   .\tools\net_test.ps1 -Event moon -Port 7791  # through the Event's queue (onehit, lava, moon, lucky)
#   .\tools\net_test.ps1 -Rematches 1        # both clients ask for a rematch after each match
# Each client says "Good luck!" as a match starts; the other must hear it (heard= in NETRESULT).
# The two clients play different kits (weapon,ability): -Kit1 "1,2" -Kit2 "3,0" by default
# (axe + shield vs chakram + blink), so the kits' trip through the server is tested too.
param(
    [string]$Kit1 = "1,2",
    [string]$Kit2 = "3,0",
    [int]$KillAfterSec = 0,
    [int]$Rematches = 0,
    [string]$Event = "",
    [string]$NetSim = "50,15,5",
    [int]$Delay = 2,
    [int]$Port = 7790,
    [int]$TimeoutSec = 180
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$godot = $env:GODOT
if (-not $godot) { $godot = "C:\Users\antho\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" }
$out = Join-Path $env:TEMP "compjoust_net_test_$Port"
New-Item -ItemType Directory -Force $out | Out-Null
Remove-Item "$out\*.log" -ErrorAction SilentlyContinue

$common = @("--headless", "--path", $root)
$srv = Start-Process $godot -ArgumentList ($common + @("--", "--server", "--port=$Port", "--short", "--no-beacon", "--event=$Event")) `
    -RedirectStandardOutput "$out\server.log" -RedirectStandardError "$out\server.err.log" -PassThru -NoNewWindow
Start-Sleep -Seconds 2
$clients = @()
foreach ($i in 1, 2) {
    $kit = if ($i -eq 1) { $Kit1 } else { $Kit2 }
    $clients += Start-Process $godot -ArgumentList ($common + @("--", "--online=127.0.0.1:$Port", "--bot", "--netsim=$NetSim", "--delay=$Delay", "--rematches=$Rematches", "--kit=$kit", $(if ($Event) { "--joinevent" } else { "--nop" }))) `
        -RedirectStandardOutput "$out\client$i.log" -RedirectStandardError "$out\client$i.err.log" -PassThru -NoNewWindow
    Start-Sleep -Milliseconds 300
}
$deadline = (Get-Date).AddSeconds($TimeoutSec)
if ($KillAfterSec -gt 0) {
    Start-Sleep -Seconds $KillAfterSec
    Stop-Process -Id $clients[1].Id -Force
    Write-Host "killed client 2 after $KillAfterSec s"
}
while ((Get-Date) -lt $deadline -and ($clients | Where-Object { -not $_.HasExited })) { Start-Sleep -Milliseconds 500 }
foreach ($c in $clients) { if (-not $c.HasExited) { Stop-Process -Id $c.Id -Force } }
Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue

Write-Host "--- server"
Get-Content "$out\server.log" | Select-String "match|DESYNC|listening|left" | ForEach-Object { $_.Line }
$results = @()
foreach ($i in 1, 2) {
    $lines = @(Get-Content "$out\client$i.log" | Select-String "^NETRESULT")
    $line = $lines | Select-Object -Last 1
    Write-Host "--- client $i"
    if ($lines.Count -lt $Rematches + 1) { Write-Host "only $($lines.Count) of $($Rematches + 1) matches"; $line = $null }
    foreach ($l in $lines) { if ($l.Line -notmatch "match=yes" -or $l.Line -notmatch "desync=none" -or $l.Line -match "heard=0 ") { $line = $null } }
    if ($line) { Write-Host $line.Line; $results += $line.Line } else { Write-Host "(no result)"; Get-Content "$out\client$i.log" -Tail 15 }
}
$need = if ($KillAfterSec -gt 0) { 1 } else { 2 }
$ok = $results.Count -eq $need
foreach ($r in $results) { if ($r -notmatch "match=yes" -or $r -notmatch "desync=none") { $ok = $false } }
if ($ok -and $need -eq 2) {
    $h = $results | ForEach-Object { ($_ -split " " | Where-Object { $_ -like "hash=*" }) }
    if ($h[0] -ne $h[1]) { $ok = $false }
}
Write-Host ("RESULT: " + $(if ($ok) { "PASS" } else { "FAIL  (logs in $out)" }))
exit $(if ($ok) { 0 } else { 1 })
