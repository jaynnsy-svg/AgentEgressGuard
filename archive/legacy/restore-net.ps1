$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $PSCommandPath
$src = Join-Path $here 'EgressHardening.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
$fns = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)
foreach ($name in @('Get-ClashPipeInfo', 'Invoke-Clash', 'Get-ClashCfg')) {
    $d = $fns | Where-Object { $_.Name -eq $name } | Select-Object -First 1
    if ($d) { . ([scriptblock]::Create($d.Extent.Text)) }
}
[void](Invoke-Clash 'PATCH' '/configs' '{"tun":{"enable":false}}' 6000)
Start-Sleep -Seconds 4

Write-Host '=== adapters ==='
Get-NetAdapter | Where-Object { $_.Name -match 'Mihomo' } | Select-Object Name, Status | Format-Table -AutoSize
Write-Host '=== routes ==='
Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Select-Object InterfaceAlias, NextHop | Format-Table -AutoSize
Write-Host '=== dns ==='
Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.ServerAddresses.Count -gt 0 } | Select-Object InterfaceAlias, ServerAddresses | Format-Table -AutoSize
Write-Host '=== egress ==='
$t = curl.exe --noproxy '*' -s --max-time 12 https://www.cloudflare.com/cdn-cgi/trace
($t | Select-String -Pattern '^(ip|loc)=') -join ' | '
Write-Host '=== resolve ==='
try { (Resolve-DnsName www.baidu.com -Type A -DnsOnly -ErrorAction Stop | Where-Object IPAddress | Select-Object -First 1).IPAddress } catch { 'RESOLVE FAIL' }
