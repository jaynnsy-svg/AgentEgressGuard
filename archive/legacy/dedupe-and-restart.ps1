$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$V = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$dnsY = Join-Path $V 'dns_config.yaml'
$prof = Join-Path $V 'profiles\R0c1XNGTqHbQ.yaml'
$core = 'E:\工具\翻墙工具\Clash Verge\verge-mihomo.exe'

Write-Host '=== dedupe direct-nameserver-follow-policy ==='
$lines = [System.Collections.Generic.List[string]]::new()
[IO.File]::ReadAllLines($dnsY, [Text.Encoding]::UTF8) | ForEach-Object { $lines.Add($_) }
$seen = $false
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^\s*direct-nameserver-follow-policy:') {
        if ($seen) { $lines.RemoveAt($i); $i--; Write-Host ('  removed duplicate at line ' + ($i + 1)) }
        else { $seen = $true }
    }
}
[IO.File]::WriteAllLines($dnsY, $lines, (New-Object Text.UTF8Encoding($false)))
Get-Content $dnsY | Select-String -Pattern 'direct-nameserver' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }

Write-Host ''
Write-Host '=== validate dns yaml alone ==='
$py = Get-Command python -ErrorAction SilentlyContinue
if ($py) {
    $check = @'
import sys, yaml
bad = 0
for p in sys.argv[1:]:
    try:
        with open(p, encoding='utf-8') as f: yaml.safe_load(f)
        print("OK   " + p)
    except Exception as e:
        bad = 1
        print("FAIL " + p + " -> " + str(e).splitlines()[0])
sys.exit(bad)
'@
    $tmp = Join-Path $env:TEMP 'yamlcheck2.py'
    Set-Content -Path $tmp -Value $check -Encoding UTF8
    & $py.Source $tmp $dnsY $prof
    Write-Host ('  exit=' + $LASTEXITCODE)
} else { Write-Host '  python missing' }

Write-Host ''
Write-Host '=== restart Verge (regenerates runtime config) ==='
Get-Process clash-verge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 5
Start-Process -FilePath 'E:\工具\翻墙工具\Clash Verge\clash-verge.exe'
Start-Sleep -Seconds 18

Write-Host '=== runtime config check ==='
$rt = Join-Path $V 'clash-verge.yaml'
Get-Content $rt | Select-String -Pattern '^mode:|enhanced-mode|name: CN 直连' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }
Write-Host ('  runtime file size: ' + (Get-Item $rt).Length)

Write-Host '=== processes ==='
Get-Process clash-verge, verge-mihomo -ErrorAction SilentlyContinue | Select-Object ProcessName, @{n = 'MB'; e = { [int]($_.WorkingSet64 / 1MB) } } | Format-Table -AutoSize
