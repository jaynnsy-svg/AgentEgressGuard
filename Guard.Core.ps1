# Guard.Core.ps1 - AgentEgressGuard 内核（CLI 与 GUI 共用，勿单独运行）
$ErrorActionPreference = 'Stop'

$script:Group      = 'AgentEgressGuard'
$script:DataDir    = Join-Path $env:LOCALAPPDATA 'AgentEgressGuard'
$script:CnList     = Join-Path $script:DataDir 'cn-cidr.txt'
$script:LogPath    = Join-Path $script:DataDir 'egress.jsonl'
$script:ConfigPath = Join-Path $script:DataDir 'apps.json'
$script:StatePath  = Join-Path $script:DataDir 'state.json'
$script:HereDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
New-Item -ItemType Directory -Force -Path $script:DataDir | Out-Null

$script:DefaultApps = @()

function Get-DefaultConfig {
  $autoApps = @()
  try {
    if (Get-Command Get-InstalledCandidates -CommandType Function -ErrorAction SilentlyContinue) {
      foreach ($c in @(Get-InstalledCandidates)) {
        if ($c.process -match '^(Antigravity|language_server|ChatGPT|Codex|codex|claude|ego)(\.exe)?$' -and
            $c.path -and (Test-Path -LiteralPath $c.path -PathType Leaf)) {
          $autoApps += [pscustomobject]@{
            enabled = $true
            name    = [string]$c.name
            process = [string]$c.process
            path    = [string]$c.path
            group   = 'Auto'
            note    = [string]$c.note
          }
        }
      }
    }
  } catch { }
  [pscustomobject]@{
    mode       = 'KillSwitch'
    proxyPort  = 7897
    intervalMs = 400
    clashGuard = $true
    kill       = $false
    region     = 'us'
    egressNode = ''
    apps       = @($autoApps)
  }
}

$script:lastConfigCache = $null
$script:lastConfigKey   = ''

function Load-Config {
  if (-not (Test-Path -LiteralPath $script:ConfigPath)) {
    $c = Get-DefaultConfig
    Save-Config $c
    $script:lastConfigCache = $c
    return $c
  }
  $fi = $null
  $key = ''
  try {
    $fi = Get-Item -LiteralPath $script:ConfigPath -ErrorAction Stop
    $key = "$($script:ConfigPath)|$($fi.LastWriteTimeUtc.Ticks)|$($fi.Length)"
    if ($script:lastConfigCache -and $script:lastConfigKey -eq $key) {
      return $script:lastConfigCache
    }
  } catch { }
  try {
    $raw = Get-Content -Raw -LiteralPath $script:ConfigPath -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
  } catch {
    if ($script:lastConfigCache) {
      try { Write-GuardLog 'warn' ('配置读取失败，沿用上次有效配置: ' + $_.Exception.Message) } catch { }
      return $script:lastConfigCache
    }
    return Get-DefaultConfig
  }
  if (-not $raw.mode) { $raw | Add-Member -NotePropertyName mode -NotePropertyValue 'KillSwitch' -Force }
  if (-not $raw.PSObject.Properties['clashGuard']) { $raw | Add-Member -NotePropertyName clashGuard -NotePropertyValue $true -Force }
  if (-not $raw.PSObject.Properties['kill']) { $raw | Add-Member -NotePropertyName kill -NotePropertyValue $false -Force }
  if (-not $raw.apps) { $raw | Add-Member -NotePropertyName apps -NotePropertyValue $script:DefaultApps -Force }
  foreach ($a in $raw.apps) {
    if (-not $a.PSObject.Properties['group'] -or -not $a.group) {
      $a | Add-Member -NotePropertyName group -NotePropertyValue 'Auto' -Force
    }
  }
  if (-not $raw.region) { $raw | Add-Member -NotePropertyName region -NotePropertyValue 'us' -Force }
  if (-not $raw.PSObject.Properties['egressNode']) { $raw | Add-Member -NotePropertyName egressNode -NotePropertyValue '' -Force }
  $script:lastConfigCache = $raw
  $script:lastConfigKey = $key
  return $raw
}

function Save-Config($cfg) {
  $reg = if ($cfg.region) { [string]$cfg.region } else { 'us' }
  $cg  = if ($cfg.PSObject.Properties['clashGuard']) { [bool]$cfg.clashGuard } else { $true }
  $en  = if ($cfg.PSObject.Properties['egressNode'] -and $cfg.egressNode) { ([string]$cfg.egressNode).Trim() } else { '' }
  $obj = [ordered]@{
    mode       = [string]$cfg.mode
    proxyPort  = [int]$cfg.proxyPort
    intervalMs = [int]$cfg.intervalMs
    clashGuard = $cg
    kill       = [bool]$cfg.kill
    region     = $reg
    egressNode = $en
    apps       = @()
  }
  foreach ($a in $cfg.apps) {
    $grp = if ($a.PSObject.Properties['group'] -and $a.group) { [string]$a.group } else { 'Auto' }
    $obj.apps += [ordered]@{
      enabled = [bool]$a.enabled
      name    = [string]$a.name
      process = [string]$a.process
      path    = [string]$a.path
      group   = $(if ($grp -ieq 'DIRECT' -and (Test-ProtectedAiProcess $a.process)) { 'Auto' } else { $grp })
      note    = [string]$a.note
    }
  }
  $path = $script:ConfigPath
  $dir = Split-Path -Parent $path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $temp = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
  try {
    $json = $obj | ConvertTo-Json -Depth 6 -ErrorAction Stop
    [IO.File]::WriteAllText($temp, $json, [Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($path)) {
      $backup = $path + '.bak'
      [IO.File]::Replace($temp, $path, $backup)
    } else {
      [IO.File]::Move($temp, $path)
    }
    $script:lastConfigKey = ''
  } finally {
    if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
  }
}

function Write-GuardLog($level, $msg) {
  try {
    if ((Test-Path $script:LogPath) -and ((Get-Item $script:LogPath).Length -gt 5242880)) {
      Move-Item -Path $script:LogPath -Destination ($script:LogPath + '.1') -Force
    }
  } catch { }
  $rec = [ordered]@{ time = (Get-Date).ToUniversalTime().ToString('o'); level = $level; msg = $msg }
  $line = $rec | ConvertTo-Json -Compress
  for ($attempt = 0; $attempt -lt 3; $attempt++) {
    try {
      Add-Content -Path $script:LogPath -Value $line -Encoding UTF8 -ErrorAction Stop
      return
    } catch [IO.IOException] {
      if ($attempt -eq 2) { throw }
      Start-Sleep -Milliseconds (30 * ($attempt + 1))
    }
  }
}

function Read-GuardStateFile($path) {
  try {
    $state = Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    $stamp = [datetimeoffset]::MinValue
    if ($state.time -and [datetimeoffset]::TryParse([string]$state.time, [ref]$stamp)) { $state }
  } catch { }
}

function Save-GuardState($state) {
  $path = $script:StatePath
  $temp = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
  try {
    [IO.File]::WriteAllText($temp, ($state | ConvertTo-Json -Depth 5 -ErrorAction Stop), [Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($path)) {
      $backup = if (Read-GuardStateFile $path) { $path + '.bak' } else { [NullString]::Value }
      [IO.File]::Replace($temp, $path, $backup)
    } else {
      [IO.File]::Move($temp, $path)
    }
  } catch {
    try { Write-GuardLog 'state-write-error' $_.Exception.Message } catch { }
  } finally {
    if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp -ErrorAction SilentlyContinue }
  }
}

function Load-GuardState {
  $state = Read-GuardStateFile $script:StatePath
  if ($state) { return $state }
  Read-GuardStateFile ($script:StatePath + '.bak')
}

function Format-WatchHealth($watch, $state, [bool]$waiting, [datetime]$now) {
  if (-not $watch) {
    if ($waiting) { return '等待（计划任务尚未接管）' }
    return '已停止'
  }
  $stamp = [datetimeoffset]::MinValue
  $valid = $state.time -and [datetimeoffset]::TryParse([string]$state.time, [ref]$stamp)
  $start = $watch.StartTime.ToUniversalTime()
  if (-not $valid -or $stamp.UtcDateTime -lt $start) {
    if (($now - $start).TotalSeconds -le 90) { return '等待首次状态' }
    return '状态过期'
  }
  if (($now - $stamp.UtcDateTime).TotalSeconds -gt 90) { return '状态过期' }
  return '监控中'
}

function Format-GuardLogLine([string]$line, [string]$filter) {
  if (-not $line) { return }
  try { $event = $line | ConvertFrom-Json -ErrorAction Stop }
  catch { if (!$filter -or $filter -eq 'all') { return $line }; return }
  switch ($filter) {
    'watch' { if ($event.level -ne 'watch') { return } }
    'trip' { if ($event.level -ne 'trip') { return } }
    'recover' { if ($event.level -ne 'recover') { return } }
    'diagnostics' { if ($event.level -notin 'outlet-dual-timeout','outlet-doh-failure','state-write-error','error') { return } }
  }
  $at = try { ([datetimeoffset]$event.time).ToLocalTime().ToString('MM-dd HH:mm:ss') } catch { [string]$event.time }
  $detail = $event.msg
  if ($event.level -in 'outlet-dual-timeout','outlet-doh-failure') {
    try {
      $entry = $event.msg | ConvertFrom-Json -ErrorAction Stop
      $probes = ($entry.probes | ForEach-Object { "$($_.host) $($_.elapsedMs) ms $($_.error)" }) -join ' | '
      $detail = "$($entry.node) · $probes · 节点 $($entry.outletBeforeProbes.nodeAlive) / 代理 $($entry.outletBeforeProbes.proxyAlive) / TUN $($entry.outletBeforeProbes.tunActive)"
    } catch { }
  }
  "{0} [{1}] {2}" -f $at, $event.level, $detail
}


$script:WatchTaskName = 'AgentEgressGuard Watch'

function Get-WatchPidFile { return (Join-Path $script:DataDir 'watch.pid') }

function Get-WatchProcess([string]$watchScript) {
  $pidFile = Get-WatchPidFile
  if (-not (Test-Path $pidFile)) { return $null }
  try {
    try { $record = Get-Content -LiteralPath $pidFile -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop } catch { return }
    if (-not $record) { return }
    $legacy = $record -is [ValueType]
    $watchId = if ($legacy) { [int]$record } else { [int]$record.Id }
    $proc = Get-Process -Id $watchId -ErrorAction SilentlyContinue
    if (!$proc) { return }
    # Pin the process handle before checking identity and keep it through Kill().
    $null = $proc.Handle
    if ($proc.ProcessName -notin @('powershell', 'pwsh')) { return }
    if (-not $legacy -and $proc.StartTime.ToUniversalTime().Ticks -ne [long]$record.StartTicks) { return }
    $info = Get-CimInstance Win32_Process -Filter "ProcessId=$watchId" -ErrorAction Stop
    $pattern = '(?i)\s-File\s+"?' + [regex]::Escape($watchScript) + '"?\s+-Watch\s*$'
    $cliScript = Join-Path (Split-Path -Parent $watchScript) 'guard-cli.ps1'
    $cliPattern = '(?i)\s-File\s+"?' + [regex]::Escape($cliScript) + '"?\s+-Action\s+Watch(?:\s+-(?:Kill|Scheduled))*\s*$'
    if (($info.CommandLine -match $pattern -or $info.CommandLine -match $cliPattern) -and -not $proc.HasExited) { return $proc }
  } catch [Microsoft.PowerShell.Commands.ProcessCommandException] { return }
    catch [System.ArgumentException] { return }

}

$script:lastLogText = ''
function Get-TargetProcs([string[]]$names) {
  $base = @($names | ForEach-Object { $_ -replace '\.exe$','' })
  if ($base.Count -eq 0) { return @() }
  return @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $base -contains $_.Name })
}

function Test-PathPinnedProcess([string]$name) {
  return ($name -match '^(Antigravity|language_server)(\.exe)?$')
}

function Get-OpenAIPackageTarget($app) {
  $name = [string]$app.process
  $path = [string]$app.path
  if ($name -ieq 'ChatGPT.exe') {
    if ($path -imatch '\\WindowsApps\\OpenAI\.Codex_[^\\]+_2p2nqsd0c76g0\\app\\ChatGPT\.exe$') {
      return @{ Name='OpenAI.Codex'; Relative='app\ChatGPT.exe' }
    }
    if (!$path -or $path -match '\\WindowsApps\\OpenAI\.ChatGPT-Desktop_[^\\]+_2p2nqsd0c76g0\\') {
      return @{ Name='OpenAI.ChatGPT-Desktop'; Relative=''; BundledWithCodex=(-not $path) }
    }
  }
  if ($name -ieq 'Codex.exe') {
    if (!$path -or $path -imatch '\\WindowsApps\\OpenAI\.Codex_[^\\]+_2p2nqsd0c76g0\\app\\Codex\.exe$') {
      $relative = if (!$path -and $name -ceq 'codex.exe') { 'app\resources\codex.exe' } else { 'app\Codex.exe' }
      return @{ Name='OpenAI.Codex'; Relative=$relative }
    }
    if ($path -imatch '\\WindowsApps\\OpenAI\.Codex_[^\\]+_2p2nqsd0c76g0\\app\\resources\\codex\.exe$') {
      return @{ Name='OpenAI.Codex'; Relative='app\resources\codex.exe' }
    }
  }
  if ($name -ieq 'claude.exe') {
    if (!$path -or $path -imatch '\\WindowsApps\\Claude_[^\\]+_pzs8sxrjxfjjc\\app\\claude\.exe$') {
      return @{ Name='Claude'; Publisher='pzs8sxrjxfjjc'; Relative='app\claude.exe' }
    }
  }
}

function Resolve-OpenAIPackagePath($app, $target) {
  $pub = if ($target.Publisher) { $target.Publisher } else { '2p2nqsd0c76g0' }
  $family = $target.Name + '_' + $pub
  $pkg = Get-AppxPackage -Name $target.Name -ErrorAction SilentlyContinue |
    Where-Object { $_.PackageFamilyName -eq $family -and $_.InstallLocation } |
    Sort-Object Version -Descending | Select-Object -First 1
  if (!$pkg -and $target.BundledWithCodex) {
    return (Resolve-OpenAIPackagePath $app @{Name='OpenAI.Codex';Relative='app\ChatGPT.exe'})
  }
  if (!$pkg) { return }
  if ($target.Relative) {
    $exe = Join-Path $pkg.InstallLocation $target.Relative
    if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
    return
  }
  $hits = @(Get-ChildItem -LiteralPath $pkg.InstallLocation -Filter $app.process -File -Recurse -Depth 2 -ErrorAction SilentlyContinue)
  if ($hits.Count -eq 1) { return $hits[0].FullName }
}

function Test-ManagedProcess($apps, [string]$name, [string]$path) {
  $base = $name -replace '(?i)\.exe$', ''
  foreach ($app in $apps) {
    if (([string]$app.process -replace '(?i)\.exe$', '') -ne $base) { continue }
    $package = Get-OpenAIPackageTarget $app
    if ($package) {
      $root = [regex]::Escape((Join-Path $env:ProgramFiles 'WindowsApps'))
      $family = [regex]::Escape($package.Name)
      $pub = [regex]::Escape($(if ($package.Publisher) { $package.Publisher } else { '2p2nqsd0c76g0' }))
      $exe = if ($package.Relative) { [regex]::Escape($package.Relative) } else { '(?:[^\\]+\\){0,2}ChatGPT\.exe' }
      if ($path -match "^$root\\$($family)_[^\\]+_$pub\\$exe$") { return $true }
      if ($package.BundledWithCodex -and $path -match "^$root\\OpenAI\.Codex_[^\\]+_2p2nqsd0c76g0\\app\\ChatGPT\.exe$") { return $true }
      continue
    }
    if (-not (Test-PathPinnedProcess $base) -or ($path -and $app.path -and $path -ieq $app.path)) { return $true }
  }
  return $false
}

function Get-ManagedTargetProcs($apps) {
  Get-TargetProcs @($apps | ForEach-Object { $_.process }) | Where-Object {
    Test-ManagedProcess $apps $_.Name $_.Path
  }
}
function Get-GuardChildCoverage($cfg, $processes) {
  $managedApps = @($cfg.apps | Where-Object { Test-ShouldEnforceApp $_ })
  $explicit = @($cfg.apps | Where-Object process | ForEach-Object { $_.process.Trim() -replace '(?i)\.exe$', '' })
  $owners = @{}
  $children = @{}
  foreach ($proc in $processes) {
    $pidKey = [int]$proc.ProcessId
    $parent = [int]$proc.ParentProcessId
    if (-not $children.ContainsKey($parent)) { $children[$parent] = [Collections.Generic.List[object]]::new() }
    $children[$parent].Add($proc)
    if (Test-ManagedProcess $managedApps $proc.Name $proc.ExecutablePath) { $owners[$pidKey] = $proc }
  }
  $seen = @{}
  $pending = [Collections.Generic.Queue[object]]::new()
  foreach ($owner in $owners.Values) {
    $seen[[int]$owner.ProcessId] = $true
    $pending.Enqueue(@{Process=$owner;Root=$owner})
  }
  $candidates = @{}
  $uncovered = @{}
  $uncoveredByPid = @{}
  while ($pending.Count) {
    $entry = $pending.Dequeue()
    foreach ($child in $children[[int]$entry.Process.ProcessId]) {
      if ($seen.ContainsKey([int]$child.ProcessId) -or -not $child.CreationDate -or
          -not $entry.Process.CreationDate -or $child.CreationDate -lt $entry.Process.CreationDate) { continue }
      if (($child.Name -replace '(?i)\.exe$', '') -in $explicit) { continue }
      $seen[[int]$child.ProcessId] = $true
      $pending.Enqueue(@{Process=$child;Root=$entry.Root})
      $path = [string]$child.ExecutablePath
      $rootPath = [string]$entry.Root.ExecutablePath
      # Limit path-wide blocks to app-private helpers. Shared interpreters and system binaries need isolation.
      if ($path -and $rootPath -and $child.Name -notmatch '^(cmd|powershell|pwsh|conhost|node|pythonw?|msedgewebview2|msedge|chrome|wsl|wslhost|rundll32|dllhost|svchost)\.exe$') {
        $dir = [IO.Path]::GetDirectoryName($rootPath)
        if ($dir -and $dir.Length -gt 3 -and $dir -notin @($env:windir, "$env:windir\System32", $env:ProgramFiles, "${env:ProgramFiles(x86)}") -and
            $path.StartsWith(($dir + '\'), [StringComparison]::OrdinalIgnoreCase)) {
          $candidates[$path] = $child.Name
          continue
        }
      }
      $uncovered[$child.Name] = $true
      $uncoveredByPid[[int]$child.ProcessId] = [string]$child.Name
    }
  }
  foreach ($proc in $processes) {
    if ($proc.ExecutablePath -and -not $seen.ContainsKey([int]$proc.ProcessId) -and $candidates.ContainsKey($proc.ExecutablePath)) {
      $uncovered[$candidates[$proc.ExecutablePath]] = $true
      foreach ($p in $processes) {
        if ($p.ExecutablePath -eq $proc.ExecutablePath -and $seen.ContainsKey([int]$p.ProcessId)) {
          $uncoveredByPid[[int]$p.ProcessId] = [string]$p.Name
        }
      }
      $candidates.Remove($proc.ExecutablePath)
    }
  }
  [pscustomobject]@{Paths=@($candidates.Keys | Sort-Object);Shared=@($uncovered.Keys | Sort-Object);SharedByPid=$uncoveredByPid}
}

function Get-GuardChildTcpConnections {
  # A state-filtered CIM query raises an error when one requested state is empty.
  Get-NetTCPConnection -ErrorAction Stop | Where-Object State -in 'Established','SynSent'
}

function Get-UncoveredChildExternalNames($coverage, $tcpConns) {
  $byPid = if ($coverage -and $coverage.PSObject.Properties['SharedByPid']) { $coverage.SharedByPid } else { $null }
  if (-not $byPid -or -not $byPid.Count -or -not $tcpConns) { return @() }
  $hits = @{}
  foreach ($conn in $tcpConns) {
    $procId = [int]$conn.OwningProcess
    if (-not $byPid.ContainsKey($procId)) { continue }
    $ip = [string]$conn.RemoteAddress
    if (-not $ip -or $ip -eq '0.0.0.0' -or $ip -eq '::' -or (Test-Loopback $ip)) { continue }
    $hits[[string]$byPid[$procId]] = $true
  }
  @($hits.Keys | Sort-Object)
}

function Get-GuardChildRules {
  Get-NetFirewallRule -PolicyStore ActiveStore -Group $script:Group -ErrorAction SilentlyContinue | Where-Object {
    $_.DisplayName -match '^AEG child-(block|nic) ' -and $_.Enabled -eq 'True' -and $_.Action -eq 'Block' -and $_.Direction -eq 'Outbound'
  }
}

function Get-ProfileScriptText {
  $base = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
  $p = Join-Path $base 'profiles.yaml'
  if (-not (Test-Path -LiteralPath $p)) { return '' }
  $uid = $null; $items = @{}; $curItem = $null; $inOpt = $false
  foreach ($l in [IO.File]::ReadAllLines($p, [Text.Encoding]::UTF8)) {
    if ($l -match '^current:\s*(\S+)') { $uid = $matches[1]; continue }
    if ($l -match '^-\s*uid:\s*(\S+)') {
      $curItem = $matches[1]; $inOpt = $false
      if (-not $items.ContainsKey($curItem)) { $items[$curItem] = @{} }
      continue
    }
    if ($curItem) {
      if ($l -match '^\s{2}file:\s*(\S+)') { $items[$curItem].file = $matches[1]; $inOpt = $false }
      elseif ($l -match '^\s{2}option:\s*$') { $inOpt = $true }
      elseif ($inOpt -and $l -match '^\s{4}script:\s*(\S+)') { $items[$curItem].script = $matches[1] }
      elseif ($l -match '^\S') { $inOpt = $false }
    }
  }
  if (-not $uid -or -not $items.ContainsKey($uid)) { return '' }
  $sUid = $items[$uid].script
  if (-not $sUid -or -not $items.ContainsKey($sUid) -or -not $items[$sUid].file) { return '' }
  $sp = Join-Path $base ('profiles\' + $items[$sUid].file)
  if (-not (Test-Path -LiteralPath $sp)) { return '' }
  return [IO.File]::ReadAllText($sp, [Text.Encoding]::UTF8)
}

function Test-ChildPathInRules($rules, [string]$path) {
  if (-not $rules -or -not $path) { return $false }
  foreach ($r in $rules) {
    $pl = [string]$r.payload
    if ($r.type -ieq 'ProcessPath' -and $pl -ieq $path) { return $true }
    if ($r.type -ieq 'AND' -and $pl.IndexOf("ProcessPath,$path)", [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
  }
  return $false
}

function Test-ChildPathInScript([string]$scriptText, [string]$path) {
  if (-not $scriptText -or -not $path) { return $false }
  $target = $scriptText
  if ($scriptText -match '(?s)\bconst\s+(?:aegRules|prefix)\s*=\s*(\[.*?\])\s*;') {
    $target = $matches[1]
  }
  if ($target.IndexOf($path, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
  $escaped = $path.Replace('\', '\\')
  return ($target.IndexOf($escaped, [StringComparison]::OrdinalIgnoreCase) -ge 0)
}

function Test-ChildRouteSyncNeeded([string[]]$activePaths, [string[]]$knownPaths, [string[]]$liveChildRoutes, [string]$scriptText) {
  foreach ($ap in $activePaths) {
    if ($ap -and $ap -notin $liveChildRoutes) { return $true }
  }
  foreach ($kp in $knownPaths) {
    if ($kp -and $kp -notin $activePaths -and -not (Test-Path -LiteralPath $kp -PathType Leaf)) {
      if (($kp -in $liveChildRoutes) -or (Test-ChildPathInScript $scriptText $kp)) { return $true }
    }
  }
  return $false
}

function Remove-RetiredChildRules([string[]]$activePaths, $liveRules, [string]$scriptText, [bool]$clashSafe) {
  if (-not $clashSafe -or $null -eq $liveRules) { return @() }
  $retired = @()
  foreach ($rule in @(Get-GuardChildRules)) {
    try {
      $prog = [string](($rule | Get-NetFirewallApplicationFilter -ErrorAction Stop).Program)
      if (-not $prog) { continue }
      if ($prog -in $activePaths -or (Test-Path -LiteralPath $prog -PathType Leaf)) { continue }
      if (Test-ChildPathInRules $liveRules $prog) { continue }
      if (Test-ChildPathInScript $scriptText $prog) { continue }
      Remove-NetFirewallRule -Name $rule.Name -PolicyStore PersistentStore -ErrorAction Stop
      Write-GuardLog 'child-retire' "已回收失效助手防火墙规则：$prog"
      $retired += $prog
    } catch { }
  }
  return $retired
}

function Sync-GuardChildBlocks($coverage, [string[]]$allowedPaths = @(), [string[]]$nics = @()) {
  $existing = @(Get-GuardChildRules)
  $blocked = @()
  foreach ($path in $coverage.Paths) {
    try {
      $allowTun = $nics.Count -gt 0 -and $path -in $allowedPaths
      $label = if ($allowTun) { 'AEG child-nic ' + $path } else { 'AEG child-block ' + $path }
      $previous = @($existing | Where-Object { $_.DisplayName -in @("AEG child-nic $path", "AEG child-block $path") })
      $wanted = if ($allowTun) { @($nics | Sort-Object -Unique) } else { @('Any') }
      $rule = $previous | Where-Object {
        $_.DisplayName -eq $label -and
          ((($_ | Get-NetFirewallInterfaceFilter).InterfaceAlias | Sort-Object -Unique) -join '|') -eq ($wanted -join '|') -and
          ($_ | Get-NetFirewallApplicationFilter -ErrorAction Stop).Program -ieq $path
      } | Select-Object -First 1
      if (-not $rule) {
        $opts = @{}
        if ($allowTun) { $opts.InterfaceAlias = $nics }
        $new = New-NetFirewallRule @opts -DisplayName $label -Group $script:Group -Direction Outbound -Program $path -Protocol Any -Action Block -Profile Any -ErrorAction Stop
        $rule = Get-NetFirewallRule -PolicyStore ActiveStore -Name $new.Name -ErrorAction Stop
      }
      if ($rule.Enabled -ne 'True' -or $rule.Action -ne 'Block' -or $rule.Direction -ne 'Outbound' -or
          ($rule | Get-NetFirewallApplicationFilter -ErrorAction Stop).Program -ine $path -or
          ((($rule | Get-NetFirewallInterfaceFilter -ErrorAction Stop).InterfaceAlias | Sort-Object -Unique) -join '|') -ne ($wanted -join '|')) {
        throw '无法验证子进程阻断规则'
      }
      foreach ($oldRule in ($previous | Where-Object Name -ne $rule.Name)) { Remove-NetFirewallRule -Name $oldRule.Name -PolicyStore PersistentStore -ErrorAction Stop }
      $blocked += $path
    } catch { Write-GuardLog 'error' "子进程防护失败：$path ($($_.Exception.Message))" }
  }
  return $blocked
}

function Get-TargetConns($apps) {
  $pids = @(Get-ManagedTargetProcs $apps | Select-Object -ExpandProperty Id)
  if ($pids.Count -eq 0) { return @() }
  Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue |
    Where-Object { $pids -contains $_.OwningProcess -and $_.RemoteAddress -and $_.RemoteAddress -ne '0.0.0.0' -and $_.RemoteAddress -ne '::' }
}

function Ensure-CnList([switch]$Force) {
  if (-not $Force -and (Test-Path -LiteralPath $script:CnList) -and ((Get-Item -LiteralPath $script:CnList).Length -gt 10000)) { return }
  $urls = @(
    'https://raw.githubusercontent.com/17mon/china_ip_list/master/china_ip_list.txt',
    'https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china.txt'
  )
  $dir = Split-Path -Parent $script:CnList
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  foreach ($u in $urls) {
    $temp = $script:CnList + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      Invoke-WebRequest -Uri $u -OutFile $temp -TimeoutSec 30 -UseBasicParsing
      if ((Test-Path -LiteralPath $temp) -and ((Get-Item -LiteralPath $temp).Length -gt 10000)) {
        $validLines = 0
        foreach ($ln in [IO.File]::ReadLines($temp)) {
          if ($ln.Trim() -match '^\d{1,3}(?:\.\d{1,3}){3}(?:/\d{1,2})?$') {
            $validLines++
            if ($validLines -ge 100) { break }
          }
        }
        if ($validLines -ge 100) {
          if ([IO.File]::Exists($script:CnList)) {
            [IO.File]::Replace($temp, $script:CnList, ($script:CnList + '.bak'))
          } else {
            [IO.File]::Move($temp, $script:CnList)
          }
          return
        }
      }
    } catch { }
    finally {
      if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
  }
  if (-not (Test-Path -LiteralPath $script:CnList)) { throw "CN 网段表不可用，请手动放到 $script:CnList" }
}

function ConvertTo-UInt32($ip) {
  try { $b = ([Net.IPAddress]::Parse($ip)).GetAddressBytes() } catch { return $null }
  if ($b.Length -ne 4) { return $null }
  return ([uint32]$b[0] -shl 24) -bor ([uint32]$b[1] -shl 16) -bor ([uint32]$b[2] -shl 8) -bor [uint32]$b[3]
}

function Load-CnRanges {
  Ensure-CnList
  $list = New-Object 'System.Collections.Generic.List[object]'
  foreach ($line in [IO.File]::ReadAllLines($script:CnList)) {
    $l = $line.Trim()
    if (-not $l -or $l.StartsWith('#')) { continue }
    if ($l -notmatch '/') { $l = $l + '/32' }
    $parts = $l.Split('/')
    $start = ConvertTo-UInt32 $parts[0]
    if ($null -eq $start) { continue }
    $bits = [int]$parts[1]
    if ($bits -lt 0 -or $bits -gt 32) { continue }
    $size = [uint64]([math]::Pow(2, 32 - $bits))
    $endVal = [uint32]([math]::Min([uint64][uint32]::MaxValue, ([uint64]$start + $size - 1)))
    $list.Add([pscustomobject]@{ Start = $start; End = $endVal })
  }
  $sorted = @($list | Sort-Object -Property Start, End)
  if ($sorted.Count -le 1) { return ,$sorted }
  $merged = New-Object 'System.Collections.Generic.List[object]'
  $curStart = [uint32]$sorted[0].Start
  $curEnd   = [uint32]$sorted[0].End
  for ($i = 1; $i -lt $sorted.Count; $i++) {
    $r = $sorted[$i]
    if ([uint64]$r.Start -le ([uint64]$curEnd + 1)) {
      if ($r.End -gt $curEnd) { $curEnd = [uint32]$r.End }
    } else {
      $merged.Add([pscustomobject]@{ Start = $curStart; End = $curEnd })
      $curStart = [uint32]$r.Start
      $curEnd   = [uint32]$r.End
    }
  }
  $merged.Add([pscustomobject]@{ Start = $curStart; End = $curEnd })
  return ,($merged.ToArray())
}

function Test-CnIp([string]$ip, $ranges) {
  if ($ip -like '127.*' -or $ip -eq '::1') { return $false }
  $v = ConvertTo-UInt32 $ip
  if ($null -eq $v) { return $false }
  $lo = 0; $hi = $ranges.Count - 1
  while ($lo -le $hi) {
    $mid = [int](($lo + $hi) / 2)
    $r = $ranges[$mid]
    if ($v -lt $r.Start) { $hi = $mid - 1 }
    elseif ($v -gt $r.End) { $lo = $mid + 1 }
    else { return $true }
  }
  return $false
}

function Test-Loopback([string]$ip) { return ($ip -like '127.*' -or $ip -eq '::1') }

# Clash/Mihomo TUN 的 fake-ip 段 198.18.0.0/15：走到这里说明已被 TUN 接管，真实目的地不可见
function Test-FakeIp([string]$ip) {
  $v = ConvertTo-UInt32 $ip
  if ($null -eq $v) { return $false }
  return ($v -ge 3323068416 -and $v -le 3323199487)
}

function Test-TunActive {
  try {
    $a = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and ($_.InterfaceDescription -match 'Mihomo|Meta Tunnel|WinTUN|Wintun|Tunnel|sing-tun' -or $_.Name -match '^(Mihomo|Meta|sing-tun)$') }
    if ($a) { return $true }
  } catch { }
  try {
    $r = Get-NetRoute -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -like '198.18.0.0/*' }
    if ($r) { return $true }
  } catch { }
  return $false
}

function Get-NonTunInterfaceAliases {
  $list = @()
  try {
    $adapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
      -not ($_.Name -eq 'Mihomo' -and $_.InterfaceDescription -eq 'Meta Tunnel')
    }
    $list = @($adapters | ForEach-Object { [string]$_.Name } | Where-Object { $_ } | Select-Object -Unique)
  } catch { }
  return $list
}

function Get-NicLockSignature([string[]]$aliases) {
  if (!$aliases.Count) { return }
  $adapters = @(Get-NetAdapter -ErrorAction Stop)
  $bindings = @(foreach ($alias in ($aliases | Sort-Object -Unique)) {
    $adapter = @($adapters | Where-Object Name -eq $alias)
    $guid = [guid]::Empty
    if ($adapter.Count -ne 1 -or ![guid]::TryParse([string]$adapter[0].InterfaceGuid,[ref]$guid) -or $guid -eq [guid]::Empty) { return }
    @($alias,$guid.ToString('D')) -join '='
  })
  $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $bindings -Compress))
  $sha = [Security.Cryptography.SHA256]::Create()
  try { 'AEG v2 nic-lock ' + [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '') }
  finally { $sha.Dispose() }
}

function Get-FirewallHealth {
  # 只读检查系统防火墙开关状态，绝不擅自修改
  $res = [pscustomobject]@{
    ok             = $true
    activeProfiles = @()
    disabledActive = @()
    disabledAll    = @()
    summary        = '正常'
  }
  try {
    $fwMap = @{}
    foreach ($fp in (Get-NetFirewallProfile -ErrorAction SilentlyContinue)) {
      $fwMap[[string]$fp.Name] = [bool]$fp.Enabled
      if (-not $fp.Enabled) { $res.disabledAll += [string]$fp.Name }
    }
    $conns = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object {
      $_.InterfaceAlias -notmatch '^(Mihomo|Meta|sing-tun|Clash)$'
    })
    $act = @($conns | ForEach-Object { [string]$_.NetworkCategory } | Where-Object { $_ } | Select-Object -Unique)
    if ($act.Count -eq 0) { $act = @('Public') }
    $res.activeProfiles = $act
    foreach ($p in $act) {
      $profile = if ($p -eq 'DomainAuthenticated') { 'Domain' } else { $p }
      if (-not $fwMap.ContainsKey($profile) -or -not $fwMap[$profile]) {
        $res.disabledActive += $p
      }
    }
    if ($res.disabledActive.Count -gt 0) {
      $res.ok = $false
      $res.summary = '当前活跃网络防火墙未开启: ' + ($res.disabledActive -join ',')
    } elseif ($res.disabledAll.Count -gt 0) {
      $res.summary = '当前网络(' + ($act -join ',') + ')已开启；未启用: ' + ($res.disabledAll -join ',')
    } else {
      $res.summary = '全部配置均已开启'
    }
  } catch {
    $res.ok = $false
    $res.summary = '检测失败: ' + $_.Exception.Message
  }
  return $res
}

function Resolve-AppPath($app) {
  $package = Get-OpenAIPackageTarget $app
  if ($package) { return (Resolve-OpenAIPackagePath $app $package) }
  if (Test-PathPinnedProcess $app.process) {
    if ($app.path -and [IO.Path]::IsPathRooted($app.path) -and (Test-Path -LiteralPath $app.path -PathType Leaf)) { return $app.path }
    return
  }
  # 1. 若静态配置路径有效，直接返回（避免运行中同名进程劫持或重复扫 WindowsApps）
  if ($app.path -and (Test-Path -LiteralPath $app.path -PathType Leaf)) { return $app.path }
  # 2. 优先从当前运行进程取真实路径（解决 MSIX/商店版升级后版本号变化导致路径漂移）
  $p = Get-TargetProcs @($app.process) | Select-Object -First 1
  if ($p) { try { if ($p.Path -and (Test-Path $p.Path)) { return $p.Path } } catch { } }
  # 3. 路径为空或已失效（如商店版升级后目录变更），通过 AppxPackage 重新解析最新版本目录
  try {
    $procName = [string]$app.process
    if ($procName) {
      $pkgs = Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.InstallLocation -and (Test-Path $_.InstallLocation) }
      foreach ($pkg in $pkgs) {
        $hits = @(Get-ChildItem -Path $pkg.InstallLocation -Filter $procName -Recurse -Depth 2 -ErrorAction SilentlyContinue)
        $hit = $hits | Where-Object { $_.Name -ceq $procName } | Select-Object -First 1
        if (-not $hit) { $hit = $hits | Select-Object -First 1 }
        if ($hit) { return $hit.FullName }
      }
    }
  } catch { }
  return $null
}

function Test-ProtectedAiProcess([string]$name) {
  return ($name.Trim() -match '^(antigravity|language_server|chatgpt|codex|claude|ego)(\.exe)?$')
}

function Test-ShouldEnforceApp($app) {
  if (-not $app -or -not $app.enabled) { return $false }
  $g = if ($app.PSObject.Properties['group'] -and $app.group) { ([string]$app.group).Trim() } else { 'Auto' }
  return (($g -notin @('DIRECT', 'CN 直连')) -or (Test-ProtectedAiProcess $app.process))
}

function Invoke-Audit([switch]$Fix) {
  # 审计：只允许清单内非 DIRECT 程序的规则；不带 -Program 或程序不在受控清单内，都算越界
  $cfg = Load-Config
  $allowed = New-Object System.Collections.Generic.HashSet[string]
  foreach ($a in $cfg.apps) {
    if (-not (Test-ShouldEnforceApp $a)) { continue }
    $p = Resolve-AppPath $a
    if ($p) { [void]$allowed.Add($p.ToLower()) }
  }
  $bad = @()
  foreach ($r in (Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue)) {
    # Child rules are created only by the tree audit and have no row in apps.json.
    if ($r.DisplayName -match '^AEG child-(block|nic) (.+)$') {
      $childPath = $Matches[2]
      $filterPath = ($r | Get-NetFirewallApplicationFilter).Program
      if ($childPath -ieq $filterPath -and [IO.Path]::IsPathRooted($childPath) -and $r.Direction -eq 'Outbound' -and $r.Action -eq 'Block') { continue }
    }
    $prog = ''
    try { $prog = [string](($r | Get-NetFirewallApplicationFilter).Program) } catch { }
    $ok = $false
    foreach ($p in @($prog -split ';')) {
      $q = $p.Trim().ToLower()
      if ($q -and $allowed.Contains($q)) { $ok = $true }
    }
    if (-not $ok) { $bad += $r }
  }
  if ($Fix -and $bad.Count -gt 0) { $bad | Remove-NetFirewallRule; Write-GuardLog 'audit' ('已清除越界规则 ' + $bad.Count + ' 条') }
  return $bad
}

function Get-RuleCount { return @(Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue).Count }

function Invalidate-TripRuleCache {
  $script:tripRuleCache = @{}
  $script:tripRuleCacheAt = [DateTime]::MinValue
}

function Get-TripRuleCount([switch]$ExcludeOutlet) {
  $now = [DateTime]::UtcNow
  $k = [bool]$ExcludeOutlet
  if ($script:tripRuleCache -and $script:tripRuleCacheAt -and
      (($now - $script:tripRuleCacheAt).TotalSeconds -lt 3) -and
      $script:tripRuleCache.ContainsKey($k)) {
    return [int]$script:tripRuleCache[$k]
  }
  $allTrips = @(Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'AEG TRIP *' })
  if (-not $script:tripRuleCache) { $script:tripRuleCache = @{} }
  $script:tripRuleCache[$false] = $allTrips.Count
  $script:tripRuleCache[$true]  = @($allTrips | Where-Object { $_.DisplayName -notlike 'AEG TRIP outlet *' }).Count
  $script:tripRuleCacheAt = $now
  return [int]$script:tripRuleCache[$k]
}

function Clear-Rules {
  foreach ($grpName in @($script:Group, 'AgentEgressGuard-Hardening', 'AgentEgressGuard-Hardening-DNS', 'AgentEgressGuard-Hardening-Trip')) {
    Get-NetFirewallRule -Group $grpName -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
  }
  Invalidate-TripRuleCache
  $st = Load-GuardState
  if ($st) {
    $st.tripped = $false; $st.tripRules = 0; $st.tripReason = ''
    Save-GuardState $st
  }
}

function Add-ProgramNicLock([string]$program, [string[]]$nics) {
  if (-not $program -or -not $nics -or $nics.Count -eq 0) { return $false }
  $dname = 'AEG nic-lock ' + $program
  if (Get-NetFirewallRule -DisplayName $dname -ErrorAction SilentlyContinue) { return $false }
  try {
    New-NetFirewallRule -DisplayName $dname -Group $script:Group -Direction Outbound -Program $program -Protocol Any -InterfaceAlias $nics -Action Block -Profile Any | Out-Null
    return $true
  } catch {
    # 若部分系统不支持数组传参或某别名异常，降级逐网卡建规则
    $added = $false
    foreach ($nic in $nics) {
      $subName = $dname + ' [' + $nic + ']'
      if (-not (Get-NetFirewallRule -DisplayName $subName -ErrorAction SilentlyContinue)) {
        try {
          New-NetFirewallRule -DisplayName $subName -Group $script:Group -Direction Outbound -Program $program -Protocol Any -InterfaceAlias $nic -Action Block -Profile Any | Out-Null
          $added = $true
        } catch { }
      }
    }
    return $added
  }
}

function Install-Rules($cfg) {
  $lock = [IO.File]::Open((Join-Path $script:DataDir 'apply.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
  try { Set-GuardRules $cfg } finally { $lock.Dispose() }
}

function Set-GuardRules($cfg, [switch]$Preview) {
  $changes = @()
  if ($cfg.mode -eq 'Lock' -and (Test-TunActive)) {
    throw '检测到 TUN 正在运行：Lock 模式会把受管程序彻底掐断。请改用 KillSwitch 模式（兼容 TUN 且物理网卡 0ms 硬锁），或在 Clash 里关掉 TUN 再上 Lock。'
  }
  $nics = @()
  if ($cfg.mode -eq 'KillSwitch') {
    $nics = @(Get-NonTunInterfaceAliases)
    if ($nics.Count -eq 0) { throw '未检测到可锁定的物理/非 TUN 网卡，拒绝下发空规则。' }
    $nicSignature = Get-NicLockSignature $nics
    if (!$nicSignature) { throw '无法核实非 TUN 网卡 GUID，保留原规则。' }
  }
  $made = @(@(foreach ($app in $cfg.apps) {
    if (-not (Test-ShouldEnforceApp $app)) { continue }
    $p = Resolve-AppPath $app
    if (-not $p) { throw ("程序路径未解析，已保留原规则: " + $app.name) }
    $p
    foreach ($proc in (Get-ManagedTargetProcs @($app))) { if ($proc.Path) { $proc.Path } }
  }) | Sort-Object -Unique)
  $old = @(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object {
    $_.Group -eq $script:Group -and $_.DisplayName -match '^AEG (nic-lock|dns|dns-tcp|lock) '
  })
  $keep = @{}
  $added = @()
  try {
    foreach ($p in ($made | Sort-Object -Unique)) {
      $kinds = if ($cfg.mode -eq 'KillSwitch') { 'nic-lock' } elseif ($cfg.mode -eq 'Lock') { 'dns','dns-tcp','lock' } else { 'dns','dns-tcp' }
      foreach ($kind in $kinds) {
        $label = "AEG $kind $p"
        $argsRule = @{ DisplayName=$label; Group=$script:Group; Direction='Outbound'; Program=$p; Action='Block'; Profile='Any'; Protocol='Any' }
        if ($kind -like 'dns*') {
          $argsRule.Protocol = if ($kind -eq 'dns') { 'UDP' } else { 'TCP' }
          $argsRule.RemotePort = 53
        }
        if ($kind -eq 'nic-lock') { $argsRule.InterfaceAlias = $nics }
        $signature = if ($kind -eq 'nic-lock') { $nicSignature } else { 'AEG v1 ' + $kind + ' ' }
        $match = $old | Where-Object { $_.DisplayName -eq $label -and $_.Description -eq $signature -and $_.Enabled -eq 'True' } | Select-Object -First 1
        if (-not $match) {
          if ($Preview) { $changes += "+ $label"; continue }
          $match = New-NetFirewallRule @argsRule -Description $signature -ErrorAction Stop
          $added += $match
        }
        if ($Preview) { $keep[$match.Name] = $true; continue }
        $active = Get-NetFirewallRule -PolicyStore ActiveStore -Name $match.Name -ErrorAction Stop
        if ($active.Enabled -ne 'True' -or $active.Action -ne 'Block' -or $active.Direction -ne 'Outbound') { throw "规则未生效: $label" }
        $keep[$match.Name] = $true
      }
    }
  } catch {
    foreach ($rule in $added) { $rule | Remove-NetFirewallRule }
    throw
  }
  if ($Preview) {
    foreach ($rule in $old) { if (-not $keep.ContainsKey($rule.Name)) { $changes += "- $($rule.DisplayName)" } }
    return $changes
  }
  foreach ($rule in $old) {
    if (-not $keep.ContainsKey($rule.Name)) { $rule | Remove-NetFirewallRule }
  }
  Write-GuardLog 'install' ('mode=' + $cfg.mode + ' rules=' + (Get-RuleCount) + ' nics=' + ($nics -join ',') + ' apps=' + ($made -join ';'))
  return $made
}

function Add-IpBlock([string]$ip, [string]$program) {
  # 关键：IP 阻断必须按程序限定，绝不下全局规则，否则会波及无关软件
  if (-not $program) { return $false }
  $name = 'AEG block ' + (Split-Path -Leaf $program) + ' ' + $ip
  if (Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue) { return $false }
  New-NetFirewallRule -DisplayName $name -Group $script:Group -Direction Outbound -Program $program -RemoteAddress $ip -Action Block -Profile Any | Out-Null
  return $true
}

# ---- Clash Pipe 闭环监控与熔断 ----
function Resolve-ActiveMihomoPipe([string]$configuredPipe) {
  try {
    $live = @([IO.Directory]::GetFiles('\\.\pipe\') | ForEach-Object { [IO.Path]::GetFileName($_) })
    if ($configuredPipe -and ($live -contains $configuredPipe)) { return $configuredPipe }
    $cand = $live | Where-Object { $_ -like 'verge-mihomo-production*' } | Select-Object -First 1
    if (-not $cand) { $cand = $live | Where-Object { $_ -eq 'verge-mihomo' } | Select-Object -First 1 }
    if (-not $cand) { $cand = $live | Where-Object { $_ -like 'verge-mihomo*' } | Select-Object -First 1 }
    if ($cand) { return $cand }
  } catch { }
  return $configuredPipe
}

function Get-ClashPipeConfig {
  $base   = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
  $vergeCfg = Join-Path $base 'config.yaml'
  $cfgKey = ''
  if (Test-Path -LiteralPath $vergeCfg) {
    try {
      $fi = Get-Item -LiteralPath $vergeCfg -ErrorAction Stop
      $cfgKey = "$base|$($fi.LastWriteTimeUtc.Ticks)|$($fi.Length)"
    } catch { }
  } else {
    $cfgKey = "$base|missing"
  }
  $now = [DateTime]::UtcNow
  if ($script:pipeCfgCache -and $script:pipeCfgKey -eq $cfgKey -and $script:pipeCfgAt -and (($now - $script:pipeCfgAt).TotalSeconds -lt 5)) {
    return $script:pipeCfgCache
  }
  if (-not $script:pipeParsedCache -or $script:pipeParsedKey -ne $cfgKey) {
    $pipe   = 'verge-mihomo'
    $secret = 'set-your-secret'
    if (Test-Path -LiteralPath $vergeCfg) {
      try {
        foreach ($line in [IO.File]::ReadAllLines($vergeCfg, [Text.Encoding]::UTF8)) {
          if ($line -match '^\s*external-controller-pipe:\s*(.+?)\s*$') {
            $pv = $matches[1].Trim('"', "'", ' ')
            if ($pv -match '([^\\]+)$') { $pipe = $matches[1] }
          } elseif ($line -match '^\s*secret:\s*(.+?)\s*$') {
            $sv = $matches[1].Trim('"', "'", ' ')
            if ($sv) { $secret = $sv }
          }
        }
      } catch { }
    }
    $script:pipeParsedCache = @{ pipe = $pipe; secret = $secret }
    $script:pipeParsedKey = $cfgKey
  }
  $resolvedPipe = Resolve-ActiveMihomoPipe $script:pipeParsedCache.pipe
  $res = @{ base = $base; pipe = $resolvedPipe; secret = $script:pipeParsedCache.secret }
  $script:pipeCfgCache = $res
  $script:pipeCfgKey = $cfgKey
  $script:pipeCfgAt = $now
  return $res
}

function Invoke-ClashPipe([string]$method, [string]$path, [string]$json, [int]$readTimeoutMs = 0) {
  $pc = Get-ClashPipeConfig
  try {
    $p = [IO.Pipes.NamedPipeClientStream]::new('.', $pc.pipe, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::Asynchronous)
    $p.Connect(350)
    $crlf = [string]([char]13) + [string]([char]10)
    $head = $method + ' ' + $path + ' HTTP/1.0' + $crlf + 'Host: localhost' + $crlf + 'Authorization: Bearer ' + $pc.secret + $crlf
    $bodyBytes = New-Object byte[] 0
    if ($json) {
      $bodyBytes = [Text.Encoding]::UTF8.GetBytes($json)
      $head += 'Content-Type: application/json' + $crlf + 'Content-Length: ' + $bodyBytes.Length + $crlf
    }
    $head += $crlf
    $hb = [Text.Encoding]::UTF8.GetBytes($head)
    $all = New-Object byte[] ($hb.Length + $bodyBytes.Length)
    [Array]::Copy($hb, 0, $all, 0, $hb.Length)
    [Array]::Copy($bodyBytes, 0, $all, $hb.Length, $bodyBytes.Length)
    $p.Write($all, 0, $all.Length)
    $buf = New-Object byte[] 8192
    $responseBytes = [IO.MemoryStream]::new()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
      if ($readTimeoutMs -gt 0) {
        $pending = $p.ReadAsync($buf, 0, $buf.Length)
        $remaining = [Math]::Max(0, $readTimeoutMs - [int]$clock.ElapsedMilliseconds)
        if (-not $pending.Wait($remaining)) { return '' }
        $n = $pending.Result
      } else { $n = $p.Read($buf, 0, $buf.Length) }
      if ($n -le 0) { break }
      $responseBytes.Write($buf, 0, $n)
    }
    $raw = [Text.Encoding]::UTF8.GetString($responseBytes.GetBuffer(), 0, [int]$responseBytes.Length)
    $idx = $raw.IndexOf($crlf + $crlf)
    if ($idx -ge 0) { return $raw.Substring($idx + 4) }
    $idx2 = $raw.IndexOf([string]([char]10) + [string]([char]10))
    if ($idx2 -ge 0) { return $raw.Substring($idx2 + 2) }
    return $raw
  } catch { $script:pipeCfgAt = [DateTime]::MinValue; return '' } finally { if ($responseBytes) { $responseBytes.Dispose() }; if ($p) { $p.Dispose() } }
}

function Close-ClashConnection([string]$id) {
  if (-not $id) { return }
  [void](Invoke-ClashPipe 'DELETE' ('/connections/' + $id) '' 1500)
}

function Resolve-ClashLeafNode($proxiesObj, [string]$startName) {
  $cur = $startName
  if (-not $cur -or -not $proxiesObj) { return '' }
  $pNames = @($proxiesObj.PSObject.Properties.Name)
  for ($hop = 0; $hop -lt 8; $hop++) {
    if ($pNames -notcontains $cur) { break }
    $obj = $proxiesObj.$cur
    if ($obj.PSObject.Properties['now'] -and $obj.now) {
      $nxt = [string]$obj.now
      if ($nxt -eq $cur) { break }
      $cur = $nxt
    } else {
      break
    }
  }
  return $cur
}

function Test-ClashProtectedRules($cfg, $rules, $proxies) {
  $protected = @{}
  $allowedDirect = @{}
  foreach ($app in $cfg.apps) {
    if (-not $app.enabled -or -not $app.process) { continue }
    $name = ([string]$app.process).Trim() -replace '(?i)\.exe$', ''
    if (Test-ShouldEnforceApp $app) {
      if (Test-PathPinnedProcess $name) {
        if (-not $app.path -or -not [IO.Path]::IsPathRooted($app.path)) { return $false }
        $name = 'path:' + $app.path
      }
      $protected[$name] = $true
    }
    else { $allowedDirect[$name] = $true }
  }
  if (-not $protected.Count) { return $true }

  $rejects = @{}
  foreach ($rule in $rules) {
    if ($rule.type -ieq 'AND' -and $rule.proxy -ieq 'REJECT' -and
        $rule.payload -match '^\(\((ProcessName|ProcessPath),([^(),]+)\) && \((GeoSite,cn|GeoIP,cn|Network,udp)\)\)$') {
      $name = if ($Matches[1] -eq 'ProcessPath') { 'path:' + $Matches[2] } else { $Matches[2] -replace '(?i)\.exe$', '' }
      $predicate = $Matches[3]
      if (-not $rejects.ContainsKey($name)) { $rejects[$name] = @{} }
      $rejects[$name][$predicate] = $true
      continue
    }
    if ($rule.type -notin 'ProcessName','ProcessPath') { return $false }
    $name = if ($rule.type -eq 'ProcessPath') { 'path:' + $rule.payload } else { ([string]$rule.payload) -replace '(?i)\.exe$', '' }
    if ($protected.ContainsKey($name)) {
      if ($rule.proxy -ine 'REJECT' -and $rule.proxy -ine 'REJECT-DROP') {
        if (-not $rejects.ContainsKey($name) -or $rejects[$name].Count -ne 3) { return $false }
        $leaf = Resolve-ClashLeafNode $proxies $rule.proxy
        if (-not $leaf) { return $false }
        $node = $proxies.PSObject.Properties[$leaf]
        if (-not $node -or $node.Value.type -notin @('Shadowsocks','ShadowsocksR','Socks5','Http','Vmess','Vless','Trojan','Hysteria','Hysteria2','WireGuard','Tuic','SSH','Snell','AnyTLS','Mieru') -or
            $leaf -match '香港|台湾|臺灣|澳门|(?i)\b(?:HK|TW|MO|Hong\s*Kong|Taiwan|Macau|Macao)\b') { return $false }
      }
      $protected.Remove($name)
      if (-not $protected.Count) { return $true }
    } elseif (-not ($rule.proxy -in @('DIRECT', 'CN 直连') -and $allowedDirect.ContainsKey($name))) {
      return $false
    }
  }
  return $false
}

function Get-ClashChildPrefix($rules, $proxies, [string[]]$knownPaths) {
  $paths = @()
  $i = 0
  while (($i + 3) -lt $rules.Count) {
    $route = $rules[$i + 3]
    if ($route.type -ine 'ProcessPath' -or $route.proxy -cne 'AEG 专用出口' -or $route.payload -notin $knownPaths) { break }
    $path = [string]$route.payload
    $clauses = @('GeoSite,cn','GeoIP,cn','Network,udp')
    $complete = $true
    for ($j = 0; $j -lt 3; $j++) {
      $rule = $rules[$i + $j]
      if ($rule.type -ine 'AND' -or $rule.proxy -ine 'REJECT' -or $rule.payload -ine "((ProcessPath,$path) && ($($clauses[$j])))") {
        $complete = $false
        break
      }
    }
    if (-not $complete) { break }
    $paths += $path
    $i += 4
  }
  $nodes = @($proxies.'AEG 专用出口'.all | Where-Object { $_ })
  if (-not $nodes.Count -or @($nodes | Where-Object {
    $proxies.$_.type -notin @('Shadowsocks','ShadowsocksR','Socks5','Http','Vmess','Vless','Trojan','Hysteria','Hysteria2','WireGuard','Tuic','SSH','Snell','AnyTLS','Mieru') -or
      $_ -match '香港|台湾|臺灣|澳门|(?i)\b(?:HK|TW|MO|Hong\s*Kong|Taiwan|Macau|Macao)\b'
  }).Count) { $paths = @() }
  [pscustomobject]@{Count=$i;Paths=$paths}
}

function Test-ClashOutlet([string]$node, $health) {
  $route = '/proxies/' + [uri]::EscapeDataString($node) + '/delay?timeout=5000'
  foreach ($probe in @(
    @{name='HTTPS 出口';urls=@('https://www.gstatic.com/generate_204','https://cp.cloudflare.com/generate_204');status=204},
    @{name='DoH';urls=@('https://dns.google/dns-query?dns=AAABAAABAAAAAAAAB2V4YW1wbGUDY29tAAABAAE','https://cloudflare-dns.com/dns-query?dns=AAABAAABAAAAAAAAB2V4YW1wbGUDY29tAAABAAE');status=200}
  )) {
    $passed = $false
    $failures = @(foreach ($url in $probe.urls) {
      $uri = $route + '&expected=' + $probe.status + '&url=' + [uri]::EscapeDataString($url)
      $clock = [Diagnostics.Stopwatch]::StartNew()
      $raw = ''
      try {
        $raw = Invoke-ClashPipe GET $uri '' 6500
        $result = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($null -ne $result.delay -and $result.delay -ge 0) {
          $passed = $true
          break
        }
        $detail = if ($result.message) { $result.message } else { '未收到有效探测响应' }
      } catch { $detail = '探测响应无法解析' }
      $elapsed = $clock.ElapsedMilliseconds
      [pscustomobject]@{
        host = ([uri]$url).Host
        elapsedMs = $elapsed
        error = $detail
        timeout = ($detail -match '\b(?:timeout|timed out|deadline exceeded)\b' -or (-not $raw -and $elapsed -ge 6500))
      }
    })
    if (-not $passed) {
      $event = if ($probe.name -eq 'DoH') {
        'outlet-doh-failure'
      } elseif ($probe.status -eq 204 -and $failures.Count -eq 2 -and $failures[0].timeout -and $failures[1].timeout) {
        'outlet-dual-timeout'
      }
      if ($event) {
        try {
          $entry = [ordered]@{
            node = $node
            probes = $failures
            outletBeforeProbes = if ($health) { $health.outletStates[$node] }
          }
          Write-GuardLog $event ($entry | ConvertTo-Json -Depth 5 -Compress)
        } catch { }
      }
      $details = ($failures | ForEach-Object { "$($_.host)：$($_.error)" }) -join '；'
      return "$node $($probe.name)失败：$details"
    }
  }
  return ''
}

function Update-ClashOutletTrips($cfg, $routes, $history, $health) {
  $results = @{}
  $checkedPaths = @{}
  $statuses = @(foreach ($app in $cfg.apps) {
    if (-not (Test-ShouldEnforceApp $app)) { continue }
    $path = Resolve-AppPath $app
    if (-not $path -or $checkedPaths.ContainsKey($path)) { continue }
    $key = if (Test-PathPinnedProcess $app.process) { 'path:' + $path } else { $app.process -replace '(?i)\.exe$', '' }
    $node = $routes[$key]
    if (-not $node) { continue }
    $checkedPaths[$path] = $true
    if (-not $results.ContainsKey($node)) { $results[$node] = Test-ClashOutlet $node $health }
    $reason = $results[$node]
    $name = 'AEG TRIP outlet ' + $path
    $rules = @(Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue | Where-Object DisplayName -eq $name)
    $prior = $history[$path]
    if ($prior -and $prior.node -and $prior.node -ne $node) {
      try { Write-GuardLog 'route-change' "$($app.process) · $($prior.node) => $node · 路由采样变化，原因未确认" | Out-Null } catch { }
    }
    $count = 0
    $recovered = $false
    if ($reason) {
      if (-not $rules.Count) {
        New-NetFirewallRule -DisplayName $name -Group $script:Group -Direction Outbound -Program $path -Protocol Any -Action Block -Profile Any -ErrorAction Stop | Out-Null
        if (Get-Command Invalidate-TripRuleCache -ErrorAction SilentlyContinue) { Invalidate-TripRuleCache }
        try { Write-GuardLog 'trip' "$($app.process) · $reason" | Out-Null } catch { }
      }
    } elseif ($rules.Count) {
      $count = if ($prior -and $prior.node -eq $node) { $prior.count + 1 } else { 1 }
      if ($count -ge 2) {
        $rules | Where-Object { ($_ | Get-NetFirewallApplicationFilter).Program -ieq $path } | Remove-NetFirewallRule -ErrorAction Stop
        if (Get-Command Invalidate-TripRuleCache -ErrorAction SilentlyContinue) { Invalidate-TripRuleCache }
        $recovered = -not @(Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue | Where-Object DisplayName -eq $name).Count
        if ($recovered) { try { Write-GuardLog 'recover' "$($app.process) · $node · 已自动解除出口熔断" | Out-Null } catch { } }
      }
    } elseif ($prior -and $prior.node -eq $node) {
      $recovered = $prior.recovered
    }
    $history[$path] = @{node=$node;count=$count;recovered=$recovered}
    if ($reason) { "$($app.process) · $reason" }
    elseif ($recovered) { "$($app.process) · $node · 健康检查 2/2 · 已自动解除出口熔断" }
    elseif ($rules.Count) { "$($app.process) · $node · 健康检查 $count/2" }
  })
  foreach ($path in @($history.Keys)) {
    if (-not $checkedPaths.ContainsKey($path)) { $history.Remove($path) }
  }
  return ($statuses -join ' | ')
}
function Get-ClashHealth($cfg, [string[]]$childPaths = @()) {
  $proxyAlive = Test-ProxyAlive ([int]$cfg.proxyPort) 400
  $tunActive = Test-TunActive
  $mode = 'unknown'
  $rulesPresent = $false
  $leakConns = @()
  $reason = ''
  $childRoutes = @()
  $outletRoutes = @{}
  $outletStates = @{}
  try {
    $info = Invoke-ClashPipe 'GET' '/configs' '' 1500 | ConvertFrom-Json
    if ($info.mode) { $mode = [string]$info.mode }
    if ($mode -ne 'rule') { throw "Clash 未运行在规则模式 ($mode)" }
    $proxiesRaw = Invoke-ClashPipe 'GET' '/proxies' '' 1500
    $rulesRaw   = Invoke-ClashPipe 'GET' '/rules' '' 1500
    if (-not $script:clashJsonCache) { $script:clashJsonCache = @{} }
    $getCachedJson = {
      param([string]$cacheKey, [string]$rawText)
      if (-not $rawText) { return $null }
      $sha = [Security.Cryptography.SHA256]::Create()
      try {
        $sig = "$($rawText.Length):" + [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($rawText)))
      } finally { $sha.Dispose() }
      $entry = $script:clashJsonCache[$cacheKey]
      if ($entry -and $entry.sig -eq $sig) { return $entry.obj }
      $parsed = $rawText | ConvertFrom-Json
      $script:clashJsonCache[$cacheKey] = @{ sig = $sig; obj = $parsed }
      return $parsed
    }
    $proxies = (& $getCachedJson 'proxies' $proxiesRaw).proxies
    $rules   = (& $getCachedJson 'rules' $rulesRaw).rules
    if (-not $childPaths.Count) {
      $childPaths = @(Get-GuardChildRules | Get-NetFirewallApplicationFilter | Select-Object -ExpandProperty Program -Unique)
    }
    $prefix = Get-ClashChildPrefix $rules $proxies $childPaths
    $rootRules = @($rules | Select-Object -Skip $prefix.Count)
    $rulesPresent = $proxies -and $rootRules -and (Test-ClashProtectedRules $cfg $rootRules $proxies)
    $childRoutes = $prefix.Paths
    $openChildPaths = @(Get-GuardChildRules | Where-Object DisplayName -like 'AEG child-nic *' | Get-NetFirewallApplicationFilter | Select-Object -ExpandProperty Program -Unique)
    if (@($openChildPaths | Where-Object { $_ -notin $childRoutes }).Count) {
      $rulesPresent = $false
      throw '已允许 TUN 的助手缺少完整专用路由'
    }
    if (-not $rulesPresent) { throw '受管进程规则缺失、被抢先匹配或出口不合规' }
    foreach ($route in $rootRules | Where-Object { $_.type -in 'ProcessName','ProcessPath' }) {
      $key = if ($route.type -eq 'ProcessPath') { 'path:' + $route.payload } else { $route.payload -replace '(?i)\.exe$', '' }
      if (-not $outletRoutes.ContainsKey($key)) {
        $node = Resolve-ClashLeafNode $proxies $route.proxy
        $outletRoutes[$key] = $node
        if ($node -and -not $outletStates.ContainsKey($node)) {
          $proxy = $proxies.PSObject.Properties[$node].Value
          $outletStates[$node] = [ordered]@{
            mode = $mode
            proxyAlive = $proxyAlive
            tunActive = $tunActive
            nodeType = $proxy.type
            nodeAlive = $proxy.alive
          }
        }
      }
    }

    $connState = Invoke-ClashPipe 'GET' '/connections' '' 1500 | ConvertFrom-Json
    if (-not $connState -or -not $connState.PSObject.Properties['connections']) { throw '无法核实 Clash 实际连接出口' }
    $managedApps = @($cfg.apps | Where-Object { Test-ShouldEnforceApp $_ })
    foreach ($conn in $connState.connections) {
      $process = [string]$conn.metadata.process
      if (-not $process -and $conn.metadata.processPath) { $process = Split-Path -Leaf $conn.metadata.processPath }
      if (-not (Test-ManagedProcess $managedApps $process $conn.metadata.processPath) -and $conn.metadata.processPath -notin $childPaths) { continue }
      $exitNode = [string](@($conn.chains)[0])
      if (-not $exitNode -or $exitNode -in @('DIRECT','PASS','COMPATIBLE') -or $exitNode -match '香港|台湾|臺灣|澳门|(?i)\b(?:HK|TW|MO|Hong\s*Kong|Taiwan|Macau|Macao)\b') {
        $leakConns += [pscustomobject]@{id=$conn.id;process=$process;host=$conn.metadata.host;exitNode=$exitNode}
      }
    }
    if ($leakConns.Count) { throw '检测到受管应用使用未授权出口' }
  } catch { $reason = $_.Exception.Message }

  [pscustomobject]@{
    proxyAlive=$proxyAlive; tunActive=$tunActive; pipeOk=($mode -ne 'unknown')
    mode=$mode; rulesPresent=[bool]$rulesPresent; rulesMissing=(-not $rulesPresent -and $mode -eq 'rule')
    outletRoutes=$outletRoutes; outletStates=$outletStates; childRoutes=$childRoutes; liveRules=$rules; badGroups=@(); leakConns=$leakConns; pipeDownWithTun=($tunActive -and $mode -eq 'unknown')
    clashStopped=($mode -eq 'unknown' -and -not $proxyAlive); safe=(-not $reason); tripReason=$reason
  }
}

$script:lastTripFailed = $false

function Enable-KillSwitchTrip($cfg, [string]$reason, [switch]$SkipPipeClose) {
  $managedApps = @($cfg.apps | Where-Object { Test-ShouldEnforceApp $_ })
  $unresolvedApps = @()
  $paths = @(foreach ($app in $managedApps) {
    $resolved = Resolve-AppPath $app
    $procPaths = @(foreach ($proc in (Get-ManagedTargetProcs @($app))) {
      if ($proc.Path) { $proc.Path }
    })
    if ($resolved) { $resolved }
    foreach ($pp in $procPaths) { $pp }
    if (-not $resolved -and $procPaths.Count -eq 0) {
      $unresolvedApps += ([string]$app.process)
    }
  })
  $paths += @(Get-GuardChildRules | Get-NetFirewallApplicationFilter | Select-Object -ExpandProperty Program -Unique)
  $targetPaths = @($paths | Where-Object { $_ } | Sort-Object -Unique)
  $tripped = @()
  $newlyTripped = @()
  $failedPaths = @()
  $activeTrips = @(Get-NetFirewallRule -PolicyStore ActiveStore -Group $script:Group -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'AEG TRIP *' })
  foreach ($p in $targetPaths) {
    try {
      $dname = 'AEG TRIP ' + $p
      $active = @($activeTrips | Where-Object {
        $_.DisplayName -eq $dname -and $_.Enabled -eq 'True' -and $_.Action -eq 'Block' -and $_.Direction -eq 'Outbound' -and
          ($_ | Get-NetFirewallApplicationFilter -ErrorAction Stop).Program -ieq $p
      })
      if (-not $active.Count) {
        $rule = New-NetFirewallRule -DisplayName $dname -Group $script:Group -Direction Outbound -Program $p -Protocol Any -Action Block -Profile Any -ErrorAction Stop
        $active = Get-NetFirewallRule -PolicyStore ActiveStore -Name $rule.Name -ErrorAction Stop
        if ($active.Enabled -ne 'True' -or $active.Action -ne 'Block') { throw '熔断规则未生效' }
        $newlyTripped += $p
      }
      $tripped += $p
    } catch {
      $failedPaths += $p
      Write-GuardLog 'error' "熔断失败：$p ($($_.Exception.Message))"
    }
  }
  if ($newlyTripped.Count -gt 0 -and (Get-Command Invalidate-TripRuleCache -ErrorAction SilentlyContinue)) { Invalidate-TripRuleCache }

  # 只掐断受管进程的 Clash 现有连接，绝不影响其它软件（即使路径未解析也按进程名兜底掐断）
  if (-not $SkipPipeClose -and $managedApps.Count -gt 0) {
    $cRaw = Invoke-ClashPipe 'GET' '/connections' '' 1500
    if ($cRaw) {
      try {
        $cj = $cRaw | ConvertFrom-Json
        foreach ($conn in $cj.connections) {
          $mp = [string]$conn.metadata.process
          if (-not $mp -and $conn.metadata.processPath) { $mp = Split-Path -Leaf $conn.metadata.processPath }
          if ((Test-ManagedProcess $managedApps $mp $conn.metadata.processPath) -or $conn.metadata.processPath -in $targetPaths) {
            Close-ClashConnection ([string]$conn.id)
          }
        }
      } catch { }
    }
  }

  $partialFailure = ($failedPaths.Count -gt 0 -or $unresolvedApps.Count -gt 0)
  $script:lastTripFailed = $partialFailure
  if ($partialFailure) {
    $detail = @()
    if ($failedPaths.Count -gt 0) { $detail += ('规则失败=' + ($failedPaths -join ',')) }
    if ($unresolvedApps.Count -gt 0) { $detail += ('路径未解析=' + ($unresolvedApps -join ',')) }
    Write-GuardLog 'trip-failed' ("熔断覆盖不完整 ($reason)：成功=$($tripped.Count)/$($targetPaths.Count)；" + ($detail -join '；'))
  }

  $tripKey = "$reason|$($tripped.Count)|$partialFailure"
  if ($newlyTripped.Count -gt 0 -or $tripKey -ne $script:lastTripLogKey) {
    Write-GuardLog 'trip' ("已触发全接口熔断断网 ($reason)，受管程序=$($tripped.Count)/$($targetPaths.Count)")
    $script:lastTripLogKey = $tripKey
  }
  if ($cfg.kill) {
    foreach ($pr in (Get-ManagedTargetProcs $managedApps)) {
      try { Stop-Process -Id $pr.Id -Force -ErrorAction Stop; Write-GuardLog 'kill' ('熔断杀进程 pid=' + $pr.Id + ' ' + $pr.Name) } catch { }
    }
  }
}

function Disable-KillSwitchTrip([switch]$KeepOutletTrips) {
  $tripRules = @(Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'AEG TRIP *' -and (-not $KeepOutletTrips -or $_.DisplayName -notlike 'AEG TRIP outlet *') })
  if ($tripRules.Count -gt 0) {
    $tripRules | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    if (Get-Command Invalidate-TripRuleCache -ErrorAction SilentlyContinue) { Invalidate-TripRuleCache }
    $script:lastTripLogKey = ''
    $script:lastTripFailed = $false
    Write-GuardLog 'recover' ('已解除全接口熔断断网 (' + $tripRules.Count + ' 条)')
  }
}

function Get-WatchPauseFile {
  $session = (Get-Process -Id $PID).SessionId
  $login = Get-Process winlogon | Where-Object SessionId -eq $session | Select-Object -First 1
  if (!$login.StartTime) { throw '无法确认登录会话。' }
  Join-Path $script:DataDir ('pause-' + $login.StartTime.ToUniversalTime().Ticks)
}

function Test-WatchReady($cfg, [switch]$RepairPackagePaths) {
  $script:waitReason = '防火墙、应用路径或规则待确认'
  $health = Get-ClashHealth $cfg
  if (!$health.safe) { $script:waitReason = 'Clash 规则或出口未就绪' }
  if ($health.tripReason -eq '已允许 TUN 的助手缺少完整专用路由') { $script:waitReason = '助手缺少专用路由' }
  if (!$health.tunActive) { $script:waitReason = 'TUN 未就绪' }
  if (!$health.proxyAlive) { $script:waitReason = '代理未就绪' }
  if (-not ($health.proxyAlive -and $health.tunActive -and $health.mode -eq 'rule' -and
      $health.rulesPresent -and $health.safe -and (Get-FirewallHealth).ok)) { return $false }

  $active = @(Get-NetFirewallRule -PolicyStore ActiveStore -Group $script:Group -ErrorAction SilentlyContinue |
    Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Block' -and $_.Direction -eq 'Outbound' } |
    Select-Object -ExpandProperty DisplayName)
  $apps = @($cfg.apps | Where-Object { Test-ShouldEnforceApp $_ })
  $kinds = if ($cfg.mode -eq 'KillSwitch') { 'nic-lock' } elseif ($cfg.mode -eq 'Lock') { 'dns','dns-tcp','lock' } else { 'dns','dns-tcp' }
  $missing = @()
  foreach ($app in $apps) {
    $path = Resolve-AppPath $app
    if (!$path) {
      $script:waitReason = "$($app.name) 的安装路径待确认"
      return $false
    }
    foreach ($kind in $kinds) {
      if ("AEG $kind $path" -in $active) { continue }
      $script:waitReason = "$($app.name) 的新版路径缺少防火墙规则"
      if (!$RepairPackagePaths -or $kind -ne 'nic-lock' -or !(Get-OpenAIPackageTarget $app)) { return $false }
      $missing += $path
    }
  }
  if ($missing.Count) {
    $repairLock = $null
    $added = @()
    try {
      $repairLock = [IO.File]::Open((Join-Path $script:DataDir 'apply.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
      $nics = @(Get-NonTunInterfaceAliases)
      if (!$nics.Count) { return $false }
      foreach ($path in ($missing | Sort-Object -Unique)) {
        $label = "AEG nic-lock $path"
        $rule = @(Get-NetFirewallRule -PolicyStore ActiveStore -Group $script:Group | Where-Object DisplayName -eq $label)
        if (!$rule.Count) {
          $created = New-NetFirewallRule -DisplayName $label -Group $script:Group -Direction Outbound -Program $path -Protocol Any -InterfaceAlias $nics -Action Block -Profile Any -ErrorAction Stop
          $added += $created
          $rule = @(Get-NetFirewallRule -PolicyStore ActiveStore -Group $script:Group | Where-Object DisplayName -eq $label)
        }
        if ($rule.Count -ne 1 -or $rule.Enabled -ne 'True' -or $rule.Action -ne 'Block' -or $rule.Direction -ne 'Outbound' -or
            ($rule | Get-NetFirewallApplicationFilter).Program -ine $path -or
            @(Compare-Object $nics @($rule | Get-NetFirewallInterfaceFilter | Select-Object -ExpandProperty InterfaceAlias)).Count) {
          throw "无法验证新版路径规则：$path"
        }
      }
    } catch {
      foreach ($rule in $added) { $rule | Remove-NetFirewallRule -ErrorAction SilentlyContinue }
      $script:waitReason = '新版路径防火墙规则未能验证'
      return $false
    } finally {
      if ($repairLock) { $repairLock.Dispose() }
    }
    foreach ($rule in $added) { Write-GuardLog 'path-update' "计划任务已补齐新版路径防火墙规则：$($rule.DisplayName)" }
    # Re-evaluate the normal gate after the repair. The GUI remains read-only.
    return (Test-WatchReady $cfg)
  }
  return ($apps.Count -gt 0)
}

function Start-GuardWatch($cfg, [switch]$Scheduled) {
  $watchScript = Join-Path $script:HereDir 'AgentEgressGuard.Gui.ps1'
  $mutex = [Threading.Mutex]::new($false, 'Global\AgentEgressGuard.Watch')
  try {
    do {
      $acquired = $false
      try {
        try { $acquired = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $acquired = $true }
        if ($acquired -and -not (Get-WatchProcess $watchScript)) {
          if ($Scheduled -and (Test-Path -LiteralPath $script:ConfigPath)) {
            $cfg = Load-Config
            $ready = Test-WatchReady $cfg -RepairPackagePaths
            if (!$ready) {
              $now = [datetime]::UtcNow
              if (!$lastWait -or ($now - $lastWait).TotalSeconds -ge 15 -or $previousReason -ne $script:waitReason) {
                $record = @{time=$now.ToString('o'); pid=$PID; reason=$script:waitReason}
                $record | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $script:DataDir 'watch-wait.json') -Encoding UTF8
                $lastWait = $now
                $previousReason = $script:waitReason
              }
            }
          } else {
            $ready = -not $Scheduled
          }
          if ($ready) {
            $proc = Get-Process -Id $PID
            @{Id=$PID; StartTicks=[string]$proc.StartTime.ToUniversalTime().Ticks} |
              ConvertTo-Json -Compress | Set-Content -LiteralPath (Get-WatchPidFile) -Encoding ASCII
            try { Invoke-WatchLoop $cfg }
            finally { Remove-Item -LiteralPath (Get-WatchPidFile) -ErrorAction SilentlyContinue }
            return
          }
        }
      } finally {
        if ($acquired) { $mutex.ReleaseMutex() }
      }
      if ($Scheduled) { Start-Sleep -Seconds 5 }
    } while ($Scheduled)
  } finally { $mutex.Dispose() }
}

function Invoke-WatchLoop($cfg) {
  if ($cfg.mode -eq 'KillSwitch' -and (Get-RuleCount) -eq 0) {
    try { [void](Install-Rules $cfg) } catch { Write-GuardLog 'error' ('启动自动部署规则失败: ' + $_.Exception.Message) }
  }
  $ranges = $null
  if ($cfg.mode -eq 'Guard') { $ranges = Load-CnRanges }
  $names  = @($cfg.apps | Where-Object { Test-ShouldEnforceApp $_ } | Select-Object -ExpandProperty process)
  Write-GuardLog 'watch' ('start mode=' + $cfg.mode + ' clashGuard=' + $cfg.clashGuard + ' apps=' + ($names -join ',') + ' interval=' + $cfg.intervalMs + ' kill=' + $cfg.kill)

  $seen = New-Object 'System.Collections.Generic.Dictionary[string, datetime]'
  $seenTtlSec = 600
  $lastRuleCheck    = Get-Date
  $lastClashCheck   = [DateTime]::MinValue
  $lastDynamicCheck = [DateTime]::MinValue
  $lastAutoRepair   = [DateTime]::MinValue
  $lastChildRouteSync = [DateTime]::MinValue
  $lastChildCheck   = [DateTime]::MinValue
  $childBlocked     = @()
  $childUncovered   = @()
  $childBlockFailed = @()
  $childUncoveredExternal = @()
  $wasProxyDown     = $false
  $childScanOk      = $false
  $lastStateSave    = [DateTime]::MinValue
  $lastNicSig       = $null
  $nicLockOk        = $true
  $nicFailStreak    = 0
  $lastFwOk         = $null
  $safeStreak       = 0
  $recoveryBase     = 2
  $recoveryRequired = $recoveryBase
  $lastRecoverUtc   = $null
  $tripJitterCount  = 0
  $inTripEpisode    = $false
  $tripRecoveredAt  = $null
  $outletHistory = @{}
  $outletStatus = ''
  $lastOutletProbe = [DateTime]::MinValue
  $lastHealth       = $null
  $lastFw           = Get-FirewallHealth

  $coreScriptPath = Join-Path $script:HereDir 'Guard.Core.ps1'
  $apData = $env:APPDATA
  $initRunspace = {
    param($rs, $corePath, $dataDir, $appDataDir)
    $psInit = [powershell]::Create()
    $psInit.Runspace = $rs
    [void]$psInit.AddScript({
      param($cp, $dd, $ad)
      $env:APPDATA = $ad
      . $cp
      $script:DataDir    = $dd
      $script:CnList     = Join-Path $dd 'cn-cidr.txt'
      $script:LogPath    = Join-Path $dd 'egress.jsonl'
      $script:ConfigPath = Join-Path $dd 'apps.json'
      $script:StatePath  = Join-Path $dd 'state.json'
    }).AddArgument($corePath).AddArgument($dataDir).AddArgument($appDataDir)
    [void]$psInit.Invoke()
    $psInit.Dispose()
  }

  $outletRunspace = [runspacefactory]::CreateRunspace()
  $outletRunspace.Open()
  & $initRunspace $outletRunspace $coreScriptPath $script:DataDir $apData
  $outletPs = $null; $outletIar = $null; $outletInFlight = $false; $outletDiscarded = $false

  $healthRunspace = [runspacefactory]::CreateRunspace()
  $healthRunspace.Open()
  & $initRunspace $healthRunspace $coreScriptPath $script:DataDir $apData
  $healthPs = $null; $healthIar = $null; $healthInFlight = $false

  $scanRunspace = [runspacefactory]::CreateRunspace()
  $scanRunspace.Open()
  & $initRunspace $scanRunspace $coreScriptPath $script:DataDir $apData
  $scanPs = $null; $scanIar = $null; $scanInFlight = $false
  $pendingChildForce = $false
  $pendingNicForce = $false
  $lastNicQueuedAt = ''
  $procEventTimes = @{}

  $proxyUp = $true
  try { Register-ObjectEvent -InputObject ([Net.NetworkInformation.NetworkChange]) -EventName NetworkAddressChanged -SourceIdentifier 'AEG.NicChanged' -ErrorAction SilentlyContinue | Out-Null } catch { }
  try { Register-CimIndicationEvent -ClassName Win32_ProcessStartTrace -SourceIdentifier 'AEG.ProcStart' -ErrorAction Stop | Out-Null } catch { }

  try {
  while ($true) {
    $sleepMs = [int]$cfg.intervalMs
    try {
      $cfg2 = Load-Config
      if ($cfg2.intervalMs -ge 100) { $sleepMs = [int]$cfg2.intervalMs }
      $now = Get-Date

      $nicEvents = @(Get-Event -SourceIdentifier 'AEG.NicChanged' -ErrorAction SilentlyContinue)
      $nicEventDirty = ($nicEvents.Count -gt 0)
      if ($nicEventDirty) {
        $lastNicQueuedAt = $nicEvents[-1].TimeGenerated.ToUniversalTime().ToString('o')
        $nicEvents | Remove-Event -ErrorAction SilentlyContinue
        Write-GuardLog 'nic-event' ("收到系统网卡变更事件，立即进入硬锁同步 queuedAt=$lastNicQueuedAt")
      }

      $procEvents = @(Get-Event -SourceIdentifier 'AEG.ProcStart' -ErrorAction SilentlyContinue)
      $procEventDirty = ($procEvents.Count -gt 0)
      if ($procEventDirty) {
        foreach ($pev in $procEvents) {
          try {
            $evPid = [int]$pev.SourceEventArgs.NewEvent.ProcessID
            if ($evPid -gt 0) { $procEventTimes[$evPid] = $pev.TimeGenerated.ToUniversalTime().ToString('o') }
          } catch { }
        }
        $procEvents | Remove-Event -ErrorAction SilentlyContinue
      }

      if ($outletInFlight -and $outletIar.IsCompleted) {
        try {
          $probeRes = $outletPs.EndInvoke($outletIar)
          if (-not $outletDiscarded -and $probeRes -and $probeRes.Count -gt 0) {
            $r0 = $probeRes[0]
            if ($null -ne $r0.status) { $outletStatus = [string]$r0.status }
            if ($r0.history -is [hashtable]) { $outletHistory = $r0.history }
          }
          Invalidate-TripRuleCache
        } catch {
          if (-not $outletDiscarded) { $outletStatus = '出口熔断规则操作失败：' + $_.Exception.Message }
        } finally {
          $outletPs.Dispose()
          $outletPs = $null
          $outletIar = $null
          $outletInFlight = $false
          $outletDiscarded = $false
        }
      }

      if ($cfg2.mode -eq 'KillSwitch' -and $cfg2.clashGuard) {
        $proxyUp = Test-ProxyAlive ([int]$cfg2.proxyPort) 100
        if (-not $proxyUp -and -not $wasProxyDown) {
          Write-GuardLog 'port-down' '检测到 Clash 本地代理端口已断开'
          Enable-KillSwitchTrip $cfg2 'Clash 本地代理端口已断开' -SkipPipeClose:($lastHealth -and -not $lastHealth.pipeOk)
          $safeStreak = 0
          # 若系统代理仍指向已断开的本地端口，自动关闭系统代理以免牵连未受管浏览器/软件
          try {
            $inetKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
            $inet = Get-ItemProperty $inetKey -ErrorAction SilentlyContinue
            if ($inet -and [int]$inet.ProxyEnable -eq 1 -and [string]$inet.ProxyServer -match (':' + [int]$cfg2.proxyPort + '$')) {
              Set-ItemProperty $inetKey -Name ProxyEnable -Value 0 -ErrorAction SilentlyContinue
              Write-GuardLog 'sysproxy-off' '代理端口已断开，已自动关闭系统代理以免牵连非受管软件'
            }
          } catch { }
        }
        $wasProxyDown = -not $proxyUp
      }

      $health = $null
      if ($healthInFlight -and $healthIar.IsCompleted) {
        try {
          $hRes = $healthPs.EndInvoke($healthIar)
          if ($hRes -and $hRes.Count -gt 0) { $health = $hRes[0] }
        } catch {
          $health = $null
        } finally {
          $healthPs.Dispose()
          $healthPs = $null
          $healthIar = $null
          $healthInFlight = $false
        }
      }
      if ($cfg2.mode -eq 'KillSwitch' -and $cfg2.clashGuard -and -not $healthInFlight -and (($now - $lastClashCheck).TotalSeconds -ge 1)) {
        $lastClashCheck = $now
        $healthPs = [powershell]::Create()
        $healthPs.Runspace = $healthRunspace
        [void]$healthPs.AddScript({
          param($cfgArg)
          Get-ClashHealth $cfgArg
        }).AddArgument($cfg2)
        $healthIar = $healthPs.BeginInvoke()
        $healthInFlight = $true
      }

      if ($cfg2.mode -eq 'KillSwitch' -and $cfg2.clashGuard -and $health) {
        $lastHealth = $health

        foreach ($lc in $health.leakConns) {
          Close-ClashConnection $lc.id
          Write-GuardLog 'leak-cut' ('掐断越界连接 ' + $lc.process + ' host=' + $lc.host + ' exit=' + $lc.exitNode)
        }
        $effectiveTripReason = if (-not $lastFw.ok) { $lastFw.summary } else { $health.tripReason }
        if (-not $proxyUp) { $effectiveTripReason = 'Clash 本地代理端口已断开' }
        if ($effectiveTripReason) {
          if (-not $inTripEpisode) {
            if ($lastRecoverUtc -is [datetime] -and ([DateTime]::UtcNow - $lastRecoverUtc).TotalSeconds -lt 120) {
              $tripJitterCount = [Math]::Min(4, $tripJitterCount + 1)
              $recoveryRequired = [Math]::Min(30, 2 * [int][Math]::Pow(2, $tripJitterCount))
            } else {
              $recoveryRequired = 2
            }
            $inTripEpisode = $true
          }
          $safeStreak = 0
          $tripRecoveredAt = $null
          Enable-KillSwitchTrip $cfg2 $effectiveTripReason -SkipPipeClose:(-not $health.pipeOk)
        }

        if ($health.rulesMissing -and $health.mode -ieq 'rule' -and (($now - $lastAutoRepair).TotalSeconds -ge 30)) {
          $lastAutoRepair = $now
          $cfScript = Join-Path $script:HereDir 'ClashForce.ps1'
          if (Test-Path $cfScript) {
            try {
              $reg = if ($cfg2.region) { [string]$cfg2.region } else { 'us' }
              $cfOut = & $cfScript -Action Apply -ForceReload -Anthropic -Region $reg 2>&1
              Write-GuardLog 'clash-repair' ('自动重写 Clash 强规则: ' + (($cfOut | Select-Object -First 3) -join ' | '))
            } catch {
              $effectiveTripReason = 'Clash AEG 强规则丢失且自动重写失败'
              Write-GuardLog 'error' ('自动重写 Clash 规则失败: ' + $_.Exception.Message)
            }
          }
        }

        if (-not $effectiveTripReason) {
          $reqChecks = if ($recoveryRequired -ge 2) { $recoveryRequired } else { 2 }
          if ((Get-TripRuleCount -ExcludeOutlet) -gt 0) {
            $safeStreak++
            if ($safeStreak -ge $reqChecks) {
              Disable-KillSwitchTrip -KeepOutletTrips
              if ((Get-TripRuleCount -ExcludeOutlet) -eq 0) {
                $tripRecoveredAt = (Get-Date).ToString('HH:mm:ss')
                $lastRecoverUtc = [DateTime]::UtcNow
                $inTripEpisode = $false
              }
              $safeStreak = 0
            }
          } else {
            $safeStreak = 0
            $script:lastTripLogKey = ''
            $inTripEpisode = $false
            if ($lastRecoverUtc -is [datetime] -and ([DateTime]::UtcNow - $lastRecoverUtc).TotalSeconds -ge 180) {
              $tripJitterCount = 0
              $recoveryRequired = 2
            }
          }
        }

        if ($effectiveTripReason) {
          $outletHistory.Clear()
          $outletStatus = ''
          $lastOutletProbe = [DateTime]::MinValue
          if ($outletInFlight) { $outletDiscarded = $true }
        } elseif (-not $outletInFlight -and (($now - $lastOutletProbe).TotalSeconds -ge 30)) {
          $lastOutletProbe = $now
          $outletDiscarded = $false
          $outletPs = [powershell]::Create()
          $outletPs.Runspace = $outletRunspace
          $histClone = @{}
          foreach ($hk in $outletHistory.Keys) {
            $hv = $outletHistory[$hk]
            $histClone[$hk] = @{ node = $hv.node; count = $hv.count; recovered = $hv.recovered }
          }
          [void]$outletPs.AddScript({
            param($cfgArg, $routesArg, $histArg, $healthArg)
            $st = Update-ClashOutletTrips $cfgArg $routesArg $histArg $healthArg
            [pscustomobject]@{ status = $st; history = $histArg }
          }).AddArgument($cfg2).AddArgument($health.outletRoutes).AddArgument($histClone).AddArgument($health)
          $outletIar = $outletPs.BeginInvoke()
          $outletInFlight = $true
        }
        $tripCntAfter = Get-TripRuleCount
        Save-GuardState ([ordered]@{
          time         = $now.ToUniversalTime().ToString('o')
          mode         = [string]$cfg2.mode
          tripped      = ($tripCntAfter -gt 0)
          tripRules    = $tripCntAfter
          childScanOk  = $childScanOk
          childBlocked = $childBlocked
          childUncovered = $childUncovered
          childBlockFailed = $childBlockFailed
          childUncoveredExternal = $childUncoveredExternal
          outletStatus = $outletStatus
          recoveryChecks = $safeStreak
          tripRecoveredAt = $tripRecoveredAt
          tripReason   = [string]$effectiveTripReason
          clashMode    = [string]$health.mode
          pipeOk       = [bool]$health.pipeOk
          rulesPresent = [bool]$health.rulesPresent
          clashStopped = [bool]$health.clashStopped
          tunActive    = [bool]$health.tunActive
          proxyAlive   = [bool]$health.proxyAlive
          fwOk         = if ($lastFw) { [bool]$lastFw.ok } else { $true }
          fwSummary    = if ($lastFw) { [string]$lastFw.summary } else { '' }
          nicLockOk    = [bool]$nicLockOk
          tripFailed   = [bool]$script:lastTripFailed
        })
      }

      if ($scanInFlight -and $scanIar.IsCompleted) {
        try {
          $sRes = $scanPs.EndInvoke($scanIar)
          if ($sRes -and $sRes.Count -gt 0) {
            $sr = $sRes[0]
            if ($sr.didChild) {
              $childScanOk = [bool]$sr.childScanOk
              $childBlocked = @($sr.childBlocked)
              $childUncovered = @($sr.childUncovered)
              $childBlockFailed = @($sr.childBlockFailed)
              $childUncoveredExternal = @($sr.childUncoveredExternal)
              if ($sr.didChildRouteSync) { $lastChildRouteSync = $now }
              $newLocked = @($sr.newChildDetails | Where-Object { $_ })
              foreach ($nl in $newLocked) {
                Write-GuardLog 'child-lock' ("新子进程已落锁: $($nl.path) pid=$($nl.pid) queuedAt=$($nl.queuedAt) syncEnterAt=$($sr.syncEnterAt)")
              }
            }
            if ($sr.didDynamic) {
              $lastFw = $sr.fw
              $lastFwOk = [bool]$sr.fw.ok
              $lastNicSig = [string]$sr.nicSig
              $nicLockOk = [bool]$sr.nicLockOk
              $nicFailStreak = [int]$sr.nicFailStreak
              if ($sr.needTripReason) {
                Enable-KillSwitchTrip $cfg2 ([string]$sr.needTripReason) -SkipPipeClose:($lastHealth -and -not $lastHealth.pipeOk)
              }
            }
          }
        } catch {
          Write-GuardLog 'error' ('后台扫描异常：' + $_.Exception.Message)
        } finally {
          $scanPs.Dispose(); $scanPs = $null; $scanIar = $null; $scanInFlight = $false
        }
      }

      if ($procEventDirty) { $pendingChildForce = $true }
      if ($nicEventDirty) { $pendingNicForce = $true }
      $needChildScan = ($cfg2.mode -eq 'KillSwitch' -and ($pendingChildForce -or ($now - $lastChildCheck).TotalSeconds -ge 2))
      $needDynScan   = ($pendingNicForce -or ($now - $lastDynamicCheck).TotalSeconds -ge 5)

      if (-not $scanInFlight -and ($needChildScan -or $needDynScan)) {
        $procMapSnap = @{}
        if ($needChildScan) {
          $lastChildCheck = $now
          $pendingChildForce = $false
          foreach ($pk in @($procEventTimes.Keys)) { $procMapSnap[$pk] = $procEventTimes[$pk] }
          $procEventTimes.Clear()
        }
        if ($needDynScan)   { $lastDynamicCheck = $now; $pendingNicForce = $false }
        $scanPs = [powershell]::Create()
        $scanPs.Runspace = $scanRunspace
        [void]$scanPs.AddScript({
          param($cfgArg, $doChild, $doDyn, $lastHealthArg, $proxyUpArg, $lastFwArg, $lastFwOkArg, $lastNicSigArg, $nicFailArg, $lastRouteSyncArg, $nowArg, $procMapArg)
          $out = [ordered]@{
            didChild = $false; childScanOk = $false; childBlocked = @(); newChildDetails = @(); syncEnterAt = ''; childUncovered = @(); childBlockFailed = @(); childUncoveredExternal = @(); didChildRouteSync = $false
            didDynamic = $false; fw = $lastFwArg; nicSig = $lastNicSigArg; nicLockOk = $true; nicFailStreak = $nicFailArg; needTripReason = ''
          }
          if ($doChild) {
            $out.didChild = $true
            $out.syncEnterAt = [DateTime]::UtcNow.ToString('o')
            try {
              $processes = @(Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,CreationDate,Name,ExecutablePath -ErrorAction Stop)
              $coverage = Get-GuardChildCoverage $cfgArg $processes
              $known = @(Get-GuardChildRules | Get-NetFirewallApplicationFilter | Select-Object -ExpandProperty Program -Unique)
              $activeChildPaths = @($coverage.Paths + ($known | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }) | Sort-Object -Unique)
              $coverage.Paths = @($coverage.Paths + $known | Sort-Object -Unique)
              $allowed = if ($lastHealthArg -and $lastHealthArg.safe -and $proxyUpArg -and $lastFwArg.ok -and $cfgArg.clashGuard) { @($lastHealthArg.childRoutes) }
              $cb = @(Sync-GuardChildBlocks $coverage $allowed @(Get-NonTunInterfaceAliases))
              $newPaths = @($cb | Where-Object { $_ -notin $known })
              $details = @()
              foreach ($np in $newPaths) {
                $matchProcs = @($processes | Where-Object { $_.ExecutablePath -ieq $np })
                $mpid = if ($matchProcs.Count -gt 0) { [int]$matchProcs[-1].ProcessId } else { 0 }
                $qat = if ($mpid -gt 0 -and $procMapArg -and $procMapArg.ContainsKey($mpid)) { [string]$procMapArg[$mpid] } else { '' }
                $details += [pscustomobject]@{ path = $np; pid = $mpid; queuedAt = $qat }
              }
              $out.newChildDetails = $details
              $scriptText = Get-ProfileScriptText
              if ($lastHealthArg -and $lastHealthArg.safe -and $proxyUpArg -and $lastFwArg.ok) {
                $retired = @(Remove-RetiredChildRules $activeChildPaths $lastHealthArg.liveRules $scriptText $lastHealthArg.safe)
                if ($retired.Count) { $cb = @($cb | Where-Object { $_ -notin $retired }) }
              }
              if ($cfgArg.clashGuard -and $lastHealthArg -and $lastHealthArg.safe -and $lastHealthArg.mode -ieq 'rule' -and
                  (Test-ChildRouteSyncNeeded $activeChildPaths $known $lastHealthArg.childRoutes $scriptText) -and
                  (($nowArg - $lastRouteSyncArg).TotalSeconds -ge 30)) {
                $out.didChildRouteSync = $true
                $cfScript = Join-Path $script:HereDir 'ClashForce.ps1'
                if (Test-Path $cfScript) {
                  try {
                    $reg = if ($cfgArg.region) { [string]$cfgArg.region } else { 'us' }
                    $cfOut = & $cfScript -Action Apply -Region $reg 2>&1
                    Write-GuardLog 'child-route-sync' ('自动同步助手 Clash 路由: ' + (($cfOut | Select-Object -First 3) -join ' | '))
                  } catch {
                    Write-GuardLog 'error' ('自动同步助手 Clash 路由失败: ' + $_.Exception.Message)
                  }
                }
              }
              $failedPrivate = @($coverage.Paths | Where-Object { $_ -notin $cb -and $_ -in $activeChildPaths } | ForEach-Object { Split-Path -Leaf $_ })
              $out.childBlocked = $cb
              $out.childBlockFailed = $failedPrivate
              $out.childUncovered = @($coverage.Shared) + $failedPrivate
              $childTcpConns = @(Get-GuardChildTcpConnections)
              $out.childUncoveredExternal = @(Get-UncoveredChildExternalNames $coverage $childTcpConns)
              $out.childScanOk = $true
            } catch {
              Write-GuardLog 'error' ('无法检查 AI 子进程：' + $_.Exception.Message)
            }
          }
          if ($doDyn) {
            $out.didDynamic = $true
            $fw = Get-FirewallHealth
            $out.fw = $fw
            if ($null -ne $lastFwOkArg -and $fw.ok -ne $lastFwOkArg) { Write-GuardLog 'firewall' $fw.summary }
            if ($cfgArg.mode -eq 'KillSwitch') {
              $nics = @(Get-NonTunInterfaceAliases)
              $nicSig = Get-NicLockSignature $nics
              if ($nicSig -and $nicSig -ne $lastNicSigArg) {
                $wasTripped = ((Get-TripRuleCount) -gt 0)
                try {
                  [void](Install-Rules $cfgArg)
                  $out.nicSig = $nicSig
                  $out.nicLockOk = $true
                  $out.nicFailStreak = 0
                  Write-GuardLog 'nic-update' ('检测到网卡变化，已同步物理网卡硬锁: ' + ($nics -join ','))
                  if ($wasTripped) { $out.needTripReason = '网卡变化后保持熔断' }
                } catch {
                  $out.nicLockOk = $false
                  $out.nicFailStreak = $nicFailArg + 1
                  Write-GuardLog 'nic-lock-failed' ('网卡变化后同步物理网卡硬锁失败: ' + $_.Exception.Message)
                  if ($out.nicFailStreak -ge 2) { $out.needTripReason = '网卡变化后硬锁同步连续失败' }
                }
              }
              foreach ($pr in (Get-ManagedTargetProcs @($cfgArg.apps | Where-Object { Test-ShouldEnforceApp $_ }))) {
                try {
                  if ($pr.Path -and (Test-Path $pr.Path)) {
                    if (Add-ProgramNicLock $pr.Path $nics) {
                      Write-GuardLog 'path-update' ('检测到新路径进程并已锁定: ' + $pr.Path)
                    }
                  }
                } catch {
                  Write-GuardLog 'path-update-failed' ('新路径进程硬锁失败: ' + $pr.Path + ' (' + $_.Exception.Message + ')')
                }
              }
            }
          }
          [pscustomobject]$out
        }).AddArgument($cfg2).AddArgument($needChildScan).AddArgument($needDynScan).AddArgument($lastHealth).AddArgument($proxyUp).AddArgument($lastFw).AddArgument($lastFwOk).AddArgument($lastNicSig).AddArgument($nicFailStreak).AddArgument($lastChildRouteSync).AddArgument($now).AddArgument($procMapSnap)
        $scanIar = $scanPs.BeginInvoke()
        $scanInFlight = $true
      }

      # Guard 模式下保留 CN 命中监测与封禁
      if ($cfg2.mode -eq 'Guard') {
        if ($null -eq $ranges) { $ranges = Load-CnRanges }
        if ((($now - $lastRuleCheck).TotalSeconds -ge 15) -and ($seen.Count -gt 0)) {
          $lastRuleCheck = $now
          if ((Get-RuleCount) -eq 0) {
            $seen.Clear()
          } else {
            $expired = @($seen.Keys | Where-Object { ($now - $seen[$_]).TotalSeconds -ge $seenTtlSec })
            foreach ($ek in $expired) { [void]$seen.Remove($ek) }
          }
        }
        foreach ($c in Get-TargetConns @($cfg2.apps | Where-Object { Test-ShouldEnforceApp $_ })) {
          $ip = [string]$c.RemoteAddress
          if (Test-Loopback $ip) { continue }
          if (Test-FakeIp $ip) { continue }
          if (Test-CnIp $ip $ranges) {
            $key = $ip + '|' + $c.OwningProcess
            $isFresh = (-not $seen.ContainsKey($key)) -or ((($now - $seen[$key]).TotalSeconds) -ge $seenTtlSec)
            if ($isFresh) {
              $seen[$key] = $now
              $prog = $null
              try { $prog = (Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue).Path } catch { }
              if ($prog) { Add-IpBlock $ip $prog | Out-Null } else { Write-GuardLog 'warn' ('无法解析进程路径，仅记录不封禁 ' + $ip) }
              Write-GuardLog 'cn-hit' ('CN 目的地 ' + $ip + ':' + $c.RemotePort + ' pid=' + $c.OwningProcess)
              if ($cfg2.kill) {
                try { Stop-Process -Id $c.OwningProcess -Force -ErrorAction Stop; Write-GuardLog 'kill' ('已终止 pid ' + $c.OwningProcess) } catch { }
              }
            }
          }
        }
      }

      if (-not ($cfg2.mode -eq 'KillSwitch' -and $cfg2.clashGuard) -and (($now - $lastStateSave).TotalSeconds -ge 1)) {
        $lastStateSave = $now
        $tripCntNow = Get-TripRuleCount
        Save-GuardState ([ordered]@{
          time         = $now.ToUniversalTime().ToString('o')
          mode         = [string]$cfg2.mode
          tripped      = ($tripCntNow -gt 0)
          tripRules    = $tripCntNow
          tripReason   = if ($lastHealth) { [string]$lastHealth.tripReason } else { '' }
          clashMode    = if ($lastHealth) { [string]$lastHealth.mode } else { 'unknown' }
          pipeOk       = if ($lastHealth) { [bool]$lastHealth.pipeOk } else { $false }
          rulesPresent = if ($lastHealth) { [bool]$lastHealth.rulesPresent } else { $false }
          clashStopped = if ($lastHealth) { [bool]$lastHealth.clashStopped } else { $false }
          tunActive    = if ($lastHealth) { [bool]$lastHealth.tunActive } else { (Test-TunActive) }
          proxyAlive   = if ($lastHealth) { [bool]$lastHealth.proxyAlive } else { (Test-ProxyAlive ([int]$cfg2.proxyPort) 300) }
          fwOk         = if ($lastFw) { [bool]$lastFw.ok } else { $true }
          fwSummary    = if ($lastFw) { [string]$lastFw.summary } else { '' }
          nicLockOk    = [bool]$nicLockOk
          tripFailed   = [bool]$script:lastTripFailed
        })
      }
    } catch { Write-GuardLog 'error' $_.Exception.Message }
    $fastSleep = if ($cfg2 -and $cfg2.mode -eq 'KillSwitch' -and $cfg2.clashGuard) { [Math]::Min(150, [Math]::Max(80, $sleepMs)) } else { [Math]::Max(100, $sleepMs) }
    Start-Sleep -Milliseconds $fastSleep
  }
  } finally {
    Unregister-Event -SourceIdentifier 'AEG.NicChanged' -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier 'AEG.ProcStart' -ErrorAction SilentlyContinue
    if ($healthPs) { try { $healthPs.Dispose() } catch { } }
    if ($healthRunspace) { try { $healthRunspace.Dispose() } catch { } }
    if ($scanPs) { try { $scanPs.Dispose() } catch { } }
    if ($scanRunspace) { try { $scanRunspace.Dispose() } catch { } }
    if ($outletPs) { try { $outletPs.Dispose() } catch { } }
    if ($outletRunspace) { try { $outletRunspace.Dispose() } catch { } }
  }
}

function Test-ProxyAlive([int]$port, [int]$timeoutMs = 1200) {
  try {
    $c = New-Object Net.Sockets.TcpClient
    $iar = $c.BeginConnect('127.0.0.1', $port, $null, $null)
    $ok = $iar.AsyncWaitHandle.WaitOne($timeoutMs)
    if (-not $ok) { $c.Close(); return $false }
    $c.EndConnect($iar); $c.Close(); return $true
  } catch { return $false }
}

function Get-EgressInfo([int]$port) {
  $res = [pscustomobject]@{ direct = 'n/a'; proxy = 'n/a'; directCn = $null; proxyCn = $null }
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $savedProxy = [System.Net.WebRequest]::DefaultWebProxy
  try { [System.Net.WebRequest]::DefaultWebProxy = $null } catch { }
  try {
    $j = (Invoke-WebRequest -Uri 'https://ipinfo.io/json' -TimeoutSec 12 -UseBasicParsing).Content | ConvertFrom-Json
    $res.direct = ($j.ip + ' ' + $j.country + ' ' + $j.org)
    $res.directCn = ($j.country -eq 'CN')
  } catch { $res.direct = 'fail: ' + $_.Exception.Message }
  try { [System.Net.WebRequest]::DefaultWebProxy = $savedProxy } catch { }
  if (Test-ProxyAlive $port) {
    try {
      $px = 'http://127.0.0.1:' + $port
      $j2 = (Invoke-WebRequest -Uri 'https://ipinfo.io/json' -Proxy $px -TimeoutSec 12 -UseBasicParsing).Content | ConvertFrom-Json
      $res.proxy = ($j2.ip + ' ' + $j2.country + ' ' + $j2.org)
      $res.proxyCn = ($j2.country -eq 'CN')
    } catch { $res.proxy = 'fail: ' + $_.Exception.Message }
  } else {
    $res.proxy = 'port ' + $port + ' not listening'
  }
  return $res
}

function Get-InstalledCandidates {
  $out = New-Object 'System.Collections.Generic.List[object]'
  function Add-Cand($name, $proc, $path, $note) {
    if ($path -and (Test-Path $path)) { $out.Add([pscustomobject]@{ name = $name; process = $proc; path = $path; note = $note }) }
  }
  $la = $env:LOCALAPPDATA
  Add-Cand 'Antigravity'    'Antigravity.exe'     (Join-Path $la 'Programs\antigravity\Antigravity.exe') 'Electron 主进程'
  Add-Cand 'Antigravity LS' 'language_server.exe' (Join-Path $la 'Programs\antigravity\resources\bin\language_server.exe') 'Go 语言服务'
  Add-Cand 'ChatGPT'        'ChatGPT.exe'         (Join-Path $la 'Programs\ChatGPT\ChatGPT.exe') 'OpenAI 桌面版（安装器版）'
  Add-Cand 'Claude'         'claude.exe'          (Join-Path $la 'AnthropicClaude\claude.exe') 'Claude Desktop'
  Add-Cand 'ego'            'ego.exe'             (Join-Path ${env:ProgramFiles} 'Citro Labs\ego lite\Application\ego.exe') 'ego-lite 浏览器'
  Add-Cand 'Cursor'         'Cursor.exe'          (Join-Path $la 'Programs\cursor\Cursor.exe') 'Cursor'
  Add-Cand 'Windsurf'       'Windsurf.exe'        (Join-Path $la 'Programs\Windsurf\Windsurf.exe') 'Windsurf'
  Add-Cand 'Qoder'          'Qoder.exe'           (Join-Path $la 'Programs\Qoder\Qoder.exe') 'Qoder'
  Add-Cand 'Trae'           'Trae.exe'            (Join-Path $la 'Programs\Trae\Trae.exe') 'Trae'
  Add-Cand 'NotebookLM'     'NotebookLM.exe'      (Join-Path $la 'Programs\NotebookLM\NotebookLM.exe') '可选'
  # 商店/MSIX 应用
  try {
    Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'ChatGPT|OpenAI|Codex|Claude' } | ForEach-Object {
      $exe = Get-ChildItem -Path $_.InstallLocation -Filter '*.exe' -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -notmatch '^(createdump|.*Helper|.*Crash)' } | Select-Object -First 2
      foreach ($e in $exe) { Add-Cand $_.Name $e.Name $e.FullName '商店应用（需验证规则是否生效）' }
    }
  } catch { }
  # 运行中进程
  foreach ($p in (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(ChatGPT|chatgpt)$' })) {
    try { if ($p.Path) { Add-Cand $p.Name ($p.Name + '.exe') $p.Path '运行中进程' } } catch { }
  }
  $seen = New-Object 'System.Collections.Generic.HashSet[string]'
  return @($out | Where-Object { $seen.Add($_.path) })
}

function Get-ClashNodeIpHint([string]$nodeName) {
  switch ($nodeName) {
    'US-CDN-Backup'      { return '168.158.135.87 美国家宽' }
    'US-VPS-Direct'      { return '142.11.223.79 VPS直出' }
    'US-Hysteria2-Direct'{ return '142.11.223.79 Hy2直出' }
    'US-Reality-IPv4'    { return '142.11.223.79 Reality直出' }
    'DIRECT'             { return '本地宽带直连' }
    default              { return '' }
  }
}

function Invoke-AnomalyDiagnostic($cfg) {
  $items = New-Object 'System.Collections.Generic.List[object]'
  $issues = New-Object 'System.Collections.Generic.List[string]'

  $health = Get-ClashHealth $cfg
  # 1. Clash 核心与分流模式
  if (-not $health.pipeOk) {
    $issues.Add('Clash 管道离线：无法读取实时分流与连接状态')
    $items.Add([pscustomobject]@{ item = 'Clash 核心与模式'; ok = $false; detail = 'Pipe 离线，请确认 Clash Verge 已运行' })
  } elseif ($health.mode -ine 'rule') {
    $issues.Add("Clash 当前处于 [$($health.mode)] 模式，进程分流规则未生效")
    $items.Add([pscustomobject]@{ item = 'Clash 核心与模式'; ok = $false; detail = "当前模式=$($health.mode)，必须为 rule" })
  } else {
    $items.Add([pscustomobject]@{ item = 'Clash 核心与模式'; ok = $true; detail = '在线 · rule 规则模式正常' })
  }

  # 2. AI 软件专属出口与防泄露
  if ($health.rulesMissing) {
    $issues.Add('Clash 规则中缺少 AEG 专属分流规则')
    $items.Add([pscustomobject]@{ item = 'AI 专属出口锁定'; ok = $false; detail = '规则丢失，需重新写入 Clash 强规则' })
  } elseif ($health.badGroups.Count -gt 0 -or $health.leakConns.Count -gt 0) {
    $msg = @()
    if ($health.badGroups.Count -gt 0) { $msg += ('组异常: ' + ($health.badGroups -join '; ')) }
    if ($health.leakConns.Count -gt 0) { $msg += ('越界连接: ' + $health.leakConns.Count + ' 条') }
    $issues.Add(($msg -join ' | '))
    $items.Add([pscustomobject]@{ item = 'AI 专属出口锁定'; ok = $false; detail = ($msg -join ' | ') })
  } else {
    $aiInfo = @()
    $pxRaw = Invoke-ClashPipe 'GET' '/proxies' ''
    if ($pxRaw) {
      try {
        $pj = $pxRaw | ConvertFrom-Json
        foreach ($gn in @('Gemini 专用出口','OpenAI 专用出口','Anthropic 固定出口')) {
          if ($pj.proxies.PSObject.Properties.Name -contains $gn) {
            $leaf = Resolve-ClashLeafNode $pj.proxies $gn
            $hint = Get-ClashNodeIpHint $leaf
            $aiInfo += ($gn.Substring(0,2) + '->' + $leaf + $(if ($hint) { "($hint)" } else { '' }))
          }
        }
      } catch { }
    }
    $items.Add([pscustomobject]@{ item = 'AI 专属出口锁定'; ok = $true; detail = $(if ($aiInfo.Count -gt 0) { $aiInfo -join ' | ' } else { '正常' }) })
  }

  # 3. 国内软件直连与 DNS 防污染
  $pc = Get-ClashPipeConfig
  $rtPath = Join-Path $pc.base 'clash-verge.yaml'
  $rtText = if (Test-Path $rtPath) { [IO.File]::ReadAllText($rtPath, [Text.Encoding]::UTF8) } else { '' }
  $hasDnsFilter = ($rtText -match 'fake-ip-filter:' -and $rtText -match 'geosite:cn')
  $hasDomDirect = ($rtText -match 'douyin\.exe,(?:DIRECT|CN 直连)')
  $domBad = @()
  try {
    $ranges = if (Test-Path $script:CnList) { Load-CnRanges } else { $null }
    $domProcs = @('douyin','douyin_tray','douyin_guard','Weixin','WeChat')
    $domPids = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $domProcs -contains $_.Name } | Select-Object -ExpandProperty Id)
    if ($domPids.Count -gt 0 -and $ranges) {
      $conns = Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue | Where-Object { $domPids -contains $_.OwningProcess }
      foreach ($c in $conns) {
        $ip = [string]$c.RemoteAddress
        if (-not $ip -or $ip -eq '0.0.0.0' -or $ip -eq '::' -or $ip.Contains(':')) { continue }
        if (Test-Loopback $ip) { continue }
        if (Test-FakeIp $ip) { $domBad += "FakeIP:$ip"; continue }
        if ($ip -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)') { continue }
        if (-not (Test-CnIp $ip $ranges)) { $domBad += "海外IP:$ip" }
      }
    }
  } catch { }

  if (-not $hasDnsFilter -or -not $hasDomDirect -or $domBad.Count -gt 0) {
    $dParts = @()
    if (-not $hasDnsFilter) { $dParts += '缺少 CN fake-ip-filter' }
    if (-not $hasDomDirect) { $dParts += '缺少抖音直连规则' }
    if ($domBad.Count -gt 0) { $dParts += ('检测到异常连接: ' + (($domBad | Select-Object -Unique | Select-Object -First 3) -join ',')) }
    $issues.Add('国内软件/DNS异常: ' + ($dParts -join '; '))
    $items.Add([pscustomobject]@{ item = '国内直连与DNS防污染'; ok = $false; detail = ($dParts -join '; ') })
  } else {
    $items.Add([pscustomobject]@{ item = '国内直连与DNS防污染'; ok = $true; detail = 'CN DNS 过滤与抖音/微信直连正常，无海外IP污染' })
  }

  # 4. 防火墙与熔断状态
  $fw = Get-FirewallHealth
  $tripCnt = Get-TripRuleCount
  $badAudit = @(Invoke-Audit)
  if (-not $fw.ok -or $tripCnt -gt 0 -or $badAudit.Count -gt 0) {
    $fParts = @()
    if (-not $fw.ok) { $fParts += $fw.summary }
    if ($tripCnt -gt 0) { $fParts += "存在 $tripCnt 条熔断断网规则" }
    if ($badAudit.Count -gt 0) { $fParts += "越界规则 $($badAudit.Count) 条" }
    $issues.Add('防火墙异常: ' + ($fParts -join '; '))
    $items.Add([pscustomobject]@{ item = '防火墙与熔断状态'; ok = $false; detail = ($fParts -join '; ') })
  } else {
    $items.Add([pscustomobject]@{ item = '防火墙与熔断状态'; ok = $true; detail = ($fw.summary + ' · 规则 ' + (Get-RuleCount) + ' 条 · 无越界') })
  }

  # 5. 代理端口连通性
  if (-not $health.proxyAlive) {
    $issues.Add("代理端口 $($cfg.proxyPort) 未监听")
    $items.Add([pscustomobject]@{ item = '代理端口连通性'; ok = $false; detail = "127.0.0.1:$($cfg.proxyPort) 未响应" })
  } else {
    $items.Add([pscustomobject]@{ item = '代理端口连通性'; ok = $true; detail = "127.0.0.1:$($cfg.proxyPort) 在线" })
  }

  return [pscustomobject]@{
    ok         = ($issues.Count -eq 0)
    issueCount = $issues.Count
    items      = $items
    issues     = $issues
  }
}
