$ErrorActionPreference = 'Continue'

Write-Host '=== who is powershell 13336 ==='
$p = Get-CimInstance Win32_Process -Filter "ProcessId=13336" -ErrorAction SilentlyContinue
if ($p) { Write-Host ('  ' + $p.CommandLine) } else { Write-Host '  gone' }

Write-Host ''
Write-Host '=== AEG firewall rules (its own group) ==='
Get-NetFirewallRule -Group 'AgentEgressGuard' -ErrorAction SilentlyContinue |
    Select-Object DisplayName, Direction, Action, Enabled |
    Select-Object -First 6 | Format-Table -AutoSize
Write-Host ('  total: ' + @(Get-NetFirewallRule -Group 'AgentEgressGuard' -ErrorAction SilentlyContinue).Count)

Write-Host ''
Write-Host '=== FONT REGISTRY vs FILES (missing font files cause text render failure) ==='
$k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
$props = (Get-Item $k).Property
$fontDir = Join-Path $env:WINDIR 'Fonts'
$missing = @()
$checked = 0
foreach ($name in $props) {
    $val = (Get-ItemProperty $k -Name $name).$name
    if (-not $val) { continue }
    $checked++
    $file = $null
    if ($val -match '^[a-zA-Z]:\\') { $file = $val }
    elseif ($val -match '\\') { $file = $val }
    else { $file = Join-Path $fontDir $val }
    if (-not (Test-Path $file)) {
        $missing += [pscustomobject]@{ Entry = $name; Value = $val }
    }
}
Write-Host ('  registry entries checked: ' + $checked)
Write-Host ('  MISSING files: ' + @($missing).Count)
$missing | Select-Object -First 20 | Format-Table -AutoSize -Wrap

Write-Host ''
Write-Host '=== font files on disk not registered ==='
$regFiles = @()
foreach ($name in $props) {
    $val = (Get-ItemProperty $k -Name $name).$name
    if ($val) { $regFiles += [IO.Path]::GetFileName(($val -replace '^.*\\', '')) }
}
$disk = Get-ChildItem $fontDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '\.(ttf|ttc|otf|fon)$' }
$unreg = $disk | Where-Object { $regFiles -notcontains $_.Name }
Write-Host ('  on disk: ' + @($disk).Count + '   unregistered: ' + @($unreg).Count)
$unreg | Select-Object -First 10 Name, @{n = 'KB'; e = { [int]($_.Length / 1KB) } } | Format-Table -AutoSize

Write-Host ''
Write-Host '=== zero-byte or corrupt font files ==='
$disk | Where-Object { $_.Length -lt 1024 } | Select-Object Name, Length | Format-Table -AutoSize

Write-Host ''
Write-Host '=== fontdrvhost now ==='
Get-Process fontdrvhost -ErrorAction SilentlyContinue |
    Select-Object Id, @{n = 'CPU_s'; e = { [math]::Round($_.CPU, 1) } }, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } } | Format-Table -AutoSize

Write-Host '=== text render sanity (DirectWrite) ==='
try {
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object System.Drawing.Bitmap 300, 40
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $f = New-Object System.Drawing.Font 'Microsoft YaHei UI', 12
    $g.DrawString('渲染测试 abc 123', $f, [System.Drawing.Brushes]::Black, 2, 2)
    $g.Dispose()
    $out = Join-Path $env:TEMP 'font-test.png'
    $bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    Write-Host ('  GDI+ draw OK -> ' + $out)
} catch { Write-Host ('  draw failed: ' + $_.Exception.Message) }
