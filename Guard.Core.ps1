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

$script:TunDescRegex = 'Mihomo|Meta Tunnel|WinTUN|Wintun|sing-tun|sing-box|FlClash|ClashMeta|Hiddify|nekoray|Tunnel'
$script:TunNameRegex = '^(Mihomo|Meta|sing-tun|sing-box|FlClash|ClashMeta|Hiddify|Clash)$'

$script:DefaultApps = @(
  [pscustomobject]@{ enabled = $true; name = 'Antigravity';    process = 'Antigravity.exe';     path = ''; group = 'Auto'; note = 'Electron 主进程' },
  [pscustomobject]@{ enabled = $true; name = 'Antigravity LS'; process = 'language_server.exe'; path = ''; group = 'Auto'; note = 'Go 语言服务，真正调 API 的' },
  [pscustomobject]@{ enabled = $true; name = 'Claude';         process = 'claude.exe';          path = ''; group = 'Auto'; note = 'Claude Desktop' },
  [pscustomobject]@{ enabled = $true; name = 'ChatGPT';        process = 'ChatGPT.exe';         path = ''; group = 'Auto'; note = 'OpenAI 桌面版' },
  [pscustomobject]@{ enabled = $true; name = 'Codex';          process = 'Codex.exe';           path = ''; group = 'Auto'; note = 'Codex 桌面版' },
  [pscustomobject]@{ enabled = $true; name = 'Codex CLI';      process = 'codex.exe';           path = ''; group = 'Auto'; note = 'Codex 命令行' }
)

function Test-IsAdmin {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Get-DefaultConfig {
  [pscustomobject]@{
    mode       = 'KillSwitch'
    proxyPort  = 7897
    intervalMs = 400
    clashGuard = $true
    kill       = $false
    region     = 'us'
    apps       = $script:DefaultApps
  }
}

function Load-Config {
  if (-not (Test-Path $script:ConfigPath)) {
    $c = Get-DefaultConfig
    Save-Config $c
    return $c
  }
  try {
    $raw = Get-Content -Raw -Path $script:ConfigPath -Encoding UTF8 | ConvertFrom-Json
  } catch {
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
  return $raw
}

function Save-Config($cfg) {
  $reg = if ($cfg.region) { [string]$cfg.region } else { 'us' }
  $cg  = if ($cfg.PSObject.Properties['clashGuard']) { [bool]$cfg.clashGuard } else { $true }
  $obj = [ordered]@{
    mode       = [string]$cfg.mode
    proxyPort  = [int]$cfg.proxyPort
    intervalMs = [int]$cfg.intervalMs
    clashGuard = $cg
    kill       = [bool]$cfg.kill
    region     = $reg
    apps       = @()
  }
  foreach ($a in $cfg.apps) {
    $grp = if ($a.PSObject.Properties['group'] -and $a.group) { [string]$a.group } else { 'Auto' }
    $obj.apps += [ordered]@{
      enabled = [bool]$a.enabled
      name    = [string]$a.name
      process = [string]$a.process
      path    = [string]$a.path
      group   = $grp
      note    = [string]$a.note
    }
  }
  ($obj | ConvertTo-Json -Depth 6) | Set-Content -Path $script:ConfigPath -Encoding UTF8
}

function Write-GuardLog($level, $msg) {
  try {
    if ((Test-Path $script:LogPath) -and ((Get-Item $script:LogPath).Length -gt 5242880)) {
      Move-Item -Path $script:LogPath -Destination ($script:LogPath + '.1') -Force
    }
  } catch { }
  $rec = [ordered]@{ time = (Get-Date).ToUniversalTime().ToString('o'); level = $level; msg = $msg }
  ($rec | ConvertTo-Json -Compress) | Add-Content -Path $script:LogPath -Encoding UTF8
}

function Save-GuardState($state) {
  try {
    ($state | ConvertTo-Json -Depth 5) | Set-Content -Path $script:StatePath -Encoding UTF8
  } catch { }
}

function Load-GuardState {
  if (-not (Test-Path $script:StatePath)) { return $null }
  try {
    return (Get-Content -Raw -Path $script:StatePath -Encoding UTF8 | ConvertFrom-Json)
  } catch { return $null }
}

function Get-WatchPidFile { return (Join-Path $script:DataDir 'watch.pid') }

function Get-TargetProcs([string[]]$names) {
  $base = @($names | ForEach-Object { $_ -replace '\.exe$','' })
  if ($base.Count -eq 0) { return @() }
  return @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $base -contains $_.Name })
}

function Get-TargetConns([string[]]$names) {
  $pids = @(Get-TargetProcs $names | Select-Object -ExpandProperty Id)
  if ($pids.Count -eq 0) { return @() }
  Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue |
    Where-Object { $pids -contains $_.OwningProcess -and $_.RemoteAddress -and $_.RemoteAddress -ne '0.0.0.0' -and $_.RemoteAddress -ne '::' }
}

function Ensure-CnList([switch]$Force, [int]$ProxyPort = 0) {
  if (-not $Force -and (Test-Path $script:CnList) -and ((Get-Item $script:CnList).Length -gt 10000)) { return }
  $urls = @(
    'https://raw.githubusercontent.com/17mon/china_ip_list/master/china_ip_list.txt',
    'https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china.txt'
  )
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  foreach ($u in $urls) {
    try {
      Invoke-WebRequest -Uri $u -OutFile $script:CnList -TimeoutSec 25 -UseBasicParsing
      if ((Get-Item $script:CnList).Length -gt 10000) { return }
    } catch { }
  }
  if ($ProxyPort -gt 0 -and (Test-ProxyAlive $ProxyPort 600)) {
    $px = 'http://127.0.0.1:' + $ProxyPort
    foreach ($u in $urls) {
      try {
        Invoke-WebRequest -Uri $u -Proxy $px -OutFile $script:CnList -TimeoutSec 25 -UseBasicParsing
        if ((Get-Item $script:CnList).Length -gt 10000) { return }
      } catch { }
    }
  }
  if (-not (Test-Path $script:CnList)) { throw "CN 网段表不可用，请手动放到 $script:CnList" }
}

function ConvertTo-UInt32($ip) {
  try { $b = ([Net.IPAddress]::Parse($ip)).GetAddressBytes() } catch { return $null }
  if ($b.Length -ne 4) { return $null }
  return ([uint32]$b[0] -shl 24) -bor ([uint32]$b[1] -shl 16) -bor ([uint32]$b[2] -shl 8) -bor [uint32]$b[3]
}

function Load-CnRanges {
  $cfg = Load-Config
  Ensure-CnList -ProxyPort ([int]$cfg.proxyPort)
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
    $size = [uint32]([math]::Pow(2, 32 - $bits))
    $list.Add([pscustomobject]@{ Start = $start; End = [uint32]($start + $size - 1) })
  }
  return ,@($list | Sort-Object -Property Start)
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
    $a = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
      $_.Status -eq 'Up' -and ($_.InterfaceDescription -match $script:TunDescRegex -or $_.Name -match $script:TunNameRegex)
    }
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
      $_.InterfaceDescription -notmatch $script:TunDescRegex -and
      $_.Name -notmatch $script:TunNameRegex
    }
    $list = @($adapters | ForEach-Object { [string]$_.Name } | Where-Object { $_ } | Select-Object -Unique)
  } catch { }
  return $list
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
      $_.InterfaceAlias -notmatch $script:TunNameRegex
    })
    $act = @($conns | ForEach-Object {
      $cat = [string]$_.NetworkCategory
      if ($cat -eq 'DomainAuthenticated') { 'Domain' } else { $cat }
    } | Where-Object { $_ } | Select-Object -Unique)
    if ($act.Count -eq 0) { $act = @('Public') }
    $res.activeProfiles = $act
    foreach ($p in $act) {
      if ($fwMap.ContainsKey($p) -and (-not $fwMap[$p])) {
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
    $res.summary = '检测失败: ' + $_.Exception.Message
  }
  return $res
}

function Resolve-AppPath($app) {
  # 1. 优先从当前运行进程取真实路径（解决 MSIX/商店版升级后版本号变化导致路径漂移）
  $p = Get-TargetProcs @($app.process) | Select-Object -First 1
  if ($p) { try { if ($p.Path -and (Test-Path $p.Path)) { return $p.Path } } catch { } }
  # 2. 若静态配置路径有效，直接返回（避免重复扫 WindowsApps 导致同包内其他 exe 混淆）
  if ($app.path -and (Test-Path $app.path)) { return $app.path }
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

function Invoke-Audit([switch]$Fix) {
  # 审计：只允许清单内程序的规则；不带 -Program 或程序不在清单内，都算越界
  $cfg = Load-Config
  $allowed = New-Object System.Collections.Generic.HashSet[string]
  foreach ($a in $cfg.apps) {
    if (-not $a.enabled) { continue }
    $p = Resolve-AppPath $a
    if ($p) { [void]$allowed.Add($p.ToLower()) }
  }
  $bad = @()
  foreach ($r in (Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue)) {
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

function Get-TripRuleCount {
  return @(Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'AEG TRIP *' }).Count
}

function Clear-Rules { Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue | Remove-NetFirewallRule }

function Add-ProgramNicLock([string]$program, [string[]]$nics) {
  if (-not $program -or -not $nics -or $nics.Count -eq 0) { return $false }
  $dname = 'AEG nic-lock ' + $program
  if (Get-NetFirewallRule -DisplayName $dname -ErrorAction SilentlyContinue) { return $false }
  try {
    New-NetFirewallRule -DisplayName $dname -Group $script:Group -Direction Outbound -Program $program -Protocol Any -InterfaceAlias $nics -Action Block -Profile Any | Out-Null
    return $true
  } catch {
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
  if ($cfg.mode -eq 'Lock' -and (Test-TunActive)) {
    throw '检测到 TUN 正在运行：Lock 模式会把受管程序彻底掐断。请改用 KillSwitch 模式（兼容 TUN 且物理网卡 0ms 硬锁），或在代理客户端里关掉 TUN 再上 Lock。'
  }
  $nics = @()
  if ($cfg.mode -eq 'KillSwitch') {
    $nics = @(Get-NonTunInterfaceAliases)
    if ($nics.Count -eq 0) { throw '未检测到可锁定的物理/非 TUN 网卡，拒绝下发空规则。' }
  }
  Clear-Rules
  $made = @()
  foreach ($app in $cfg.apps) {
    if (-not $app.enabled) { continue }
    $p = Resolve-AppPath $app
    if (-not $p) { Write-GuardLog 'skip' ("{0}: 程序路径未解析，跳过（先启动它一次）" -f $app.name); continue }
    if ($app.path -and ($app.path -ne $p)) {
      Write-GuardLog 'path-update' ("{0}: 路径已漂移，使用新路径 {1}" -f $app.name, $p)
    }
    if ($cfg.mode -eq 'KillSwitch') {
      [void](Add-ProgramNicLock $p $nics)
    } elseif ($cfg.mode -eq 'Lock') {
      New-NetFirewallRule -DisplayName ('AEG dns ' + $p) -Group $script:Group -Direction Outbound -Program $p -Protocol UDP -RemotePort 53 -Action Block -Profile Any | Out-Null
      New-NetFirewallRule -DisplayName ('AEG dns-tcp ' + $p) -Group $script:Group -Direction Outbound -Program $p -Protocol TCP -RemotePort 53 -Action Block -Profile Any | Out-Null
      New-NetFirewallRule -DisplayName ('AEG lock ' + $p) -Group $script:Group -Direction Outbound -Program $p -Protocol Any -Action Block -Profile Any | Out-Null
    } else {
      New-NetFirewallRule -DisplayName ('AEG dns ' + $p) -Group $script:Group -Direction Outbound -Program $p -Protocol UDP -RemotePort 53 -Action Block -Profile Any | Out-Null
      New-NetFirewallRule -DisplayName ('AEG dns-tcp ' + $p) -Group $script:Group -Direction Outbound -Program $p -Protocol TCP -RemotePort 53 -Action Block -Profile Any | Out-Null
    }
    $made += $p
  }
  Write-GuardLog 'install' ('mode=' + $cfg.mode + ' rules=' + (Get-RuleCount) + ' nics=' + ($nics -join ',') + ' apps=' + ($made -join ';'))
  return $made
}

function Add-IpBlock([string]$ip, [string]$program) {
  if (-not $program) { return $false }
  $name = 'AEG block ' + (Split-Path -Leaf $program) + ' ' + $ip
  if (Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue) { return $false }
  New-NetFirewallRule -DisplayName $name -Group $script:Group -Direction Outbound -Program $program -RemoteAddress $ip -Action Block -Profile Any | Out-Null
  return $true
}

# ---- Clash Pipe 闭环监控与熔断 ----
function Get-ClashBaseDir {
  $rev = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
  if (Test-Path $rev) { return $rev }
  $legacy = Join-Path $env:APPDATA 'io.github.zzzgydi.clash-verge'
  if (Test-Path $legacy) { return $legacy }
  return $rev
}

function Test-ClashVergeInstalled {
  $base = Get-ClashBaseDir
  if (Test-Path (Join-Path $base 'config.yaml')) { return $true }
  if (Get-Process -Name 'verge-mihomo','clash-verge' -ErrorAction SilentlyContinue) { return $true }
  return $false
}

function Get-ClashPipeConfig {
  $base   = Get-ClashBaseDir
  $pipe   = 'verge-mihomo'
  $secret = 'set-your-secret'
  $vergeCfg = Join-Path $base 'config.yaml'
  if (Test-Path $vergeCfg) {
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
  return @{ base = $base; pipe = $pipe; secret = $secret }
}

function Invoke-ClashPipe([string]$method, [string]$path, [string]$json) {
  $pc = Get-ClashPipeConfig
  try {
    $p = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pc.pipe, [System.IO.Pipes.PipeDirection]::InOut)
    $p.Connect(1500)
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
    $sb = New-Object Text.StringBuilder
    while ($true) {
      $n = $p.Read($buf, 0, $buf.Length)
      if ($n -le 0) { break }
      [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n))
    }
    $p.Dispose()
    $raw = $sb.ToString()
    $idx = $raw.IndexOf($crlf + $crlf)
    if ($idx -ge 0) { return $raw.Substring($idx + 4) }
    $idx2 = $raw.IndexOf([string]([char]10) + [string]([char]10))
    if ($idx2 -ge 0) { return $raw.Substring($idx2 + 2) }
    return $raw
  } catch { return '' }
}

function Close-ClashConnection([string]$id) {
  if (-not $id) { return }
  [void](Invoke-ClashPipe 'DELETE' ('/connections/' + $id) '')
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

function Get-ClashHealth($cfg) {
  $badRe = '香港|HK|台湾|臺灣|TW|澳门|MO|Hong Kong|Taiwan|Macau|Macao'
  $aegGroups = @('Gemini 专用出口','OpenAI 专用出口','Anthropic 固定出口','AEG 专用出口')
  $proxyAlive     = Test-ProxyAlive ([int]$cfg.proxyPort) 400
  $tunActive      = Test-TunActive
  $clashInstalled = Test-ClashVergeInstalled

  $pipeOk       = $false
  $mode         = 'unknown'
  $rulesPresent = $false
  $rulesMissing = $false
  $badGroups    = @()
  $leakConns    = @()

  if (-not $clashInstalled) {
    return [pscustomobject]@{
      clashInstalled  = $false
      proxyAlive      = $proxyAlive
      tunActive       = $tunActive
      pipeOk          = $false
      pipeDownWithTun = $false
      mode            = 'external'
      rulesPresent    = $false
      rulesMissing    = $false
      badGroups       = @()
      leakConns       = @()
      clashStopped    = (-not $proxyAlive -and -not $tunActive)
      safe            = $true
      tripReason      = ''
    }
  }

  $cfgRaw = Invoke-ClashPipe 'GET' '/configs' ''
  if ($cfgRaw) {
    try {
      $cj = $cfgRaw | ConvertFrom-Json
      if ($cj.mode) { $pipeOk = $true; $mode = [string]$cj.mode }
    } catch { }
  }

  if ($pipeOk) {
    $hasAegGroup = $false
    $hasAegRule  = $false

    $pxRaw = Invoke-ClashPipe 'GET' '/proxies' ''
    if ($pxRaw) {
      try {
        $pj = $pxRaw | ConvertFrom-Json
        $pNames = @($pj.proxies.PSObject.Properties.Name)

        if ($mode -ieq 'global' -and ($pNames -contains 'GLOBAL')) {
          $gLeaf = Resolve-ClashLeafNode $pj.proxies 'GLOBAL'
          if (-not $gLeaf -or $gLeaf -eq 'DIRECT' -or $gLeaf -eq 'REJECT' -or ($gLeaf -match $badRe)) {
            $badGroups += "GLOBAL->$gLeaf"
          }
        }

        foreach ($gn in $aegGroups) {
          if ($pNames -contains $gn) {
            $hasAegGroup = $true
            if ($mode -ieq 'rule') {
              $leaf = Resolve-ClashLeafNode $pj.proxies $gn
              if (-not $leaf -or $leaf -eq 'DIRECT' -or $leaf -eq 'REJECT' -or ($leaf -match $badRe)) {
                $badGroups += "$gn->$leaf"
              }
            }
          }
        }
      } catch { }
    }

    $rRaw = Invoke-ClashPipe 'GET' '/rules' ''
    if ($rRaw) {
      try {
        $rj = $rRaw | ConvertFrom-Json
        foreach ($rule in $rj.rules) {
          if ($aegGroups -contains [string]$rule.proxy) {
            $hasAegRule = $true
            break
          }
        }
      } catch { }
    }
    $rulesPresent = ($hasAegGroup -and $hasAegRule)
    if ($mode -ieq 'rule' -and (-not $rulesPresent)) {
      $rulesMissing = $true
    }

    $enabledProcs = @($cfg.apps | Where-Object { $_.enabled -and $_.process } | ForEach-Object { ([string]$_.process).ToLower() })
    if ($enabledProcs.Count -gt 0) {
      $cRaw = Invoke-ClashPipe 'GET' '/connections' ''
      if ($cRaw) {
        try {
          $cj2 = $cRaw | ConvertFrom-Json
          foreach ($conn in $cj2.connections) {
            $mp = [string]$conn.metadata.process
            if (-not $mp) { continue }
            if ($enabledProcs -notcontains $mp.ToLower()) { continue }
            $chainStr = (@($conn.chains) -join ' <- ')
            $exitNode = if ($conn.chains -and $conn.chains.Count -gt 0) { [string]$conn.chains[0] } else { '' }
            if ($exitNode -eq 'DIRECT' -or ($exitNode -match $badRe)) {
              $leakConns += [pscustomobject]@{
                id       = [string]$conn.id
                process  = $mp
                chain    = $chainStr
                exitNode = $exitNode
                host     = [string]$conn.metadata.host
              }
            }
          }
        } catch { }
      }
    }
  }

  $tripReason      = ''
  $clashStopped    = $false
  $pipeDownWithTun = $false
  if (-not $pipeOk) {
    if ($tunActive) {
      $pipeDownWithTun = $true
    } elseif (-not $proxyAlive) {
      $clashStopped = $true
    }
  } else {
    if ($mode -ieq 'direct') {
      $tripReason = 'Clash 已切到 Direct 直连模式'
    } elseif ($mode -ieq 'global' -and $badGroups.Count -gt 0) {
      $tripReason = 'Clash Global 最终出口异常: ' + ($badGroups -join '; ')
    } elseif ($mode -ieq 'rule' -and $badGroups.Count -gt 0) {
      $tripReason = '出口组节点异常: ' + ($badGroups -join '; ')
    }
  }

  return [pscustomobject]@{
    clashInstalled  = $true
    proxyAlive      = $proxyAlive
    tunActive       = $tunActive
    pipeOk          = $pipeOk
    pipeDownWithTun = $pipeDownWithTun
    mode            = $mode
    rulesPresent    = $rulesPresent
    rulesMissing    = $rulesMissing
    badGroups       = $badGroups
    leakConns       = $leakConns
    clashStopped    = $clashStopped
    safe            = ($tripReason -eq '' -and (-not $pipeDownWithTun))
    tripReason      = $tripReason
  }
}

function Enable-KillSwitchTrip($cfg, [string]$reason) {
  $tripped = @()
  foreach ($app in $cfg.apps) {
    if (-not $app.enabled) { continue }
    $p = Resolve-AppPath $app
    if (-not $p) { continue }
    $dname = 'AEG TRIP ' + $p
    if (-not (Get-NetFirewallRule -DisplayName $dname -ErrorAction SilentlyContinue)) {
      try {
        New-NetFirewallRule -DisplayName $dname -Group $script:Group -Direction Outbound -Program $p -Protocol Any -Action Block -Profile Any | Out-Null
      } catch { }
    }
    $tripped += $p
  }

  $enabledProcs = @($cfg.apps | Where-Object { $_.enabled -and $_.process } | ForEach-Object { ([string]$_.process).ToLower() })
  if ($enabledProcs.Count -gt 0 -and (Test-ClashVergeInstalled)) {
    $cRaw = Invoke-ClashPipe 'GET' '/connections' ''
    if ($cRaw) {
      try {
        $cj = $cRaw | ConvertFrom-Json
        foreach ($conn in $cj.connections) {
          $mp = [string]$conn.metadata.process
          if ($mp -and ($enabledProcs -contains $mp.ToLower())) {
            Close-ClashConnection ([string]$conn.id)
          }
        }
      } catch { }
    }
  }

  Write-GuardLog 'trip' ("已触发全接口熔断断网 ($reason)，受管程序=$($tripped.Count)")
  if ($cfg.kill) {
    $names = @($cfg.apps | Where-Object { $_.enabled } | Select-Object -ExpandProperty process)
    foreach ($pr in (Get-TargetProcs $names)) {
      try { Stop-Process -Id $pr.Id -Force -ErrorAction Stop; Write-GuardLog 'kill' ('熔断杀进程 pid=' + $pr.Id + ' ' + $pr.Name) } catch { }
    }
  }
}

function Disable-KillSwitchTrip {
  $tripRules = @(Get-NetFirewallRule -Group $script:Group -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'AEG TRIP *' })
  if ($tripRules.Count -gt 0) {
    $tripRules | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    Write-GuardLog 'recover' ('已解除全接口熔断断网 (' + $tripRules.Count + ' 条)')
  }
}

function Invoke-WatchLoop($cfg) {
  if (-not (Test-IsAdmin)) {
    Write-GuardLog 'error' 'Watch 进程需要管理员权限才能管理防火墙规则，已退出。'
    throw '需要管理员权限运行 Watch'
  }
  if ($cfg.mode -eq 'KillSwitch' -and (Get-RuleCount) -eq 0) {
    try { [void](Install-Rules $cfg) } catch { Write-GuardLog 'error' ('启动自动部署规则失败: ' + $_.Exception.Message) }
  }
  $ranges = $null
  if ($cfg.mode -eq 'Guard') { $ranges = Load-CnRanges }
  $names  = @($cfg.apps | Where-Object { $_.enabled } | Select-Object -ExpandProperty process)
  Write-GuardLog 'watch' ('start mode=' + $cfg.mode + ' clashGuard=' + $cfg.clashGuard + ' apps=' + ($names -join ',') + ' interval=' + $cfg.intervalMs + ' kill=' + $cfg.kill)

  $seen = New-Object 'System.Collections.Generic.Dictionary[string, datetime]'
  $seenTtlSec = 600
  $lastRuleCheck    = Get-Date
  $lastClashCheck   = [DateTime]::MinValue
  $lastDynamicCheck = [DateTime]::MinValue
  $lastAutoRepair   = [DateTime]::MinValue
  $lastNicSig       = (@(Get-NonTunInterfaceAliases) | Sort-Object) -join '|'
  $lastFwOk         = $null
  $safeStreak       = 0
  $leakStreak       = 0
  $pipeFailStreak   = 0
  $lastHealth       = $null
  $lastFw           = Get-FirewallHealth

  while ($true) {
    $sleepMs = [int]$cfg.intervalMs
    try {
      $cfg2 = Load-Config
      if ($cfg2.intervalMs -ge 100) { $sleepMs = [int]$cfg2.intervalMs }
      $now = Get-Date
      $names = @($cfg2.apps | Where-Object { $_.enabled } | Select-Object -ExpandProperty process)

      # 每 2 秒：KillSwitch + clashGuard 闭环检查
      if ($cfg2.mode -eq 'KillSwitch' -and $cfg2.clashGuard -and (($now - $lastClashCheck).TotalSeconds -ge 2)) {
        $lastClashCheck = $now
        $health = Get-ClashHealth $cfg2
        $lastHealth = $health

        foreach ($lc in $health.leakConns) {
          Close-ClashConnection $lc.id
          Write-GuardLog 'leak-cut' ('掐断越界连接 ' + $lc.process + ' host=' + $lc.host + ' exit=' + $lc.exitNode)
        }
        if ($health.leakConns.Count -gt 0) { $leakStreak++ } else { $leakStreak = 0 }
        if ($health.pipeDownWithTun) { $pipeFailStreak++ } else { $pipeFailStreak = 0 }

        $effectiveTripReason = $health.tripReason
        if (-not $effectiveTripReason -and $pipeFailStreak -ge 2) {
          $effectiveTripReason = 'TUN 存在但 Clash 内核连续无响应'
        }
        if (-not $effectiveTripReason -and $leakStreak -ge 2) {
          $effectiveTripReason = '连续检测到受管进程出口为直连或港澳台'
        }

        if ($health.rulesMissing -and $health.mode -ieq 'rule' -and (($now - $lastAutoRepair).TotalSeconds -ge 30)) {
          $lastAutoRepair = $now
          $cfScript = Join-Path $script:HereDir 'ClashForce.ps1'
          if (Test-Path $cfScript) {
            try {
              $reg = if ($cfg2.region) { [string]$cfg2.region } else { 'us' }
              $cfOut = & $cfScript -Action Apply -Anthropic -Region $reg 2>&1
              Write-GuardLog 'clash-repair' ('自动重写 Clash 强规则: ' + (($cfOut | Select-Object -First 3) -join ' | '))
            } catch {
              $effectiveTripReason = 'Clash AEG 强规则丢失且自动重写失败'
              Write-GuardLog 'error' ('自动重写 Clash 规则失败: ' + $_.Exception.Message)
            }
          }
        }

        if ($effectiveTripReason) {
          $safeStreak = 0
          $tripCnt = Get-TripRuleCount
          $resolvedSet = New-Object 'System.Collections.Generic.HashSet[string]'
          foreach ($a in $cfg2.apps) {
            if ($a.enabled) {
              $rp = Resolve-AppPath $a
              if ($rp) { [void]$resolvedSet.Add($rp.ToLower()) }
            }
          }
          $enabledResolved = $resolvedSet.Count
          if ($tripCnt -lt $enabledResolved -or $tripCnt -eq 0) {
            Enable-KillSwitchTrip $cfg2 $effectiveTripReason
          }
        } else {
          if ((Get-TripRuleCount) -gt 0) {
            $safeStreak++
            if ($safeStreak -ge 2) {
              Disable-KillSwitchTrip
              $safeStreak = 0
            }
          } else {
            $safeStreak = 0
          }
        }

        $tripCntAfter = Get-TripRuleCount
        Save-GuardState ([ordered]@{
          time           = $now.ToUniversalTime().ToString('o')
          mode           = [string]$cfg2.mode
          clashInstalled = [bool]$health.clashInstalled
          tripped        = ($tripCntAfter -gt 0)
          tripRules      = $tripCntAfter
          tripReason     = [string]$effectiveTripReason
          clashMode      = [string]$health.mode
          pipeOk         = [bool]$health.pipeOk
          rulesPresent   = [bool]$health.rulesPresent
          clashStopped   = [bool]$health.clashStopped
          tunActive      = [bool]$health.tunActive
          proxyAlive     = [bool]$health.proxyAlive
          fwOk           = if ($lastFw) { [bool]$lastFw.ok } else { $true }
          fwSummary      = if ($lastFw) { [string]$lastFw.summary } else { '' }
        })
      }

      # 每 5 秒：动态网卡 / MSIX 路径漂移 / 防火墙健康检查
      if (($now - $lastDynamicCheck).TotalSeconds -ge 5) {
        $lastDynamicCheck = $now
        $fw = Get-FirewallHealth
        $lastFw = $fw
        if ($null -ne $lastFwOk -and $fw.ok -ne $lastFwOk) {
          Write-GuardLog 'firewall' $fw.summary
        }
        $lastFwOk = $fw.ok

        if ($cfg2.mode -eq 'KillSwitch') {
          $nics = @(Get-NonTunInterfaceAliases)
          $nicSig = ($nics | Sort-Object) -join '|'
          if ($nicSig -ne $lastNicSig -and $nics.Count -gt 0) {
            $lastNicSig = $nicSig
            $wasTripped = ((Get-TripRuleCount) -gt 0)
            try {
              [void](Install-Rules $cfg2)
              Write-GuardLog 'nic-update' ('检测到网卡变化，已同步物理网卡硬锁: ' + ($nics -join ','))
              if ($wasTripped) { Enable-KillSwitchTrip $cfg2 '网卡变化后保持熔断' }
            } catch { }
          }
          foreach ($pr in (Get-TargetProcs $names)) {
            try {
              if ($pr.Path -and (Test-Path $pr.Path)) {
                if (Add-ProgramNicLock $pr.Path $nics) {
                  Write-GuardLog 'path-update' ('检测到新路径进程并已锁定: ' + $pr.Path)
                }
              }
            } catch { }
          }
        }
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
        foreach ($c in Get-TargetConns $names) {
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
    } catch { Write-GuardLog 'error' $_.Exception.Message }
    Start-Sleep -Milliseconds ([Math]::Max(100, $sleepMs))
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
    $j = (Invoke-WebRequest -Uri 'https://ipinfo.io/json' -TimeoutSec 10 -UseBasicParsing).Content | ConvertFrom-Json
    $res.direct = ($j.ip + ' ' + $j.country + ' ' + $j.org)
    $res.directCn = ($j.country -eq 'CN')
  } catch {
    try {
      $jfb = (Invoke-WebRequest -Uri 'http://ip-api.com/json' -TimeoutSec 10 -UseBasicParsing).Content | ConvertFrom-Json
      $res.direct = ($jfb.query + ' ' + $jfb.countryCode + ' ' + $jfb.isp)
      $res.directCn = ($jfb.countryCode -eq 'CN')
    } catch {
      $res.direct = 'fail: ' + $_.Exception.Message
    }
  }
  try { [System.Net.WebRequest]::DefaultWebProxy = $savedProxy } catch { }
  if (Test-ProxyAlive $port) {
    $px = 'http://127.0.0.1:' + $port
    try {
      $j2 = (Invoke-WebRequest -Uri 'https://ipinfo.io/json' -Proxy $px -TimeoutSec 10 -UseBasicParsing).Content | ConvertFrom-Json
      $res.proxy = ($j2.ip + ' ' + $j2.country + ' ' + $j2.org)
      $res.proxyCn = ($j2.country -eq 'CN')
    } catch {
      try {
        $j2fb = (Invoke-WebRequest -Uri 'http://ip-api.com/json' -Proxy $px -TimeoutSec 10 -UseBasicParsing).Content | ConvertFrom-Json
        $res.proxy = ($j2fb.query + ' ' + $j2fb.countryCode + ' ' + $j2fb.isp)
        $res.proxyCn = ($j2fb.countryCode -eq 'CN')
      } catch {
        $res.proxy = 'fail: ' + $_.Exception.Message
      }
    }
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
  Add-Cand 'Cursor'         'Cursor.exe'          (Join-Path $la 'Programs\cursor\Cursor.exe') 'Cursor'
  Add-Cand 'Windsurf'       'Windsurf.exe'        (Join-Path $la 'Programs\Windsurf\Windsurf.exe') 'Windsurf'
  Add-Cand 'Qoder'          'Qoder.exe'           (Join-Path $la 'Programs\Qoder\Qoder.exe') 'Qoder'
  Add-Cand 'Trae'           'Trae.exe'            (Join-Path $la 'Programs\Trae\Trae.exe') 'Trae'
  Add-Cand 'NotebookLM'     'NotebookLM.exe'      (Join-Path $la 'Programs\NotebookLM\NotebookLM.exe') '可选'
  try {
    Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'ChatGPT|OpenAI|Codex|Claude' } | ForEach-Object {
      $exe = Get-ChildItem -Path $_.InstallLocation -Filter '*.exe' -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -notmatch '^(createdump|.*Helper|.*Crash)' } | Select-Object -First 2
      foreach ($e in $exe) { Add-Cand $_.Name $e.Name $e.FullName '商店应用（需验证规则是否生效）' }
    }
  } catch { }
  foreach ($p in (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(ChatGPT|chatgpt)$' })) {
    try { if ($p.Path) { Add-Cand $p.Name ($p.Name + '.exe') $p.Path '运行中进程' } } catch { }
  }
  $seen = New-Object 'System.Collections.Generic.HashSet[string]'
  return @($out | Where-Object { $seen.Add($_.path) })
}
