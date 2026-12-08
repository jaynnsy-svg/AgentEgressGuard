$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$d = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\dns_config.yaml'

Write-Host '=== before ==='
Get-Content $d | Select-String -Pattern 'direct-nameserver|respect-rules|enhanced-mode' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }

$t = [IO.File]::ReadAllText($d, [Text.Encoding]::UTF8)

# give DIRECT traffic a domestic resolver, otherwise CN domains resolved by
# overseas DoH come back with addresses that cannot be reached directly
if ($t -match '(?m)^\s*direct-nameserver:\s*\[\]\s*$') {
    $t = [regex]::Replace($t, '(?m)^(\s*)direct-nameserver:\s*\[\]\s*$', "`$1direct-nameserver:`n`$1- https://dns.alidns.com/dns-query`n`$1- https://doh.pub/dns-query")
    Write-Host '  direct-nameserver filled with domestic DoH'
} elseif ($t -match '(?m)^\s*direct-nameserver:') {
    Write-Host '  direct-nameserver already has content, left as is'
} else {
    $t = $t + "`n  direct-nameserver:`n  - https://dns.alidns.com/dns-query`n  - https://doh.pub/dns-query`n"
    Write-Host '  direct-nameserver appended'
}
if ($t -match '(?m)^\s*direct-nameserver-follow-policy:\s*false') {
    $t = [regex]::Replace($t, '(?m)^(\s*)direct-nameserver-follow-policy:\s*false', '$1direct-nameserver-follow-policy: true')
    Write-Host '  direct-nameserver-follow-policy -> true'
}
[IO.File]::WriteAllText($d, $t, (New-Object Text.UTF8Encoding($false)))

Write-Host '=== after ==='
Get-Content $d | Select-String -Pattern 'direct-nameserver|respect-rules|enhanced-mode' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }

Write-Host '=== restart verge to regenerate runtime config ==='
Get-Process clash-verge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 4
Start-Process -FilePath 'E:\工具\翻墙工具\Clash Verge\clash-verge.exe'
Start-Sleep -Seconds 15

Write-Host '=== runtime dns ==='
$rt = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml'
Get-Content $rt | Select-String -Pattern 'enhanced-mode|direct-nameserver' -Context 0,2 | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }
