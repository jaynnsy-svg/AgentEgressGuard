$ErrorActionPreference = 'Continue'

Write-Host '=== 1. enable system proxy ==='
$k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Set-ItemProperty $k -Name ProxyEnable -Value 1
Set-ItemProperty $k -Name ProxyServer -Value '127.0.0.1:7897'
Set-ItemProperty $k -Name ProxyOverride -Value 'localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>'
$i = Get-ItemProperty $k
Write-Host ('  ProxyEnable = ' + $i.ProxyEnable + '   ProxyServer = ' + $i.ProxyServer)

# tell WinINET the settings changed, otherwise running apps keep the old state
Add-Type -Namespace W -Name I -MemberDefinition @'
[DllImport("wininet.dll", SetLastError = true)]
public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);
'@
$null = [W.I]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0)
$null = [W.I]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0)
Write-Host '  settings broadcast to running apps'

Write-Host '=== 2. verify through system proxy (Invoke-WebRequest uses WinINET) ==='
try {
    $r = Invoke-WebRequest -Uri 'https://www.cloudflare.com/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 20
    $lines = ($r.Content -split "`n") | Where-Object { $_ -match '^(ip|loc)=' }
    Write-Host ('  OK  ' + ($lines -join ' | '))
} catch {
    Write-Host ('  FAIL: ' + $_.Exception.Message)
    try {
        $r = Invoke-WebRequest -Uri 'https://www.google.com' -UseBasicParsing -TimeoutSec 20
        Write-Host ('  google status: ' + $r.StatusCode)
    } catch { Write-Host ('  google FAIL: ' + $_.Exception.Message) }
}

Write-Host '=== 3. mode -> rule (keeps CN direct + proxy fallback) ==='
$VergeDir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
function Clash([string]$method, [string]$path, [string]$json, [int]$timeoutMs = 5000) {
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
[void](Clash 'PATCH' '/configs' '{"mode":"rule"}')
Start-Sleep -Seconds 1
$c = (Clash 'GET' '/configs' '') | ConvertFrom-Json
Write-Host ('  mode now = ' + $c.mode)

Write-Host '=== 4. bring Clash Verge GUI back ==='
$exe = 'E:\工具\翻墙工具\Clash Verge\clash-verge.exe'
$running = @(Get-Process clash-verge -ErrorAction SilentlyContinue)
if ($running.Count -eq 0) {
    if (Test-Path $exe) {
        Start-Process -FilePath $exe
        Start-Sleep -Seconds 8
        Write-Host ('  started, procs=' + @(Get-Process clash-verge -ErrorAction SilentlyContinue).Count)
    } else { Write-Host ('  exe missing: ' + $exe) }
} else { Write-Host ('  already running: ' + $running.Count) }

Write-Host '=== 5. final check ==='
try {
    $r = Invoke-WebRequest -Uri 'https://www.google.com' -UseBasicParsing -TimeoutSec 15
    Write-Host ('  google via system proxy: ' + $r.StatusCode)
} catch { Write-Host ('  google: ' + $_.Exception.Message) }
try {
    $r = Invoke-WebRequest -Uri 'https://www.baidu.com' -UseBasicParsing -TimeoutSec 10
    Write-Host ('  baidu: ' + $r.StatusCode)
} catch { Write-Host ('  baidu: ' + $_.Exception.Message) }
$i = Get-ItemProperty $k
Write-Host ('  ProxyEnable = ' + $i.ProxyEnable)
