$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$V = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$dnsY = Join-Path $V 'dns_config.yaml'
$prof = Join-Path $V 'profiles\R0c1XNGTqHbQ.yaml'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

Write-Host '=== backup ==='
Copy-Item $dnsY ($dnsY + '.bak-' + $stamp) -Force
Copy-Item $prof ($prof + '.bak-' + $stamp) -Force
Write-Host ('  dns_config.yaml.bak-' + $stamp)
Write-Host ('profiles\R0c1XNGTqHbQ.yaml.bak-' + $stamp)

# ---------------------------------------------------------------- 1. DNS -> fake-ip
Write-Host ''
Write-Host '=== 1. dns_config.yaml: redir-host -> fake-ip (TUN needs fake-ip) ==='
$d = [IO.File]::ReadAllText($dnsY, [Text.Encoding]::UTF8)
$before = ([regex]::Match($d, '(?m)^\s*enhanced-mode:\s*(\S+)')).Groups[1].Value
$d = [regex]::Replace($d, '(?m)^(\s*)enhanced-mode:\s*redir-host', '$1enhanced-mode: fake-ip')
[IO.File]::WriteAllText($dnsY, $d, (New-Object Text.UTF8Encoding($false)))
$after = ([regex]::Match([IO.File]::ReadAllText($dnsY, [Text.Encoding]::UTF8), '(?m)^\s*enhanced-mode:\s*(\S+)')).Groups[1].Value
Write-Host ('  enhanced-mode: ' + $before + ' -> ' + $after)

# keep the domestic resolver for DIRECT traffic that we added earlier
$dNow = [IO.File]::ReadAllText($dnsY, [Text.Encoding]::UTF8)
if ($dNow -match 'direct-nameserver:' -and $dNow -notmatch 'dns\.alidns') {
    Write-Host '  direct-nameserver present but not domestic, patching'
    $dNow = [regex]::Replace($dNow, '(?m)^(\s*)direct-nameserver:\s*\n((?:\s*-\s*\S+\n)*)', "`$1direct-nameserver:`n`$1- https://dns.alidns.com/dns-query`n`$1- https://doh.pub/dns-query`n")
    [IO.File]::WriteAllText($dnsY, $dNow, (New-Object Text.UTF8Encoding($false)))
}
Write-Host '  direct-nameserver lines:'
Get-Content $dnsY | Select-String -Pattern 'direct-nameserver' -Context 0,2 | ForEach-Object { Write-Host ('    ' + $_.Line.Trim()) }

# ---------------------------------------------------------------- 2. profile: CN direct group
Write-Host ''
Write-Host '=== 2. profile: add "CN 直连" group ==='
$p = [IO.File]::ReadAllText($prof, [Text.Encoding]::UTF8)

if ($p.Contains('name: CN 直连')) {
    Write-Host '  group already exists, skip'
} else {
    $grp = @"
  - name: CN 直连
    type: select
    proxies:
    - DIRECT
"@
    # insert right before the PROXY group so the order stays: vendors -> CN -> PROXY
    $anchor = '  - name: "PROXY"'
    if (-not $p.Contains($anchor)) { $anchor = '  - name: PROXY' }
    if ($p.Contains($anchor)) {
        $p = $p.Replace($anchor, $grp + $anchor)
        Write-Host '  inserted before PROXY group'
    } else {
        Write-Host '  *** anchor for PROXY not found, appending at end of groups ***'
    }
}

# ---------------------------------------------------------------- 3. domestic apps -> CN 直连
Write-Host ''
Write-Host '=== 3. domestic process rules -> CN 直连 ==='
$map = @{
    'douyin.exe'       = 'CN 直连'
    'douyin_tray.exe'  = 'CN 直连'
    'douyin_guard.exe' = 'CN 直连'
    'Weixin.exe'       = 'CN 直连'
    'WeChat.exe'       = 'CN 直连'
    'WeChatAppEx.exe'  = 'CN 直连'
    'Doubao.exe'       = 'CN 直连'
    'QQ.exe'           = 'CN 直连'
    'QQNT.exe'         = 'CN 直连'
}

$changed = 0
foreach ($k in $map.Keys) {
    $target = $map[$k]
    $newRule = "  - 'PROCESS-NAME," + $k + "," + $target + "'"
    if ($p -match [regex]::Escape("PROCESS-NAME,$k,")) {
        # rewrite existing rule to point at CN 直连
        $p = [regex]::Replace($p, '(?m)^\s*-\s*.?PROCESS-NAME,' + [regex]::Escape($k) + ',[^''"\r\n]+.?[ \t]*$', $newRule)
        $changed++
    } else {
        # append a new rule just after the domestic block marker if present
        $marker = '  # AEG-DOMESTIC-BEGIN'
        if ($p.Contains($marker)) {
            $p = $p.Replace($marker, $marker + "`n" + $newRule)
        } else {
            $p = $p.Replace("rules:`n", "rules:`n" + $newRule + "`n")
        }
        $changed++
    }
}
Write-Host ('  rules updated/added: ' + $changed)

[IO.File]::WriteAllText($prof, $p, (New-Object Text.UTF8Encoding($false)))

Write-Host ''
Write-Host '=== 4. resulting group + domestic rules ==='
Get-Content $prof -Encoding UTF8 | Select-String -Pattern 'name: CN 直连' -Context 0,3 | ForEach-Object { Write-Host ('  ' + $_.Line) }
Get-Content $prof -Encoding UTF8 | Select-String -Pattern 'CN 直连' | Select-Object -Skip 1 | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }
