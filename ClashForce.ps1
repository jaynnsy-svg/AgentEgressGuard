#Requires -Version 5.1
# ClashForce.ps1
# 把 AEG 规则写进 Clash Verge 真正的 rules / proxy-groups，热重载，写前自检、失败自动回滚
# 用法: -Action Apply|Remove|Status|Watch
#   -Anthropic                 顺带维护 Anthropic/Claude 固定出口与域名规则
#   -Region us|jp|sg|us_jp|all 出口候选地区过滤
#   -DirectCidrs               可选：附加需要直连的 CIDR（如私有网关）
#   -ClashDir                  可选：显式指定 Clash Verge 数据目录
[CmdletBinding()]
param(
  [ValidateSet("Apply","Remove","Status","Watch")][string]$Action = "Apply",
  [switch]$Anthropic,
  [ValidateSet("Off","Process","Global")][string]$UdpGuard = "Process",
  [int]$PollSeconds = 20,
  [string[]]$EgressNodes = @(),
  [string[]]$DirectCidrs = @(),
  [string]$ClashDir = '',
  [ValidateSet('all','us','jp','sg','us_jp')][string]$Region = 'all'
)

$ErrorActionPreference = "Stop"

function Resolve-ClashDir([string]$explicit) {
  if ($explicit -and (Test-Path $explicit)) { return $explicit }
  $rev = Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev"
  if (Test-Path $rev) { return $rev }
  $legacy = Join-Path $env:APPDATA "io.github.zzzgydi.clash-verge"
  if (Test-Path $legacy) { return $legacy }
  return $rev
}

$BASE   = Resolve-ClashDir $ClashDir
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
$toolCfg = Join-Path $env:LOCALAPPDATA "AgentEgressGuard\apps.json"
$NL = [Environment]::NewLine

$GEM_GROUP = "Gemini 专用出口"
$OAI_GROUP = "OpenAI 专用出口"
$AGROUP    = "Anthropic 固定出口"
$GEN_GROUP = "AEG 专用出口"

$RB  = "# AEG-BEGIN"; $RE = "# AEG-END"
$GB  = "# AEG-GROUP-BEGIN"; $GE = "# AEG-GROUP-END"
$AB  = "# AEG-ANTHROPIC-BEGIN"; $AE = "# AEG-ANTHROPIC-END"
$AGB = "# AEG-ANTHROPIC-GROUP-BEGIN"; $AGE = "# AEG-ANTHROPIC-GROUP-END"
$UB  = "# AEG-UDP-BEGIN"; $UE = "# AEG-UDP-END"
$ALL_START = @($RB,$GB,$AB,$AGB,$UB)
$ALL_END   = @($RE,$GE,$AE,$AGE,$UE)

$NON_LEAF_TYPES = @("Selector","URLTest","Fallback","LoadBalance","Direct","Reject","RejectDrop","Pass","Compatible")
$EXCLUDE_NODE_RE = '香港|HK|台湾|臺灣|TW|澳门|MO|Hong Kong|Taiwan|Macau|Macao|剩余流量|套餐到期|距离下次重置|Traffic|Expire|Reset|Emby|官网|群组|邀请|直连|DIRECT|REJECT'
$RE_US = '美国|USA|US\s|US\b|🇺🇸|United States|America|Los Angeles|San Jose|Seattle|New York|Silicon Valley|Dallas|Chicago|Phoenix|Ashburn'
$RE_JP = '日本|JP|🇯🇵|Japan|Tokyo|Osaka'
$RE_SG = '新加坡|SG|🇸🇬|Singapore'
$RE_OTHER = '韩国|KR|🇰🇷|Korea|Seoul|英国|UK|🇬🇧|London|德国|DE|🇩🇪|Frankfurt'

function Invoke-Pipe([string]$method, [string]$path, [string]$json) {
  try {
    $p = New-Object System.IO.Pipes.NamedPipeClientStream(".", $PIPE, [System.IO.Pipes.PipeDirection]::InOut)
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
    $p.Write($all, 0, $all.Length)
    $buf = New-Object byte[] 8192
    $sb = New-Object Text.StringBuilder
    while ($true) {
      $n = $p.Read($buf, 0, $buf.Length)
      if ($n -le 0) { break }
      [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n))
    }
    $p.Dispose()
    return $sb.ToString()
  } catch { return "" }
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
        if ($k -notin @("GLOBAL","DIRECT","REJECT","REJECT-DROP","COMPATIBLE","PASS",$GEM_GROUP,$OAI_GROUP,$AGROUP,$GEN_GROUP)) {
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
      if ($t -in $NON_LEAF_TYPES) { continue }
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

function Get-EgressCandidates {
  if ($EgressNodes -and $EgressNodes.Count -gt 0) { return @($EgressNodes) }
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
  return @(Pick-GroupNames)
}

function Resolve-AppGroupName([string]$processName, [string]$groupSetting) {
  $g = if ($groupSetting) { $groupSetting.Trim() } else { 'Auto' }
  switch -Exact ($g) {
    'Gemini'    { return $GEM_GROUP }
    'OpenAI'    { return $OAI_GROUP }
    'Anthropic' { return $AGROUP }
    'General'   { return $GEN_GROUP }
  }
  $pl = $processName.ToLower()
  if ($pl -in @('antigravity.exe','language_server.exe')) { return $GEM_GROUP }
  if ($pl -in @('chatgpt.exe','codex.exe')) { return $OAI_GROUP }
  if ($pl -in @('claude.exe')) { return $AGROUP }
  return $GEN_GROUP
}

function Get-ManagedApps {
  $list = New-Object 'System.Collections.Generic.List[object]'
  $seen = New-Object 'System.Collections.Generic.HashSet[string]'
  if (Test-Path $toolCfg) {
    try {
      $c = Get-Content -Raw $toolCfg -Encoding UTF8 | ConvertFrom-Json
      foreach ($a in $c.apps) {
        if (-not $a.enabled -or -not $a.process) { continue }
        $proc = ([string]$a.process).Trim()
        if (-not $proc) { continue }
        if ($seen.Add($proc.ToLower())) {
          $grpSetting = if ($a.PSObject.Properties['group']) { [string]$a.group } else { 'Auto' }
          $list.Add([pscustomobject]@{
            process = $proc
            group   = (Resolve-AppGroupName $proc $grpSetting)
          })
        }
      }
    } catch { }
  }
  if ($list.Count -eq 0) {
    foreach ($def in @('Antigravity.exe','language_server.exe','ChatGPT.exe','claude.exe')) {
      $list.Add([pscustomobject]@{ process = $def; group = (Resolve-AppGroupName $def 'Auto') })
    }
  }
  return $list.ToArray()
}

function Get-CurrentProfile {
  $p = Join-Path $BASE "profiles.yaml"
  if (-not (Test-Path $p)) { return $null }
  $uid = $null
  foreach ($l in [IO.File]::ReadAllLines($p, [Text.Encoding]::UTF8)) {
    if ($l -match '^current:\s*(.+?)\s*$') { $uid = $matches[1].Trim('"', "'", ' ') }
  }
  if (-not $uid) { return $null }
  $c = Join-Path $BASE ("profiles\" + $uid + ".yaml")
  if (Test-Path $c) { return $c }
  $pref = $uid.Substring(0, [Math]::Min(8, $uid.Length))
  $hit = Get-ChildItem (Join-Path $BASE "profiles") -Filter *.yaml -ErrorAction SilentlyContinue | Where-Object { $_.Name -like ($pref + "*") } | Select-Object -First 1
  if ($hit) { return $hit.FullName }
  return $null
}

function Remove-AegBlocks($lines) {
  $out = New-Object "System.Collections.Generic.List[string]"
  $skip = $false
  $skipGroupBlock = $false
  $groupIndent = -1
  $aegGroupNames = @($GEM_GROUP, $OAI_GROUP, $AGROUP, $GEN_GROUP)
  $aegGroupRe = ($aegGroupNames | ForEach-Object { [regex]::Escape($_) }) -join '|'
  foreach ($l in $lines) {
    $s = $l.Trim()
    if ($ALL_START -contains $s) { $skip = $true; continue }
    if ($ALL_END -contains $s) { $skip = $false; continue }
    if ($skip) { continue }

    $indent = $l.Length - $l.TrimStart().Length
    if ($skipGroupBlock) {
      if ($s -eq '' -or ($indent -gt $groupIndent -and -not $s.StartsWith('- '))) { continue }
      $skipGroupBlock = $false
    }

    if ($s -match ("^-\s*\{\s*name:\s*'?(" + $aegGroupRe + ")'?\s*,")) { continue }
    if ($s -match ("^-\s*name:\s*'?(" + $aegGroupRe + ")'?\s*$")) {
      $skipGroupBlock = $true
      $groupIndent = $indent
      continue
    }
    if ($s -match ("^-\s*'?(PROCESS-NAME|DOMAIN-SUFFIX|DOMAIN-KEYWORD),.*(" + $aegGroupRe + ")'?\s*$")) { continue }
    if ($s -match "^-\s*'?AND,\(\(PROCESS-NAME,[^)]+\),\((GEOSITE,cn|GEOIP,CN|NETWORK,udp)\)\),REJECT'?\s*$") { continue }

    $out.Add($l)
  }
  return $out.ToArray()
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
    $inner = (($members | ForEach-Object { "'" + ([string]$_).Replace("'", "''") + "'" }) -join ", ")
    $list.Add($pad + "- { name: '" + $name.Replace("'", "''") + "', type: fallback, url: '" + $url + "', interval: 120, proxies: [" + $inner + "] }")
    return
  }
  $sub = " " * ($indent + 2)
  $list.Add($pad + "- name: " + $name)
  $list.Add($sub + "type: fallback")
  $list.Add($sub + "url: " + $url)
  $list.Add($sub + "interval: 120")
  $list.Add($sub + "proxies:")
  foreach ($m in $members) { $list.Add($sub + "- '" + ([string]$m).Replace("'", "''") + "'") }
}

function Patch-File([string]$path, [switch]$RemoveOnly) {
  if (-not $path -or -not (Test-Path $path)) { return "missing" }
  $lines = Remove-AegBlocks ([IO.File]::ReadAllLines($path, [Text.Encoding]::UTF8))
  $bak = $path + ".aegbak"
  if (-not (Test-Path $bak)) { Copy-Item $path $bak -Force }
  if ($RemoveOnly) {
    [IO.File]::WriteAllText($path, (($lines -join $NL) + $NL), (New-Object Text.UTF8Encoding($false)))
    return "cleaned"
  }

  $gStyle = Get-SectionStyle $lines "proxy-groups"
  $rStyle = Get-SectionStyle $lines "rules"
  if (-not $gStyle.Found -or -not $rStyle.Found) { throw ("配置里找不到 proxy-groups/rules: " + $path) }

  $apps  = @(Get-ManagedApps)
  $cands = @(Get-EgressCandidates)
  if ($cands.Count -lt 1) { throw "可用出口节点为空，拒绝写坏配置" }

  $gemNodes = @($cands | Select-Object -First 4)
  $oaiNodes = @($cands | Select-Object -Skip 4 -First 4)
  if ($oaiNodes.Count -lt 2) { $oaiNodes = $gemNodes }

  $genNodes = @($cands | Select-Object -First 4)
  $needGenGroup = (@($apps | Where-Object { $_.group -eq $GEN_GROUP }).Count -gt 0)

  $usNodes = @(Get-UsNodes)
  $antiNodes = @($usNodes | Select-Object -Skip 2 -First 4)
  if ($antiNodes.Count -eq 0) { $antiNodes = @($usNodes | Select-Object -First 4) }
  if ($antiNodes.Count -eq 0) { $antiNodes = $gemNodes }

  $needAntiGroup = ($Anthropic -and $usNodes.Count -gt 0) -or (@($apps | Where-Object { $_.group -eq $AGROUP }).Count -gt 0)
  $needAntiRules = ($Anthropic -and $usNodes.Count -gt 0)

  $rIndent = $rStyle.Indent
  $rPad = " " * $rIndent
  $rules = New-Object "System.Collections.Generic.List[string]"
  $rules.Add($rPad + $RB)
  foreach ($cidr in $DirectCidrs) {
    if ($cidr) { $rules.Add($rPad + "- 'IP-CIDR," + $cidr + ",DIRECT,no-resolve'") }
  }
  foreach ($a in $apps) {
    $p = [string]$a.process
    $g = [string]$a.group
    $rules.Add($rPad + "- 'AND,((PROCESS-NAME," + $p + "),(GEOSITE,cn)),REJECT'")
    $rules.Add($rPad + "- 'AND,((PROCESS-NAME," + $p + "),(GEOIP,CN)),REJECT'")
    $rules.Add($rPad + "- 'AND,((PROCESS-NAME," + $p + "),(NETWORK,udp)),REJECT'")
    $rules.Add($rPad + "- 'PROCESS-NAME," + $p + "," + $g + "'")
  }
  $rules.Add($rPad + $RE)

  $groups = New-Object "System.Collections.Generic.List[string]"
  $groups.Add((" " * $gStyle.Indent) + $GB)
  Add-Group $groups $gStyle.Indent $gStyle.Flow $GEM_GROUP $gemNodes
  Add-Group $groups $gStyle.Indent $gStyle.Flow $OAI_GROUP $oaiNodes
  if ($needGenGroup) {
    Add-Group $groups $gStyle.Indent $gStyle.Flow $GEN_GROUP $genNodes
  }
  $groups.Add((" " * $gStyle.Indent) + $GE)

  $antiRules = New-Object "System.Collections.Generic.List[string]"
  if ($needAntiRules) {
    $antiRules.Add($rPad + $AB)
    foreach ($d in @("anthropic.com","claude.ai","claude.com","claudeusercontent.com")) {
      $antiRules.Add($rPad + "- 'DOMAIN-SUFFIX," + $d + "," + $AGROUP + "'")
    }
    $antiRules.Add($rPad + "- 'DOMAIN-KEYWORD,anthropic," + $AGROUP + "'")
    $antiRules.Add($rPad + $AE)
  }

  $antiGroup = New-Object "System.Collections.Generic.List[string]"
  if ($needAntiGroup) {
    $antiGroup.Add((" " * $gStyle.Indent) + $AGB)
    Add-Group $antiGroup $gStyle.Indent $gStyle.Flow $AGROUP $antiNodes
    $antiGroup.Add((" " * $gStyle.Indent) + $AGE)
  }

  $out = New-Object "System.Collections.Generic.List[string]"
  $didR = $false
  $didG = $false
  foreach ($l in $lines) {
    $out.Add($l)
    if (-not $didR -and $l.Trim() -eq "rules:") {
      foreach ($r in $rules) { $out.Add($r) }
      if ($needAntiRules) { foreach ($r in $antiRules) { $out.Add($r) } }
      $didR = $true
    } elseif (-not $didG -and $l.Trim() -eq "proxy-groups:") {
      foreach ($g in $groups) { $out.Add($g) }
      if ($needAntiGroup) { foreach ($g in $antiGroup) { $out.Add($g) } }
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
      $cmd = $p.CommandLine
      if ($cmd -match '^"([^"]+)"') { return $matches[1] }
    }
  } catch { }
  return $null
}

function Test-Config([string]$path) {
  if (-not $path -or -not (Test-Path $path)) { return "skip" }
  $core = Get-CoreExe
  if (-not $core -or -not (Test-Path $core)) { return "skip" }
  $out = & $core -t -d $BASE -f $path 2>&1
  if ($LASTEXITCODE -eq 0) { return "ok" } else { return ("fail: " + (($out | Select-Object -Last 2) -join " / ")) }
}

function Apply-All {
  $prof = Get-CurrentProfile
  $rt = Join-Path $BASE "clash-verge.yaml"
  $profMsg = Patch-File $prof
  $rtMsg = Patch-File $rt
  $chk = Test-Config $rt
  if ($chk -like "fail:*") {
    if (Test-Path ($rt + ".aegbak")) { Copy-Item ($rt + ".aegbak") $rt -Force }
    if ($prof -and (Test-Path ($prof + ".aegbak"))) { Copy-Item ($prof + ".aegbak") $prof -Force }
    [void](Invoke-Pipe "PUT" "/configs?force=true" ('{"path":"' + $rt.Replace("\", "\\") + '"}'))
    return ("ABORTED 配置校验失败，已回滚 -> " + $chk)
  }
  $resp = Invoke-Pipe "PUT" "/configs?force=true" ('{"path":"' + $rt.Replace("\", "\\") + '"}')
  $code = $resp.Split([char]13)[0]
  return ("profile: " + $profMsg + $NL + "runtime: " + $rtMsg + $NL + "check: " + $chk + $NL + "reload: " + $code + $NL + "select: fallback 组自动管理，不含 DIRECT")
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
  "Remove" {
    "profile: " + (Patch-File (Get-CurrentProfile) -RemoveOnly)
    "runtime: " + (Patch-File (Join-Path $BASE "clash-verge.yaml") -RemoveOnly)
    $rt = Join-Path $BASE "clash-verge.yaml"
    $resp = Invoke-Pipe "PUT" "/configs?force=true" ('{"path":"' + $rt.Replace("\", "\\") + '"}')
    "reload: " + $resp.Split([char]13)[0]
  }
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
