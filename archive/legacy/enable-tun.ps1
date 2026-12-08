$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$V = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'

function Clash([string]$method, [string]$path, [string]$json, [int]$timeoutMs = 8000) {
    $pipe = 'verge-mihomo'; $secret = ''
    $cf = Join-Path $V 'config.yaml'
    if (Test-Path $cf) {
        foreach ($line in [IO.File]::ReadAllLines($cf, [Text.Encoding]::UTF8)) {
            if ($line -match '^\s*external-controller-pipe:\s*(.+?)\s*$') { $v = $matches[1].Trim('"', "'", ' '); if ($v -match '([^\\]+)$') { $pipe = $matches[1] } }
            elseif ($line -match '^\s*secret:\s*(.+?)\s*$') { $v = $matches[1].Trim('"', "'", ' '); if ($v) { $secret = $v } }
        }
    }
    $crlf = [string][char]13 + [string][char]10
    $p = $null; $ms = $null
    try {
        $p = [IO.Pipes.NamedPipeClientStream]::new('.', $pipe, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::Asynchronous)
        $p.Connect(1500)
        $head = $method + ' ' + $path + ' HTTP/1.0' + $crlf + 'Host: localhost' + $crlf
        if ($secret) { $head += 'Authorization: Bearer ' + $secret + $crlf }
        $body = [byte[]]@()
        if ($json) { $body = [Text.Encoding]::UTF8.GetBytes($json); $head += 'Content-Type: application/json' + $crlf + 'Content-Length: ' + $body.Length + $crlf }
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
        $i2 = $raw.IndexOf($crlf + $crlf)
        if ($i2 -ge 0) { return $raw.Substring($i2 + 4) }
        return $raw
    } catch { return '' } finally { if ($ms) { $ms.Dispose() }; if ($p) { $p.Dispose() } }
}

Write-Host '=== current state ==='
$c = (Clash 'GET' '/configs' '') | ConvertFrom-Json
Write-Host ('  mode = ' + $c.mode + '   tun = ' + $c.tun.enable)

Write-Host '=== before TUN: quick check ==='
foreach ($u in @('https://www.baidu.com', 'https://www.google.com')) {
    $r = curl.exe -x 'http://127.0.0.1:7897' -s -o NUL -w '%{http_code} %{time_total}s' --max-time 12 $u 2>&1
    Write-Host ('  ' + $u.PadRight(28) + ' -> ' + $r)
}

Write-Host '=== enabling TUN ==='
[void](Clash 'PATCH' '/configs' '{"tun":{"enable":true,"stack":"mixed","auto-route":true,"strict-route":true,"auto-detect-interface":true,"dns-hijack":["any:53"],"route-exclude-address":["124.222.121.238/32","162.159.152.4/32"]}}')
Start-Sleep -Seconds 6
$c = (Clash 'GET' '/configs' '') | ConvertFrom-Json
Write-Host ('  tun.enable = ' + $c.tun.enable + '   stack = ' + $c.tun.stack + '   strict-route = ' + $c.tun.'strict-route')

# persist so Verge keeps it across restarts
$vy = Join-Path $V 'verge.yaml'
$t = [IO.File]::ReadAllText($vy, [Text.Encoding]::UTF8)
$t = [regex]::Replace($t, '(?m)^enable_tun_mode:\s*false', 'enable_tun_mode: true')
[IO.File]::WriteAllText($vy, $t, (New-Object Text.UTF8Encoding($false)))
Write-Host '  verge.yaml enable_tun_mode -> true'

Write-Host '=== TUN adapter ==='
Get-NetAdapter | Where-Object { $_.Name -match 'Mihomo' } | Select-Object Name, Status | Format-Table -AutoSize
Write-Host '=== routes (TUN coverage) ==='
Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceAlias -eq 'Mihomo' -and $_.DestinationPrefix -notlike '198.18*' } | Select-Object -First 6 DestinationPrefix, NextHop | Format-Table -AutoSize

Write-Host '=== after TUN: connectivity ==='
foreach ($u in @('https://www.baidu.com', 'https://www.qq.com', 'https://www.google.com', 'https://www.youtube.com')) {
    $r = curl.exe --noproxy '*' -s -o NUL -w '%{http_code} %{time_total}s' --max-time 15 $u 2>&1
    Write-Host ('  direct(TUN) ' + $u.PadRight(28) + ' -> ' + $r)
}
Write-Host '=== dns via TUN ==='
try { (Resolve-DnsName www.baidu.com -Type A -DnsOnly -ErrorAction Stop | Where-Object IPAddress | Select-Object -First 2 | ForEach-Object IPAddress) -join ',' } catch { 'resolve FAIL' }
Write-Host '=== egress ==='
$tr = curl.exe --noproxy '*' -s --max-time 15 https://www.cloudflare.com/cdn-cgi/trace 2>&1
(($tr -split "`n") | Where-Object { $_ -match '^(ip|loc)=' }) -join ' | '
