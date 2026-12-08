throw 'AEG-ARCHIVED-ABORT: EgressDaemon.ps1 已归档停用，禁止在生产环境运行（请使用 Guard.Core.ps1 / ClashForce.ps1）。'
#Requires -Version 5.1
<#
    EgressDaemon.ps1  --  watchdog for the hardened egress stack.

    Policy: tighten only while the tunnel is actually up. If the tunnel is down,
    relax the DNS block so the machine keeps resolving names (fail-open), because
    a broken resolver is worse than a leak the user cannot see. The daemon also
    writes a state file the tray / user can read.

    Run once per minute from a scheduled task:
        powershell -NoProfile -ExecutionPolicy Bypass -File EgressDaemon.ps1 -Once
#>
[CmdletBinding()]
param(
    [switch]$Once,
    [int]$IntervalSeconds = 30,
    [string]$Root = (Join-Path $env:LOCALAPPDATA 'AgentEgressGuard')
)

$ErrorActionPreference = 'Continue'
$GroupDns = 'AgentEgressGuard-Hardening-DNS'
$GroupHard = 'AgentEgressGuard-Hardening'
$logFile = Join-Path $Root 'egress-hardening.log'
$stateFile = Join-Path $Root 'egress-hardening.state.json'
$VergeDir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'

if (-not (Test-Path $Root)) { New-Item -ItemType Directory -Force -Path $Root | Out-Null }

function Log([string]$msg) {
    $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $msg
    Add-Content -Path $logFile -Value $line -Encoding UTF8
    Write-Host $line
}

function Get-ClashPipeInfo {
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

function Invoke-Clash([string]$method, [string]$path, [string]$json, [int]$timeoutMs = 3000) {
    $pci = Get-ClashPipeInfo
    $crlf = [string][char]13 + [string][char]10
    $p = $null; $ms = $null
    try {
        $p = [IO.Pipes.NamedPipeClientStream]::new('.', $pci.pipe, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::Asynchronous)
        $p.Connect(1200)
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

function Get-TunUp {
    $c = Get-ClashCfgSafe
    $dev = 'Mihomo'
    if ($c -and $c.tun -and $c.tun.device) { $dev = $c.tun.device }
    $a = Get-NetAdapter -ErrorAction SilentlyContinue |
        Where-Object { ($_.Name -eq $dev -or $_.InterfaceDescription -match 'wintun|Mihomo') -and $_.Status -eq 'Up' } |
        Select-Object -First 1
    $cfgOn = ($c -and $c.tun -and $c.tun.enable -eq $true)
    [pscustomobject]@{ adapter = ($a -ne $null); configOn = [bool]$cfgOn; alias = $(if ($a) { $a.Name } else { $null }) }
}

function Get-ClashCfgSafe {
    $r = Invoke-Clash 'GET' '/configs' '' 3000
    if ($r) { try { return ($r | ConvertFrom-Json) } catch { return $null } }
    return $null
}

function Set-DnsRuleState([bool]$enabled) {
    $rules = Get-NetFirewallRule -Group $GroupDns -ErrorAction SilentlyContinue
    if (-not $rules) { return $false }
    $changed = $false
    foreach ($r in $rules) {
        $want = $(if ($enabled) { 'True' } else { 'False' })
        if ([string]$r.Enabled -ne $want) {
            Set-NetFirewallRule -Name $r.Name -Enabled $want -ErrorAction SilentlyContinue
            $changed = $true
        }
    }
    $changed
}

function Get-DnsRuleState {
    $rules = @(Get-NetFirewallRule -Group $GroupDns -ErrorAction SilentlyContinue)
    if ($rules.Count -eq 0) { return 'missing' }
    $on = @($rules | Where-Object { [string]$_.Enabled -eq 'True' }).Count
    if ($on -eq $rules.Count) { 'enabled' } elseif ($on -eq 0) { 'disabled' } else { 'partial' }
}

function Get-LanGateway {
    $r = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
        Where-Object { $_.NextHop -notin @('0.0.0.0', '::') } | Sort-Object RouteMetric | Select-Object -First 1
    if ($r) { $r.NextHop } else { $null }
}

function Get-PhysicalDnsState {
    $out = @()
    Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
        $_.ServerAddresses.Count -gt 0 -and $_.InterfaceAlias -notmatch 'Loopback|vEthernet|Mihomo'
    } | ForEach-Object { $out += [pscustomobject]@{ ifIndex = $_.InterfaceIndex; alias = $_.InterfaceAlias; servers = @($_.ServerAddresses) } }
    $out
}

function Invoke-Tick {
    $tun = Get-TunUp
    $healthy = ($tun.adapter -and $tun.configOn)
    $dnsState = Get-DnsRuleState
    $actions = @()

    if ($healthy) {
        if ($dnsState -ne 'enabled') {
            [void](Set-DnsRuleState $true)
            $actions += 'dns-block:on'
        }
        $cfg = Get-ClashCfgSafe
        if ($cfg -and $cfg.mode -eq 'direct') {
            [void](Invoke-Clash 'PATCH' '/configs' '{"mode":"rule"}' 3000)
            $actions += 'mode:rule(was direct)'
        }
    } else {
        # tunnel down: keep the machine usable
        if ($dnsState -eq 'enabled') {
            [void](Set-DnsRuleState $false)
            $actions += 'dns-block:off(fail-open)'
        }
        # if something left the resolver on a fake-ip-only target, put the router back
        $gw = Get-LanGateway
        foreach ($d in (Get-PhysicalDnsState)) {
            if (($d.servers -contains '127.0.0.1') -and $gw) {
                try {
                    Set-DnsClientServerAddress -InterfaceIndex $d.ifIndex -ServerAddresses @($gw) -ErrorAction Stop
                    $actions += ('dns-restore:' + $d.alias + '->' + $gw)
                } catch { }
            }
        }
        # try to self-heal the tunnel
        $cfg = Get-ClashCfgSafe
        if ($cfg -and -not $tun.configOn) {
            [void](Invoke-Clash 'PATCH' '/configs' '{"tun":{"enable":true}}' 6000)
            $actions += 'tun:re-enable-attempt'
        }
    }

    $state = [pscustomobject]@{
        time        = (Get-Date).ToString('o')
        tunUp       = $healthy
        tunAdapter  = $tun.alias
        tunConfigOn = $tun.configOn
        dnsBlock    = (Get-DnsRuleState)
        clashMode   = $((Get-ClashCfgSafe).mode)
        systemDns   = @(Get-PhysicalDnsState | ForEach-Object { $_.alias + '=' + ($_.servers -join ',') })
        actions     = $actions
    }
    $state | ConvertTo-Json -Depth 5 | Set-Content -Path $stateFile -Encoding UTF8

    if ($actions.Count -gt 0) { Log ('actions: ' + ($actions -join ' | ')) }
    return $state
}

if ($Once) {
    $s = Invoke-Tick
    if (@($s.actions).Count -gt 0) { $s | ConvertTo-Json -Depth 5 }
    exit 0
}

Log 'daemon started'
while ($true) {
    try { [void](Invoke-Tick) } catch { Log ('tick error: ' + $_.Exception.Message) }
    Start-Sleep -Seconds $IntervalSeconds
}
