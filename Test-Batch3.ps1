#Requires -PSEdition Desktop
$ErrorActionPreference = 'Stop'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('aeg-batch3-' + [guid]::NewGuid().ToString('N'))
$originalLocal = $env:LOCALAPPDATA
$originalAppData = $env:APPDATA

function Assert($ok, $why) { if (-not $ok) { throw $why } }

try {
  New-Item -ItemType Directory -Path $fixture -Force | Out-Null
  $env:LOCALAPPDATA = $fixture
  $env:APPDATA = $fixture

  # 1. PS 5.1 syntax check
  foreach ($f in 'Guard.Core.ps1', 'ClashForce.ps1', 'Guard.Panel.ps1', 'AgentEgressGuard.Gui.ps1', 'guard-cli.ps1') {
    $err = $null
    [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $f), [ref]$null, [ref]$err)
    Assert (-not $err -or $err.Count -eq 0) "$f syntax error: $($err[0].Message)"
  }
  'PASS 1: PS 5.1 syntax check'

  # Helper to extract function definitions
  function Get-Defs($file, $names) {
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $file), [ref]$null, [ref]$null)
    ($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true) |
      Where-Object Name -in $names | ForEach-Object { $_.Extent.Text }) -join [Environment]::NewLine
  }

  # Build sandbox Clash Verge + AgentEgressGuard directories
  $vergeDir = Join-Path $fixture 'io.github.clash-verge-rev.clash-verge-rev'
  $profDir = Join-Path $vergeDir 'profiles'
  $aegDir = Join-Path $fixture 'AgentEgressGuard'
  New-Item -ItemType Directory -Path $profDir -Force | Out-Null
  New-Item -ItemType Directory -Path $aegDir -Force | Out-Null

  $profFile = Join-Path $profDir 'sub1.yaml'
  $rtFile = Join-Path $vergeDir 'clash-verge.yaml'
  $scriptFile = Join-Path $profDir 'sub1-ext.js'
  $appsJson = Join-Path $aegDir 'apps.json'

  @"
current: sub1
items:
- uid: sub1-ext
  type: script
  name: null
  file: sub1-ext.js
- uid: sub1
  type: remote
  name: test-sub
  file: sub1.yaml
  option:
    script: sub1-ext
"@ | Set-Content -LiteralPath (Join-Path $vergeDir 'profiles.yaml') -Encoding UTF8

  # Old v1 helper (uninstalled!) and new v2 helper (installed on disk!)
  $appsRoot = Join-Path $fixture 'Apps'
  $codex2Dir = Join-Path $appsRoot 'Codex_2.0'
  $codex2Exe = Join-Path $codex2Dir 'ego.exe'
  $v1Helper = Join-Path $appsRoot 'Codex_1.0\helper.exe'
  $v2Helper = Join-Path $codex2Dir 'helper.exe'
  New-Item -ItemType Directory -Path (Split-Path $codex2Exe) -Force | Out-Null
  Set-Content -LiteralPath $codex2Exe -Value 'exe' -Encoding ASCII
  Set-Content -LiteralPath $v2Helper -Value 'exe' -Encoding ASCII

  @{
    mode = 'KillSwitch'; proxyPort = 7897; intervalMs = 400; clashGuard = $true; kill = $false; region = 'us'
    apps = @(
      @{ enabled = $true; name = 'ego'; process = 'ego.exe'; path = $codex2Exe; group = 'Auto'; note = '' }
      @{ enabled = $true; name = 'Claude'; process = 'Claude.exe'; path = ''; group = 'US-CDN-Backup'; note = '' }
      @{ enabled = $true; name = 'WeChat'; process = 'WeChat.exe'; path = ''; group = 'DIRECT'; note = '' }
      @{ enabled = $true; name = '抖音'; process = 'douyin.exe'; path = ''; group = 'CN 直连'; note = '' }
    )
  } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $appsJson -Encoding UTF8

  $baseYaml = @"
mode: rule
tun: { enable: false }
dns:
  default-nameserver: [223.5.5.5, 119.29.29.29]
proxies:
  - { name: 'US-Node-01', type: socks5, server: 127.0.0.1, port: 1080 }
  - { name: 'US-CDN-Backup', type: socks5, server: 127.0.0.1, port: 1082 }
  - { name: '🇭🇰 HK-01', type: socks5, server: 127.0.0.1, port: 1081 }
proxy-groups:
  - { name: 'PROXY', type: select, proxies: ['US-Node-01', 'DIRECT'] }
rules:
  - 'PROCESS-NAME,WeChat.exe,DIRECT'
  - 'PROCESS-NAME,douyin.exe,DIRECT'
  - 'PROCESS-NAME,douyin_tray.exe,DIRECT'
  - 'GEOSITE,cn,DIRECT'
  - 'MATCH,PROXY'
"@
  [IO.File]::WriteAllText($profFile, $baseYaml, [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText($rtFile, $baseYaml, [Text.UTF8Encoding]::new($false))
  Set-Content -LiteralPath $scriptFile -Value "function main(config) { return config; }" -Encoding UTF8

  # 2. Stage 1 -> Stage 2 -> Stage 3 -> Stage 4 full helper upgrade lifecycle
  . (Join-Path $PSScriptRoot 'Guard.Core.ps1')
  $script:fwRules = @{
    "AEG child-nic $v1Helper" = [pscustomobject]@{
      Name = 'r-v1'; DisplayName = "AEG child-nic $v1Helper"; Group = 'AgentEgressGuard'
      Enabled = 'True'; Action = 'Block'; Direction = 'Outbound'; Program = $v1Helper; InterfaceAlias = @('以太网')
    }
  }
  function Get-NetFirewallRule($PolicyStore, $Group, $Name, $DisplayName) {
    if ($Name) { return ($script:fwRules.Values | Where-Object Name -eq $Name) }
    $script:fwRules.Values | Where-Object { (-not $Group -or $_.Group -eq $Group) -and (-not $DisplayName -or $_.DisplayName -eq $DisplayName) }
  }
  function New-NetFirewallRule($DisplayName, $Group, $Direction, $Program, $Protocol, $Action, $Profile, $InterfaceAlias) {
    $id = 'r-' + [guid]::NewGuid().ToString('N').Substring(0,8)
    $r = [pscustomobject]@{
      Name = $id; DisplayName = $DisplayName; Group = $Group; Enabled = 'True'
      Action = $Action; Direction = $Direction; Program = $Program
      InterfaceAlias = $(if ($InterfaceAlias) { @($InterfaceAlias) } else { @('Any') })
    }
    $script:fwRules[$DisplayName] = $r
    $r
  }
  function Remove-NetFirewallRule($Name, $PolicyStore) {
    process {
      $targetName = if ($Name) { $Name } elseif ($_) { $_.Name } else { $null }
      $k = @($script:fwRules.Keys | Where-Object { $script:fwRules[$_].Name -eq $targetName })
      foreach ($key in $k) { [void]$script:fwRules.Remove($key) }
    }
  }
  function Get-NetFirewallApplicationFilter { process { [pscustomobject]@{ Program = $_.Program } } }
  function Get-NetFirewallInterfaceFilter { process { [pscustomobject]@{ InterfaceAlias = $_.InterfaceAlias } } }

  # Stage 1: Spawn v2 helper -> registers as AEG child-block <v2>, v1 remains intact
  $now = Get-Date
  $procs = @(
    [pscustomobject]@{ ProcessId = 10; ParentProcessId = 1; Name = 'ego.exe'; ExecutablePath = $codex2Exe; CreationDate = $now }
    [pscustomobject]@{ ProcessId = 11; ParentProcessId = 10; Name = 'helper.exe'; ExecutablePath = $v2Helper; CreationDate = $now }
  )
  $cfg = Load-Config
  $cov = Get-GuardChildCoverage $cfg $procs
  $known = @($v1Helper)
  $activeChildPaths = @($cov.Paths + ($known | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }) | Sort-Object -Unique)
  $cov.Paths = @($cov.Paths + $known | Sort-Object -Unique)
  $blocked = @(Sync-GuardChildBlocks $cov @($v1Helper) @('以太网'))
  Assert ($script:fwRules.ContainsKey("AEG child-block $v2Helper") -and $script:fwRules.ContainsKey("AEG child-nic $v1Helper")) "Stage 1 failed: keys=$($script:fwRules.Keys -join ',') blocked=$($blocked -join ',')"

  # Pre-retirement guard: while v1 is still in live /rules or script, Remove-RetiredChildRules deletes 0 rules
  $liveRulesWithV1 = @(
    [pscustomobject]@{ type = 'AND'; payload = "((ProcessPath,$v1Helper) && (GeoSite,cn))"; proxy = 'REJECT' }
    [pscustomobject]@{ type = 'AND'; payload = "((ProcessPath,$v1Helper) && (GeoIP,cn))"; proxy = 'REJECT' }
    [pscustomobject]@{ type = 'AND'; payload = "((ProcessPath,$v1Helper) && (Network,udp))"; proxy = 'REJECT' }
    [pscustomobject]@{ type = 'ProcessPath'; payload = $v1Helper; proxy = 'AEG 专用出口' }
  )
  Assert (@(Remove-RetiredChildRules $activeChildPaths $liveRulesWithV1 '' $true).Count -eq 0) 'Retired v1 while still in live Clash rules'
  Assert (@(Remove-RetiredChildRules $activeChildPaths @() $v1Helper $true).Count -eq 0) 'Retired v1 while still in enhancement script'
  Assert (Test-ChildRouteSyncNeeded $activeChildPaths $known @() '') 'Test-ChildRouteSyncNeeded should be true'
  'PASS 2a: Stage 1 child-block and pre-retirement guards'

  # Stage 2: Run ClashForce.ps1 Apply-All in sandbox
  & {
    $BASE = $vergeDir
    $toolCfg = $appsJson
    $PIPE = 'verge-mihomo'; $SECRET = 's'; $NL = [Environment]::NewLine
    $GEM_GROUP='Gemini 专用出口'; $OAI_GROUP='OpenAI 专用出口'; $AGROUP='Anthropic 固定出口'; $GEN_GROUP='AEG 专用出口'; $CN_GROUP='CN 直连'
    $RB='# AEG-BEGIN'; $RE='# AEG-END'; $GB='# AEG-GROUP-BEGIN'; $GE='# AEG-GROUP-END'
    $AB='# AEG-ANTHROPIC-BEGIN'; $AE='# AEG-ANTHROPIC-END'; $AGB='# AEG-ANTHROPIC-GROUP-BEGIN'; $AGE='# AEG-ANTHROPIC-GROUP-END'
    $UB='# AEG-UDP-BEGIN'; $UE='# AEG-UDP-END'; $DB='# AEG-DOMESTIC-BEGIN'; $DE='# AEG-DOMESTIC-END'
    $ALL_START=@($RB,$GB,$AB,$AGB,$UB,$DB); $ALL_END=@($RE,$GE,$AE,$AGE,$UE,$DE)
    $EXCLUDE_NODE_RE = '香港|HK|台湾|臺灣|TW|澳门|MO|剩余流量|套餐到期|距离下次重置|Emby|官网|群组|邀请|直连|DIRECT|REJECT'
    $RE_US='美国|USA|US\s|US\b|🇺🇸|United States|America'; $RE_JP='日本|JP'; $RE_SG='新加坡|SG'; $RE_OTHER='韩国|KR'
    $Region = 'us'
    function Get-EgressCandidates { @('US-Node-01') }
    function Test-Config($path) { 'ok' }
    function Invoke-Pipe($m, $p, $j, $t) { "HTTP/1.1 204 No Content`r`n`r`n" }
    . ([scriptblock]::Create((Get-Defs 'ClashForce.ps1' @(
      'Get-CurrentProfile','Get-CurrentProfileScript','Test-ManagedScriptOwnership','Get-FileProxyTargets',
      'Resolve-AppGroupName','Get-ManagedApps','Get-CanonicalRuleSpecs','Remove-AegBlocks','Get-SectionStyle',
      'Add-Group','Build-ProfileScriptContent','Patch-File','Get-ChildFirewallPaths','Reload-Config',
      'Get-ClashConfigHash','Apply-All'
    ))))
    Apply-All | Out-Null
  }
  $rtText = [IO.File]::ReadAllText($rtFile, [Text.Encoding]::UTF8)
  $jsText = [IO.File]::ReadAllText($scriptFile, [Text.Encoding]::UTF8)
  Assert ($rtText.Contains($v2Helper) -and -not $rtText.Contains($v1Helper)) 'Stage 2 YAML did not migrate v1 -> v2'
  $firstDouyinYaml = ($rtText -split "`r?`n" | Where-Object { $_ -match 'douyin\.exe' } | Select-Object -First 1)
  Assert ($firstDouyinYaml -and $firstDouyinYaml.Contains('PROCESS-NAME,douyin.exe,DIRECT')) "Stage 2 first matching douyin.exe rule changed: $firstDouyinYaml"
  $afterEnd = ($rtText -split '# AEG-END', 2)[1]
  $idxWc = $afterEnd.IndexOf('PROCESS-NAME,WeChat.exe,DIRECT')
  $idxDy = $afterEnd.IndexOf('PROCESS-NAME,douyin.exe,DIRECT')
  $idxDt = $afterEnd.IndexOf('PROCESS-NAME,douyin_tray.exe,DIRECT')
  Assert ($idxWc -ge 0 -and $idxDy -gt $idxWc -and $idxDt -gt $idxDy) 'Stage 2 broke or moved manual douyin.exe,DIRECT rule'
  Assert ($jsText.StartsWith('// AgentEgressGuard') -and $jsText.Contains($v2Helper.Replace('\','\\')) -and $jsText.Contains($v1Helper.Replace('\','\\'))) 'Stage 2 JS sync mismatch'

  # Real verge-mihomo.exe -t validation if available
  $mihomo = (Get-CimInstance Win32_Process -Filter "Name='verge-mihomo.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1).ExecutablePath
  if ($mihomo -and (Test-Path -LiteralPath $mihomo)) {
    $realVerge = Join-Path $originalAppData 'io.github.clash-verge-rev.clash-verge-rev'
    foreach ($geo in 'geoip.dat','geosite.dat','geoip.metadb','country.mmdb','ASN.mmdb') {
      $srcGeo = Join-Path $realVerge $geo
      if (Test-Path -LiteralPath $srcGeo) { Copy-Item -LiteralPath $srcGeo -Destination (Join-Path $vergeDir $geo) -Force }
    }
    $tOut = & $mihomo -t -d $vergeDir -f $rtFile 2>&1
    Assert ($LASTEXITCODE -eq 0) "verge-mihomo -t failed: $($tOut -join ' / ')"
    'PASS 2b: Stage 2 single-source YAML + JS sync + real verge-mihomo -t'
  } else {
    'PASS 2b: Stage 2 single-source YAML + JS sync (mihomo binary not running, -t skipped)'
  }

  # Stage 3 & Stage 4: Promote v2 to child-nic, then retire v1 after clearing script/live rules
  $cov.Paths = @($v2Helper, $v1Helper)
  [void](Sync-GuardChildBlocks $cov @($v2Helper) @('以太网'))
  Assert ($script:fwRules.ContainsKey("AEG child-nic $v2Helper") -and -not $script:fwRules.ContainsKey("AEG child-block $v2Helper")) 'Stage 3 promotion failed'
  # Simulate subscription refresh leaving only v2 in live rules & clean script without v1
  $liveRulesV2Only = @(
    [pscustomobject]@{ type = 'AND'; payload = "((ProcessPath,$v2Helper) && (GeoSite,cn))"; proxy = 'REJECT' }
    [pscustomobject]@{ type = 'AND'; payload = "((ProcessPath,$v2Helper) && (GeoIP,cn))"; proxy = 'REJECT' }
    [pscustomobject]@{ type = 'AND'; payload = "((ProcessPath,$v2Helper) && (Network,udp))"; proxy = 'REJECT' }
    [pscustomobject]@{ type = 'ProcessPath'; payload = $v2Helper; proxy = 'AEG 专用出口' }
  )
  $staleScript = "const aegRules = [""PROCESS-PATH,$($v1Helper.Replace('\','\\')),AEG 专用出口""];"
  Assert (@(Remove-RetiredChildRules $activeChildPaths $liveRulesV2Only $staleScript $true).Count -eq 0) 'Retired v1 while still in aegRules'
  Assert (-not (Test-ChildRouteSyncNeeded $activeChildPaths @($v2Helper, $v1Helper) @($v2Helper) $jsText)) 'Test-ChildRouteSyncNeeded false-triggered on managedPaths'
  $retired = @(Remove-RetiredChildRules $activeChildPaths $liveRulesV2Only $jsText $true)
  Assert ($retired.Count -eq 1 -and $retired[0] -eq $v1Helper) "Stage 4 did not retire v1 from raw generated script: $($retired -join ',')"
  Assert (-not $script:fwRules.ContainsKey("AEG child-nic $v1Helper") -and $script:fwRules.ContainsKey("AEG child-nic $v2Helper")) 'Stage 4 removed wrong rule'
  'PASS 2c: Stage 3 child-nic promotion and Stage 4 ordered v1 retirement (raw generator output)'

  # 3. Subscription refresh simulation with real node.exe
  $nodeExe = (Get-Command node -ErrorAction Stop).Source
  $nodeRunner = Join-Path $fixture 'run-sub.js'
  @"
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[2], 'utf8');
const mode = process.argv[3] || 'ok';
const ctx = {};
vm.createContext(ctx);
vm.runInContext(code, ctx);
const sub = {
  proxies: mode === 'missing'
    ? [{ name: 'US-NewNode-01' }, { name: 'US-CDN-Backup', type: 'socks5', server: '127.0.0.1', port: 1082 }, { name: '🇭🇰 HK-New-01' }]
    : (mode === 'missing_direct'
      ? [{ name: 'US-Node-01', type: 'socks5', server: '127.0.0.1', port: 1080 }, { name: 'US-NewNode-01', type: 'socks5', server: '127.0.0.1', port: 1083 }, { name: '🇭🇰 HK-New-01', type: 'socks5', server: '127.0.0.1', port: 1081 }]
      : [{ name: 'US-Node-01', type: 'socks5', server: '127.0.0.1', port: 1080 }, { name: 'US-CDN-Backup', type: 'socks5', server: '127.0.0.1', port: 1082 }, { name: 'US-Unapproved-01', type: 'socks5', server: '127.0.0.1', port: 1084 }, { name: 'US-NewNode-01', type: 'socks5', server: '127.0.0.1', port: 1083 }, { name: '🇭🇰 HK-New-01', type: 'socks5', server: '127.0.0.1', port: 1081 }]),
  'proxy-groups': mode === 'bad_group'
    ? [{ name: 'AEG 专用出口', type: 'fallback', proxies: ['US-Unapproved-01'] }, { name: 'PROXY', type: 'select', proxies: ['US-NewNode-01', 'DIRECT'] }]
    : [{ name: 'PROXY', type: 'select', proxies: ['US-NewNode-01', 'DIRECT'] }],
  dns: { enable: true, nameserver: ['223.5.5.5'] },
  rules: [
    'PROCESS-NAME,WeChat.exe,DIRECT',
    'PROCESS-NAME,douyin.exe,DIRECT',
    'PROCESS-NAME,douyin_tray.exe,DIRECT',
    'GEOSITE,cn,DIRECT',
    'MATCH,PROXY'
  ]
};
const once = ctx.main(JSON.parse(JSON.stringify(sub)));
const twice = ctx.main(JSON.parse(JSON.stringify(once)));
console.log(JSON.stringify({ once, twice }));
"@ | Set-Content -LiteralPath $nodeRunner -Encoding UTF8
  $nodeOut = & $nodeExe $nodeRunner $scriptFile 'ok' 2>&1
  Assert ($LASTEXITCODE -eq 0) "node.exe failed: $nodeOut"
  $parsed = $nodeOut | ConvertFrom-Json
  $rOnce = @($parsed.once.rules)
  $rTwice = @($parsed.twice.rules)
  Assert (($rOnce -join '|') -eq ($rTwice -join '|')) 'Enhancement script is not idempotent'
  Assert ($rOnce[0] -eq "AND,((PROCESS-PATH,$v2Helper),(GEOSITE,cn)),REJECT" -and $rOnce[3] -eq "PROCESS-PATH,$v2Helper,AEG 专用出口") 'v2 helper rules not restored at top'
  Assert ($rOnce -contains 'PROCESS-NAME,Claude.exe,US-CDN-Backup') 'Claude direct node rule missing on refresh'
  Assert (-not ($parsed.once.'proxy-groups' | Where-Object { $_.name -eq 'US-CDN-Backup' })) 'Direct node US-CDN-Backup was turned into a ProxyGroup'
  $firstDouyinJs = @($rOnce | Where-Object { $_ -match 'douyin\.exe' })[0]
  Assert ($firstDouyinJs -eq 'PROCESS-NAME,douyin.exe,DIRECT') "First matching douyin.exe rule in JS was shadowed or changed: $firstDouyinJs"
  $iWc = [Array]::IndexOf($rOnce, 'PROCESS-NAME,WeChat.exe,DIRECT')
  $iDy = [Array]::IndexOf($rOnce, 'PROCESS-NAME,douyin.exe,DIRECT')
  $iDt = [Array]::IndexOf($rOnce, 'PROCESS-NAME,douyin_tray.exe,DIRECT')
  Assert ($iWc -ge 0 -and $iDy -gt $iWc -and $iDt -gt $iDy) 'Manual douyin.exe,DIRECT rule lost or reordered on refresh'
  $aegGrp = $parsed.once.'proxy-groups' | Where-Object { $_.name -eq 'AEG 专用出口' }
  Assert ($aegGrp -and @($aegGrp.proxies) -contains 'US-Node-01' -and @($aegGrp.proxies) -notcontains 'US-NewNode-01' -and @($aegGrp.proxies) -notcontains '🇭🇰 HK-New-01') 'AEG group auto-selected unapproved node'
  if ($mihomo -and (Test-Path -LiteralPath $mihomo)) {
    $subRendered = Join-Path $vergeDir 'sub-rendered.yaml'
    ($parsed.once | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $subRendered -Encoding UTF8
    $tSubOut = & $mihomo -t -d $vergeDir -f $subRendered 2>&1
    Assert ($LASTEXITCODE -eq 0) "verge-mihomo -t failed on JS-rendered subscription: $($tSubOut -join ' / ')"
  }
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  $badGrpOut = & $nodeExe $nodeRunner $scriptFile 'bad_group' 2>&1
  $badGrpCode = $LASTEXITCODE
  $errOut = & $nodeExe $nodeRunner $scriptFile 'missing' 2>&1
  $errCode = $LASTEXITCODE
  $errDirOut = & $nodeExe $nodeRunner $scriptFile 'missing_direct' 2>&1
  $errDirCode = $LASTEXITCODE
  $ErrorActionPreference = $prevEap
  Assert ($badGrpCode -ne 0 -and ($badGrpOut -join ' ') -match 'unapproved or missing egress nodes') "Existing bad proxy-group was not rejected: $($badGrpOut -join ' ')"
  Assert ($errCode -ne 0 -and ($errOut -join ' ') -match 'configured egress nodes missing') "Missing egress node did not throw explicit error: $($errOut -join ' ')"
  Assert ($errDirCode -ne 0 -and ($errDirOut -join ' ') -match 'configured direct target missing: US-CDN-Backup') "Missing direct node did not throw explicit error: $($errDirOut -join ' ')"
  'PASS 3: Subscription refresh via node.exe + verge-mihomo -t keeps direct node Claude->US-CDN-Backup loop-free, preserves manual douyin.exe,DIRECT, validates existing proxy-groups, and fails closed on missing nodes'

  # 4. Rollback & custom script ownership safety
  & {
    $BASE = $vergeDir; $toolCfg = $appsJson; $PIPE = 'verge-mihomo'; $SECRET = 's'; $NL = [Environment]::NewLine
    $GEM_GROUP='Gemini 专用出口'; $OAI_GROUP='OpenAI 专用出口'; $AGROUP='Anthropic 固定出口'; $GEN_GROUP='AEG 专用出口'; $CN_GROUP='CN 直连'
    $RB='# AEG-BEGIN'; $RE='# AEG-END'; $GB='# AEG-GROUP-BEGIN'; $GE='# AEG-GROUP-END'
    $AB='# AEG-ANTHROPIC-BEGIN'; $AE='# AEG-ANTHROPIC-END'; $AGB='# AEG-ANTHROPIC-GROUP-BEGIN'; $AGE='# AEG-ANTHROPIC-GROUP-END'
    $UB='# AEG-UDP-BEGIN'; $UE='# AEG-UDP-END'; $DB='# AEG-DOMESTIC-BEGIN'; $DE='# AEG-DOMESTIC-END'
    $ALL_START=@($RB,$GB,$AB,$AGB,$UB,$DB); $ALL_END=@($RE,$GE,$AE,$AGE,$UE,$DE)
    $EXCLUDE_NODE_RE = '香港|HK|台湾|臺灣|TW|澳门|MO|剩余流量|套餐到期|距离下次重置|Emby|官网|群组|邀请|直连|DIRECT|REJECT'
    $RE_US='美国|USA|US\s|US\b|🇺🇸|United States|America'; $RE_JP='日本|JP'; $RE_SG='新加坡|SG'; $RE_OTHER='韩国|KR'
    $Region = 'us'
    function Get-EgressCandidates { @('US-Node-01') }
    function Test-Config($path) { 'ok' }
    . ([scriptblock]::Create((Get-Defs 'ClashForce.ps1' @(
      'Get-CurrentProfile','Get-CurrentProfileScript','Test-ManagedScriptOwnership','Get-FileProxyTargets',
      'Resolve-AppGroupName','Get-ManagedApps','Get-CanonicalRuleSpecs','Remove-AegBlocks','Get-SectionStyle',
      'Add-Group','Build-ProfileScriptContent','Patch-File','Get-ChildFirewallPaths','Reload-Config',
      'Get-ClashConfigHash','Apply-All'
    ))))

    # 4a. Custom user script is never overwritten, while Clash Verge 2-arg template IS managed
    $twoArgJs = "// Define main function (script entry)`nfunction main(config, profileName) {`n  return config;`n}"
    Set-Content -LiteralPath $scriptFile -Value $twoArgJs -Encoding UTF8
    Assert (Test-ManagedScriptOwnership $scriptFile) 'Clash Verge 2-arg default template not recognized'
    $customJs = "// My custom user script`nfunction main(config) { return config; }"
    Set-Content -LiteralPath $scriptFile -Value $customJs -Encoding UTF8
    Assert (-not (Test-ManagedScriptOwnership $scriptFile)) 'Custom script claimed by AEG'
    function Invoke-Pipe($m, $p, $j, $t) { "HTTP/1.1 204 No Content`r`n`r`n" }
    Apply-All -RemoveOnly | Out-Null
    Assert ((Get-Content -LiteralPath $scriptFile -Raw -Encoding UTF8).Trim() -eq $customJs.Trim()) 'Custom script was overwritten'
    $rtAfterRemove = [IO.File]::ReadAllText($rtFile, [Text.Encoding]::UTF8)
    Assert ($rtAfterRemove.Contains('PROCESS-NAME,douyin_tray.exe,DIRECT') -and -not $rtAfterRemove.Contains($v2Helper)) 'RemoveOnly broke manual direct or left v2'

    # 4b. Reload failure rolls back YAML + managed JS
    Set-Content -LiteralPath $scriptFile -Value "// AgentEgressGuard managed`nfunction main(config) { return config; }" -Encoding UTF8
    $preProf = [IO.File]::ReadAllText($profFile, [Text.Encoding]::UTF8)
    $preRt = [IO.File]::ReadAllText($rtFile, [Text.Encoding]::UTF8)
    $preJs = [IO.File]::ReadAllText($scriptFile, [Text.Encoding]::UTF8)
    $script:rc = 0
    function Invoke-Pipe($m, $p, $j, $t) { $script:rc++; if ($script:rc -eq 1) { return '' }; "HTTP/1.1 204 No Content`r`n`r`n" }
    $threw = $false
    try { Apply-All | Out-Null } catch { $threw = $true }
    Assert $threw 'Expected Apply-All to throw on reload failure'
    Assert ([IO.File]::ReadAllText($profFile, [Text.Encoding]::UTF8) -eq $preProf) 'Profile not rolled back'
    Assert ([IO.File]::ReadAllText($rtFile, [Text.Encoding]::UTF8) -eq $preRt) 'Runtime not rolled back'
    Assert ([IO.File]::ReadAllText($scriptFile, [Text.Encoding]::UTF8) -eq $preJs) 'Script not rolled back'

    # 4c. Pre-commit script race check cancels entire commit before touching YAML
    $ConfirmChanges = {
      param($files)
      Set-Content -LiteralPath $scriptFile -Value "// AgentEgressGuard managed`n// modified during preview`nfunction main(config) { return config; }" -Encoding UTF8
      $true
    }
    function Invoke-Pipe($m, $p, $j, $t) { "HTTP/1.1 204 No Content`r`n`r`n" }
    $raceThrew = $false
    try { Apply-All | Out-Null } catch { if ($_.Exception.Message -match '扩展脚本') { $raceThrew = $true } }
    $ConfirmChanges = $null
    Assert $raceThrew 'Pre-commit script hash check did not cancel commit'
    Assert ([IO.File]::ReadAllText($profFile, [Text.Encoding]::UTF8) -eq $preProf) 'Profile was modified despite script race abort'
    Assert ([IO.File]::ReadAllText($rtFile, [Text.Encoding]::UTF8) -eq $preRt) 'Runtime was modified despite script race abort'
    Assert ([IO.File]::ReadAllText($scriptFile, [Text.Encoding]::UTF8) -match 'modified during preview') 'User script edit was overwritten'
    'PASS 4: Custom script ownership protection, RemoveOnly, full 3-file rollback, and pre-commit script race guard'
  }

  'ALL BATCH 3 CHECKS PASSED'
} finally {
  $env:LOCALAPPDATA = $originalLocal
  $env:APPDATA = $originalAppData
  if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}
