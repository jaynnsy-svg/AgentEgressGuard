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

$baseline = Get-FontCpu 3000
Write-Host ("baseline fontdrvhost = " + $baseline + "%")

$skip = @('fontdrvhost', 'dwm', 'csrss', 'winlogon', 'explorer', 'sihost', 'taskhostw', 'RuntimeBroker', 'powershell', 'Taskmgr', 'conhost', 'SearchHost', 'StartMenuExperienceHost', 'TextInputHost', 'ShellExperienceHost')

# candidates: processes with a visible main window plus the known heavy Electron/WebView trees
$cands = Get-Process -ErrorAction SilentlyContinue |
    Where-Object {
        $_.Id -ne $PID -and
        $skip -notcontains $_.ProcessName -and
        ($_.MainWindowHandle -ne 0 -or $_.ProcessName -match 'Doubao|wallpaper|msedgewebview2|DeepSeek|capsule|ACE-Tray')
    } |
    Sort-Object -Property @{Expression = { [int]($_.WorkingSet64 / 1MB) }; Descending = $true } |
    Select-Object -First 14

Write-Host ''
Write-Host ('testing ' + @($cands).Count + ' processes, 3s each')
$hits = @()

foreach ($p in $cands) {
    $h = $p.Handle
    try {
        $null = [Nt.Api]::NtSuspendProcess($h)
        $v = Get-FontCpu 3000
        $null = [Nt.Api]::NtResumeProcess($h)
        Start-Sleep -Milliseconds 400
        $tag = ''
        if ($v -lt ($baseline * 0.35)) { $tag = '  <== CULPRIT'; $hits += $p }
        Write-Host ('  ' + $p.ProcessName.PadRight(22) + ' pid=' + ([string]$p.Id).PadRight(7) + ' mem=' + ([string]$([int]($p.WorkingSet64 / 1MB)) + 'MB').PadRight(7) + ' font=' + ([string]$v + '%').PadRight(6) + $tag)
    } catch {
        Write-Host ('  ' + $p.ProcessName + ' suspend failed: ' + $_.Exception.Message)
    }
}

Write-Host ''
if ($hits.Count -gt 0) {
    Write-Host 'CULPRIT(S):' -ForegroundColor Yellow
    $hits | ForEach-Object { Write-Host ('  ' + $_.ProcessName + ' pid=' + $_.Id) }
} else {
    Write-Host 'no single process accounted for it (shared or kernel-side load)'
}
Write-Host ('baseline now = ' + (Get-FontCpu 3000) + '%')
