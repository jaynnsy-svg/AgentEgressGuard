$ErrorActionPreference = 'Continue'
Write-Host '=== WMI activity log (last 12 min) ==='
try {
    Get-WinEvent -LogName 'Microsoft-Windows-WMI-Activity/Operational' -MaxEvents 80 -ErrorAction Stop |
        Where-Object { $_.TimeCreated -gt (Get-Date).AddMinutes(-12) } |
        Select-Object -First 12 |
        ForEach-Object {
            $first = ($_.Message -split "`r?`n" | Where-Object { $_.Trim() -ne '' } | Select-Object -First 3) -join ' | '
            Write-Host ('[' + $_.TimeCreated.ToString('HH:mm:ss') + '] id=' + $_.Id + '  ' + $first)
        }
} catch {
    Write-Host ('log unavailable: ' + $_.Exception.Message)
}

Write-Host ''
Write-Host '=== fontdrvhost processes ==='
Get-CimInstance Win32_Process -Filter "Name='fontdrvhost.exe'" -ErrorAction SilentlyContinue |
    Select-Object ProcessId, ParentProcessId, CreationDate | Format-Table -AutoSize

Write-Host '=== wmiprvse processes ==='
Get-CimInstance Win32_Process -Filter "Name='WmiPrvSE.exe'" -ErrorAction SilentlyContinue |
    Select-Object ProcessId, ParentProcessId, CreationDate | Format-Table -AutoSize

Write-Host '=== candidate polling apps ==='
Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessName -match 'hud|capsule|guard|monitor|tray|doubao|Doubao' } |
    Select-Object Id, ProcessName, @{n = 'MemMB'; e = { [int]($_.WorkingSet64 / 1MB) } }, StartTime |
    Format-Table -AutoSize

Write-Host '=== AEG watch pid file ==='
$wp = Join-Path $env:LOCALAPPDATA 'AgentEgressGuard\watch.pid'
if (Test-Path $wp) {
    $pidText = (Get-Content $wp -Raw).Trim()
    Write-Host ('watch.pid = ' + $pidText)
    $p = Get-Process -Id $pidText -ErrorAction SilentlyContinue
    if ($p) { Write-Host ('  running: ' + $p.ProcessName + ' cpu=' + $p.CPU) } else { Write-Host '  not running' }
} else { Write-Host 'no watch.pid' }

Write-Host ''
Write-Host '=== current instant cpu top ==='
$a = Get-Process | Select-Object Id, Name, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
Start-Sleep -Seconds 4
$b = Get-Process | Select-Object Id, Name, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
$m = @{}
foreach ($x in $a) { $m[$x.Id] = $x.t }
$b | ForEach-Object {
    $d = $_.t - $(if ($m.ContainsKey($_.Id)) { $m[$_.Id] } else { $_.t })
    [pscustomobject]@{ Name = $_.Name; Id = $_.Id; CpuPct = [math]::Round($d / 4000 * 100, 1) }
} | Sort-Object CpuPct -Descending | Select-Object -First 6 | Format-Table -AutoSize
