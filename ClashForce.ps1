#Requires -Version 5.1
# ClashForce.ps1 v4
# 把 AEG 规则写进 Clash 真正的 rules / proxy-groups，热重载，写前自检、失败自动回滚
# 用法: -Action Apply|Remove|Status|Watch
#   -Anthropic                 顺带维护 Anthropic/Claude 固定出口与域名规则
#   -UdpGuard Off|Process|Global
#   -Watch                     常驻：检测到 Clash 换 profile / 规则丢失就自动重写
[CmdletBinding()]
param(
  [ValidateSet("Apply","Remove","Status","Watch")][string]$Action = "Apply",
  [scriptblock]$ConfirmChanges,
  [object]$PendingConfig,
  [switch]$Anthropic,
  [switch]$ForceReload,
  [ValidateSet("Off","Process","Global")][string]$UdpGuard = "Process",
  [int]$PollSeconds = 20,
  [string[]]$EgressNodes = @(),
  [ValidateSet('all','us','jp','sg','us_jp')][string]$Region = 'all'
)

$ErrorActionPreference = "Stop"
$BASE   = Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev"
$PIPE   = "verge-mihomo"
$SECRET = "set-your-secret"
$vergeCfg = Join-Path $BASE "config.yaml"
if (Test-Path $vergeCfg) {
  try {
    foreach ($line in [IO.File]::ReadAllLines($vergeCfg, [Text.Encoding]::UTF8)) {
      if ($line -match '^\s*external-controller-pipe:\s*(.+?)\s*$') {
        $pv = $matches[1].Trim('"', "'", ' ')
        if ($pv -match '([^\\]+)$') { $PIPE = $matches[1] }
      } elseif ($line -match '^\s*secret:\s*(.+?)\s*$') {
        $sv = $matches[1].Trim('"', "'", ' ')
        if ($sv) { $SECRET = $sv }
      }
    }
  } catch { }
}
try {
  $livePipes = @([IO.Directory]::GetFiles('\\.\pipe\') | ForEach-Object { [IO.Path]::GetFileName($_) })
  if ($livePipes -notcontains $PIPE) {
    $autoPipe = $livePipes | Where-Object { $_ -like 'verge-mihomo-production*' } | Select-Object -First 1
    if (-not $autoPipe) { $autoPipe = $livePipes | Where-Object { $_ -eq 'verge-mihomo' } | Select-Object -First 1 }
    if (-not $autoPipe) { $autoPipe = $livePipes | Where-Object { $_ -like 'verge-mihomo*' } | Select-Object -First 1 }
    if ($autoPipe) { $PIPE = $autoPipe }
  }
} catch { }
$toolCfg = Join-Path $env:LOCALAPPDATA "AgentEgressGuard\apps.json"
$NL = [Environment]::NewLine

$GEM_GROUP = "Gemini 专用出口"
$OAI_GROUP = "OpenAI 专用出口"
$AGROUP    = "Anthropic 固定出口"
$GEN_GROUP = "AEG 专用出口"
$CN_GROUP  = "CN 直连"

$RB  = "# AEG-BEGIN"; $RE = "# AEG-END"
$GB  = "# AEG-GROUP-BEGIN"; $GE = "# AEG-GROUP-END"
$AB  = "# AEG-ANTHROPIC-BEGIN"; $AE = "# AEG-ANTHROPIC-END"
$AGB = "# AEG-ANTHROPIC-GROUP-BEGIN"; $AGE = "# AEG-ANTHROPIC-GROUP-END"
$UB  = "# AEG-UDP-BEGIN"; $UE = "# AEG-UDP-END"
$DB  = "# AEG-DOMESTIC-BEGIN"; $DE = "# AEG-DOMESTIC-END"
$ALL_START = @($RB,$GB,$AB,$AGB,$UB,$DB)
$ALL_END   = @($RE,$GE,$AE,$AGE,$UE,$DE)

$NON_LEAF_TYPES = @("Selector","URLTest","Fallback","LoadBalance","Direct","Reject","RejectDrop","Pass","Compatible")
$EXCLUDE_NODE_RE = '香港|台湾|臺灣|澳门|(?i)\b(?:HK|TW|MO|Hong\s*Kong|Taiwan|Macau|Macao)\b|剩余流量|套餐到期|距离下次重置|Emby|官网|群组|邀请|直连|\b(?:DIRECT|REJECT)\b'
$RE_US = '美国|(?-i:\b(?:USA|US)\b)|🇺🇸|United\s*States|America'
$RE_JP = '日本|(?-i:\bJP\b)|🇯🇵|Japan|Tokyo|Osaka'
$RE_SG = '新加坡|(?-i:\bSG\b)|🇸🇬|Singapore'
$RE_OTHER = '韩国|(?-i:\bKR\b)|🇰🇷|Korea|Seoul|英国|(?-i:\bUK\b)|🇬🇧|London|德国|(?-i:\bDE\b)|🇩🇪|Frankfurt'

function Invoke-Pipe([string]$method, [string]$path, [string]$json, [int]$readTimeoutMs = 5000) {
  $p = $null
  $ms = $null
  try {
    $p = [IO.Pipes.NamedPipeClientStream]::new(".", $PIPE, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::Asynchronous)
    $p.Connect(2500)
    $crlf = [string]([char]13) + [string]([char]10)
    $head = $method + " " + $path + " HTTP/1.0" + $crlf + "Host: localhost" + $crlf + "Authorization: Bearer " + $SECRET + $crlf
    $bodyBytes = New-Object byte[] 0
    if ($json) {
      $bodyBytes = [Text.Encoding]::UTF8.GetBytes($json)
      $head += "Content-Type: application/json" + $crlf + "Content-Length: " + $bodyBytes.Length + $crlf
    }
    $head += $crlf
    $hb = [Text.Encoding]::UTF8.GetBytes($head)
    $all = New-Object byte[] ($hb.Length + $bodyBytes.Length)
    [Array]::Copy($hb, 0, $all, 0, $hb.Length)
    [Array]::Copy($bodyBytes, 0, $all, $hb.Length, $bodyBytes.Length)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $writePending = $p.WriteAsync($all, 0, $all.Length)
    if (-not $writePending.Wait($readTimeoutMs)) { return "" }
    [void]$writePending.GetAwaiter().GetResult()
    $buf = New-Object byte[] 8192
    $ms = [IO.MemoryStream]::new()
    while ($true) {
      $remaining = [Math]::Max(0, $readTimeoutMs - [int]$clock.ElapsedMilliseconds)
      if ($remaining -le 0) { return "" }
      $pending = $p.ReadAsync($buf, 0, $buf.Length)
      if (-not $pending.Wait($remaining)) { return "" }
      $n = $pending.Result
      if ($n -le 0) { break }
      $ms.Write($buf, 0, $n)
    }
    return [Text.Encoding]::UTF8.GetString($ms.GetBuffer(), 0, [int]$ms.Length)
  } catch { return "" }
  finally {
    if ($ms) { $ms.Dispose() }
    if ($p) { $p.Dispose() }
  }
}

function Get-Body([string]$raw) {
  $i = $raw.IndexOf([string]([char]13) + [string]([char]10) + [string]([char]13) + [string]([char]10))
  if ($i -ge 0) { return $raw.Substring($i + 4) }
  $i = $raw.IndexOf([string]([char]10) + [string]([char]10))
  if ($i -ge 0) { return $raw.Substring($i + 2) }
  return $raw
}

function Get-AvailableGroups {
  $raw = Invoke-Pipe "GET" "/proxies" ""
  $list = @()
  try {
    $j = (Get-Body $raw) | ConvertFrom-Json
    foreach ($k in $j.proxies.PSObject.Properties.Name) {
      $t = $j.proxies.$k.type
      if ($t -in @("Selector","URLTest","Fallback","LoadBalance")) {
        if ($k -notin @("GLOBAL","DIRECT","REJECT","REJECT-DROP","COMPATIBLE","PASS",$GEM_GROUP,$OAI_GROUP,$AGROUP,$GEN_GROUP,$CN_GROUP)) {
          $list += $k
        }
      }
    }
  } catch { }
  return $list
}

function Get-UsNodes {
  $raw = Invoke-Pipe "GET" "/proxies" ""
  $out = @()
  try {
    $j = (Get-Body $raw) | ConvertFrom-Json
    foreach ($k in $j.proxies.PSObject.Properties.Name) {
      $t = $j.proxies.$k.type
      if ($t -in $NON_LEAF_TYPES -or -not $t) { continue }
      if ($k -match $EXCLUDE_NODE_RE) { continue }
      if ($k -match $RE_US) {
        $al = if ($j.proxies.$k.PSObject.Properties['alive'] -and $j.proxies.$k.alive -eq $true) { 0 } else { 1 }
        $out += [pscustomobject]@{ name = $k; deadRank = $al }
      }
    }
  } catch { }
  return @($out | Sort-Object deadRank | ForEach-Object { $_.name })
}

function Pick-GroupNames {
  $avail = Get-AvailableGroups
  $pref = @("🚀 节点选择","⚡ 最低延迟","♻️ 自动选择","🛡️ 故障转移","⚖️ 四线均衡","主代理","PROXY")
  $pick = @()
  foreach ($n in $pref) { if ($avail -contains $n) { $pick += $n } }
  foreach ($n in $avail) { if ($pick.Count -lt 4 -and $pick -notcontains $n) { $pick += $n } }
  return $pick
}

function Get-ConfiguredEgressNode {
  try {
    $c = if ($PendingConfig) { $PendingConfig } elseif (Test-Path -LiteralPath $toolCfg) { Get-Content -Raw -LiteralPath $toolCfg -Encoding UTF8 | ConvertFrom-Json } else { $null }
    if ($c -and $c.PSObject.Properties['egressNode'] -and $c.egressNode) {
      return ([string]$c.egressNode).Trim()
    }
  } catch { }
  return ''
}

function Get-EgressCandidates {
  if ($EgressNodes -and $EgressNodes.Count -gt 0) { return @($EgressNodes) }
  $pinnedNode = Get-ConfiguredEgressNode
  if ($pinnedNode) { return @($pinnedNode) }
  $raw = Invoke-Pipe "GET" "/proxies" ""
  $all = @()
  try {
    $j = (Get-Body $raw) | ConvertFrom-Json
    foreach ($k in $j.proxies.PSObject.Properties.Name) {
      $t = $j.proxies.$k.type
      if ($t -in $NON_LEAF_TYPES) { continue }
      if ($k -match $EXCLUDE_NODE_RE) { continue }
      $hitRegion = $false
      if ($Region -eq 'us') { if ($k -match $RE_US) { $hitRegion = $true } }
      elseif ($Region -eq 'jp') { if ($k -match $RE_JP) { $hitRegion = $true } }
      elseif ($Region -eq 'sg') { if ($k -match $RE_SG) { $hitRegion = $true } }
      elseif ($Region -eq 'us_jp') { if ($k -match ($RE_US + '|' + $RE_JP)) { $hitRegion = $true } }
      else { if ($k -match ($RE_US + '|' + $RE_JP + '|' + $RE_SG + '|' + $RE_OTHER)) { $hitRegion = $true } }
      if ($hitRegion) {
        $regRank = if ($k -match $RE_US) { 0 } elseif ($k -match $RE_JP) { 1 } elseif ($k -match $RE_SG) { 2 } else { 3 }
        $deadRank = if ($j.proxies.$k.PSObject.Properties['alive'] -and $j.proxies.$k.alive -eq $true) { 0 } else { 1 }
        $all += [pscustomobject]@{ name = $k; regRank = $regRank; deadRank = $deadRank }
      }
    }
  } catch { }
  if ($all.Count -gt 0) {
    $sorted = $all | Sort-Object regRank, deadRank | ForEach-Object { $_.name }
    return @($sorted | Select-Object -First 40)
  }
  return @()
}

function Get-FileProxyTargets($lines) {
  $set = New-Object 'System.Collections.Generic.HashSet[string]'
  $inSection = $false
  foreach ($l in $lines) {
    $t = $l.Trim()
    if ($t -eq 'proxies:' -or $t -eq 'proxy-groups:') { $inSection = $true; continue }
    if ($t -match '^(rules|rule-providers|dns|tun):') { $inSection = $false; continue }
    if ($inSection -and $t -match '^-\s*(?:\{\s*)?name:\s*([''"]?)([^''",}]+)\1') {
      [void]$set.Add($matches[2].Trim())
    }
  }
  return @($set)
}

function Resolve-AppGroupName([string]$processName, [string]$groupSetting, [string[]]$validTargets) {
  $g = if ($groupSetting) { $groupSetting.Trim() } else { 'Auto' }
  switch -Exact ($g) {
    'Gemini'    { return $GEM_GROUP }
    'OpenAI'    { return $OAI_GROUP }
    'Anthropic' { return $AGROUP }
    'General'   { return $GEN_GROUP }
    'CN 直连'   {
      if ($processName -notmatch '^(antigravity|language_server|chatgpt|codex|claude|ego)(\.exe)?$') { return $CN_GROUP }
      $g = 'Auto'
      break
    }
    'DIRECT'    {
      if ($processName -notmatch '^(antigravity|language_server|chatgpt|codex|claude|ego)(\.exe)?$') { return 'DIRECT' }
      $g = 'Auto'
      break
    }
    'REJECT'    { return 'REJECT' }
  }
  if ($g -ne 'Auto') {
    if (-not $validTargets -or $validTargets.Count -eq 0 -or ($validTargets -contains $g)) {
      return $g
    }
  }
  $pl = $processName.ToLower()
  if ($pl -in @('antigravity.exe','language_server.exe')) { return $GEM_GROUP }
  if ($pl -in @('chatgpt.exe','codex.exe')) { return $OAI_GROUP }
  if ($pl -in @('claude.exe')) { return $AGROUP }
  return $GEN_GROUP
}

function Get-ManagedApps([string[]]$validTargets) {
  $list = New-Object 'System.Collections.Generic.List[object]'
  $seen = New-Object 'System.Collections.Generic.HashSet[string]'
  if ($PendingConfig -or (Test-Path $toolCfg)) {
    try {
      $c = if ($PendingConfig) { $PendingConfig } else { Get-Content -Raw $toolCfg -Encoding UTF8 | ConvertFrom-Json }
      foreach ($a in $c.apps) {
        if (-not $a.enabled -or -not $a.process) { continue }
        $proc = ([string]$a.process).Trim()
        if (-not $proc) { continue }
        $key = if ($proc -match '^(Antigravity|language_server)(\.exe)?$') { 'path:' + $a.path } else { $proc }
        if ($seen.Add($key.ToLowerInvariant())) {
          $grpSetting = if ($a.PSObject.Properties['group']) { [string]$a.group } else { 'Auto' }
          $list.Add([pscustomobject]@{
            process = $proc
            path    = [string]$a.path
            group   = (Resolve-AppGroupName $proc $grpSetting $validTargets)
          })
        }
      }
    } catch { }
  }
  if ($list.Count -eq 0) {
    foreach ($def in @('ChatGPT.exe')) {
      $list.Add([pscustomobject]@{ process = $def; group = (Resolve-AppGroupName $def 'Auto' $validTargets) })
    }
  }
  return $list.ToArray()
}

function Get-CurrentProfile {
  $p = Join-Path $BASE "profiles.yaml"
  if (-not (Test-Path $p)) { return $null }
  $uid = $null
  foreach ($l in [IO.File]::ReadAllLines($p, [Text.Encoding]::UTF8)) {
    if ($l -match '^current:\s*(\S+)') { $uid = $matches[1] }
  }
  if (-not $uid) { return $null }
  $c = Join-Path $BASE ("profiles\" + $uid + ".yaml")
  if (Test-Path $c) { return $c }
  $pref = $uid.Substring(0, [Math]::Min(8, $uid.Length))
  $hit = Get-ChildItem (Join-Path $BASE "profiles") -Filter *.yaml | Where-Object { $_.Name -like ($pref + "*") } | Select-Object -First 1
  if ($hit) { return $hit.FullName }
  return $null
}

function Get-CurrentProfileScript {
  $p = Join-Path $BASE "profiles.yaml"
  if (-not (Test-Path $p)) { return $null }
  $uid = $null
  $items = @{}
  $curItem = $null
  $inOpt = $false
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
  if (-not $uid -or -not $items.ContainsKey($uid)) { return $null }
  $scriptUid = $items[$uid].script
  if (-not $scriptUid -or -not $items.ContainsKey($scriptUid)) { return $null }
  $scriptFile = $items[$scriptUid].file
  if (-not $scriptFile) { return $null }
  return (Join-Path $BASE ("profiles\" + $scriptFile))
}

function Test-ManagedScriptOwnership([string]$scriptPath) {
  if (-not $scriptPath) { return $false }
  if (-not (Test-Path -LiteralPath $scriptPath)) { return $true }
  $txt = [IO.File]::ReadAllText($scriptPath, [Text.Encoding]::UTF8).Trim()
  if (-not $txt) { return $true }
  if ($txt.StartsWith('// AgentEgressGuard')) { return $true }
  if ($txt -match '^(?://\s*Define\s+main\s+function(?:\s*\(script\s+entry\))?\s*\r?\n\s*)?function\s+main\s*\(\s*config(?:\s*,\s*\w+)?\s*\)\s*\{\s*return\s+config\s*;?\s*\}\s*$') { return $true }
  return $false
}

function Get-CanonicalRuleSpecs($apps, [string[]]$childPaths = @()) {
  $list = New-Object "System.Collections.Generic.List[string]"
  foreach ($path in ($childPaths | Sort-Object -Unique)) {
    if ($path -notmatch '^[a-zA-Z]:\\[^,()\r\n]+\.exe$') { continue }
    $p = $path.Replace("'", "''")
    foreach ($predicate in 'GEOSITE,cn','GEOIP,CN','NETWORK,udp') {
      $list.Add("AND,((PROCESS-PATH,$p),($predicate)),REJECT")
    }
    $list.Add("PROCESS-PATH,$p,$GEN_GROUP")
  }
  foreach ($a in $apps) {
    $p = [string]$a.process
    $matchType = 'PROCESS-NAME'
    if ($p -match '^(Antigravity|language_server)(\.exe)?$') {
      if (-not $a.path -or -not [IO.Path]::IsPathRooted($a.path) -or $a.path -match '[(),\r\n]') { throw "需要有效的完整程序路径：$p" }
      $p = ([string]$a.path).Replace("'", "''")
      $matchType = 'PROCESS-PATH'
    }
    $g = [string]$a.group
    if ($g -eq 'DIRECT' -or $g -eq $CN_GROUP -or $g -eq 'REJECT') {
      $list.Add("$matchType,$p,$g")
    } else {
      $list.Add("AND,(($matchType,$p),(GEOSITE,cn)),REJECT")
      $list.Add("AND,(($matchType,$p),(GEOIP,CN)),REJECT")
      $list.Add("AND,(($matchType,$p),(NETWORK,udp)),REJECT")
      $list.Add("$matchType,$p,$g")
    }
  }
  return $list.ToArray()
}

function Remove-AegBlocks($lines, $apps, [string[]]$childPaths, [switch]$RemoveOnly, [string[]]$retiredChildPaths = @(), [switch]$RefreshGroups) {
  $names = @($apps | ForEach-Object { [string]$_.process })
  $pinnedPaths = @($apps | Where-Object { $_.process -match '^(Antigravity|language_server)(\.exe)?$' } | ForEach-Object { [string]$_.path })
  $allChildPaths = @($childPaths + $retiredChildPaths | Where-Object { $_ } | Sort-Object -Unique)
  $paths = @($pinnedPaths + $allChildPaths)
  $aegGroups = @($GEM_GROUP, $OAI_GROUP, $AGROUP, $GEN_GROUP, $CN_GROUP)
  $stripGroups = [bool]($RemoveOnly -or $RefreshGroups)
  $inside = $false
  $insideGroup = $false
  foreach ($line in $lines) {
    $rule = $line.Trim().TrimStart('-').Trim().Trim("'", '"')
    if ($rule -eq $RB) { $inside = $true; continue }
    if ($rule -eq $RE) { $inside = $false; continue }
    if ($stripGroups -and $rule -eq $GB) { $insideGroup = $true; continue }
    if ($stripGroups -and $rule -eq $GE) { $insideGroup = $false; continue }
    if ($stripGroups -and $insideGroup) { continue }
    if ($inside -and $rule -match '^(?:AND,\(\()?PROCESS-(NAME|PATH),([^,()]+)(?=[,)])') {
      $kind = $matches[1]
      $value = $matches[2].Replace("''", "'")
      if (($kind -eq 'NAME' -and $value -in $names) -or
          ($kind -eq 'PATH' -and $value -in $paths)) { continue }
    } elseif ($rule -match '^(?:AND,\(\()?PROCESS-(NAME|PATH),([^,()]+)(?=[,)])') {
      $kind = $matches[1]
      $value = $matches[2].Replace("''", "'")
      $isAndReject = $rule.StartsWith('AND,') -and $rule.EndsWith(',REJECT')
      $target = ($rule -split ',')[-1].Trim()
      $isAegTarget = $target -in $aegGroups
      if (($isAndReject -or $isAegTarget) -and (
          ($kind -eq 'PATH' -and $value -in $paths) -or
          ($kind -eq 'NAME' -and $value -in $names))) { continue }
    }
    $line
  }
}

function Get-SectionStyle($lines, [string]$key) {
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i].Trim() -eq ($key + ":")) {
      $keyIndent = $lines[$i].Length - $lines[$i].TrimStart().Length
      for ($j = $i + 1; $j -lt [Math]::Min($i + 25, $lines.Count); $j++) {
        $s = $lines[$j]
        $st = $s.Trim()
        if ($st.StartsWith("-")) {
          return @{ Found = $true; Indent = ($s.Length - $s.TrimStart().Length); Flow = $st.StartsWith("- {") }
        }
      }
      return @{ Found = $true; Indent = ($keyIndent + 2); Flow = $false }
    }
  }
  return @{ Found = $false; Indent = 0; Flow = $false }
}

function Add-Group($list, [int]$indent, [bool]$flow, [string]$name, $members) {
  $pad = " " * $indent
  $url = "http://cp.cloudflare.com/generate_204"
  if ($flow) {
    $inner = (($members | ForEach-Object { "'" + $_ + "'" }) -join ", ")
    $list.Add($pad + "- { name: '" + $name + "', type: fallback, url: '" + $url + "', interval: 120, proxies: [" + $inner + "] }")
    return
  }
  $sub = " " * ($indent + 2)
  $list.Add($pad + "- name: " + $name)
  $list.Add($sub + "type: fallback")
  $list.Add($sub + "url: " + $url)
  $list.Add($sub + "interval: 120")
  $list.Add($sub + "proxies:")
  foreach ($m in $members) { $list.Add($sub + "- '" + $m + "'") }
}

function Get-ChildRouteLines([string[]]$paths, [string]$pad, [string]$group) {
  foreach ($path in ($paths | Sort-Object -Unique)) {
    if ($path -notmatch '^[a-zA-Z]:\\[^,()\r\n]+\.exe$') { continue }
    $p = $path.Replace("'", "''")
    foreach ($predicate in 'GEOSITE,cn','GEOIP,CN','NETWORK,udp') {
      $pad + "- 'AND,((PROCESS-PATH,$p),($predicate)),REJECT'"
    }
    $pad + "- 'PROCESS-PATH,$p,$group'"
  }
}

function Build-ProfileScriptContent($apps, [string[]]$childPaths = @(), [string[]]$retiredChildPaths = @(), $groupSpecs = @(), [switch]$RemoveOnly, [string[]]$requiredTargets = @()) {
  if ($RemoveOnly) {
    return ("// AgentEgressGuard managed profile script (inactive)" + $NL + "function main(config) { return config; }" + $NL)
  }
  $ruleSpecs = @(Get-CanonicalRuleSpecs $apps $childPaths)
  $managedNames = @($apps | ForEach-Object { [string]$_.process } | Where-Object { $_ } | Sort-Object -Unique)
  $managedChildPaths = @($childPaths + $retiredChildPaths | Where-Object { $_ } | Sort-Object -Unique)
  $pinnedPaths = @($apps | Where-Object { $_.process -match '^(Antigravity|language_server)(\.exe)?$' -and $_.path } | ForEach-Object { [string]$_.path } | Sort-Object -Unique)
  $rulesJson = ConvertTo-Json -InputObject @($ruleSpecs) -Compress
  $groupsJson = ConvertTo-Json -InputObject @($groupSpecs) -Depth 4 -Compress
  $reqTargetsJson = ConvertTo-Json -InputObject @($requiredTargets | Where-Object { $_ } | Sort-Object -Unique) -Compress
  $namesJson = ConvertTo-Json -InputObject @($managedNames) -Compress
  $childJson = ConvertTo-Json -InputObject @($managedChildPaths) -Compress
  $pinnedJson = ConvertTo-Json -InputObject @($pinnedPaths) -Compress
  return @"
// AgentEgressGuard managed profile script (single source of truth)
function main(config) {
  if (!config || !Array.isArray(config.rules) || !Array.isArray(config["proxy-groups"])) {
    throw new Error("AgentEgressGuard requires valid rules and proxy-groups");
  }
  const aegRules = $rulesJson;
  const aegGroups = $groupsJson;
  const requiredTargets = $reqTargetsJson;
  const managedNames = new Set($namesJson.map(s => s.toLowerCase()));
  const pinnedNames = new Set(["antigravity.exe", "language_server.exe"]);
  const managedPaths = new Set($childJson.concat($pinnedJson).map(s => s.toLowerCase()));
  const aegTargets = new Set(["Gemini 专用出口", "OpenAI 专用出口", "Anthropic 固定出口", "AEG 专用出口", "CN 直连"]);
  const excludeRe = /香港|HK|台湾|臺灣|TW|澳门|MO|剩余流量|套餐到期|距离下次重置|Emby|官网|群组|邀请|直连|DIRECT|REJECT/i;
  const proxyNames = new Set((config.proxies || []).map(p => p && p.name).filter(Boolean));
  const existingGroupsByName = new Map();
  for (const g of config["proxy-groups"]) {
    if (g && g.name && !existingGroupsByName.has(g.name)) existingGroupsByName.set(g.name, g);
  }
  for (const targetName of requiredTargets) {
    if (!targetName) continue;
    if (proxyNames.has(targetName)) {
      if (excludeRe.test(targetName)) throw new Error("AgentEgressGuard: configured direct target excluded: " + targetName);
      continue;
    }
    if (existingGroupsByName.has(targetName)) continue;
    throw new Error("AgentEgressGuard: configured direct target missing: " + targetName);
  }
  const toPrepend = [];
  for (const spec of aegGroups) {
    if (!spec || !spec.name) continue;
    const existingGroup = existingGroupsByName.get(spec.name);
    if (spec.type === "select") {
      if (existingGroup) {
        const egProxies = Array.isArray(existingGroup.proxies) ? existingGroup.proxies : [];
        if (!egProxies.includes("DIRECT") || egProxies.some(n => n !== "DIRECT")) {
          throw new Error("AgentEgressGuard: existing group " + spec.name + " has unexpected proxies");
        }
        continue;
      }
      toPrepend.push({ name: spec.name, type: "select", proxies: spec.proxies });
      continue;
    }
    const members = (Array.isArray(spec.proxies) ? spec.proxies : (spec.proxies ? [spec.proxies] : [])).filter(n => proxyNames.has(n) && !excludeRe.test(n));
    if (!members.length) throw new Error("AgentEgressGuard: configured egress nodes missing for " + spec.name);
    if (existingGroup) {
      const approvedSet = new Set(members);
      const egProxies = Array.isArray(existingGroup.proxies) ? existingGroup.proxies : [];
      if (!egProxies.length || egProxies.some(n => !approvedSet.has(n))) {
        throw new Error("AgentEgressGuard: existing group " + spec.name + " contains unapproved or missing egress nodes");
      }
      continue;
    }
    toPrepend.push({ name: spec.name, type: "fallback", url: "http://cp.cloudflare.com/generate_204", interval: 120, proxies: members });
  }
  if (toPrepend.length) {
    config["proxy-groups"] = toPrepend.concat(config["proxy-groups"]);
  }
  const aegSet = new Set(aegRules);
  const filtered = config.rules.filter(rule => {
    if (typeof rule !== "string") return true;
    if (aegSet.has(rule)) return false;
    const m = rule.match(/^(?:AND,\(\()?PROCESS-(NAME|PATH),([^,()]+)(?=[,)])/i);
    if (!m) return true;
    const kind = m[1].toUpperCase();
    const val = m[2].replace(/''/g, "'").toLowerCase();
    const isAndReject = /^AND,.*,REJECT$/i.test(rule);
    const target = rule.split(",").pop().trim();
    if (!isAndReject && !aegTargets.has(target)) return true;
    if (kind === "PATH" && managedPaths.has(val)) return false;
    if (kind === "NAME" && (managedNames.has(val) || pinnedNames.has(val))) return false;
    return true;
  });
  const manualDirectNames = new Set();
  for (const rule of filtered) {
    if (typeof rule !== "string") continue;
    const dm = rule.match(/^PROCESS-NAME,([^,()]+),DIRECT$/i);
    if (dm) manualDirectNames.add(dm[1].replace(/''/g, "'").toLowerCase());
  }
  const finalAegRules = aegRules.filter(rule => {
    const dm = rule.match(/^PROCESS-NAME,([^,()]+),(?:CN 直连|DIRECT)$/i);
    if (!dm) return true;
    return !manualDirectNames.has(dm[1].replace(/''/g, "'").toLowerCase());
  });
  config.rules = finalAegRules.concat(filtered);
  config["find-process-mode"] = "always";
  return config;
}
"@
}

function Patch-File([string]$path, [switch]$RemoveOnly, [string[]]$childPaths = @(), [string[]]$retiredChildPaths = @()) {
  if (-not (Test-Path $path)) { return "missing" }
  $original = [IO.File]::ReadAllLines($path, [Text.Encoding]::UTF8)
  $validTargets = @(Get-FileProxyTargets $original)
  $apps = @(Get-ManagedApps $validTargets)
  $hasExplicitNode = [bool](($EgressNodes -and $EgressNodes.Count -gt 0) -or ((Get-Command Get-ConfiguredEgressNode -CommandType Function -ErrorAction SilentlyContinue) -and (Get-ConfiguredEgressNode)))
  $lines = @(Remove-AegBlocks $original $apps $childPaths -RemoveOnly:$RemoveOnly -retiredChildPaths:$retiredChildPaths -RefreshGroups:$hasExplicitNode)
  if ($hasExplicitNode -and -not $RemoveOnly) { $validTargets = @(Get-FileProxyTargets $lines) }
  if ($RemoveOnly) {
    [IO.File]::WriteAllText($path, (($lines -join $NL) + $NL), (New-Object Text.UTF8Encoding($false)))
    return "cleaned"
  }

  $gStyle = Get-SectionStyle $lines "proxy-groups"
  $rStyle = Get-SectionStyle $lines "rules"
  if (-not $gStyle.Found -or -not $rStyle.Found) { throw ("配置里找不到 proxy-groups/rules: " + $path) }

  $needed = @($apps | Select-Object -ExpandProperty group -Unique)
  if ($childPaths.Count -gt 0 -and $GEN_GROUP -notin $needed) { $needed += $GEN_GROUP }
  $missing = @($needed | Where-Object { $_ -notin $validTargets -and $_ -notin 'DIRECT','REJECT' })
  $cands = @()
  if (@($missing | Where-Object { $_ -ne $CN_GROUP }).Count) {
    $cands = @(Get-EgressCandidates)
    if (-not $cands.Count) { throw "可用出口节点为空，拒绝写坏配置" }
  }
  $gemNodes = @($cands | Select-Object -First 4)
  $oaiNodes = @($cands | Select-Object -Skip 4 -First 4)
  if ($oaiNodes.Count -lt 2) { $oaiNodes = $gemNodes }

  $manualDirectNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  foreach ($l in $lines) {
    $rtRule = $l.Trim().TrimStart('-').Trim().Trim("'", '"')
    if ($rtRule -match '^PROCESS-NAME,([^,()]+),DIRECT$') {
      [void]$manualDirectNames.Add($matches[1].Replace("''", "'"))
    }
  }
  $rIndent = $rStyle.Indent
  $rPad = " " * $rIndent
  $rules = New-Object "System.Collections.Generic.List[string]"
  $rules.Add($rPad + $RB)
  foreach ($spec in (Get-CanonicalRuleSpecs $apps $childPaths)) {
    if ($spec -match ('^PROCESS-NAME,([^,()]+),(?:' + [regex]::Escape($CN_GROUP) + '|DIRECT)$') -and $manualDirectNames.Contains($matches[1].Replace("''", "'"))) {
      continue
    }
    $rules.Add($rPad + "- '" + $spec + "'")
  }
  $rules.Add($rPad + $RE)

  $groups = New-Object "System.Collections.Generic.List[string]"
  $gPad = " " * $gStyle.Indent
  if ($missing.Count) { $groups.Add($gPad + $GB) }
  foreach ($group in $missing) {
    if ($group -eq $CN_GROUP) {
      if ($gStyle.Flow) {
        $groups.Add($gPad + "- { name: '" + $CN_GROUP + "', type: select, proxies: ['DIRECT'] }")
      } else {
        $gSub = " " * ($gStyle.Indent + 2)
        $groups.Add($gPad + "- name: " + $CN_GROUP)
        $groups.Add($gSub + "type: select")
        $groups.Add($gSub + "proxies:")
        $groups.Add($gSub + "- 'DIRECT'")
      }
    } else {
      $members = if ($group -eq $OAI_GROUP) { $oaiNodes } else { $gemNodes }
      Add-Group $groups $gStyle.Indent $gStyle.Flow $group $members
    }
  }
  if ($missing.Count) { $groups.Add($gPad + $GE) }

  $out = New-Object "System.Collections.Generic.List[string]"
  $didR = $false
  $didG = $false
  foreach ($l in $lines) {
    $out.Add($l)
    if (-not $didR -and $l.Trim() -eq "rules:") {
      foreach ($r in $rules) { $out.Add($r) }
      $didR = $true
    } elseif (-not $didG -and $l.Trim() -eq "proxy-groups:") {
      foreach ($g in $groups) { $out.Add($g) }
      $didG = $true
    }
  }
  $hasFpm = $false
  foreach ($l in $out) { if ($l -match '^find-process-mode:') { $hasFpm = $true } }
  if (-not $hasFpm) { $out.Insert(0, "find-process-mode: always") }

  [IO.File]::WriteAllText($path, (($out -join $NL) + $NL), (New-Object Text.UTF8Encoding($false)))
  return ("rules=" + $didR + " groups=" + $didG + " apps=" + $apps.Count + " gemini=" + ($gemNodes -join "/") + " openai=" + ($oaiNodes -join "/"))
}

function Get-CoreExe {
  try {
    $p = Get-CimInstance Win32_Process -Filter "Name='verge-mihomo.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($p) {
      if ($p.ExecutablePath) { return $p.ExecutablePath }
      $cmd = $p.CommandLine
      if ($cmd -match '^"([^"]+)"') { return $matches[1] }
    }
  } catch { }
  $candidates = @(
    (Join-Path $env:ProgramFiles 'Clash Verge\verge-mihomo.exe'),
    (Join-Path $env:ProgramFiles 'Clash Verge\verge-mihomo-alpha.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Clash Verge\verge-mihomo.exe'),
    (Join-Path $env:LOCALAPPDATA 'Programs\Clash Verge\verge-mihomo.exe'),
    (Join-Path $env:LOCALAPPDATA 'Clash Verge\verge-mihomo.exe')
  )
  foreach ($c in $candidates) {
    if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
  }
  return $null
}

function Test-Config([string]$path) {
  $core = Get-CoreExe
  if (-not $core -or -not (Test-Path $core)) { return "skip" }
  $out = & $core -t -d $BASE -f $path 2>&1
  if ($LASTEXITCODE -eq 0) { return "ok" } else { return ("fail: " + (($out | Select-Object -Last 2) -join " / ")) }
}

function Reload-Config([string]$path) {
  $response = Invoke-Pipe 'PUT' '/configs?force=true' (@{path=$path} | ConvertTo-Json -Compress) 8000
  if ($response -notmatch '^HTTP/[0-9.]+ 2[0-9]{2}\b') { throw ('Clash 重载失败: ' + ($response -split "[\r\n]")[0]) }
}

function Get-ClashConfigHash([string]$path) {
  $stream = [IO.File]::OpenRead($path)
  $sha = [Security.Cryptography.SHA256]::Create()
  try { [BitConverter]::ToString($sha.ComputeHash($stream)) }
  finally { $sha.Dispose(); $stream.Dispose() }
}

function Get-ChildFirewallPaths {
  $all = @(Get-NetFirewallRule -PolicyStore ActiveStore -Group AgentEgressGuard -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -match '^AEG child-(block|nic) ' -and $_.Enabled -eq 'True' -and $_.Action -eq 'Block' -and $_.Direction -eq 'Outbound' } |
    Get-NetFirewallApplicationFilter | Select-Object -ExpandProperty Program -Unique |
    Where-Object { $_ -match '^[a-zA-Z]:\\[^,()\r\n]+\.exe$' })
  $active = @($all | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
  $retired = @($all | Where-Object { $_ -notin $active })
  @{ Active = $active; Retired = $retired; All = $all }
}

function Apply-All([switch]$RemoveOnly) {
  if (-not (Test-Path -LiteralPath $BASE)) { throw '未检测到 Clash Verge Rev，请先在「文件补给站」安装 Clash Verge 并导入订阅。' }
  $lock = [IO.File]::Open((Join-Path $BASE '.aeg-apply.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
  $files = @()
  $scriptEntry = $null
  $errors = @()
  $reloadAttempted = $false
  try {
    $prof = Get-CurrentProfile
    if (-not $prof) { throw '未检测到 Clash 订阅配置，请先在 Clash Verge 导入并激活订阅。' }
    $rt = Join-Path $BASE 'clash-verge.yaml'
    if (-not (Test-Path -LiteralPath $rt)) { throw '未找到 Clash 运行配置 clash-verge.yaml，请先启动一次 Clash Verge。' }
    $allChildPaths = @(Get-NetFirewallRule -PolicyStore ActiveStore -Group AgentEgressGuard -ErrorAction SilentlyContinue |
      Where-Object { $_.DisplayName -match '^AEG child-(block|nic) ' -and $_.Enabled -eq 'True' -and $_.Action -eq 'Block' -and $_.Direction -eq 'Outbound' } |
      Get-NetFirewallApplicationFilter | Select-Object -ExpandProperty Program -Unique |
      Where-Object { $_ -match '^[a-zA-Z]:\\[^,()\r\n]+\.exe$' })
    $childPaths = @($allChildPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    $retiredChildPaths = @($allChildPaths | Where-Object { $_ -notin $childPaths })
    foreach ($path in @($prof,$rt)) {
      $prefix = $path + '.' + [guid]::NewGuid().ToString('N')
      $f = [pscustomobject]@{Path=$path; Stage="$prefix.yaml"; Backup="$prefix.bak"; Hash=''; Applied=$false; Changed=$false}
      $files += $f
      [IO.File]::Copy($path,$f.Stage)
      $f.Hash = (Get-ClashConfigHash $f.Stage)
      $msg = Patch-File $f.Stage -RemoveOnly:$RemoveOnly -ChildPaths $childPaths -retiredChildPaths:$retiredChildPaths
      $f.Changed = (Get-ClashConfigHash $f.Stage) -ne $f.Hash
      $check = Test-Config $f.Stage
      if ($check -ne 'ok') {
        if ($RemoveOnly -and $check -eq 'skip') {
          Write-Warning "未找到 Clash 内核，已跳过校验并继续移除: $path"
        } else {
          throw "未通过配置校验: $path ($check)"
        }
      }
    }
    if (Get-Command Get-CurrentProfileScript -CommandType Function -ErrorAction SilentlyContinue) {
      $scriptPath = Get-CurrentProfileScript
      if ($scriptPath -and (Test-ManagedScriptOwnership $scriptPath)) {
        $spPrefix = $scriptPath + '.' + [guid]::NewGuid().ToString('N')
        $profLines = [IO.File]::ReadAllLines($prof, [Text.Encoding]::UTF8)
        $validTargets = @(Get-FileProxyTargets $profLines)
        $apps = @(Get-ManagedApps $validTargets)
        $groupSpecs = @()
        $requiredTargets = @()
        $aegManagedGroupNames = @($GEM_GROUP, $OAI_GROUP, $AGROUP, $GEN_GROUP, $CN_GROUP)
        if (-not $RemoveOnly) {
          $needed = @($apps | Select-Object -ExpandProperty group -Unique)
          if ($childPaths.Count -gt 0 -and $GEN_GROUP -notin $needed) { $needed += $GEN_GROUP }
          $needEgressNodes = @($needed | Where-Object { $_ -in @($GEM_GROUP, $OAI_GROUP, $AGROUP, $GEN_GROUP) }).Count -gt 0
          $cands = if ($needEgressNodes) { @(Get-EgressCandidates) } else { @() }
          $gemNodes = @($cands | Select-Object -First 4)
          $oaiNodes = @($cands | Select-Object -Skip 4 -First 4)
          if ($oaiNodes.Count -lt 2) { $oaiNodes = $gemNodes }
          foreach ($gn in $needed) {
            if ($gn -in 'DIRECT','REJECT') { continue }
            if ($gn -eq $CN_GROUP) {
              $groupSpecs += @{ name=$CN_GROUP; type='select'; proxies=@('DIRECT') }
            } elseif ($gn -in $aegManagedGroupNames) {
              $groupSpecs += @{ name=$gn; type='fallback'; proxies=$(if ($gn -eq $OAI_GROUP) { $oaiNodes } else { $gemNodes }) }
            } else {
              $requiredTargets += $gn
            }
          }
        }
        $jsContent = Build-ProfileScriptContent $apps $childPaths $retiredChildPaths $groupSpecs -RemoveOnly:$RemoveOnly -requiredTargets:$requiredTargets
        [IO.File]::WriteAllText("$spPrefix.js", $jsContent, (New-Object Text.UTF8Encoding($false)))
        $origHash = if (Test-Path -LiteralPath $scriptPath) { Get-ClashConfigHash $scriptPath } else { '' }
        $newHash = Get-ClashConfigHash "$spPrefix.js"
        $scriptEntry = [pscustomobject]@{Path=$scriptPath; Stage="$spPrefix.js"; Backup="$spPrefix.bak"; Hash=$origHash; Applied=$false; Changed=($origHash -ne $newHash); Existed=(Test-Path -LiteralPath $scriptPath)}
      }
    }
    $previewFiles = @($files)
    if ($scriptEntry) { $previewFiles += $scriptEntry }
    if ($ConfirmChanges -and -not (& $ConfirmChanges $previewFiles)) { throw [System.OperationCanceledException]::new('已取消，未写入 Clash。') }
    if ((Get-CurrentProfile) -ne $prof) { throw '订阅已变化，请重新预览。' }
    if ($scriptEntry) {
      if ((Get-CurrentProfileScript) -ne $scriptEntry.Path) { throw '订阅扩展脚本路径已变化，请重新预览。' }
      if (-not (Test-ManagedScriptOwnership $scriptEntry.Path)) { throw "订阅扩展脚本归属已变化，取消提交: $($scriptEntry.Path)" }
      $curExisted = Test-Path -LiteralPath $scriptEntry.Path
      if ($curExisted -ne $scriptEntry.Existed) { throw "订阅扩展脚本状态已变化，取消提交: $($scriptEntry.Path)" }
      if ($scriptEntry.Existed -and ((Get-ClashConfigHash $scriptEntry.Path) -ne $scriptEntry.Hash)) { throw "订阅扩展脚本已被其他程序修改: $($scriptEntry.Path)" }
    }
    foreach ($f in $files) {
      if ((Get-ClashConfigHash $f.Path) -ne $f.Hash) { throw "配置已被其他程序修改: $($f.Path)" }
      if (-not $f.Changed) { continue }
      [IO.File]::Replace($f.Stage,$f.Path,$f.Backup)
      $f.Applied = $true
    }
    if ($scriptEntry -and $scriptEntry.Changed) {
      if ($scriptEntry.Existed) {
        [IO.File]::Replace($scriptEntry.Stage, $scriptEntry.Path, $scriptEntry.Backup)
      } else {
        [IO.File]::Move($scriptEntry.Stage, $scriptEntry.Path)
      }
      $scriptEntry.Applied = $true
    }
    if ($ForceReload -or $files[-1].Changed) {
      if ($RemoveOnly -and ([IO.Directory]::GetFiles('\\.\pipe\') -notcontains $PIPE)) {
        try {
          $reloadAttempted = $true
          Reload-Config $rt
          "配置已校验并重载: $msg"
        } catch {
          $reloadAttempted = $false
          "已移除磁盘规则（Clash 未运行，跳过热重载）: $msg"
        }
      } else {
        $reloadAttempted = $true
        Reload-Config $rt
        "配置已校验并重载: $msg"
      }
    } else {
      '运行配置内容一致，跳过重载'
    }
  } catch {
    $reason = $_.Exception.Message
    $errors = @()
    foreach ($f in $files) {
      if ($f.Applied) {
        try { [IO.File]::Replace($f.Backup,$f.Path,$f.Stage); $f.Applied = $false }
        catch { $errors += "恢复失败，备份位于 $($f.Backup): $_" }
      }
    }
    if ($scriptEntry -and $scriptEntry.Applied) {
      try {
        if ($scriptEntry.Existed) { [IO.File]::Replace($scriptEntry.Backup, $scriptEntry.Path, $scriptEntry.Stage) }
        else { [IO.File]::Delete($scriptEntry.Path) }
        $scriptEntry.Applied = $false
      } catch { $errors += "脚本恢复失败，备份位于 $($scriptEntry.Backup): $_" }
    }
    if ($reloadAttempted -and -not $errors) { try { Reload-Config $rt } catch { $errors += "原配置已恢复到磁盘，重载失败: $_" } }
    if ($_.Exception -is [System.OperationCanceledException] -and -not $errors) { throw }
    throw (($reason + ' ' + ($errors -join ' ')).Trim())
  } finally {
    $lock.Dispose()
    foreach ($f in $files) {
      if (Test-Path -LiteralPath $f.Stage) { [IO.File]::Delete($f.Stage) }
      if ((-not $f.Applied -or -not $errors) -and (Test-Path -LiteralPath $f.Backup)) { [IO.File]::Delete($f.Backup) }
    }
    if ($scriptEntry) {
      if (Test-Path -LiteralPath $scriptEntry.Stage) { [IO.File]::Delete($scriptEntry.Stage) }
      if ((-not $scriptEntry.Applied -or -not $errors) -and (Test-Path -LiteralPath $scriptEntry.Backup)) { [IO.File]::Delete($scriptEntry.Backup) }
    }
  }
}

switch ($Action) {
  "Status" {
    $rt = Join-Path $BASE "clash-verge.yaml"
    "profile: " + (Get-CurrentProfile)
    $t = if (Test-Path $rt) { [IO.File]::ReadAllText($rt, [Text.Encoding]::UTF8) } else { "" }
    "AEG: " + $t.Contains($RB) + " | Anthropic: " + $t.Contains($AB) + " | UDP: " + $t.Contains($UB)
    $cfgBody = Get-Body (Invoke-Pipe "GET" "/configs" "")
    try {
      $cj = $cfgBody | ConvertFrom-Json
      "Clash mode: " + $cj.mode + " | find-process-mode: " + $cj.'find-process-mode'
    } catch {
      "Clash mode: (pipe offline)"
    }
    $pxBody = Get-Body (Invoke-Pipe "GET" "/proxies" "")
    try {
      $pj = $pxBody | ConvertFrom-Json
      foreach ($gn in @($GEM_GROUP, $OAI_GROUP, $AGROUP, $GEN_GROUP)) {
        if ($pj.proxies.PSObject.Properties.Name -contains $gn) {
          $gObj = $pj.proxies.$gn
          $now = [string]$gObj.now
          $aliveStr = ""
          if ($now -and ($pj.proxies.PSObject.Properties.Name -contains $now)) {
            $aliveStr = " (alive=" + $pj.proxies.$now.alive + ")"
          }
          "  组 [$gn] -> $now$aliveStr"
        }
      }
    } catch { }
    "可选代理组: " + ((Pick-GroupNames) -join " / ")
    "美国节点: " + (@(Get-UsNodes).Count)
  }
  "Remove" { Apply-All -RemoveOnly }
  "Apply" { Apply-All }
  "Watch" {
    "watch 启动，每 " + $PollSeconds + "s 检查一次（Ctrl+C 退出）"
    $last = ""
    while ($true) {
      $rt = Join-Path $BASE "clash-verge.yaml"
      $cur = ""
      try { $cur = [string](Get-CurrentProfile) } catch { }
      $hasRules = $false
      try { $hasRules = ([IO.File]::ReadAllText($rt, [Text.Encoding]::UTF8)).Contains($RB) } catch { }
      $sig = $cur + "|" + $hasRules
      if ($sig -ne $last) {
        $ts = (Get-Date).ToString("HH:mm:ss")
        "[" + $ts + "] 变化检测 profile=" + $cur + " rules=" + $hasRules
        if (-not $hasRules -and $cur) {
          "[$ts] 规则丢失，自动重写"
          try { (Apply-All) | ForEach-Object { "    " + $_ } } catch { "    失败: " + $_.Exception.Message }
        }
        $last = $sig
      }
      Start-Sleep -Seconds $PollSeconds
    }
  }
}
