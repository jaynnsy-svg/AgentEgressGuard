$ErrorActionPreference = 'Continue'

Write-Host '=== ShellIconOverlayIdentifiers (overlay limit is 15; overflow breaks icons) ==='
$k1 = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\ShellIconOverlayIdentifiers'
if (Test-Path $k1) {
    $names = (Get-ChildItem $k1 -ErrorAction SilentlyContinue) | ForEach-Object { $_.PSChildName }
    Write-Host ('  count = ' + @($names).Count)
    $i = 0
    foreach ($n in $names) {
        $i++
        $clsid = (Get-ItemProperty (Join-Path $k1 $n) -ErrorAction SilentlyContinue).'(default)'
        $dll = ''
        if ($clsid) {
            $c = "HKLM:\SOFTWARE\Classes\CLSID\$clsid\InprocServer32"
            if (Test-Path $c) { $dll = (Get-ItemProperty $c -ErrorAction SilentlyContinue).'(default)' }
        }
        $mark = ''
        if ($i -gt 15) { $mark = '  <== OVER LIMIT' }
        Write-Host ('  ' + ([string]$i).PadLeft(3) + '  ' + $n.PadRight(42) + ' ' + $dll + $mark)
    }
}

Write-Host ''
Write-Host '=== IconHandler extensions (48x48) ==='
$k2 = 'HKLM:\SOFTWARE\Classes\*\shellex\IconHandler'
if (Test-Path $k2) {
    Get-ChildItem $k2 -ErrorAction SilentlyContinue | ForEach-Object {
        $clsid = $_.PSChildName
        $dll = ''
        $c = "HKLM:\SOFTWARE\Classes\CLSID\$clsid\InprocServer32"
        if (Test-Path $c) { $dll = (Get-ItemProperty $c -ErrorAction SilentlyContinue).'(default)' }
        if ($dll -notmatch 'shell32|imageres|windows\\) { Write-Host ('  THIRD-PARTY ' + $dll) }
    }
}
$k3 = 'HKLM:\SOFTWARE\Classes\Directory\shellex\IconHandler'
if (Test-Path $k3) {
    Get-ChildItem $k3 -ErrorAction SilentlyContinue | ForEach-Object {
        $clsid = $_.PSChildName
        $dll = ''
        $c = "HKLM:\SOFTWARE\Classes\CLSID\$clsid\InprocServer32"
        if (Test-Path $c) { $dll = (Get-ItemProperty $c -ErrorAction SilentlyContinue).'(default)' }
        Write-Host ('  Directory IconHandler -> ' + $dll)
    }
}

Write-Host ''
Write-Host '=== Approved shell extensions that are third-party (sample) ==='
$k4 = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved'
$approved = Get-ItemProperty $k4 -ErrorAction SilentlyContinue
$suspects = @()
foreach ($p in $approved.PSObject.Properties) {
    if ($p.Name -match '^[0-9a-fA-F-]{36}$') {
        $dll = ''
        $c = "HKLM:\SOFTWARE\Classes\CLSID\$($p.Name)\InprocServer32"
        if (Test-Path $c) { $dll = (Get-ItemProperty $c -ErrorAction SilentlyContinue).'(default)' }
        if ($dll -and $dll -notmatch 'C:\\WINDOWS\\(system32|SysWOW64)|microsoft|Microsoft') {
            $suspects += [pscustomobject]@{ Name = $p.Value; Dll = $dll }
        }
    }
}
Write-Host ('  third-party approved extensions: ' + @($suspects).Count)
$suspects | Select-Object -First 40 | Format-Table -AutoSize -Wrap

Write-Host ''
Write-Host '=== Explorer Addons / cloud providers ==='
$k5 = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace'
if (Test-Path $k5) {
    Get-ChildItem $k5 -ErrorAction SilentlyContinue | ForEach-Object {
        $v = (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).'(default)'
        Write-Host ('  namespace: ' + $v)
    }
}
