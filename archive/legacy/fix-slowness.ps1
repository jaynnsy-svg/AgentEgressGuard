$ErrorActionPreference = 'Continue'
Write-Host '--- 1. font cache service ---'
Restart-Service FontCache -Force -ErrorAction SilentlyContinue
Write-Host ('FontCache: ' + (Get-Service FontCache).Status)

Write-Host '--- 2. icon / thumb cache rebuild ---'
$expDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
Write-Host ('cache dir: ' + $expDir)
Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
$removed = 0
Get-ChildItem -Path $expDir -Filter 'iconcache*' -Force -ErrorAction SilentlyContinue | ForEach-Object {
    Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
    $removed++
}
Get-ChildItem -Path $expDir -Filter 'thumbcache*' -Force -ErrorAction SilentlyContinue | ForEach-Object {
    Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
    $removed++
}
Write-Host ('cache files removed: ' + $removed)

# classic icon cache location too
$ico = Join-Path $env:LOCALAPPDATA 'IconCache.db'
if (Test-Path $ico) { Remove-Item $ico -Force -ErrorAction SilentlyContinue; Write-Host 'IconCache.db removed' }

Write-Host '--- 3. restart explorer ---'
Start-Process explorer.exe
Start-Sleep -Seconds 6
Get-Process explorer -ErrorAction SilentlyContinue | Select-Object Id, Responding | Format-Table -AutoSize

Write-Host '--- 4. wait and re-sample cpu ---'
Start-Sleep -Seconds 12
$a = Get-Process | Select-Object Id, Name, @{n='t';e={$_.TotalProcessorTime.TotalMilliseconds}}
Start-Sleep -Seconds 5
$b = Get-Process | Select-Object Id, Name, @{n='t';e={$_.TotalProcessorTime.TotalMilliseconds}}
$m = @{}
foreach ($x in $a) { $m[$x.Id] = $x.t }
$b | ForEach-Object {
    $d = $_.t - $(if ($m.ContainsKey($_.Id)) { $m[$_.Id] } else { $_.t })
    [pscustomobject]@{ Name = $_.Name; Id = $_.Id; CpuPct = [math]::Round($d / 5000 * 100, 1) }
} | Sort-Object CpuPct -Descending | Select-Object -First 8 | Format-Table -AutoSize

Write-Host '--- 5. wmi provider hotspots ---'
Get-CimInstance -ClassName Win32_PerfFormattedData_PerfProc_Process -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match 'WmiPrvSE' } |
    Select-Object Name, IDProcess, PercentProcessorTime | Format-Table -AutoSize
