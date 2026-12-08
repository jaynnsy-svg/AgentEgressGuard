$ErrorActionPreference = 'Continue'
Write-Host '=== UPTIME ==='
$os = Get-CimInstance Win32_OperatingSystem
Write-Host ('  boot: ' + $os.LastBootUpTime + '   up: ' + [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalMinutes, 1) + ' min')
Write-Host ('  RAM total/used: ' + [math]::Round($os.TotalVisibleMemorySize / 1MB, 1) + ' / ' + [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1MB, 1) + ' GB')
Write-Host ('  commit: ' + [math]::Round(($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / 1MB, 1) + ' / ' + [math]::Round($os.TotalVirtualMemorySize / 1MB, 1) + ' GB')

Write-Host ''
Write-Host '=== CPU instant (6s window) ==='
$a = Get-Process | Select-Object Id, Name, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
Start-Sleep -Seconds 6
$b = Get-Process | Select-Object Id, Name, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
$m = @{}
foreach ($x in $a) { $m[$x.Id] = $x.t }
$b | ForEach-Object {
    $d = $_.t - $(if ($m.ContainsKey($_.Id)) { $m[$_.Id] } else { $_.t })
    [pscustomobject]@{ Name = $_.Name; Id = $_.Id; CpuPct = [math]::Round($d / 6000 * 100, 1) }
} | Sort-Object CpuPct -Descending | Select-Object -First 12 | Format-Table -AutoSize

$tot = (Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 3).CounterSamples.CookedValue
Write-Host ('  total cpu samples: ' + (($tot | ForEach-Object { [math]::Round($_, 1) }) -join ' / '))

Write-Host ''
Write-Host '=== MEMORY top ==='
Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 10 Name, Id, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } } | Format-Table -AutoSize

Write-Host '=== FONTS !=='
Get-Process fontdrvhost, dwm, explorer -ErrorAction SilentlyContinue |
    Select-Object Name, Id, @{n = 'CPU_s'; e = { [math]::Round($_.CPU, 1) } }, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } } |
    Format-Table -AutoSize

foreach ($p in (Get-Process fontdrvhost -ErrorAction SilentlyContinue)) {
    Write-Host ('  fontdrvhost ' + $p.Id + ' threads:')
    $p.Threads | Select-Object Id, ThreadState, WaitReason, @{n = 'cpu'; e = { $_.TotalProcessorTime } } |
        Sort-Object -Property cpu -Descending | Select-Object -First 4 | Format-Table -AutoSize
}

Write-Host '=== DISK ==='
$q = (Get-Counter '\PhysicalDisk(_Total)\Current Disk Queue Length', '\PhysicalDisk(_Total)\% Disk Time' -SampleInterval 1 -MaxSamples 1).CounterSamples
$q | ForEach-Object { Write-Host ('  ' + $_.Path + ' = ' + [math]::Round($_.CookedValue, 2)) }

Write-Host '=== PROC COUNT / HANDLES ==='
Write-Host ('  processes: ' + @(Get-Process).Count)
Write-Host ('  handles total: ' + ((Get-Process | Measure-Object HandleCount -Sum).Sum))
Write-Host ('  threads total: ' + ((Get-Process | Measure-Object -Property @{Expression={$_.Threads.Count}} -Sum) 2>$null))

Write-Host '=== AUTOSTART (HKCU Run) ==='
Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue |
    Select-Object * -ExcludeProperty PS* | Format-List
Write-Host '=== AUTOSTART (HKLM Run) ==='
Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue |
    Select-Object * -ExcludeProperty PS* | Format-List

Write-Host '=== EVENTS: app errors last 30 min ==='
Get-WinEvent -FilterHashtable @{LogName = 'Application'; Level = 1, 2; StartTime = (Get-Date).AddMinutes(-30) } -MaxEvents 10 -ErrorAction SilentlyContinue |
    Select-Object TimeCreated, ProviderName, Id | Format-Table -AutoSize
