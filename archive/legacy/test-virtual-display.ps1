$ErrorActionPreference = 'Continue'
function FontPct([int]$ms) {
    $a = Get-Process fontdrvhost -ErrorAction SilentlyContinue | Select-Object Id, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
    Start-Sleep -Milliseconds $ms
    $b = Get-Process fontdrvhost -ErrorAction SilentlyContinue | Select-Object Id, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
    $d = 0
    foreach ($x in $b) { $p = $a | Where-Object { $_.Id -eq $x.Id }; if ($p) { $d += ($x.t - $p.t) } }
    [math]::Round($d / $ms * 100, 1)
}

Write-Host '=== display devices before ==='
Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
    Select-Object Status, FriendlyName, InstanceId | Format-Table -AutoSize -Wrap

Write-Host ('baseline fontdrvhost = ' + (FontPct 3000) + '%')

$targets = Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
    Where-Object { $_.FriendlyName -match 'Virtual Display|MuMu|GameViewer|Idd|Parsec|Sunshine' -and $_.Status -eq 'OK' }

foreach ($d in $targets) {
    Write-Host ('-- disabling: ' + $d.FriendlyName)
    Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 5

Write-Host '=== display devices after ==='
Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
    Select-Object Status, FriendlyName | Format-Table -AutoSize

Write-Host '--- fontdrvhost after disabling virtual displays ---'
1..3 | ForEach-Object { Write-Host ('  sample ' + $_ + ' = ' + (FontPct 2500) + '%') }

Write-Host '=== screens ==='
Add-Type -AssemblyName System.Windows.Forms
[System.Windows.Forms.Screen]::AllScreens | ForEach-Object { Write-Host ('  ' + $_.DeviceName + ' ' + $_.Bounds.Width + 'x' + $_.Bounds.Height + ' primary=' + $_.Primary) }
