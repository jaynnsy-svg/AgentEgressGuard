#Requires -PSEdition Desktop
$ErrorActionPreference = 'Stop'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('aeg-batch1-' + [guid]::NewGuid().ToString('N'))
$originalLocal = $env:LOCALAPPDATA
$originalAppData = $env:APPDATA

function Assert($ok, $why) { if (-not $ok) { throw $why } }
function Must-Fail($action, $pattern) {
  try { & $action | Out-Null } catch {
    if ($_.Exception.Message -match $pattern) { return }
    throw "Unexpected error: $($_.Exception.Message) (expected: $pattern)"
  }
  throw "Expected failure matching: $pattern"
}

try {
  New-Item -ItemType Directory -Path $fixture -Force | Out-Null
  $env:LOCALAPPDATA = $fixture
  $env:APPDATA = $fixture

  # 1. PS 5.1 parser + WPF XAML DataGridRow/Cell selected foreground check
  Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
  foreach ($f in 'Guard.Core.ps1', 'Guard.Panel.ps1', 'AgentEgressGuard.Gui.ps1', 'ClashForce.ps1', 'guard-cli.ps1') {
    $err = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $f), [ref]$null, [ref]$err)
    Assert (-not $err -or $err.Count -eq 0) "$f syntax error: $($err[0].Message)"
    if ($f -eq 'AgentEgressGuard.Gui.ps1') {
      $xml = $ast.Find({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$xaml' }, $true)
      . ([scriptblock]::Create($xml.Extent.Text))
      $win = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader ([xml]$xaml)))
      try {
        $rowStyle = $win.Resources[[System.Windows.Controls.DataGridRow]]
        $cellStyle = $win.Resources[[System.Windows.Controls.DataGridCell]]
        Assert ($rowStyle -and $cellStyle) 'DataGridRow/Cell styles missing'
        $rowBg = $rowStyle.Triggers[0].Setters | Where-Object { $_.Property.Name -eq 'Background' } | Select-Object -First 1
        $rowFg = $rowStyle.Triggers[0].Setters | Where-Object { $_.Property.Name -eq 'Foreground' } | Select-Object -First 1
        $cellBg = $cellStyle.Triggers[0].Setters | Where-Object { $_.Property.Name -eq 'Background' } | Select-Object -First 1
        $cellFg = $cellStyle.Triggers[0].Setters | Where-Object { $_.Property.Name -eq 'Foreground' } | Select-Object -First 1
        Assert ($rowBg -and $rowFg -and $cellBg -and $cellFg) 'DataGridRow/Cell IsSelected Background/Foreground setters missing'
        function Get-RelLum($col) {
          $vals = @($col.R, $col.G, $col.B) | ForEach-Object {
            $s = $_ / 255.0
            if ($s -le 0.03928) { $s / 12.92 } else { [Math]::Pow(($s + 0.055) / 1.055, 2.4) }
          }
          0.2126 * $vals[0] + 0.7152 * $vals[1] + 0.0722 * $vals[2]
        }
        function Get-ContrastRatio($c1, $c2) {
          $l1 = Get-RelLum $c1; $l2 = Get-RelLum $c2
          ([Math]::Max($l1, $l2) + 0.05) / ([Math]::Min($l1, $l2) + 0.05)
        }
        $rowRatio = Get-ContrastRatio $rowFg.Value.Color $rowBg.Value.Color
        $cellRatio = Get-ContrastRatio $cellFg.Value.Color $cellBg.Value.Color
        Assert ($rowRatio -ge 4.5) "DataGridRow IsSelected contrast too low: $([Math]::Round($rowRatio,2)) (fg=$($rowFg.Value.Color) bg=$($rowBg.Value.Color))"
        Assert ($cellRatio -ge 4.5) "DataGridCell IsSelected contrast too low: $([Math]::Round($cellRatio,2)) (fg=$($cellFg.Value.Color) bg=$($cellBg.Value.Color))"
      } finally { $win.Close() }
    }
  }
  'PASS 1: PS 5.1 syntax and WPF DataGrid selected foreground'

  . (Join-Path $PSScriptRoot 'Guard.Core.ps1')
  . (Join-Path $PSScriptRoot 'Guard.Panel.ps1')
  $here = $PSScriptRoot

  # Build package & decoy fixtures
  $codexDir = Join-Path $fixture 'Codex_2'
  $claudeDir = Join-Path $fixture 'Claude_2'
  $decoyDir = Join-Path $fixture 'Decoy'
  $egoDir = Join-Path $fixture 'Ego'

  $bundledChat = Join-Path $codexDir 'app\ChatGPT.exe'
  $codexDesktop = Join-Path $codexDir 'app\Codex.exe'
  $codexCli = Join-Path $codexDir 'app\resources\codex.exe'
  $claudeExe = Join-Path $claudeDir 'app\claude.exe'
  $decoyCodex = Join-Path $decoyDir 'Codex.exe'
  $decoyEgo = Join-Path $decoyDir 'ego.exe'
  $validEgo = Join-Path $egoDir 'ego.exe'

  foreach ($p in $bundledChat, $codexDesktop, $codexCli, $claudeExe, $decoyCodex, $decoyEgo, $validEgo) {
    New-Item -ItemType Directory -Path (Split-Path $p) -Force | Out-Null
    Set-Content -LiteralPath $p -Value 'exe' -Encoding ASCII
  }

  $oldCodexDesktop = 'C:\Program Files\WindowsApps\OpenAI.Codex_1.0.0.0_x64__2p2nqsd0c76g0\app\Codex.exe'
  $oldCodexCli = 'C:\Program Files\WindowsApps\OpenAI.Codex_1.0.0.0_x64__2p2nqsd0c76g0\app\resources\codex.exe'

  $script:useWrongFamily = $false
  function Get-AppxPackage($Name) {
    if ($Name -eq 'OpenAI.Codex') {
      if ($script:useWrongFamily) {
        return [pscustomobject]@{ PackageFamilyName = 'OpenAI.Codex_wrong'; InstallLocation = $codexDir; Version = [version]'99.0' }
      }
      return @(
        [pscustomobject]@{ PackageFamilyName = 'OpenAI.Codex_wrong'; InstallLocation = $decoyDir; Version = [version]'99.0' },
        [pscustomobject]@{ PackageFamilyName = 'OpenAI.Codex_2p2nqsd0c76g0'; InstallLocation = $codexDir; Version = [version]'2.0' }
      )
    }
    if ($Name -eq 'Claude') {
      if ($script:useWrongFamily) {
        return [pscustomobject]@{ PackageFamilyName = 'Claude_wrong'; InstallLocation = $claudeDir; Version = [version]'99.0' }
      }
      return [pscustomobject]@{ PackageFamilyName = 'Claude_pzs8sxrjxfjjc'; InstallLocation = $claudeDir; Version = [version]'6.0' }
    }
  }

  function Get-TargetProcs($names) {
    $out = @()
    if ($names -contains 'Codex.exe') { $out += [pscustomobject]@{ Name = 'Codex'; Path = $decoyCodex } }
    if ($names -contains 'ego.exe') { $out += [pscustomobject]@{ Name = 'ego'; Path = $decoyEgo } }
    $out
  }

  $script:launched = [Collections.Generic.List[string]]::new()
  function Invoke-CheckedShellLaunch([string]$path) { $script:launched.Add($path) }
  function Get-WatchProcess { [pscustomobject]@{ Id = $PID; StartTime = (Get-Date).AddMinutes(-5) } }
  function Get-TripRuleCount { 0 }
  function Test-ClashOutlet { '' }

  $script:mockState = [pscustomobject]@{
    time = [DateTime]::UtcNow.ToString('o')
    proxyAlive = $true; pipeOk = $true; tunActive = $true; rulesPresent = $true; fwOk = $true
    childScanOk = $true; clashMode = 'rule'; tripped = $false; tripRules = 0; tripReason = ''
    childUncovered = @('cmd.exe', 'node.exe', 'vibex-mcp.exe')
    childBlockFailed = @()
    childUncoveredExternal = @()
  }
  function Read-GuardStateFile($p) { $script:mockState }

  $script:mockHealth = @{
    safe = $true; proxyAlive = $true; tunActive = $true; mode = 'rule'; rulesPresent = $true
    outletRoutes = @{ ChatGPT = 'US-CDN'; Codex = 'US-CDN'; claude = 'US-CDN'; ego = 'US-CDN' }
  }
  function Get-ClashHealth($c) { $script:mockHealth }
  function Test-WatchReady($c) { $script:mockWatchReady }
  $script:mockWatchReady = $true

  $script:fwRules = @{}
  function Get-NetFirewallRule($PolicyStore, $Group, $DisplayName) {
    $script:fwRules.Values | Where-Object { (-not $Group -or $_.Group -eq $Group) -and (-not $DisplayName -or $_.DisplayName -eq $DisplayName) }
  }
  function Get-NetFirewallApplicationFilter { process { [pscustomobject]@{ Program = $_.Program } } }
  function Get-NonTunInterfaceAliases { 'Ethernet'; 'WLAN' }
  function Get-NetFirewallInterfaceFilter { process { [pscustomobject]@{ InterfaceAlias = $_.InterfaceAlias } } }
  function Get-NetFirewallPortFilter {
    process { [pscustomobject]@{ Protocol = $_.Protocol; LocalPort = $_.LocalPort; RemotePort = $_.RemotePort } }
  }
  function Add-MockNicLock([string]$p) {
    $lbl = "AEG nic-lock $p"
    $script:fwRules[$lbl] = [pscustomobject]@{
      DisplayName = $lbl; Group = $script:Group; Enabled = 'True'; Action = 'Block'; Direction = 'Outbound'; Program = $p
      InterfaceAlias = @('WLAN','Ethernet'); Protocol = 'Any'; LocalPort = 'Any'; RemotePort = 'Any'
    }
  }
  foreach ($p in $bundledChat, $codexDesktop, $codexCli, $claudeExe, $validEgo) { Add-MockNicLock $p }

  $cfgObj = [ordered]@{
    mode = 'KillSwitch'; proxyPort = 7897; intervalMs = 400; clashGuard = $true; kill = $false; region = 'us'
    apps = @(
      [ordered]@{ enabled = $true; name = 'ChatGPT'; process = 'ChatGPT.exe'; path = ''; group = 'Auto'; note = '' },
      [ordered]@{ enabled = $true; name = 'Claude'; process = 'claude.exe'; path = ''; group = 'Auto'; note = '' },
      [ordered]@{ enabled = $true; name = 'Codex'; process = 'Codex.exe'; path = $oldCodexDesktop; group = 'Auto'; note = '' },
      [ordered]@{ enabled = $true; name = 'Codex CLI'; process = 'codex.exe'; path = $oldCodexCli; group = 'Auto'; note = '' },
      [ordered]@{ enabled = $true; name = 'ego'; process = 'ego.exe'; path = $validEgo; group = 'Auto'; note = '' },
      [ordered]@{ enabled = $true; name = 'ego-empty'; process = 'ego.exe'; path = ''; group = 'Auto'; note = '' }
    )
  }
  $cfgObj | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:ConfigPath -Encoding UTF8

  # 2. Empty saved path for ChatGPT & Claude -> resolves & launches new path
  Start-CheckedApp @{ '进程名' = 'ChatGPT.exe'; '程序路径' = ''; '指定出口' = 'Auto'; '启用' = $true }
  Start-CheckedApp @{ '进程名' = 'claude.exe'; '程序路径' = ''; '指定出口' = 'Auto'; '启用' = $true }
  Assert ($script:launched.Count -eq 2 -and $script:launched[0] -eq $bundledChat -and $script:launched[1] -eq $claudeExe) 'Empty path package launch mismatch'
  'PASS 2: Empty saved path for Store ChatGPT/Claude'

  # 3. Expired saved path for Codex & codex.exe while decoy runs -> resolves & launches 2.0 path, never decoy
  $script:launched.Clear()
  Start-CheckedApp @{ '进程名' = 'Codex.exe'; '程序路径' = $oldCodexDesktop; '指定出口' = 'Auto'; '启用' = $true }
  Start-CheckedApp @{ '进程名' = 'codex.exe'; '程序路径' = $oldCodexCli; '指定出口' = 'Auto'; '启用' = $true }
  Assert ($script:launched.Count -eq 2 -and $script:launched[0] -eq $codexDesktop -and $script:launched[1] -eq $codexCli) 'Expired path package launch mismatch'
  Assert ($script:launched -notcontains $decoyCodex) 'Decoy Codex.exe was launched'
  'PASS 3: Expired saved path for Codex/codex.exe ignores decoy'

  # 4. Decoy rejection & non-package valid path
  $script:launched.Clear()
  Start-CheckedApp @{ '进程名' = 'ego.exe'; '程序路径' = $validEgo; '指定出口' = 'Auto'; '启用' = $true }
  Assert ($script:launched.Count -eq 1 -and $script:launched[0] -eq $validEgo) 'Valid non-package ego.exe hijacked by decoy'
  Must-Fail { Start-CheckedApp @{ '进程名' = 'ego.exe'; '程序路径' = ''; '指定出口' = 'Auto'; '启用' = $true } } '请核实并保存'
  $script:useWrongFamily = $true
  Must-Fail { Start-CheckedApp @{ '进程名' = 'Codex.exe'; '程序路径' = $oldCodexDesktop; '指定出口' = 'Auto'; '启用' = $true } } '请核实并保存'
  $script:useWrongFamily = $false
  'PASS 4: Wrong package family and non-package decoy rejected'

  # 5. Missing firewall rule for resolved new path (only old path has nic-lock)
  $script:fwRules.Remove("AEG nic-lock $codexDesktop")
  Add-MockNicLock $oldCodexDesktop
  Must-Fail { Start-CheckedApp @{ '进程名' = 'Codex.exe'; '程序路径' = $oldCodexDesktop; '指定出口' = 'Auto'; '启用' = $true } } '规则、配置或防火墙状态变化'
  Add-MockNicLock $codexDesktop
  'PASS 5: Missing firewall rule for new path blocks launch'

  # 6. TOCTOU path change between initial check and re-check
  $script:launched.Clear()
  $script:resolveCalls = 0
  $origResolve = ${function:Resolve-CheckedAppPath}
  function Resolve-CheckedAppPath($app) {
    $script:resolveCalls++
    if ($script:resolveCalls -ge 2) { return $decoyCodex }
    return $codexDesktop
  }
  Must-Fail { Start-CheckedApp @{ '进程名' = 'Codex.exe'; '程序路径' = $oldCodexDesktop; '指定出口' = 'Auto'; '启用' = $true } } '规则、配置或防火墙状态变化'
  Assert ($script:launched.Count -eq 0) 'TOCTOU still launched'
  Set-Item Function:Resolve-CheckedAppPath $origResolve
  'PASS 6: TOCTOU path change blocks launch'

  # 7. Shared child coverage states (no name-based allowlist)
  $now = Get-Date
  $tree = @(
    [pscustomobject]@{ ProcessId = 10; ParentProcessId = 1; Name = 'Codex.exe'; ExecutablePath = $codexDesktop; CreationDate = $now },
    [pscustomobject]@{ ProcessId = 11; ParentProcessId = 10; Name = 'cmd.exe'; ExecutablePath = 'C:\Windows\System32\cmd.exe'; CreationDate = $now },
    [pscustomobject]@{ ProcessId = 12; ParentProcessId = 10; Name = 'vibex-mcp.exe'; ExecutablePath = 'C:\Tools\vibex-mcp.exe'; CreationDate = $now }
  )
  $cov = Get-GuardChildCoverage @{ apps = @([pscustomobject]@{ enabled = $true; process = 'Codex.exe'; path = $codexDesktop; group = 'Auto' }) } $tree
  $loopConns = @([pscustomobject]@{ OwningProcess = 11; RemoteAddress = '127.0.0.1' })
  Assert (@(Get-UncoveredChildExternalNames $cov $loopConns).Count -eq 0) 'Loopback treated as external'
  $extConns = @([pscustomobject]@{ OwningProcess = 11; RemoteAddress = '1.1.1.1' }, [pscustomobject]@{ OwningProcess = 12; RemoteAddress = '8.8.8.8' })
  $extNames = @(Get-UncoveredChildExternalNames $cov $extConns)
  Assert (($extNames -join ',') -eq 'cmd.exe,vibex-mcp.exe') "External shared children missed: $($extNames -join ',')"

  $healthWarn = Get-PanelHealth '监控中' $script:mockState
  Assert ($healthWarn['子进程覆盖'] -eq '覆盖待确认') "Expected 覆盖待确认, got $($healthWarn['子进程覆盖'])"
  $tray = [pscustomobject]@{ Icon = $null; Text = ''; Balloon = $null }
  $tray | Add-Member -MemberType ScriptMethod -Name ShowBalloonTip -Value { param($t,$ti,$m,$k) $this.Balloon = $m }
  $script:trayLabel = ''
  Update-PanelTray @{ WatchHealth = '监控中'; TripState = $script:mockState }
  Assert ($tray.Text -eq 'AgentEgressGuard · 监控中 · 覆盖待确认') "Unexpected tray text: $($tray.Text)"

  $script:mockState.childUncoveredExternal = @('cmd.exe')
  $healthBad = Get-PanelHealth '监控中' $script:mockState
  Assert ($healthBad['子进程覆盖'] -eq '异常') 'External uncovered child not marked 异常'
  Must-Fail { Start-CheckedApp @{ '进程名' = 'Codex.exe'; '程序路径' = $oldCodexDesktop; '指定出口' = 'Auto'; '启用' = $true } } '启动暂停.*子进程覆盖'

  $script:mockState.childUncoveredExternal = @()
  $script:mockState.rulesPresent = $false
  Must-Fail { Start-CheckedApp @{ '进程名' = 'Codex.exe'; '程序路径' = $oldCodexDesktop; '指定出口' = 'Auto'; '启用' = $true } } '启动暂停.*rulesPresent'
  $script:mockState.rulesPresent = $true
  'PASS 7: Shared child coverage states and fail-closed launch checks'

  # 8. Invoke-AnomalyDiagnostic CN 直连 compatibility
  $clashDir = Join-Path $fixture 'io.github.clash-verge-rev.clash-verge-rev'
  New-Item -ItemType Directory -Path $clashDir -Force | Out-Null
  @(
    'fake-ip-filter:'
    '  - geosite:cn'
    'rules:'
    '  - PROCESS-NAME,douyin.exe,CN 直连'
  ) | Set-Content -LiteralPath (Join-Path $clashDir 'clash-verge.yaml') -Encoding UTF8
  function Invoke-ClashPipe($m, $r) {
    switch ($r) {
      '/configs' { '{"mode":"rule"}' }
      '/proxies' { '{"proxies":{}}' }
      '/rules' { '{"rules":[]}' }
      '/connections' { '{"connections":[]}' }
    }
  }
  function Test-ProxyAlive { $true }
  function Test-TunActive { $true }
  function Get-FirewallHealth { [pscustomobject]@{ ok = $true; summary = '正常' } }
  function Invoke-Audit { @() }
  function Get-RuleCount { 5 }
  $diag = Invoke-AnomalyDiagnostic @{ proxyPort = 7897; apps = @() }
  $domItem = $diag.items | Where-Object { $_.item -eq '国内直连与DNS防污染' }
  Assert ($domItem -and $domItem.ok) "CN 直连 diagnostic failed: $($domItem.detail)"
  'PASS 8: Invoke-AnomalyDiagnostic supports CN 直连'

  $currentState = $script:mockState
  $script:mockState = $currentState | Select-Object * -ExcludeProperty childBlockFailed,childUncoveredExternal
  Must-Fail { Start-CheckedApp @{ '进程名' = 'Codex.exe'; '程序路径' = $oldCodexDesktop; '指定出口' = 'Auto'; '启用' = $true } } '启动暂停.*子进程覆盖'
  $script:mockState.childUncovered = @()
  Assert ((Get-PanelHealth '监控中' $script:mockState)['子进程覆盖'] -eq '待确认') 'Legacy state without coverage details accepted'
  $script:mockState = $currentState
  'PASS 9: Legacy Watch without coverage fields blocks launch'

  $rule = $script:fwRules["AEG nic-lock $codexDesktop"]
  $row = @{ '进程名' = 'Codex.exe'; '程序路径' = $oldCodexDesktop; '指定出口' = 'Auto'; '启用' = $true }
  Assert (Test-CheckedAppFirewallRule $codexDesktop) 'Exact lock rejected'
  foreach ($change in @(
    @{ Key='InterfaceAlias'; Value=@('Ethernet') },
    @{ Key='InterfaceAlias'; Value=@('WLAN','Wrong NIC') },
    @{ Key='InterfaceAlias'; Value=@('WLAN','Ethernet','Mihomo') },
    @{ Key='InterfaceAlias'; Value=@('Any') },
    @{ Key='Protocol'; Value='TCP' },
    @{ Key='LocalPort'; Value='55000' },
    @{ Key='RemotePort'; Value='443' }
  )) {
    $key = $change.Key
    $prior = $rule.$key
    $rule.$key = $change.Value
    Must-Fail { Start-CheckedApp $row } '规则、配置或防火墙状态变化'
    $rule.$key = $prior
  }
  'PASS 10: Narrow or incorrect firewall filters block launch'

  function Get-NetTCPConnection($State) {
    if($State){throw 'CIM no results for SynSent'}
    [pscustomobject]@{State='Established';OwningProcess=11;RemoteAddress='127.0.0.1'}
    [pscustomobject]@{State='Listen';OwningProcess=11;RemoteAddress='0.0.0.0'}
  }
  $connections=@(Get-GuardChildTcpConnections)
  Assert ($connections.Count -eq 1 -and $connections[0].State -eq 'Established') 'Empty SynSent state invalidated child scan'
  function Get-NetTCPConnection { throw 'CIM access denied' }
  Must-Fail { Get-GuardChildTcpConnections } 'CIM access denied'
  'PASS 11: absent TCP state succeeds, real CIM errors remain visible'

  'ALL BATCH 1 CHECKS PASSED'
} finally {
  $env:LOCALAPPDATA = $originalLocal
  $env:APPDATA = $originalAppData
  if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}
