$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$cfg = Join-Path $env:LOCALAPPDATA 'AgentEgressGuard\apps.json'

Write-Host '=== before ==='
$a = Get-Content $cfg -Raw | ConvertFrom-Json
Write-Host ('  mode=' + $a.mode + '  clashGuard=' + $a.clashGuard + '  intervalMs=' + $a.intervalMs)

Copy-Item $cfg ($cfg + '.bak-before-fix') -Force

# clashGuard makes AEG trip whenever Clash is not in "rule" mode. The user runs
# global mode on purpose, so the guard would fire on every start. Turning it off
# keeps the NIC lock + node-health layers, only drops the mode check.
$a.clashGuard = $false
$a | ConvertTo-Json -Depth 8 | Set-Content $cfg -Encoding UTF8

Write-Host '=== after ==='
$a2 = Get-Content $cfg -Raw | ConvertFrom-Json
Write-Host ('  mode=' + $a2.mode + '  clashGuard=' + $a2.clashGuard + '  intervalMs=' + $a2.intervalMs)
Write-Host ('  apps=' + @($a2.apps).Count)

Write-Host '=== sanity: json valid & apps intact ==='
@($a2.apps) | Select-Object name, process, group, enabled | Format-Table -AutoSize
