$ErrorActionPreference = 'Continue'
Write-Host '=== FULL RESTORE ===' -ForegroundColor Cyan

# 1. firewall groups
foreach ($g in @('AgentEgressGuard-Hardening', 'AgentEgressGuard-Hardening-DNS', 'AgentEgressGuard-Hardening-Trip')) {
    $r = Get-NetFirewallRule -Group $g -ErrorAction SilentlyContinue
    if ($r) { $r | Remove-NetFirewallRule -ErrorAction SilentlyContinue; Write-Host ("removed firewall group: " + $g) }
    else { Write-Host ("no rules in: " + $g) }
}

# 2. IPv6 binding back on every real NIC
$nics = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -notmatch 'Hyper-V|Loopback|TAP-Windows|Bluetooth|Wintun|Mihomo' }
foreach ($nic in $nics) {
    try { Enable-NetAdapterBinding -Name $nic.Name -ComponentID ms_tcpip6 -ErrorAction Stop; Write-Host ("ipv6 back on: " + $nic.Name) } catch { Write-Host ("ipv6 skip " + $nic.Name) }
}

# 3. transition tunnels back to default
foreach ($t in @('teredo', '6to4', 'isatap')) { & netsh int $t set state default | Out-Null }

# 4. registry policies we added
$del = @(
    @{ k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'; v = @('EnableMulticast', 'DisableSmartNameResolution') },
    @{ k = 'HKLM:\SOFTWARE\Policies\Google\Chrome'; v = @('WebRtcIPHandlingPolicy', 'QuicAllowed', 'BuiltInDnsClientEnabled') },
    @{ k = 'HKLM:\SOFTWARE\Policies\Google\Chrome\Recommended'; v = @('WebRtcIPHandlingPolicy', 'QuicAllowed', 'BuiltInDnsClientEnabled') },
    @{ k = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; v = @('WebRtcIPHandlingPolicy', 'QuicAllowed', 'BuiltInDnsClientEnabled') }
)
foreach ($d in $del) {
    if (Test-Path $d.k) { foreach ($v in $d.v) { Remove-ItemProperty -Path $d.k -Name $v -ErrorAction SilentlyContinue } }
}
Write-Host 'registry policies removed'

# 5. verge.yaml flags back to false
$vy = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\verge.yaml'
if (Test-Path $vy) {
    $t = [IO.File]::ReadAllText($vy, [Text.Encoding]::UTF8)
    $t = $t -replace 'enable_tun_mode:\s*true', 'enable_tun_mode: false'
    $t = $t -replace 'enable_external_controller:\s*true', 'enable_external_controller: false'
    [IO.File]::WriteAllText($vy, $t, (New-Object Text.UTF8Encoding($false)))
    Write-Host 'verge.yaml: enable_tun_mode=false, external_controller=false'
}

# 6. dns_config.yaml from newest backup
$bk = Join-Path $env:LOCALAPPDATA 'AgentEgressGuard\harden-backup'
$newest = Get-ChildItem -Path $bk -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
if ($newest) {
    $src = Join-Path $newest.FullName 'dns_config.yaml'
    if (Test-Path $src) {
        Copy-Item $src (Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\dns_config.yaml') -Force
        Write-Host ('dns_config.yaml restored from ' + $newest.Name)
    }
    $vsrc = Join-Path $newest.FullName 'verge.yaml'
    if (Test-Path $vsrc) {
        # keep only the two flags from the backup, not the whole file
        $lines = [IO.File]::ReadAllLines($vsrc, [Text.Encoding]::UTF8) | Where-Object { $_ -match '^\s*enable_tun_mode:|^\s*enable_external_controller:' }
        Write-Host ('backup verge flags were: ' + ($lines -join ' ; '))
    }
}

# 7. system DNS back to DHCP
foreach ($alias in @('以太网', 'WLAN')) {
    $if = Get-NetAdapter -Name $alias -ErrorAction SilentlyContinue
    if ($if) {
        Set-DnsClientServerAddress -InterfaceIndex $if.ifIndex -ResetServerAddresses -ErrorAction SilentlyContinue
        Write-Host ('dns -> dhcp on ' + $alias)
    }
}
Clear-DnsClientCache -ErrorAction SilentlyContinue

# 8. scheduled tasks
Unregister-ScheduledTask -TaskName 'AEG-Harden-AutoRollback' -Confirm:$false -ErrorAction SilentlyContinue
Write-Host 'scheduled task removed (if any)'

# 9. tunnel off + dhcp renew
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'EgressHardening.ps1'), [ref]$null, [ref]$null)
$fns = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)
foreach ($name in @('Get-ClashPipeInfo', 'Invoke-Clash')) {
    $d = $fns | Where-Object { $_.Name -eq $name } | Select-Object -First 1
    if ($d) { . ([scriptblock]::Create($d.Extent.Text)) }
}
[void](Invoke-Clash 'PATCH' '/configs' '{"tun":{"enable":false}}' 6000)

$e = Get-NetAdapter -Name '以太网' -ErrorAction SilentlyContinue
if ($e) { & ipconfig /renew '以太网' | Out-Null }
Start-Sleep -Seconds 5

Write-Host ''
Write-Host '=== RESULT ===' -ForegroundColor Cyan
Get-PnpDevice -Class Net | Where-Object { $_.FriendlyName -match 'Realtek' } | Select-Object FriendlyName, Status, Problem | Format-Table -AutoSize
Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | Select-Object Name, Status, LinkSpeed | Format-Table -AutoSize
Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -in @('以太网', 'WLAN') } | Select-Object InterfaceAlias, IPAddress, PrefixLength | Format-Table -AutoSize
Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Select-Object InterfaceAlias, NextHop | Format-Table -AutoSize
Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.ServerAddresses.Count -gt 0 } | Select-Object InterfaceAlias, ServerAddresses | Format-Table -AutoSize
Write-Host '=== resolve ==='
foreach ($h in @('www.baidu.com', 'www.cloudflare.com')) {
    try { $r = (Resolve-DnsName $h -Type A -DnsOnly -ErrorAction Stop | Where-Object IPAddress | Select-Object -First 1).IPAddress; Write-Host ($h + ' => ' + $r) } catch { Write-Host ($h + ' => FAIL') }
}
Write-Host '=== egress ==='
$tr = curl.exe --noproxy '*' -s --max-time 12 https://www.cloudflare.com/cdn-cgi/trace
($tr | Select-String -Pattern '^(ip|loc)=') -join ' | '
