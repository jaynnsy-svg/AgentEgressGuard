$ErrorActionPreference = 'Continue'
Write-Host '=== rebuild font cache ==='
$fc = Join-Path $env:WINDIR 'ServiceProfiles\LocalService\AppData\Local\FontCache'

Write-Host '-- stop services --'
foreach ($s in @('FontCache', 'FontCache3.0.0.0')) {
    $svc = Get-Service $s -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') {
        Stop-Service $s -Force -ErrorAction SilentlyContinue
        Write-Host ('  stopped ' + $s)
    }
}
# fontdrvhost holds the cache open; end it so the .dat files unlock
Get-Process fontdrvhost -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 3

Write-Host '-- clear cache files --'
$cleared = 0
if (Test-Path $fc) {
    Get-ChildItem $fc -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try { Remove-Item $_.FullName -Force -ErrorAction Stop; $cleared++ } catch { }
    }
}
Write-Host ('  files removed: ' + $cleared)
$left = (Get-ChildItem $fc -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object).Count
Write-Host ('  files left: ' + $left)

Write-Host '-- restart services --'
Start-Service FontCache -ErrorAction SilentlyContinue
Write-Host ('  FontCache: ' + (Get-Service FontCache).Status)

Write-Host '-- warm the cache and measure --'
Start-Sleep -Seconds 5
Add-Type -AssemblyName System.Drawing
$bmp = New-Object System.Drawing.Bitmap 200, 60
$g = [System.Drawing.Graphics]::FromImage($bmp)
$f = New-Object System.Drawing.Font 'Microsoft YaHei', 14
$g.DrawString('cache warm 中文测试', $f, [System.Drawing.Brushes]::Black, 2, 2)
$g.Dispose(); $bmp.Dispose()
Start-Sleep -Seconds 10

$a = Get-Process fontdrvhost -ErrorAction SilentlyContinue | Select-Object Id, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
Start-Sleep -Seconds 6
$b = Get-Process fontdrvhost -ErrorAction SilentlyContinue | Select-Object Id, @{n = 't'; e = { $_.TotalProcessorTime.TotalMilliseconds } }
Write-Host '-- fontdrvhost after --'
foreach ($x in $b) {
    $p = $a | Where-Object { $_.Id -eq $x.Id }
    if ($p) { Write-Host ('  id=' + $x.Id + '  cpu=' + [math]::Round(($x.t - $p.t) / 6000 * 100, 1) + '%') }
    else { Write-Host ('  id=' + $x.Id + '  (new)') }
}

Write-Host '-- total cpu --'
$tot = (Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 2).CounterSamples.CookedValue
Write-Host ('  ' + (($tot | ForEach-Object { [math]::Round($_, 1) }) -join ' / '))
