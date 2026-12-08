$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$d = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\dns_config.yaml'

Write-Host '=== before ==='
Get-Content $d | Select-String -Pattern 'enhanced-mode|fake-ip-range|respect-rules' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }

Copy-Item $d ($d + '.bak-before-redirhost') -Force
$t = [IO.File]::ReadAllText($d, [Text.Encoding]::UTF8)
$t = [regex]::Replace($t, '(?m)^(\s*)enhanced-mode:\s*fake-ip', '$1enhanced-mode: redir-host')
[IO.File]::WriteAllText($d, $t, (New-Object Text.UTF8Encoding($false)))

Write-Host '=== after ==='
Get-Content $d | Select-String -Pattern 'enhanced-mode' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }

Write-Host '=== restart clash verge so the runtime config is regenerated ==='
Get-Process clash-verge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 4
Start-Process -FilePath 'E:\工具\翻墙工具\Clash Verge\clash-verge.exe'
Start-Sleep -Seconds 14

Write-Host '=== runtime dns mode ==='
$rt = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml'
Get-Content $rt | Select-String -Pattern 'enhanced-mode|^mode:' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }

Write-Host '=== connectivity ==='
foreach ($u in @('https://www.baidu.com', 'https://www.douyin.com', 'https://www.google.com', 'https://www.qq.com')) {
    $r = curl.exe -x 'http://127.0.0.1:7897' -s -o NUL -w '%{http_code} %{time_total}s' --max-time 20 $u 2>&1
    Write-Host ('  ' + $u + ' -> ' + $r)
}
Write-Host '=== system-level (WinINET) ==='
foreach ($u in @('https://www.google.com', 'https://www.baidu.com')) {
    try { $r = Invoke-WebRequest $u -UseBasicParsing -TimeoutSec 20; Write-Host ('  OK  ' + $r.StatusCode + '  ' + $u) }
    catch { Write-Host ('  FAIL ' + $u) }
}
