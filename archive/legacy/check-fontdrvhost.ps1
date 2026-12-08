$ErrorActionPreference = 'Continue'
Add-Type -Namespace Nt -Name Api -MemberDefinition @'
[DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr h);
[DllImport("ntdll.dll")] public static extern int NtResumeProcess(IntPtr h);
'@
function Get-FontCpu([int]$ms) {
    $a = Get-Process fontdrvhost -ErrorAction SilentlyContinue | Select-Object Id, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
    Start-Sleep -Milliseconds $ms
    $b = Get-Process fontdrvhost -ErrorAction SilentlyContinue | Select-Object Id, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
    $d = 0
    foreach ($x in $b) { $p = $a | Where-Object { $_.Id -eq $x.Id }; if ($p) { $d += ($x.t - $p.t) } }
    [math]::Round($d / $ms * 100, 1)
}

Write-Host ('baseline = ' + (Get-FontCpu 2500) + '%')

foreach ($name in @('dwm', 'NVIDIA Overlay', 'wallpaper64')) {
    $ps = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
    if ($ps.Count -eq 0) { $ps = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like "*$($name.Split(' ')[0])*" }) }
    foreach ($p in $ps) {
        try {
            $null = [Nt.Api]::NtSuspendProcess($p.Handle)
            $v = Get-FontCpu 2500
            $null = [Nt.Api]::NtResumeProcess($p.Handle)
            Start-Sleep -Milliseconds 500
            Write-Host ('  suspend ' + $p.ProcessName + ' (pid ' + $p.Id + ') -> font ' + $v + '%')
        } catch { Write-Host ('  ' + $name + ' fail: ' + $_.Exception.Message) }
    }
}

Write-Host ''
Write-Host '=== fontdrvhost threads (spin check) ==='
foreach ($p in (Get-Process fontdrvhost -ErrorAction SilentlyContinue)) {
    $busy = @($p.Threads | Where-Object { $_.ThreadState -eq 'Running' -or $_.ThreadState -eq 'Waiting' })
    Write-Host ('  pid=' + $p.Id + ' threads=' + $p.Threads.Count + ' startTime=' + $p.StartTime.ToString('HH:mm:ss'))
    $p.Threads | Select-Object Id, ThreadState, WaitReason, @{n = 'cpu_hint'; e = { $_.TotalProcessorTime } } |
        Sort-Object -Property cpu_hint -Descending | Select-Object -First 5 | Format-Table -AutoSize
}

Write-Host '=== GPU / display driver ==='
Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Select-Object Name, DriverVersion, DriverDate, Status | Format-List

Write-Host '=== font count ==='
$sysFonts = (Get-ChildItem "$env:WINDIR\Fonts" -File -ErrorAction SilentlyContinue | Measure-Object).Count
Write-Host ('  C:\Windows\Fonts files: ' + $sysFonts)
$usrFonts = @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts' -ErrorAction SilentlyContinue).PSObject.Properties.Name.Count
Write-Host ('  registered font entries: ' + $usrFonts)
Write-Host ('  user-scope fonts: ' + (Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Windows\Fonts" -File -ErrorAction SilentlyContinue | Measure-Object).Count)
