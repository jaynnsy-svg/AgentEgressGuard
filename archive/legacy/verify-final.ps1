$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

Write-Host '=== 1. system proxy ==='
$i = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Write-Host ('  ProxyEnable = ' + $i.ProxyEnable + '   ProxyServer = ' + $i.ProxyServer)

Write-Host '=== 2. clash processes ==='
Get-Process clash-verge, verge-mihomo -ErrorAction SilentlyContinue |
    Select-Object ProcessName, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } } | Format-Table -AutoSize

Write-Host '=== 3. firewall rules from AEG ==='
$aeg = @(Get-NetFirewallRule -Group 'AgentEgressGuard' -ErrorAction SilentlyContinue).Count
Write-Host ('  AgentEgressGuard group rules = ' + $aeg)
$hard = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.Group -like 'AgentEgressGuard-Hardening*' }).Count
Write-Host ('  hardening group rules        = ' + $hard)

Write-Host '=== 4. connectivity via system proxy ==='
foreach ($u in @('https://www.google.com', 'https://chatgpt.com', 'https://claude.ai', 'https://www.youtube.com', 'https://www.baidu.com', 'https://www.douyin.com')) {
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $r = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 15 -MaximumRedirection 3
        $sw.Stop()
        Write-Host ('  OK  ' + $r.StatusCode + '  ' + $sw.ElapsedMilliseconds + 'ms  ' + $u)
    } catch {
        Write-Host ('  FAIL      ' + $u + '  -> ' + ($_.Exception.Message -split "`n")[0])
    }
}

Write-Host '=== 5. egress ==='
try {
    $r = Invoke-WebRequest -Uri 'https://www.cloudflare.com/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 15
    $lines = ($r.Content -split "`n") | Where-Object { $_ -match '^(ip|loc)=' }
    Write-Host ('  ' + ($lines -join ' | '))
} catch { Write-Host '  trace failed' }

Write-Host '=== 6. clash runtime mode ==='
$vdir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$hf = Join-Path $vdir 'clash-verge.yaml'
if (Test-Path $hf) { Get-Content $hf | Select-String -Pattern '^mode:' | ForEach-Object { Write-Host ('  ' + $_.Line) } }
$vf = Join-Path $vdir 'verge.yaml'
if (Test-Path $vf) { Get-Content $vf | Select-String -Pattern 'enable_system_proxy|enable_tun_mode' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) } }
