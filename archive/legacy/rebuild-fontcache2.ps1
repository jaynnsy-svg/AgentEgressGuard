$ErrorActionPreference = 'Continue'
Write-Host '=== full font cache rebuild (ordered) ==='

$fc = Join-Path $env:WINDIR 'ServiceProfiles\LocalService\AppData\Local\FontCache'
Write-Host ('cache dir: ' + $fc + '  exists=' + (Test-Path $fc))

Write-Host '-- 1. stop consumers --'
Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
Stop-Service FontCache -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1
Get-Process fontdrvhost -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 3
Write-Host ('   FontCache=' + (Get-Service FontCache).Status + '  fontdrvhost=' + @(Get-Process fontdrvhost -ErrorAction SilentlyContinue).Count)

Write-Host '-- 2. wipe cache files --'
$n = 0
if (Test-Path $fc) {
    Get-ChildItem $fc -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try { Remove-Item $_.FullName -Recurse -Force -ErrorAction Stop; $n++ } catch { }
    }
}
Write-Host ('   removed: ' + $n + '   left: ' + @(Get-ChildItem $fc -Recurse -File -Force -ErrorAction SilentlyContinue).Count)

Write-Host '-- 3. restart services --'
Start-Service FontCache -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
Write-Host ('   FontCache=' + (Get-Service FontCache).Status)

Write-Host '-- 4. restart shell --'
Start-Process explorer.exe
Start-Sleep -Seconds 12
Get-Process explorer | Select-Object Id, Responding, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } } | Format-Table -AutoSize

Write-Host '-- 5. fontdrvhost state --'
Get-Process fontdrvhost -ErrorAction SilentlyContinue | Select-Object Id, @{n = 'CPU_s'; e = { [math]::Round($_.CPU, 1) } }, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } } | Format-Table -AutoSize

Write-Host '-- 6. cache rebuilt? --'
Get-ChildItem $fc -Recurse -File -Force -ErrorAction SilentlyContinue |
    Select-Object Name, @{n = 'KB'; e = { [int]($_.Length / 1KB) } } | Format-Table -AutoSize
