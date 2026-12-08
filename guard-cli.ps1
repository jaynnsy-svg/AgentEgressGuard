<#
  guard-cli.ps1 — AgentEgressGuard 命令行外壳（GUI 的等价入口）
  -Action Status | Apply | Clear | Watch | Test | Check | Audit | Untrip
#>
param(
  [ValidateSet('Status','Apply','Clear','Watch','Test','Check','Audit','Untrip')][string]$Action = 'Status',
  [switch]$Kill,
  [switch]$Scheduled
)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Guard.Core.ps1')
if ($Scheduled) {
  if ($Action -ne 'Watch' -or $Kill) { throw 'Scheduled requires -Action Watch without -Kill' }
  if (Test-Path -LiteralPath (Get-WatchPauseFile)) { exit 0 }
  try { Start-GuardWatch -Scheduled }
  catch {
    Write-Error -ErrorRecord $_ -ErrorAction Continue
    exit 1
  }
  exit 1
}
$cfg = Load-Config
if ($Kill) { $cfg.kill = $true }

switch ($Action) {
  'Test' {
    $r = Load-CnRanges
    'CN 网段: ' + $r.Count
    foreach ($ip in @('114.114.114.114','223.5.5.5','8.8.8.8','1.1.1.1','154.85.18.218','142.250.76.10')) {
      '{0,-16} CN={1}' -f $ip, (Test-CnIp $ip $r)
    }
  }
  'Status' {
    $fw = Get-FirewallHealth
    $nics = @(Get-NonTunInterfaceAliases)
    $st = Load-GuardState
    '模式: ' + $cfg.mode + '  Clash守护: ' + $cfg.clashGuard + '  代理端口: ' + $cfg.proxyPort + '  间隔: ' + $cfg.intervalMs + 'ms  杀进程: ' + $cfg.kill
    '规则数: ' + (Get-RuleCount) + ' (熔断规则: ' + (Get-TripRuleCount) + ')'
    '防火墙: ' + $fw.summary + ' (ok=' + $fw.ok + ')'
    '锁定网卡: ' + ($nics -join ', ')
    if ($st) {
      '守护状态: tripped=' + $st.tripped + ' clashMode=' + $st.clashMode + ' rulesPresent=' + $st.rulesPresent + ' tunActive=' + $st.tunActive + ($(if ($st.tripReason) { ' reason=' + $st.tripReason } else { '' }))
    }
    '受管应用:'
    foreach ($a in $cfg.apps) {
      $p = Resolve-AppPath $a
      $grp = if ($a.PSObject.Properties['group'] -and $a.group) { $a.group } else { 'Auto' }
      '  [{0}] {1,-16} {2,-20} [{3,-9}] {4}' -f $(if ($a.enabled) { 'on' } else { 'off' }), $a.name, $a.process, $grp, $(if ($p) { $p } else { '(未解析)' })
    }
    '实时连接:'
    $conns = @(Get-TargetConns @($cfg.apps | Where-Object enabled))
    if ($conns.Count -eq 0) { '  (无)' }
    foreach ($c in ($conns | Select-Object -First 30)) {
      $tag = if (Test-Loopback $c.RemoteAddress) { 'PROXY' } elseif (Test-FakeIp $c.RemoteAddress) { 'TUN' } else { 'DIRECT' }
      '  {0,-12} {1,-20}:{2,-6} {3}' -f $c.State, $c.RemoteAddress, $c.RemotePort, $tag
    }
  }
  'Apply'  { $m = Install-Rules $cfg; '已应用程序: ' + ($m -join ', ') + '；规则数 ' + (Get-RuleCount) }
  'Clear'  { Clear-Rules; '已清除，规则数 ' + (Get-RuleCount) }
  'Untrip' { Disable-KillSwitchTrip; '已解除熔断，剩余规则数 ' + (Get-RuleCount) }
  'Check'  {
    $i = Get-EgressInfo $cfg.proxyPort
    '直连出口: ' + $i.direct
    '代理出口: ' + $i.proxy
  }
  'Audit'  {
    $bad = Invoke-Audit -Fix
    '越界规则: ' + @($bad).Count + ' 条（已清除）'
    foreach ($b in $bad) { '  ' + $b.DisplayName }
    '剩余规则: ' + (Get-RuleCount)
  }
  'Watch'  { Start-GuardWatch $cfg }
}
