throw 'AEG-ARCHIVED-ABORT: EgressHardening.ps1 已归档停用，禁止在生产环境运行（请使用 Guard.Core.ps1 / ClashForce.ps1）。'
#Requires -Version 5.1
<#
    EgressHardening.ps1  --  Egress IP / DNS hardening for the Clash Verge + AgentEgressGuard stack.

    Design goal: make the physical NIC stop being a usable egress path, and make
    plaintext DNS impossible. Layers:

      L1  Mihomo TUN (strict-route + auto-route + dns-hijack any:53)  -> only virtual NIC routes out
      L2  System DNS -> 127.0.0.1 (Mihomo fake-ip), IPv6 DNS cleared
      L3  Firewall block: all outbound :53 / :5355 / :5353 / :137-139 to non-loopback
      L4  IPv6 disabled on the physical NIC + Teredo/6to4/ISATAP off
      L5  Browser policy: WebRTC no non-proxied UDP, QUIC off, builtin DoH off
      L6  Optional fail-closed Trip (block every outbound except loopback)

    Every change is recorded in a backup folder and can be undone with -Action Rollback.

    Actions:
      Apply     apply all layers (writes backup first, optional auto-rollback task)
      Verify    read-only checks, prints a pass/fail matrix
      Status    show current state
      Rollback  restore everything recorded in the newest backup
      Trip      fail-closed: block all outbound except loopback
      Untrip    remove Trip rules only
#>
[CmdletBinding()]
param(
    [ValidateSet('Apply','Verify','Status','Rollback','Trip','Untrip')]
    [string]$Action = 'Status',
    [string]$Root = (Join-Path $env:LOCALAPPDATA 'AgentEgressGuard'),
    [int]$AutoRollbackMinutes = 12,
    [switch]$SkipAutoRollback,
    [switch]$KeepGlobalMode,
    [switch]$SystemDns,
    [switch]$EnableSystemProxy
)

$ErrorActionPreference = 'Stop'
$script:Log = @()
$script:GroupHard = 'AgentEgressGuard-Hardening'
$script:GroupDns = 'AgentEgressGuard-Hardening-DNS'
$script:GroupTrip = 'AgentEgressGuard-Hardening-Trip'
$script:VergeDir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$script:VergeYaml = Join-Path $script:VergeDir 'verge.yaml'
$script:DnsYaml = Join-Path $script:VergeDir 'dns_config.yaml'
$script:RuntimeYaml = Join-Path $script:VergeDir 'clash-verge.yaml'

function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c; $script:Log += $m }
function Ok([string]$m)   { Say ("  [ OK ] " + $m) 'Green' }
function Warn2([string]$m){ Say ("  [WARN] " + $m) 'Yellow' }
function Bad([string]$m)  { Say ("  [FAIL] " + $m) 'Red' }
function Step([string]$m) { Say ("== " + $m) 'Cyan' }

# ---------------------------------------------------------------- Clash pipe
function Get-ClashPipeInfo {
    $base = $script:VergeDir
    $pipe = 'verge-mihomo'
    $secret = ''
    $cfg = Join-Path $base 'config.yaml'
    if (Test-Path $cfg) {
        try {
            foreach ($line in [IO.File]::ReadAllLines($cfg, [Text.Encoding]::UTF8)) {
                if ($line -match '^\s*external-controller-pipe:\s*(.+?)\s*$') {
                    $v = $matches[1].Trim('"', "'", ' ')
                    if ($v -match '([^\\]+)$') { $pipe = $matches[1] }
                } elseif ($line -match '^\s*secret:\s*(.+?)\s*$') {
                    $v = $matches[1].Trim('"', "'", ' ')
                    if ($v) { $secret = $v }
                }
            }
        } catch { }
    }
    if (-not $secret -and (Test-Path $script:RuntimeYaml)) {
        foreach ($line in [IO.File]::ReadAllLines($script:RuntimeYaml, [Text.Encoding]::UTF8)) {
            if ($line -match '^\s*secret:\s*(.+?)\s*$') { $secret = $matches[1].Trim('"', "'", ' '); break }
        }
    }
    @{ pipe = $pipe; secret = $secret }
}

function Invoke-Clash([string]$method, [string]$path, [string]$json, [int]$timeoutMs = 4000) {
    $pci = Get-ClashPipeInfo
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
        $i = $raw.IndexOf("`n`n")
        if ($i -ge 0) { return $raw.Substring($i + 2) }
        return $raw
    } catch {
        return ''
    } finally {
        if ($ms) { $ms.Dispose() }
        if ($p) { $p.Dispose() }
    }
}

function Get-ClashCfg { $r = Invoke-Clash 'GET' '/configs' '' 4000; if ($r) { try { $r | ConvertFrom-Json } catch { $null } } }

# ---------------------------------------------------------------- backup
function New-Backup {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dir = Join-Path $Root ("harden-backup\" + $stamp)
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $meta = [ordered]@{ stamp = $stamp; dir = $dir; created = (Get-Date).ToString('o') }

    foreach ($f in @($script:VergeYaml, $script:DnsYaml, $script:RuntimeYaml)) {
        if (Test-Path $f) { Copy-Item $f (Join-Path $dir ([IO.Path]::GetFileName($f))) -Force }
    }

    # DNS per interface
    $dns = @()
    Get-DnsClientServerAddress -AddressFamily IPv4 | ForEach-Object {
        $dns += [pscustomobject]@{ ifIndex = $_.InterfaceIndex; alias = $_.InterfaceAlias; family = 'IPv4'; servers = @($_.ServerAddresses) }
    }
    Get-DnsClientServerAddress -AddressFamily IPv6 | ForEach-Object {
        $dns += [pscustomobject]@{ ifIndex = $_.InterfaceIndex; alias = $_.InterfaceAlias; family = 'IPv6'; servers = @($_.ServerAddresses) }
    }
    $dns | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $dir 'dns.json') -Encoding UTF8

    # WinINET proxy
    $inet = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    [pscustomobject]@{
        ProxyEnable = $inet.ProxyEnable; ProxyServer = $inet.ProxyServer
        ProxyOverride = $inet.ProxyOverride; AutoConfigURL = $inet.AutoConfigURL
    } | ConvertTo-Json | Set-Content (Join-Path $dir 'wininet.json') -Encoding UTF8

    # IPv6 binding state
    $bind = @()
    Get-NetAdapterBinding -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue | ForEach-Object {
        $bind += [pscustomobject]@{ name = $_.Name; enabled = $_.Enabled }
    }
    $bind | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $dir 'ipv6binding.json') -Encoding UTF8

    # firewall rules we own + profiles
    Get-NetFirewallRule -Group $script:GroupHard -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Name } | Set-Content (Join-Path $dir 'fw-rules.txt') -Encoding UTF8
    Get-NetFirewallRule -Group $script:GroupTrip -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Name } | Add-Content (Join-Path $dir 'fw-rules.txt') -Encoding UTF8

    # registry policy keys we may touch
    $regs = @(
        'HKLM:\SOFTWARE\Policies\Google\Chrome',
        'HKLM:\SOFTWARE\Policies\Microsoft\Edge',
        'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient',
        'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'
    )
    $regOut = @{}
    foreach ($k in $regs) {
        if (Test-Path $k) {
            $o = @{}
            (Get-Item $k).Property | ForEach-Object { $o[$_] = (Get-ItemProperty $k -Name $_).$_ }
            if ($o.Count) { $regOut[$k] = $o }
        }
    }
    $regOut | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $dir 'registry.json') -Encoding UTF8

    # clash runtime snapshot
    $c = Get-ClashCfg
    if ($c) {
        [pscustomobject]@{
            mode = $c.mode; tunEnable = $c.tun.enable; tunStack = $c.tun.stack
            strictRoute = $c.tun.'strict-route'; autoRoute = $c.tun.'auto-route'
            dnsHijack = @($c.tun.'dns-hijack'); ipv6 = $c.ipv6; mixedPort = $c.'mixed-port'
        } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $dir 'clash.json') -Encoding UTF8
    }

    $meta.dir = $dir
    $meta | ConvertTo-Json | Set-Content (Join-Path $Root 'harden-backup\latest.json') -Encoding UTF8
    # keep a stable pointer for Rollback
    Set-Content (Join-Path $Root 'harden-backup\LATEST.txt') $dir -Encoding UTF8
    Say ("Backup -> " + $dir)
    $dir
}

# ---------------------------------------------------------------- agents
function Get-PhysicalNics {
    Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
        Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'Hyper-V|Loopback|TAP-Windows|Bluetooth' }
}

function Get-TunAlias {
    $c = Get-ClashCfg
    $dev = 'Mihomo'
    if ($c -and $c.tun -and $c.tun.device) { $dev = $c.tun.device }
    $a = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $dev -or $_.InterfaceDescription -match 'wintun|Mihomo' } | Select-Object -First 1
    if ($a) { $a.Name } else { $null }
}

# ---------------------------------------------------------------- L1 TUN
function Enable-Tun {
    Step 'L1  Mihomo TUN (only-routable virtual NIC)'
    $body = '{"tun":{"enable":true,"stack":"mixed","auto-route":true,"strict-route":true,"auto-detect-interface":true,"dns-hijack":["any:53","tcp://any:53"],"route-exclude-address":["124.222.121.238/32","162.159.152.4/32"]}}'
    $r = Invoke-Clash 'PATCH' '/configs' $body 8000
    Start-Sleep -Seconds 2
    $c = Get-ClashCfg
    if ($c -and $c.tun -and $c.tun.enable -eq $true) {
        Ok ("TUN enabled  stack=" + $c.tun.stack + " strict-route=" + $c.tun.'strict-route')
    } else {
        Bad 'TUN PATCH returned no confirmation (check Clash Verge UI / core log)'
    }
    $alias = Get-TunAlias
    if ($alias) { Ok ("TUN adapter present: " + $alias) } else { Warn2 'TUN adapter not visible yet' }

    # persist: Verge reads this on next start
    if (Test-Path $script:VergeYaml) {
        $lines = [IO.File]::ReadAllLines($script:VergeYaml, [Text.Encoding]::UTF8)
        $hit = $false
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^\s*enable_tun_mode:\s*(.*)$') { $lines[$i] = 'enable_tun_mode: true'; $hit = $true }
        }
        if (-not $hit) { $lines += 'enable_tun_mode: true' }
        [IO.File]::WriteAllLines($script:VergeYaml, $lines, (New-Object Text.UTF8Encoding($false)))
        Ok 'verge.yaml enable_tun_mode -> true (persisted)'
    }
}

function Set-ClashMode {
    if ($KeepGlobalMode) { Warn2 'mode left as-is (-KeepGlobalMode)'; return }
    Step 'L1b  Clash mode -> rule (MATCH,PROXY keeps the global fallback, rules stay controllable)'
    $body = '{"mode":"rule"}'
    [void](Invoke-Clash 'PATCH' '/configs' $body 4000)
    Start-Sleep -Milliseconds 800
    $c = Get-ClashCfg
    if ($c -and $c.mode -eq 'rule') { Ok 'mode=rule (tail rule MATCH,PROXY still sends everything unlisted to the proxy group)' }
    else { Warn2 ('mode now: ' + $(if ($c) { $c.mode } else { 'unknown' })) }
}

# ---------------------------------------------------------------- L2 DNS
function Set-SystemDns {
    Step 'L2  System DNS -> 127.0.0.1 (Mihomo fake-ip), IPv6 DNS cleared'
    $targets = @()
    Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object {
        $_.ServerAddresses.Count -gt 0 -and $_.InterfaceAlias -notmatch 'Loopback|vEthernet'
    } | ForEach-Object { $targets += $_ }
    # also include ethernet even if it has no server set
    if (-not ($targets | Where-Object { $_.InterfaceAlias -eq '以太网' })) {
        $e = Get-DnsClientServerAddress -InterfaceAlias '以太网' -AddressFamily IPv4 -ErrorAction SilentlyContinue
        if ($e) { $targets += $e }
    }
    $done = @{}
    foreach ($t in $targets) {
        if ($done.ContainsKey($t.InterfaceIndex)) { continue }
        $done[$t.InterfaceIndex] = $true
        try {
            Set-DnsClientServerAddress -InterfaceIndex $t.InterfaceIndex -ResetServerAddresses -ErrorAction Stop
            Set-DnsClientServerAddress -InterfaceIndex $t.InterfaceIndex -ServerAddresses @('127.0.0.1') -ErrorAction Stop
            Ok ("if" + $t.InterfaceIndex + " [" + $t.InterfaceAlias + "] -> 127.0.0.1")
        } catch {
            Bad ("if" + $t.InterfaceIndex + " [" + $t.InterfaceAlias + "] " + $_.Exception.Message)
        }
    }
    Clear-DnsClientCache -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    $r = $null
    try { $r = Resolve-DnsName 'www.cloudflare.com' -Type A -DnsOnly -ErrorAction Stop | Where-Object { $_.IPAddress } | Select-Object -First 1 } catch { }
    if ($r -and $r.IPAddress -like '198.18.*') { Ok ('resolver returns fake-ip ' + $r.IPAddress + ' -> DNS is inside Mihomo') }
    elseif ($r) { Warn2 ('resolver returned ' + $r.IPAddress + ' (not fake-ip; tunnel may not be hijacking :53 yet)') }
    else { Bad 'system resolver failed after repoint' }
}

function Set-DnsClientPolicies {
    Step 'L2b  Resolver hardening: LLMNR off, no DoH bypass inside apps'
    $k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'
    if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
    New-ItemProperty -Path $k -Name 'EnableMulticast' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $k -Name 'DisableSmartNameResolution' -Value 1 -PropertyType DWord -Force | Out-Null
    Ok 'LLMNR (EnableMulticast=0) disabled, smart multi-homed name resolution off'
}

# ---------------------------------------------------------------- L3 firewall
function New-HardRule {
    param([string]$Name, [string]$Protocol, [string]$RemotePort, [string[]]$RemoteAddress, [string]$Program = $null, [string]$Group = $null)
    $p = @{
        DisplayName = $Name
        Group       = $(if ($Group) { $Group } else { $script:GroupHard })
        Direction   = 'Outbound'
        Action      = 'Block'
        Profile     = 'Any'
        Protocol    = $Protocol
        RemoteAddress = $RemoteAddress
        Description = 'AgentEgressGuard hardening: egress leak guard (managed)'
        Enabled     = 'True'
    }
    if ($RemotePort) { $p['RemotePort'] = $RemotePort }
    if ($Program) { $p['Program'] = $Program }
    New-NetFirewallRule @p | Out-Null
}

function Set-EgressFirewall {
    Step 'L3  Firewall: plaintext DNS / discovery protocols cannot leave this host'
    Get-NetFirewallRule -Group $script:GroupHard -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Get-NetFirewallRule -Group $script:GroupDns -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    # Every non-loopback IPv4 destination, split into four blocks: a comma-joined
    # string is silently truncated to the first range by the firewall service.
    $nonLoop = @(
        '1.0.0.0-126.255.255.255',
        '128.0.0.0-191.255.255.255',
        '192.0.0.0-223.255.255.255',
        '224.0.0.0-255.255.255.255'
    )
    New-HardRule 'HDN block outbound DNS 53/udp' 'UDP' '53' $nonLoop -Group $script:GroupDns
    New-HardRule 'HDN block outbound DNS 53/tcp' 'TCP' '53' $nonLoop -Group $script:GroupDns
    New-HardRule 'HDN block LLMNR 5355'          'UDP' '5355' $nonLoop
    New-HardRule 'HDN block mDNS 5353'           'UDP' '5353' $nonLoop
    New-HardRule 'HDN block NetBIOS 137/138'     'UDP' '137-138' $nonLoop
    New-HardRule 'HDN block NetBIOS 139'         'TCP' '139'  $nonLoop
    New-HardRule 'HDN block NTP 123'             'UDP' '123'  $nonLoop
    # IPv6 outbound: two halves, same reason as above.
    try {
        New-HardRule 'HDN block IPv6 outbound' 'Any' $null @('::/1', '8000::/1')
        Ok 'IPv6 outbound block rule installed'
    } catch {
        Warn2 ('IPv6 firewall rule not accepted: ' + $_.Exception.Message)
    }
    $n = @(Get-NetFirewallRule -Group $script:GroupHard -ErrorAction SilentlyContinue).Count
    $d = @(Get-NetFirewallRule -Group $script:GroupDns -ErrorAction SilentlyContinue).Count
    Ok ($n.ToString() + ' hardening rules + ' + $d.ToString() + ' DNS rules active')

    # behaviour probe
    Start-Sleep -Milliseconds 400
    $hits = @()
    foreach ($srv in @('8.8.8.8', '223.5.5.5', '192.168.1.1')) {
        $r = $null
        try { $r = Resolve-DnsName 'example.com' -Server $srv -Type A -DnsOnly -ErrorAction Stop } catch { }
        if ($r) { $hits += $srv }
    }
    if ($hits.Count -eq 0) { Ok 'probe: plaintext DNS blocked to 8.8.8.8 / 223.5.5.5 / router' }
    else { Bad ('plaintext DNS still answered by: ' + ($hits -join ',')) }
}

# ---------------------------------------------------------------- L4 IPv6
function Disable-PhysicalIPv6 {
    Step 'L4  IPv6 off on physical NICs + transition tunnels off'
    # every real NIC, including ones that are currently disconnected: a NIC that
    # comes up later must not become a fresh IPv6 egress path.
    $nics = Get-NetAdapter -ErrorAction SilentlyContinue |
        Where-Object { $_.InterfaceDescription -notmatch 'Hyper-V|Loopback|TAP-Windows|Bluetooth|Wintun|Mihomo' }
    foreach ($nic in $nics) {
        try {
            Disable-NetAdapterBinding -Name $nic.Name -ComponentID ms_tcpip6 -ErrorAction Stop
            Ok ('IPv6 binding disabled on ' + $nic.Name + ' (' + $nic.Status + ')')
        } catch {
            Warn2 ('IPv6 binding on ' + $nic.Name + ': ' + $_.Exception.Message)
        }
    }
    foreach ($t in @('teredo', '6to4', 'isatap')) {
        try { & netsh int $t set state disabled | Out-Null; Ok ($t + ' disabled') } catch { Warn2 ($t + ' could not be disabled') }
    }
}

# ---------------------------------------------------------------- L5 browser
function Set-BrowserPolicy {
    Step 'L5  Browser: WebRTC cannot use non-proxied UDP, QUIC off, built-in DoH off'
    $targets = @(
        @{ k = 'HKLM:\SOFTWARE\Policies\Google\Chrome'; n = 'Chrome' },
        @{ k = 'HKLM:\SOFTWARE\Policies\Google\Chrome\Recommended'; n = 'Chrome(recommended)' },
        @{ k = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; n = 'Edge' }
    )
    foreach ($t in $targets) {
        if (-not (Test-Path $t.k)) { New-Item -Path $t.k -Force | Out-Null }
        New-ItemProperty -Path $t.k -Name 'WebRtcIPHandlingPolicy' -Value 'disable_non_proxied_udp' -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $t.k -Name 'QuicAllowed' -Value 0 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -Path $t.k -Name 'BuiltInDnsClientEnabled' -Value 0 -PropertyType DWord -Force | Out-Null
        Ok ($t.n + ': WebRTC=disable_non_proxied_udp, QUIC=off, builtin DoH=off')
    }
}

# ---------------------------------------------------------------- L6 trip
function Set-Trip([bool]$on) {
    if ($on) {
        Step 'L6  Trip: fail-closed, every outbound except loopback blocked'
        Get-NetFirewallRule -Group $script:GroupTrip -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        New-NetFirewallRule -DisplayName 'TRIP block all outbound' -Group $script:GroupTrip -Direction Outbound `
            -Action Block -Profile Any -Protocol Any `
            -RemoteAddress @('1.0.0.0-126.255.255.255', '128.0.0.0-191.255.255.255', '192.0.0.0-223.255.255.255', '224.0.0.0-255.255.255.255', '::/1', '8000::/1') `
            -Description 'AgentEgressGuard hardening: kill switch trip (managed)' -Enabled True | Out-Null
        Ok 'trip armed'
    } else {
        Step 'L6  Trip released'
        Get-NetFirewallRule -Group $script:GroupTrip -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        Ok 'trip rules removed'
    }
}

# ---------------------------------------------------------------- dns config file
function Improve-DnsConfigFile {
    Step 'L2c  dns_config.yaml: proxy-server-nameserver no longer a CN resolver'
    if (-not (Test-Path $script:DnsYaml)) { Warn2 'dns_config.yaml missing, skipped'; return }
    $raw = Get-Content $script:DnsYaml -Raw -Encoding UTF8
    $old = @"
  proxy-server-nameserver:
  - https://doh.pub/dns-query
  - https://dns.alidns.com/dns-query
  - tls://223.5.5.5
"@
    $new = @"
  proxy-server-nameserver:
  - https://1.1.1.1/dns-query
  - https://8.8.8.8/dns-query
  - https://dns.google/dns-query
"@
    if ($raw.Contains($old)) {
        $raw = $raw.Replace($old, $new)
        [IO.File]::WriteAllText($script:DnsYaml, $raw, (New-Object Text.UTF8Encoding($false)))
        Ok 'proxy-server-nameserver -> overseas DoH (takes effect on next Verge config reload)'
    } elseif ($raw -match 'proxy-server-nameserver') {
        Warn2 'proxy-server-nameserver block differs from expectation, left untouched'
    } else {
        Ok 'no proxy-server-nameserver block, nothing to change'
    }
}

# ---------------------------------------------------------------- auto rollback
function Register-AutoRollback {
    if ($SkipAutoRollback) { Warn2 'auto-rollback task skipped by flag'; return }
    $when = (Get-Date).AddMinutes($AutoRollbackMinutes)
    $tn = 'AEG-Harden-AutoRollback'
    $cmd = Join-Path $Root 'harden-rollback.cmd'
    $cmdLine = 'powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '" -Action Rollback -Root "' + $Root + '"'
    [IO.File]::WriteAllLines($cmd, @('@echo off', $cmdLine), (New-Object Text.UTF8Encoding($false)))
    try {
        Unregister-ScheduledTask -TaskName $tn -Confirm:$false -ErrorAction SilentlyContinue
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
            -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '" -Action Rollback -Root "' + $Root + '"')
        $trigger = New-ScheduledTaskTrigger -Once -At $when
        $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
        Register-ScheduledTask -TaskName $tn -Action $action -Trigger $trigger -Principal $principal `
            -Description 'AgentEgressGuard hardening: one-shot safety rollback' -Force | Out-Null
        Ok ('auto-rollback armed for ' + $when.ToString('HH:mm:ss') + ' (remove with Unregister-ScheduledTask -TaskName ' + $tn + ')')
    } catch {
        Warn2 ('auto-rollback task failed: ' + $_.Exception.Message)
    }
}

function Remove-AutoRollback {
    Unregister-ScheduledTask -TaskName 'AEG-Harden-AutoRollback' -Confirm:$false -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- verify
function Invoke-Verify {
    Step 'VERIFY'
    $fails = 0
    $c = Get-ClashCfg
    if (-not $c) { Bad 'Mihomo API unreachable over named pipe'; $fails++; return }
    Say ('  mode           : ' + $c.mode)
    Say ('  mixed-port     : ' + $c.'mixed-port')
    Say ('  tun.enable     : ' + $c.tun.enable)
    Say ('  tun.stack      : ' + $c.tun.stack)
    Say ('  strict-route   : ' + $c.tun.'strict-route')
    Say ('  dns-hijack     : ' + (@($c.tun.'dns-hijack') -join ','))
    Say ('  ipv6 (clash)   : ' + $c.ipv6)

    if ($c.tun.enable -ne $true) { Bad 'TUN not enabled'; $fails++ } else { Ok 'TUN enabled' }
    if (@($c.tun.'dns-hijack') -match 'any:53') { Ok 'DNS hijack covers any:53' } else { Bad 'dns-hijack missing any:53' ; $fails++ }

    $alias = Get-TunAlias
    if ($alias) { Ok ('TUN adapter: ' + $alias) } else { Bad 'no TUN adapter'; $fails++ }

    # Mihomo does not install 0.0.0.0/0 on the TUN; it installs covering halves
    # (0.0.0.0/2, 64.0.0.0/3, 96.0.0.0/4 ... 128.0.0.0/1) with holes punched for
    # route-exclude-address. So ask "does a half of the space point at the TUN".
    $tunRoutes = @()
    if ($alias) { $tunRoutes = @(Get-NetRoute -InterfaceAlias $alias -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -notlike '198.18.*' -and $_.DestinationPrefix -notlike 'fe80*' -and $_.DestinationPrefix -notlike 'ff00*' -and $_.DestinationPrefix -ne '224.0.0.0/4' -and $_.DestinationPrefix -ne '255.255.255.255/32' }) }
    $coversLow = $tunRoutes | Where-Object { $_.DestinationPrefix -in @('0.0.0.0/1', '0.0.0.0/2', '0.0.0.0/3', '0.0.0.0/4', '0.0.0.0/5') }
    $coversHigh = $tunRoutes | Where-Object { $_.DestinationPrefix -in @('128.0.0.0/1', '128.0.0.0/2', '192.0.0.0/3') }
    if ($coversLow -and $coversHigh) { Ok ('public IPv4 space routed into TUN (' + $tunRoutes.Count + ' routes)') }
    else { Bad ('TUN route coverage incomplete: low=' + [bool]$coversLow + ' high=' + [bool]$coversHigh); $fails++ }

    $six = Get-NetRoute -DestinationPrefix '::/0' -ErrorAction SilentlyContinue
    if ($six) { Warn2 ('IPv6 default route still present: ' + (@($six.InterfaceAlias) -join ',')) } else { Ok 'no IPv6 default route' }

    # with TUN up and dns-hijack any:53 the system resolver may stay on the router:
    # the tunnel catches the query. Accept either 127.0.0.1 or a LAN resolver here,
    # and prove the answer is a fake-ip instead.
    $dns = Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -eq '以太网' }
    Say ('  system DNS      : ' + (@($dns.ServerAddresses) -join ','))

    try {
        $r = Resolve-DnsName 'www.cloudflare.com' -Type A -DnsOnly -ErrorAction Stop | Where-Object { $_.IPAddress } | Select-Object -First 1
        if ($r.IPAddress -like '198.18.*') { Ok ('resolver -> fake-ip ' + $r.IPAddress) } else { Warn2 ('resolver -> ' + $r.IPAddress) }
    } catch { Bad 'resolver query failed'; $fails++ }

    $plain = $null
    try { $plain = Resolve-DnsName 'example.com' -Server 8.8.8.8 -DnsOnly -ErrorAction Stop } catch { }
    if ($plain) { Bad 'plaintext DNS to 8.8.8.8 leaked'; $fails++ } else { Ok 'plaintext DNS (8.8.8.8) blocked' }

    $plain2 = $null
    try { $plain2 = Resolve-DnsName 'example.com' -Server 192.168.1.1 -DnsOnly -ErrorAction Stop } catch { }
    if ($plain2) { Bad 'plaintext DNS to LAN router leaked'; $fails++ } else { Ok 'plaintext DNS to LAN router blocked' }

    $realNics = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -notmatch 'Hyper-V|Loopback|TAP-Windows|Bluetooth|Wintun|Mihomo' } | ForEach-Object Name)
    $nicv6 = Get-NetAdapterBinding -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -and ($realNics -contains $_.Name) }
    if ($nicv6) { Warn2 ('IPv6 binding still on: ' + (@($nicv6.Name) -join ',')) } else { Ok 'IPv6 binding off on all real NICs' }

    Say ''
    Say '  chain audit (last connections):'
    try {
        $conns = (Invoke-Clash 'GET' '/connections' '' 4000 | ConvertFrom-Json).connections
        if ($conns) {
            $direct = @($conns | Where-Object { (@($_.chains) -contains 'DIRECT') })
            Say ('    total=' + @($conns).Count + '  DIRECT=' + $direct.Count)
            if ($direct.Count -gt 0) {
                $direct | Select-Object -First 5 | ForEach-Object {
                    Say ('      DIRECT: ' + $_.metadata.host + ':' + $_.metadata.destinationPort + ' <- ' + $_.metadata.process)
                }
            }
        } else { Say '    no active connections sampled' }
    } catch { Say '    chain audit skipped' }

    Say ''
    if ($fails -eq 0) { Ok 'HARDENING VERIFIED (0 hard failures)' } else { Bad ($fails.ToString() + ' hard failure(s)') }
    $fails
}

# ---------------------------------------------------------------- rollback
function Invoke-Rollback {
    Step 'ROLLBACK'
    $ptr = Join-Path $Root 'harden-backup\LATEST.txt'
    if (-not (Test-Path $ptr)) { Bad 'no backup pointer found'; return }
    $dir = (Get-Content $ptr -Raw).Trim()
    if (-not (Test-Path $dir)) { Bad ('backup dir missing: ' + $dir); return }
    Say ('  using ' + $dir)

    # clash
    try {
        $cj = Join-Path $dir 'clash.json'
        if (Test-Path $cj) {
            $old = Get-Content $cj -Raw | ConvertFrom-Json
            if ($old.mode) { [void](Invoke-Clash 'PATCH' '/configs' ('{"mode":"' + $old.mode + '"}') 4000) }
            if ($old.tunEnable -eq $false) { [void](Invoke-Clash 'PATCH' '/configs' '{"tun":{"enable":false}}' 6000) }
            Ok ('clash mode -> ' + $old.mode + ', tun -> ' + $old.tunEnable)
        }
    } catch { Warn2 ('clash restore: ' + $_.Exception.Message) }

    foreach ($p in @(@{ src = 'verge.yaml'; dst = $script:VergeYaml }, @{ src = 'dns_config.yaml'; dst = $script:DnsYaml })) {
        $s = Join-Path $dir $p.src
        if (Test-Path $s) { Copy-Item $s $p.dst -Force; Ok ($p.src + ' restored') }
    }

    # dns
    $dj = Join-Path $dir 'dns.json'
    if (Test-Path $dj) {
        $recs = Get-Content $dj -Raw | ConvertFrom-Json
        foreach ($r in $recs) {
            try {
                if ($r.family -eq 'IPv4') {
                    if (@($r.servers).Count -gt 0) { Set-DnsClientServerAddress -InterfaceIndex $r.ifIndex -ServerAddresses @($r.servers) -ErrorAction Stop }
                    else { Set-DnsClientServerAddress -InterfaceIndex $r.ifIndex -ResetServerAddresses -ErrorAction Stop }
                } elseif ($r.family -eq 'IPv6' -and @($r.servers).Count -gt 0) {
                    Set-DnsClientServerAddress -InterfaceIndex $r.ifIndex -ServerAddresses @($r.servers) -ErrorAction Stop
                }
            } catch { }
        }
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        Ok 'interface DNS restored'
    }

    # wininet
    $wj = Join-Path $dir 'wininet.json'
    if (Test-Path $wj) {
        $w = Get-Content $wj -Raw | ConvertFrom-Json
        $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        Set-ItemProperty $k -Name ProxyEnable -Value ([int]$w.ProxyEnable)
        if ($w.ProxyServer) { Set-ItemProperty $k -Name ProxyServer -Value $w.ProxyServer }
        if ($w.ProxyOverride) { Set-ItemProperty $k -Name ProxyOverride -Value $w.ProxyOverride }
        Ok 'WinINET proxy restored'
    }

    # ipv6 binding
    $bj = Join-Path $dir 'ipv6binding.json'
    if (Test-Path $bj) {
        foreach ($b in (Get-Content $bj -Raw | ConvertFrom-Json)) {
            try {
                if ($b.enabled) { Enable-NetAdapterBinding -Name $b.name -ComponentID ms_tcpip6 -ErrorAction Stop }
                else { Disable-NetAdapterBinding -Name $b.name -ComponentID ms_tcpip6 -ErrorAction Stop }
            } catch { }
        }
        Ok 'IPv6 binding restored'
    }
    foreach ($t in @('teredo', '6to4', 'isatap')) { & netsh int $t set state default 2>$null | Out-Null }

    # firewall: drop our groups (they did not exist before in a hardened form)
    Get-NetFirewallRule -Group $script:GroupHard -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Get-NetFirewallRule -Group $script:GroupTrip -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Ok 'hardening firewall groups removed'

    # registry policies: delete the values we added
    $del = @(
        @{ k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'; v = @('EnableMulticast', 'DisableSmartNameResolution') },
        @{ k = 'HKLM:\SOFTWARE\Policies\Google\Chrome'; v = @('WebRtcIPHandlingPolicy', 'QuicAllowed', 'BuiltInDnsClientEnabled') },
        @{ k = 'HKLM:\SOFTWARE\Policies\Google\Chrome\Recommended'; v = @('WebRtcIPHandlingPolicy', 'QuicAllowed', 'BuiltInDnsClientEnabled') },
        @{ k = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; v = @('WebRtcIPHandlingPolicy', 'QuicAllowed', 'BuiltInDnsClientEnabled') }
    )
    foreach ($d in $del) {
        if (Test-Path $d.k) {
            foreach ($v in $d.v) { Remove-ItemProperty -Path $d.k -Name $v -ErrorAction SilentlyContinue }
        }
    }
    Ok 'browser/DNS policy values removed'

    Remove-AutoRollback
    Ok 'rollback complete'
}

# ---------------------------------------------------------------- status
function Show-Status {
    Step 'STATUS'
    $c = Get-ClashCfg
    if ($c) {
        Say ('  clash mode      : ' + $c.mode)
        Say ('  tun.enable      : ' + $c.tun.enable + '   stack=' + $c.tun.stack + '   strict-route=' + $c.tun.'strict-route')
        Say ('  dns-hijack      : ' + (@($c.tun.'dns-hijack') -join ','))
        Say ('  ipv6            : ' + $c.ipv6)
    } else { Bad '  mihomo pipe unreachable' }
    Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object {
        $b = Get-NetAdapterBinding -Name $_.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
        Say ('  nic ' + $_.Name + ' (' + $_.Status + ') ipv6=' + $(if ($b) { $b.Enabled } else { 'n/a' }))
    }
    Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.ServerAddresses.Count -gt 0 } | ForEach-Object {
        Say ('  dns if' + $_.InterfaceIndex + ' ' + $_.InterfaceAlias + ' -> ' + ($_.ServerAddresses -join ','))
    }
    Say ('  harden rules    : ' + @(Get-NetFirewallRule -Group $script:GroupHard -ErrorAction SilentlyContinue).Count)
    Say ('  trip rules      : ' + @(Get-NetFirewallRule -Group $script:GroupTrip -ErrorAction SilentlyContinue).Count)
    Say ('  wininet proxy   : ' + (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings').ProxyEnable)
    Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | ForEach-Object {
        Say ('  default route   : ' + $_.InterfaceAlias + ' -> ' + $_.NextHop)
    }
}

# ---------------------------------------------------------------- apply
function Invoke-Apply {
    Say '=== Egress IP / DNS hardening ===' 'Cyan'
    Say ('host: ' + $env:COMPUTERNAME + '   time: ' + (Get-Date).ToString('s'))
    $dir = New-Backup
    Register-AutoRollback
    Disable-PhysicalIPv6
    Enable-Tun
    Set-ClashMode
    # TUN + dns-hijack any:53 already pulls every resolver query into Mihomo, so
    # repointing the system resolver to 127.0.0.1 only adds a way to lose DNS.
    # Keep the router resolver and let the tunnel intercept it (opt in with -SystemDns).
    if ($SystemDns) { Set-SystemDns }
    else { Step 'L2  system resolver left as-is (TUN hijacks :53; use -SystemDns to force 127.0.0.1)' }
    Set-DnsClientPolicies
    Set-EgressFirewall
    Set-BrowserPolicy
    Improve-DnsConfigFile
    if ($EnableSystemProxy) {
        Step 'L5b  WinINET system proxy'
        $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        $port = 7897
        $c = Get-ClashCfg; if ($c -and $c.'mixed-port') { $port = $c.'mixed-port' }
        Set-ItemProperty $k -Name ProxyEnable -Value 1
        Set-ItemProperty $k -Name ProxyServer -Value ('127.0.0.1:' + $port)
        Ok ('system proxy -> 127.0.0.1:' + $port)
    }
    Say ''
    [void](Invoke-Verify)
    Say ''
    Say ('Backup: ' + $dir) 'DarkGray'
    Say 'Accept the result, then run:  schtasks /Delete /TN AEG-Harden-AutoRollback /F' 'DarkGray'
}

switch ($Action) {
    'Apply'    { Invoke-Apply }
    'Verify'   { [void](Invoke-Verify) }
    'Status'   { Show-Status }
    'Rollback' { Invoke-Rollback }
    'Trip'     { Set-Trip $true }
    'Untrip'   { Set-Trip $false }
}
