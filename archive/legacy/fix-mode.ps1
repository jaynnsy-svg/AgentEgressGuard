$ErrorActionPreference = 'Continue'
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

Write-Host '=== runtime mode before ==='
$c = (Clash 'GET' '/configs' '') | ConvertFrom-Json
Write-Host ('  mode = ' + $c.mode + '   tun = ' + $c.tun.enable)

Write-Host '=== switch to rule ==='
[void](Clash 'PATCH' '/configs' '{"mode":"rule"}')
Start-Sleep -Seconds 2
$c = (Clash 'GET' '/configs' '') | ConvertFrom-Json
Write-Host ('  mode now = ' + $c.mode)

Write-Host '=== persist: also write the generated runtime yaml ==='
$rt = Join-Path $VergeDir 'clash-verge.yaml'
$chk = Join-Path $VergeDir 'clash-verge-check.yaml'
foreach ($f in @($rt, $chk)) {
    if (Test-Path $f) {
        $lines = [IO.File]::ReadAllLines($f, [Text.Encoding]::UTF8)
        $hit = $false
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^mode:\s*') { $lines[$i] = 'mode: rule'; $hit = $true }
        }
        if ($hit) {
            [IO.File]::WriteAllLines($f, $lines, (New-Object Text.UTF8Encoding($false)))
            Write-Host ('  ' + (Split-Path $f -Leaf) + ' -> mode: rule')
        }
    }
}

Write-Host '=== tail-rule check (MATCH,PROXY keeps global-like fallback) ==='
$prof = Join-Path $VergeDir 'profiles\R0c1XNGTqHbQ.yaml'
if (Test-Path $prof) {
    Get-Content $prof | Select-String -Pattern 'MATCH,' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }
}

Write-Host '=== final runtime mode ==='
$c = (Clash 'GET' '/configs' '') | ConvertFrom-Json
Write-Host ('  mode = ' + $c.mode + '   tun = ' + $c.tun.enable + '   mixed-port = ' + $c.'mixed-port')
