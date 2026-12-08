$ErrorActionPreference = 'Continue'
$VergeDir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'

function Get-PipeInfo {
    $pipe = 'verge-mihomo'; $secret = ''
    $cfg = Join-Path $VergeDir 'config.yaml'
    if (Test-Path $cfg) {
        foreach ($line in [IO.File]::ReadAllLines($cfg, [Text.Encoding]::UTF8)) {
            if ($line -match '^\s*external-controller-pipe:\s*(.+?)\s*$') {
                $v = $matches[1].Trim('"', "'", ' ')
                if ($v -match '([^\\]+)$') { $pipe = $matches[1] }
            } elseif ($line -match '^\s*secret:\s*(.+?)\s*$') {
                $v = $matches[1].Trim('"', "'", ' ')
                if ($v) { $secret = $v }
            }
        }
    }
    @{ pipe = $pipe; secret = $secret }
}

function Clash([string]$method, [string]$path, [string]$json, [int]$timeoutMs = 6000) {
    $pci = Get-PipeInfo
    $crlf = [string][char]13 + [string][char]10
    $p = $null; $ms = $null
    try {
        $p = [IO.Pipes.NamedPipeClientStream]::new('.', $pci.pipe, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::Asynchronous)
        $p.Connect(1500)
        $head = $method + ' ' + $path + ' HTTP/1.0' + $crlf + 'Host: localhost' + $crlf
        if ($pci.secret) { $head += 'Authorization: Bearer ' + $pci.secret + $crlf }
        $body = [byte[]]@()
        if ($json) {
            $body = [Text.Encoding]::UTF8.GetBytes($json)
            $head += 'Content-Type: application/json' + $crlf + 'Content-Length: ' + $body.Length + $crlf
        }
        $head += $crlf
        $hb = [Text.Encoding]::UTF8.GetBytes($head)
        $all = New-Object byte[] ($hb.Length + $body.Length)
        [Array]::Copy($hb, 0, $all, 0, $hb.Length)
        if ($body.Length -gt 0) { [Array]::Copy($body, 0, $all, $hb.Length, $body.Length) }
        $p.Write($all, 0, $all.Length)
        $ms = [IO.MemoryStream]::new()
        $buf = New-Object byte[] 8192
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($true) {
            $task = $p.ReadAsync($buf, 0, $buf.Length)
            $left = [Math]::Max(1, $timeoutMs - [int]$sw.ElapsedMilliseconds)
            if (-not $task.Wait($left)) { break }
            $n = $task.Result
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
        }
        $raw = [Text.Encoding]::UTF8.GetString($ms.GetBuffer(), 0, [int]$ms.Length)
        $i = $raw.IndexOf($crlf + $crlf)
        if ($i -ge 0) { return $raw.Substring($i + 4) }
        return $raw
    } catch { return '' } finally { if ($ms) { $ms.Dispose() }; if ($p) { $p.Dispose() } }
}

Write-Host '=== 1. processes / ports ==='
Get-Process | Where-Object { $_.ProcessName -match 'clash-verge|verge-mihomo|mihomo' } |
    Select-Object Id, ProcessName, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } } | Format-Table -AutoSize
Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
    Where-Object { $_.LocalPort -in 7897, 7898, 7899, 9097 } |
    Select-Object LocalAddress, LocalPort, OwningProcess | Format-Table -AutoSize

Write-Host '=== 2. clash config ==='
$cfgRaw = Clash 'GET' '/configs' ''
if ($cfgRaw) {
    $c = $cfgRaw | ConvertFrom-Json
    Write-Host ('  mode        : ' + $c.mode)
    Write-Host ('  tun.enable  : ' + $c.tun.enable)
    Write-Host ('  tun.stack   : ' + $c.tun.stack)
    Write-Host ('  mixed-port  : ' + $c.'mixed-port')
    Write-Host ('  ipv6        : ' + $c.ipv6)
} else {
    Write-Host '  *** clash API unreachable ***'
}

Write-Host '=== 3. proxy groups + selected node ==='
$prRaw = Clash 'GET' '/proxies' ''
if ($prRaw) {
    $pr = $prRaw | ConvertFrom-Json
    foreach ($name in @('GLOBAL', 'PROXY', 'US-VPS-Direct', 'US-CDN-Backup', 'AEG 专用出口', 'OpenAI 专用出口', 'Gemini 专用出口', 'Anthropic 固定出口')) {
        $node = $pr.proxies.$name
        if ($node) {
            Write-Host ('  [' + $node.type + '] ' + $name + '  now=' + $node.now + '  alive=' + $node.alive)
        }
    }
    Write-Host '  --- leaf nodes ---'
    foreach ($n in @('US-VPS-Direct', 'US-CDN-Backup')) {
        $leaf = $pr.proxies.$n
        if ($leaf) { Write-Host ('  ' + $n + ' type=' + $leaf.type + ' alive=' + $leaf.alive + ' history=' + (@($leaf.history).Count)) }
    }
} else { Write-Host '  *** /proxies failed ***' }

Write-Host '=== 4. node delay test (real probe through each node) ==='
foreach ($n in @('US-VPS-Direct', 'US-CDN-Backup')) {
    $u = '/proxies/' + [uri]::EscapeDataString($n) + '/delay?url=http%3A%2F%2Fcp.cloudflare.com%2Fgenerate_204&timeout=5000'
    $r = Clash 'GET' $u '' 12000
    Write-Host ('  ' + $n + ' -> ' + $r)
}

Write-Host '=== 5. raw TCP to node endpoints (direct, no proxy) ==='
foreach ($t in @(@('162.159.152.4', 2053), @('162.159.152.4', 8443))) {
    $ok = Test-NetConnection -ComputerName $t[0] -Port $t[1] -InformationLevel Quiet -WarningAction SilentlyContinue
    Write-Host ('  ' + $t[0] + ':' + $t[1] + ' => ' + $ok)
}

Write-Host '=== 6. proxy functional test ==='
$p1 = curl.exe --max-time 12 -x 'http://127.0.0.1:7897' -s -o NUL -w '%{http_code}' https://www.google.com 2>&1
Write-Host ('  via 127.0.0.1:7897 https://www.google.com -> ' + $p1)
$p2 = curl.exe --max-time 12 -x 'http://127.0.0.1:7897' -s https://www.cloudflare.com/cdn-cgi/trace 2>&1
Write-Host ('  trace: ' + (($p2 | Select-String -Pattern '^(ip|loc)=') -join ' | '))
$p3 = curl.exe --max-time 10 --noproxy '*' -s -o NUL -w '%{http_code}' https://www.baidu.com 2>&1
Write-Host ('  direct https://www.baidu.com -> ' + $p3)

Write-Host '=== 7. system proxy ==='
$inet = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Write-Host ('  ProxyEnable=' + $inet.ProxyEnable + '  ProxyServer=' + $inet.ProxyServer)

Write-Host '=== 8. clash log tail ==='
$logDir = Join-Path $VergeDir 'logs'
if (Test-Path $logDir) {
    $latest = Get-ChildItem $logDir -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latest) {
        Write-Host ('  log: ' + $latest.Name)
        Get-Content $latest.FullName -Tail 25 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host ('    ' + $_) }
    }
}
