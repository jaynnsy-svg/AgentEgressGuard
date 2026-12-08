$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

Write-Host '=== FINAL STATE ==='
$i = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Write-Host ('1. system proxy      : ProxyEnable=' + $i.ProxyEnable + '  ' + $i.ProxyServer)

$V = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
Get-Content (Join-Path $V 'verge.yaml') | Select-String -Pattern 'enable_system_proxy|enable_tun_mode' | ForEach-Object { Write-Host ('2. verge.yaml        : ' + $_.Line.Trim()) }
Get-Content (Join-Path $V 'clash-verge.yaml') | Select-String -Pattern '^mode:|enhanced-mode' | ForEach-Object { Write-Host ('3. runtime config    : ' + $_.Line.Trim()) }

$procs = @(Get-Process clash-verge, verge-mihomo -ErrorAction SilentlyContinue)
Write-Host ('4. clash processes   : ' + $procs.Count + ' (' + (($procs | ForEach-Object ProcessName) -join ', ') + ')')

$aeg = @(Get-NetFirewallRule -Group 'AgentEgressGuard' -ErrorAction SilentlyContinue).Count
Write-Host ('5. AEG firewall rules: ' + $aeg)

$s = Join-Path $env:LOCALAPPDATA 'AgentEgressGuard\state.json'
if (Test-Path $s) {
    $st = Get-Content $s -Raw | ConvertFrom-Json
    Write-Host ('6. AEG state         : tripped=' + $st.tripped + '  tripRules=' + $st.tripRules)
}
$cfg = Join-Path $env:LOCALAPPDATA 'AgentEgressGuard\apps.json'
if (Test-Path $cfg) {
    $a = Get-Content $cfg -Raw | ConvertFrom-Json
    Write-Host ('7. AEG apps.json     : mode=' + $a.mode + '  clashGuard=' + $a.clashGuard)
}

Write-Host ''
Write-Host '=== CONNECTIVITY ==='
foreach ($u in @('https://www.google.com', 'https://www.youtube.com', 'https://chatgpt.com', 'https://www.baidu.com', 'https://www.douyin.com', 'https://www.qq.com')) {
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $r = Invoke-WebRequest $u -UseBasicParsing -TimeoutSec 20 -MaximumRedirection 3
        $sw.Stop()
        Write-Host ('  OK  ' + $r.StatusCode + '  ' + ([string]$sw.ElapsedMilliseconds).PadLeft(5) + 'ms  ' + $u)
    } catch {
        $code = ''
        if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
        if ($code) { Write-Host ('  HTTP ' + $code + '        ' + $u + '   (server-side)') }
        else { Write-Host ('  FAIL          ' + $u) }
    }
}
try {
    $r = Invoke-WebRequest 'https://www.cloudflare.com/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 15
    Write-Host ('  egress: ' + ((($r.Content -split "`n") | Where-Object { $_ -match '^(ip|loc)=' }) -join ' | '))
} catch { Write-Host '  egress: trace failed' }
