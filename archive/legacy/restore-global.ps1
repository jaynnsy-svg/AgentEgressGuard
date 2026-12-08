$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$VergeDir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'

function Clash([string]$method, [string]$path, [string]$json, [int]$timeoutMs = 6000) {
    $pipe = 'verge-mihomo'; $secret = ''
    $cf = Join-Path $VergeDir 'config.yaml'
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

Write-Host '=== switch back to global (everything works there) ==='
[void](Clash 'PATCH' '/configs' '{"mode":"global"}')
Start-Sleep -Seconds 2
$c = (Clash 'GET' '/configs' '') | ConvertFrom-Json
Write-Host ('  runtime mode = ' + $c.mode + '   tun = ' + $c.tun.enable)

Write-Host '=== connectivity (through 7897) ==='
foreach ($u in @('https://www.baidu.com', 'https://www.qq.com', 'https://www.douyin.com', 'https://www.google.com', 'https://www.youtube.com')) {
    $r = curl.exe -x 'http://127.0.0.1:7897' -s -o NUL -w '%{http_code} %{time_total}s' --max-time 20 $u 2>&1
    Write-Host ('  ' + $u.PadRight(32) + ' -> ' + $r)
}

Write-Host '=== system level (browser-like) ==='
foreach ($u in @('https://www.google.com', 'https://www.baidu.com', 'https://www.douyin.com')) {
    try { $r = Invoke-WebRequest $u -UseBasicParsing -TimeoutSec 20; Write-Host ('  OK  ' + $r.StatusCode + '  ' + $u) }
    catch { Write-Host ('  FAIL ' + $u + ' -> ' + ($_.Exception.Message -split "`n")[0]) }
}

Write-Host '=== egress ==='
try {
    $r = Invoke-WebRequest 'https://www.cloudflare.com/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 15
    Write-Host ('  ' + ((($r.Content -split "`n") | Where-Object { $_ -match '^(ip|loc)=' }) -join ' | '))
} catch { Write-Host '  trace failed' }

Write-Host '=== DIRECT egress: why does it fail? (log) ==='
$logDir = Join-Path $VergeDir 'logs'
if (Test-Path $logDir) {
    $latest = Get-ChildItem $logDir -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    Get-Content $latest.FullName -Tail 400 -ErrorAction SilentlyContinue |
        Select-String -Pattern 'DIRECT|dial|refused|timeout|interface|bind' |
        Select-Object -Last 12 | ForEach-Object { Write-Host ('  ' + $_.Line) }
}
