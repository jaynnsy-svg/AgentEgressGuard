$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$V = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$dnsY = Join-Path $V 'dns_config.yaml'
$prof = Join-Path $V 'profiles\R0c1XNGTqHbQ.yaml'

Write-Host '=== fill direct-nameserver ==='
$d = [IO.File]::ReadAllText($dnsY, [Text.Encoding]::UTF8)
if ($d -notmatch 'dns\.alidns') {
    $d = [regex]::Replace($d, '(?m)^(\s*)direct-nameserver:\s*$', "`$1direct-nameserver:`n`$1- https://dns.alidns.com/dns-query`n`$1- https://doh.pub/dns-query")
    [IO.File]::WriteAllText($dnsY, $d, (New-Object Text.UTF8Encoding($false)))
    Write-Host '  direct-nameserver filled'
} else { Write-Host '  already present' }
Get-Content $dnsY | Select-String -Pattern 'enhanced-mode|direct-nameserver' -Context 0,2 | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }

Write-Host ''
Write-Host '=== YAML syntax check ==='
$py = (Get-Command python -ErrorAction SilentlyContinue)
if (-not $py) { $py = (Get-Command python3 -ErrorAction SilentlyContinue) }
if ($py) {
    $check = @'
import sys
try:
    import yaml
except Exception as e:
    print("NO_YAML_MODULE:" + str(e)); sys.exit(2)
ok = True
for p in sys.argv[1:]:
    try:
        with open(p, encoding='utf-8') as f:
            yaml.safe_load(f)
        print("OK   " + p)
    except Exception as e:
        ok = False
        print("FAIL " + p + " -> " + str(e).splitlines()[0])
sys.exit(0 if ok else 1)
'@
    $tmp = Join-Path $env:TEMP 'yamlcheck.py'
    Set-Content -Path $tmp -Value $check -Encoding UTF8
    & $py.Source $tmp $dnsY $prof
    Write-Host ('  exit=' + $LASTEXITCODE)
} else {
    Write-Host '  python not found, skipping'
}

Write-Host ''
Write-Host '=== mihomo -t on the profile (structural test) ==='
$core = 'E:\工具\翻墙工具\Clash Verge\verge-mihomo.exe'
if (Test-Path $core) {
    $out = & $core -t -d $V -f $prof 2>&1
    $out | Select-Object -Last 8 | ForEach-Object { Write-Host ('  ' + $_) }
} else { Write-Host '  core not found' }
