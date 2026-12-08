$ErrorActionPreference = 'Continue'

Write-Host '=== 1. stop explorer ==='
Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 4
Write-Host ('  explorer running: ' + @(Get-Process explorer -ErrorAction SilentlyContinue).Count)

$dirs = @(
    (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'),
    $env:LOCALAPPDATA
)

Write-Host '=== 2. delete every icon/thumb cache file ==='
$deleted = 0
$failed = 0
foreach ($d in $dirs) {
    if (-not (Test-Path $d)) { continue }
    Get-ChildItem $d -Force -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -match '^(iconcache|thumbcache).*\.db$' -or $_.Name -eq 'IconCache.db'
    } | ForEach-Object {
        try {
            Remove-Item $_.FullName -Force -ErrorAction Stop
            $deleted++
            Write-Host ('  deleted: ' + $_.Name)
        } catch {
            $failed++
            Write-Host ('  FAILED: ' + $_.Name + ' -> ' + $_.Exception.Message)
        }
    }
}
Write-Host ('  deleted=' + $deleted + '  failed=' + $failed)

Write-Host '=== 3. confirm gone ==='
$left = @()
foreach ($d in $dirs) {
    if (-not (Test-Path $d)) { continue }
    $left += Get-ChildItem $d -Force -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -match '^(iconcache|thumbcache).*\.db$' -or $_.Name -eq 'IconCache.db'
    }
}
Write-Host ('  remaining cache files: ' + $left.Count)

Write-Host '=== 4. start explorer ==='
Start-Process explorer.exe
Start-Sleep -Seconds 20

Write-Host '=== 5. new caches created? ==='
$newFiles = @()
foreach ($d in $dirs) {
    if (-not (Test-Path $d)) { continue }
    $newFiles += Get-ChildItem $d -Force -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -match '^(iconcache|thumbcache).*\.db$'
    }
}
$newFiles | Select-Object Name, @{n = 'KB'; e = { [int]($_.Length / 1KB) } }, LastWriteTime | Format-Table -AutoSize
Write-Host ('  count=' + $newFiles.Count)

Write-Host '=== 6. explorer state ==='
Get-Process explorer -ErrorAction SilentlyContinue | Select-Object Id, Responding, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } }, @{n = 'CPU_s'; e = { [math]::Round($_.CPU, 1) } } | Format-Table -AutoSize
