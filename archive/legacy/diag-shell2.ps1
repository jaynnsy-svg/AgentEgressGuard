$ErrorActionPreference = 'Continue'

Write-Host '=== ShellIconOverlayIdentifiers ==='
$k1 = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\ShellIconOverlayIdentifiers'
if (Test-Path $k1) {
    $names = @((Get-ChildItem $k1 -ErrorAction SilentlyContinue) | ForEach-Object { $_.PSChildName })
    Write-Host ('  count = ' + $names.Count + '   (Windows honours only ~15)')
    $i = 0
    foreach ($n in $names) {
        $i++
        $clsid = (Get-ItemProperty (Join-Path $k1 $n) -ErrorAction SilentlyContinue).'(default)'
        $dll = ''
        if ($clsid) {
            $c = 'HKLM:\SOFTWARE\Classes\CLSID\' + $clsid + '\InprocServer32'
            if (Test-Path $c) { $dll = (Get-ItemProperty $c -ErrorAction SilentlyContinue).'(default)' }
        }
        $mark = ''
        if ($i -gt 15) { $mark = '   OVER-LIMIT' }
        Write-Host ('  ' + ([string]$i).PadLeft(3) + '  ' + $n.PadRight(40) + '  ' + $dll + $mark)
    }
}

Write-Host ''
Write-Host '=== third-party approved shell extensions ==='
$k4 = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved'
$approved = Get-ItemProperty $k4 -ErrorAction SilentlyContinue
$suspects = @()
foreach ($p in $approved.PSObject.Properties) {
    if ($p.Name -match '^[0-9a-fA-F]{8}-') {
        $dll = ''
        $c = 'HKLM:\SOFTWARE\Classes\CLSID\' + $p.Name + '\InprocServer32'
        if (Test-Path $c) { $dll = (Get-ItemProperty $c -ErrorAction SilentlyContinue).'(default)' }
        if ($dll) {
            $isWindows = $dll.ToLower().Contains('c:\windows\system32') -or $dll.ToLower().Contains('c:\windows\syswow64')
            if (-not $isWindows) {
                $suspects += [pscustomobject]@{ Desc = [string]$p.Value; Dll = $dll }
            }
        }
    }
}
Write-Host ('  total third-party: ' + $suspects.Count)
$suspects | Format-Table -AutoSize -Wrap

Write-Host ''
Write-Host '=== cloud / namespace desktop items ==='
foreach ($k5 in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace')) {
    if (Test-Path $k5) {
        Get-ChildItem $k5 -ErrorAction SilentlyContinue | ForEach-Object {
            $v = (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).'(default)'
            Write-Host ('  ' + $k5.Substring(0, 4) + ': ' + $v)
        }
    }
}

Write-Host ''
Write-Host '=== explorer addon DLLs loaded in explorer process ==='
$exp = Get-Process explorer -ErrorAction SilentlyContinue | Select-Object -First 1
if ($exp) {
    try {
        $mods = $exp.Modules | Where-Object { $_.FileName -notmatch '\\Windows\\(System32|WinSxS|SystemApps)' }
        Write-Host ('  non-system modules: ' + @($mods).Count)
        $mods | Select-Object -First 25 -Property @{n = 'DLL'; e = { $_.FileName } } | Format-Table -AutoSize -Wrap
    } catch { Write-Host ('  module list failed: ' + $_.Exception.Message) }
}
