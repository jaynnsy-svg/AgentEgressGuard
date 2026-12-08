#Requires -PSEdition Desktop
$ErrorActionPreference = 'Stop'
$testDir = Join-Path ([IO.Path]::GetTempPath()) ('aeg-test-' + [guid]::NewGuid())
[void][IO.Directory]::CreateDirectory($testDir)
$pathFailures = [Collections.Generic.List[string]]::new()
function Assert($ok,$why) { if (-not $ok) { throw $why } }
function Must-Fail($action,$pattern) {
  try { & $action | Out-Null } catch { if ($_.Exception.Message -match $pattern) { return }; throw }
  throw "Expected failure: $pattern"
}
# Import complete definitions so their parameter lists are preserved.
function Get-Definitions($file,$names) {
  $tokens=$null; $errors=$null
  $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $file),[ref]$tokens,[ref]$errors)
  Assert (-not $errors) "$file syntax: $errors"
  ($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$true) | Where-Object Name -in $names | ForEach-Object {$_.Extent.Text}) -join [Environment]::NewLine
}
try {
  . ([scriptblock]::Create((Get-Definitions 'Guard.Core.ps1' @('Install-Rules','Set-GuardRules','Get-NicLockSignature','Test-PathPinnedProcess','Get-OpenAIPackageTarget','Test-ManagedProcess','Get-ManagedTargetProcs'))))
  function Get-NonTunInterfaceAliases { $script:testNics }
  $script:testAdapterGuids = @{}
  function Get-NetAdapter {
    foreach ($nic in $script:testNics) {
      if (!$script:testAdapterGuids.ContainsKey($nic)) { $script:testAdapterGuids[$nic] = [guid]::NewGuid() }
      [pscustomobject]@{ Name=$nic; InterfaceGuid=$script:testAdapterGuids[$nic] }
    }
  }
  function Test-TunActive { $false }
  function Test-ShouldEnforceApp { $true }
  function Resolve-AppPath($a) { $a.path }
  function Get-TargetProcs { }
  function Write-GuardLog {}
  function Get-RuleCount { $rules.Count }
  function Clear-Rules { $rules.Clear() }
  $DataDir=$testDir
  $Group='AgentEgressGuard'
  $rules=@{}
  function Get-NetFirewallRule($PolicyStore,$Name) { if ($Name) { $rules[$Name] } else { $rules.Values } }
  function New-NetFirewallRule($DisplayName,$Group,$Direction,$Program,$Action,$Profile,$Protocol,$Description,$RemotePort,$InterfaceAlias) {
    if ($Description.Contains('|') -or $Description.Length -gt 255) { throw 'invalid firewall description' }
    if ($failRule -and $Protocol -eq 'TCP') { throw 'injected create failure' }
    $id=[guid]::NewGuid().ToString()
    $rules[$id]=[pscustomobject]@{Name=$id;DisplayName=$DisplayName;Group=$Group;Description=$Description;Enabled='True';Direction=$Direction;Action=$Action}
    $rules[$id]
  }
  function Remove-NetFirewallRule { process { $rules.Remove($_.Name) } }
  $rules.old=[pscustomobject]@{Name='old';DisplayName='AEG lock previous';Group=$Group}
  $cfg=@{mode='Guard';apps=@(@{name='test';path=''})}
  Must-Fail { Install-Rules $cfg } '未解析'
  Assert ($rules.ContainsKey('old')) 'lost old rule on unresolved path'
  $cfg.apps[0].path='C:\fixture.exe'
  $diff=@(Set-GuardRules $cfg -Preview)
  Assert ($diff.Count -eq 3 -and $rules.Count -eq 1 -and $rules.ContainsKey('old')) 'preview mutated rules'
  $failRule=$true
  Must-Fail { Install-Rules $cfg } 'injected'
  Assert ($rules.Count -eq 1 -and $rules.ContainsKey('old')) 'lost old rule on partial create'
  $failRule=$false
  Install-Rules $cfg | Out-Null
  $ids=@($rules.Keys)
  Install-Rules $cfg | Out-Null
  Assert ($rules.Count -eq 2 -and $rules.ContainsKey($ids[0]) -and $rules.ContainsKey($ids[1])) 'repeat apply changed rules'
  $cfg.mode='Lock'
  Install-Rules $cfg | Out-Null
  Assert ($rules.Count -eq 3) 'Lock mode incomplete'
  $cfg.mode='KillSwitch'
  $script:testNics=@('Ethernet')
  Install-Rules $cfg | Out-Null
  Assert ($rules.Count -eq 1) 'stale base rules survived mode change'
  $oldNic=@($rules.Keys)[0]
  $script:testNics=@('以太网','vEthernet (WSL (Hyper-V firewall))','WLAN',('Virtual adapter ' + ('x' * 230)))
  $rules.trip=[pscustomobject]@{Name='trip';Group=$Group;DisplayName='AEG TRIP fixture'}
  Install-Rules $cfg | Out-Null
  Assert ($rules.Count -eq 2 -and $rules.ContainsKey('trip') -and -not $rules.ContainsKey($oldNic)) 'NIC update or trip preservation failed'
  $newNic=@($rules.Keys | Where-Object { $_ -ne 'trip' })[0]
  $signatureBefore = Get-NicLockSignature $script:testNics
  $script:testAdapterGuids['WLAN'] = [guid]::NewGuid()
  Assert ((Get-NicLockSignature $script:testNics) -ne $signatureBefore) 'Same-name NIC replacement not detected'
  $script:testAdapterGuids['WLAN'] = [guid]::Empty
  Assert (!(Get-NicLockSignature $script:testNics)) 'Unresolved NIC identity accepted'
  $script:testAdapterGuids['WLAN'] = [guid]::NewGuid()
  Install-Rules $cfg | Out-Null
  Assert (!$rules.ContainsKey($newNic) -and $rules.ContainsKey('trip')) 'Same-name NIC rule was not replaced or trip was lost'
  $newNic=@($rules.Keys | Where-Object { $_ -ne 'trip' })[0]
  'PASS same-name NIC GUID replacement and invalid identity'
  [array]::Reverse($script:testNics)
  Install-Rules $cfg | Out-Null
  Assert ($rules.Count -eq 2 -and $rules.ContainsKey($newNic)) 'NIC reordering rebuilt the rule'
  'PASS firewall' 

  . ([scriptblock]::Create((Get-Definitions 'ClashForce.ps1' @('Apply-All','Reload-Config','Get-ClashConfigHash'))))
  $BASE=$testDir
  $profilePath=Join-Path $BASE 'profile.yaml'
  $runtimePath=Join-Path $BASE 'clash-verge.yaml'
  function Get-CurrentProfile { $profilePath }
  function Patch-File($path,[switch]$RemoveOnly,[string[]]$ChildPaths) { if(-not [IO.File]::ReadAllText($path).EndsWith('-patched')){[IO.File]::AppendAllText($path,'-patched')} }
  function Get-NetFirewallApplicationFilter { process { $_ } }
  function Test-Config($path) { if ($invalid) { 'fail' } else { 'ok' } }
  function Invoke-Pipe { if ($failReload) { $script:failReload=$false; 'HTTP/1.1 500 Error' } else { 'HTTP/1.1 204 OK' } }
  foreach ($path in $profilePath,$runtimePath) { [IO.File]::WriteAllText($path,'latest'); [IO.File]::WriteAllText("$path.aegbak",'obsolete') }
  $invalid=$true
  Must-Fail { Apply-All } '校验'
  $invalid=$false
  $ConfirmChanges={param($files) if($files.Count -ne 2){throw 'preview missing stages'}; $false}
  Must-Fail { Apply-All } '已取消'
  foreach($path in $profilePath,$runtimePath){ Assert ([IO.File]::ReadAllText($path) -eq 'latest') 'preview changed live files' }
  $ConfirmChanges=$null
  $handle=[IO.File]::Open($runtimePath,'Open','Read','Read')
  try { Must-Fail { Apply-All } 'Replace|使用|access' } finally { $handle.Dispose() }
  foreach ($path in $profilePath,$runtimePath) { Assert ([IO.File]::ReadAllText($path) -eq 'latest') 'partial commit' }
  $failReload=$true
  Must-Fail { Apply-All } '重载'
  foreach ($path in $profilePath,$runtimePath) { Assert ([IO.File]::ReadAllText($path) -eq 'latest') 'incorrect rollback version' }
  Apply-All | Out-Null
  foreach ($path in $profilePath,$runtimePath) { Assert ([IO.File]::ReadAllText($path) -eq 'latest-patched') 'commit failed' }
  $script:reloadCalls=0
  function Invoke-Pipe { $script:reloadCalls++; 'HTTP/1.1 204 OK' }
  Apply-All | Out-Null
  Assert ($script:reloadCalls -eq 0) 'identical runtime reloaded'
  $ForceReload=$true
  Apply-All | Out-Null
  Assert ($script:reloadCalls -eq 1) 'drift repair failed to reload'
  $ForceReload=$false
  'PASS clash'

  . ([scriptblock]::Create((Get-Definitions 'Guard.Core.ps1' @('Get-WatchProcess'))))
  function Get-WatchPidFile { Join-Path $testDir 'watch.pid' }
  $proc=Get-Process -Id $PID
  function Get-CimInstance { [pscustomobject]@{CommandLine=$testCommand} }
  $guiPath=Join-Path $PSScriptRoot 'AgentEgressGuard.Gui.ps1'
  $testCommand='powershell -File "' + $guiPath + '" -Watch'
  @{Id=$PID;StartTicks='1'} | ConvertTo-Json | Set-Content (Get-WatchPidFile)
  Assert ($null -eq (Get-WatchProcess $guiPath)) 'accepted stale process'
  @{Id=$PID;StartTicks=[string]$proc.StartTime.ToUniversalTime().Ticks} | ConvertTo-Json | Set-Content (Get-WatchPidFile)
  Assert ((Get-WatchProcess $guiPath).Id -eq $PID) 'valid watcher rejected'
  $cliPath=Join-Path $PSScriptRoot 'guard-cli.ps1'
  $testCommand='powershell -File "' + $cliPath + '" -Action Watch'
  Assert ((Get-WatchProcess $guiPath).Id -eq $PID) 'CLI watcher rejected'
  $testCommand='powershell -File "' + $cliPath + '" -Action Status'
  Assert ($null -eq (Get-WatchProcess $guiPath)) 'CLI status misidentified as watcher'
  $testCommand='powershell -File "' + (Join-Path $testDir 'guard-cli.ps1') + '" -Action Watch'
  Assert ($null -eq (Get-WatchProcess $guiPath)) 'CLI watcher from a different installation accepted'
  $testCommand='powershell -File "other.ps1" -Watch'
  Set-Content (Get-WatchPidFile) $PID
  Assert ($null -eq (Get-WatchProcess $guiPath)) 'accepted unrelated legacy pid'
  # A live disposable child verifies the actual Windows process command line.
  Remove-Item Function:Get-CimInstance
  $stub=Join-Path $testDir 'watch fixture.ps1'
  Set-Content $stub 'param([switch]$Watch) Start-Sleep -Seconds 30'
  $child=Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $stub + '" -Watch') -WindowStyle Hidden -PassThru
  try {
    @{Id=$child.Id;StartTicks='1'} | ConvertTo-Json | Set-Content (Get-WatchPidFile)
    Assert ($null -eq (Get-WatchProcess $stub) -and -not $child.HasExited) 'stale record matched real child'
    @{Id=$child.Id;StartTicks=[string]$child.StartTime.ToUniversalTime().Ticks} | ConvertTo-Json | Set-Content (Get-WatchPidFile)
    $verified=Get-WatchProcess $stub
    Assert ($verified.Id -eq $child.Id) 'real watcher rejected'
    $verified.Kill()
    Assert ($child.WaitForExit(3000)) 'verified watcher still alive'
  } finally { if (-not $child.HasExited) { $child.Kill() }; $child.Dispose() }
  'PASS watcher'

  $gui=[Management.Automation.Language.Parser]::ParseFile($guiPath,[ref]$null,[ref]$null)
  $assign=$gui.Find({param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$sampleCode'},$true)
  . ([scriptblock]::Create($assign.Extent.Text))
  . ([scriptblock]::Create((Get-Definitions 'AgentEgressGuard.Gui.ps1' @('Update-State','Format-TripStatus'))))
  function Get-SafePort { 7897 }
  function Show-Sample($value) { $script:displayed=$value }
  $here=$testDir
  $fakeCore=Join-Path $here 'Guard.Core.ps1'
  @(
    '$LogPath=Join-Path $PSScriptRoot "fixture.log"'
    'function Get-RuleCount { 7 }'
    'function Test-ProxyAlive { $true }'
    'function Invoke-ClashPipe { Start-Sleep -Milliseconds 700; return "{}" }'
    'function Get-NetTCPConnection { }'
    'function Get-WatchProcess { }'
    'function Get-Process { [pscustomobject]@{Id=111;Name="fixture"} }'
  ) | Set-Content $fakeCore
  Add-Content $fakeCore (Get-Definitions 'Guard.Core.ps1' @('Format-GuardLogLine','Format-WatchHealth'))
  Add-Content $fakeCore 'function Get-ScheduledTask { }'
  Add-Content $fakeCore 'function Load-GuardState { }'
  $cboLogFilter = @{ SelectedItem = @{ Tag = 'all' } }
  Set-Content (Join-Path $here 'fixture.log') 'test-log'
  $script:sampler=[powershell]::Create()
  $script:nextSample=[datetime]::MinValue
  $txtTripStatus=@{}
  function Load-GuardState { $null }
  $txtBottomStatus=@{}
  try {
    Update-State -ForceRules
    $first=$script:sampleTask
    Assert ($first -and -not $first.IsCompleted) 'sampling blocked caller'
    Update-State
    Assert ([object]::ReferenceEquals($first,$script:sampleTask)) 'overlapping sample'
    Assert ($first.AsyncWaitHandle.WaitOne(8000)) 'worker timed out'
    Update-State
    Assert ($displayed.RuleCount -eq 7 -and $displayed.Port -eq 7897 -and $displayed.Log -eq 'test-log' -and $displayed.Processes[0].Name -eq 'fixture') "snapshot failed: $($txtBottomStatus.Text)"
  } finally { $script:sampler.Dispose() }
  'PASS async sample'
  & {
    . ([scriptblock]::Create((Get-Definitions 'Guard.Core.ps1' @('Read-GuardStateFile','Save-GuardState','Load-GuardState','Format-WatchHealth','Format-GuardLogLine'))))
    $errors = [Collections.Generic.List[string]]::new()
    function Write-GuardLog($level,$msg) { $errors.Add($level) }
    $script:StatePath = Join-Path $testDir 'fixture-state.json'
    $now = [datetime]::UtcNow
    $watch = @{ StartTime = $now.AddSeconds(-10) }
    Save-GuardState @{ time=$now.AddSeconds(-5).ToString('o'); id=1 }
    Save-GuardState @{ time=$now.ToString('o'); id=2 }
    Assert ((Load-GuardState).id -eq 2) 'atomic save did not publish new state'
    Assert ((Read-GuardStateFile "$script:StatePath.bak").id -eq 1) 'last valid state was not retained'
    Set-Content -LiteralPath $script:StatePath '{broken'
    Assert ((Load-GuardState).id -eq 1) 'invalid state did not fall back'
    Save-GuardState @{ time=$now.ToString('o'); id=3 }
    Assert ((Load-GuardState).id -eq 3 -and (Read-GuardStateFile "$script:StatePath.bak").id -eq 1) 'repair overwrote valid backup'
    $script:StatePath = Join-Path $testDir 'missing\state.json'
    Save-GuardState @{ time=$now.ToString('o') }
    Assert ($errors.Count -eq 1 -and $errors[0] -eq 'state-write-error') 'save error was not logged'
    Assert ((Format-WatchHealth $null $null $false $now) -eq '已停止') 'stopped state'
    Assert ((Format-WatchHealth $null $null $true $now) -match '^等待') 'waiting state'
    Assert ((Format-WatchHealth $watch @{time=$now.ToString('o')} $false $now) -eq '监控中') 'healthy state'
    Assert ((Format-WatchHealth $watch @{time=$now.ToString('o')} $false $now.AddSeconds(91)) -eq '状态过期') 'stale state'
    $log = @{ time=$now.ToString('o'); level='outlet-doh-failure'; msg='{"node":"Fixture","probes":[{"host":"dns.google","elapsedMs":5004,"error":"Timeout"}]}' } | ConvertTo-Json -Compress
    Assert ((Format-GuardLogLine $log diagnostics) -match 'Fixture.*dns.google 5004 ms Timeout') 'diagnostic display'
    Assert (-not (Format-GuardLogLine $log trip)) 'wrong log category'
    'PASS state persistence, Watch health and log filters'
  }
  . ([scriptblock]::Create((Get-Definitions 'AgentEgressGuard.Gui.ps1' @('Get-DirectStatus','Render-GlobalList'))))
  function Get-ScrollViewer { $null }
  $conn=[pscustomobject]@{RemoteAddress='198.18.0.8';RemotePort=443;LocalAddress='198.18.0.1';LocalPort=55123}
  $key='douyin.exe|198.18.0.1|55123|443'
  $kinds=@{'198.18.0.8'='TUN'; '2409:8c04:1004::15f'='Unknown'; '8.8.8.8'='Direct'}
  Assert ((Get-DirectStatus @($conn) douyin.exe @{$key='DIRECT'} $kinds).Status -match '^●') 'confirmed TUN DIRECT was not recognized'
  Assert ((Get-DirectStatus @($conn) douyin.exe @{$key='Proxy'} $kinds).Risk) 'Clash proxy path was missed'
  Assert ((Get-DirectStatus @($conn) douyin.exe @{} $kinds).Status -match '待确认') 'missing telemetry was classified as safe'
  $conn.RemoteAddress='2409:8c04:1004::15f'
  Assert ((Get-DirectStatus @($conn) douyin.exe @{} $kinds).Status -match '待确认') 'IPv6 without geo evidence was classified as foreign'
  $conn.RemoteAddress='8.8.8.8'
  Assert ((Get-DirectStatus @($conn) douyin.exe @{} $kinds).Risk) 'known non-CN IPv4 evidence was missed'
  $txtProcSearch=@{Text=''}
  $txtGlobalCount=@{}; $txtGlobalEmpty=@{}
  $lstGlobalProcs=@{ItemsSource=$null;SelectedItem=$null}
  $script:globalItems=@([pscustomobject]@{ProcessName='douyin.exe';SamplePid=111;ManagedBadge='[受管]';Category='TUN';BadgeText='TUN';EndpointSummary='198.18.0.8:443';ConnCount=1})
  Render-GlobalList
  $firstSource=$lstGlobalProcs.ItemsSource
  Render-GlobalList
  Assert ([object]::ReferenceEquals($firstSource,$lstGlobalProcs.ItemsSource)) 'identical rows rebound the list'
  $script:globalItems[0].ConnCount=2
  Render-GlobalList
  Assert (-not [object]::ReferenceEquals($firstSource,$lstGlobalProcs.ItemsSource)) 'changed rows were ignored'
  $script:globalItems = @(foreach ($category in 'CN','Direct','Proxy','TUN','Unknown') {
    [pscustomobject]@{ProcessName="$category.exe";Category=$category;EndpointSummary='198.18.0.8:443';ConnCount=1}
  })
  foreach ($case in @(@('all',5),@('cn',1),@('dir',1),@('proxy',2))) {
    $script:globalFilter=$case[0]
    Render-GlobalList
    Assert ($lstGlobalProcs.ItemsSource.Count -eq $case[1] -and $txtGlobalEmpty.Visibility -eq 'Collapsed') "wrong list for $($case[0])"
  }
  $txtProcSearch.Text='absent'
  Render-GlobalList
  Assert ($lstGlobalProcs.ItemsSource.Count -eq 0 -and $txtGlobalEmpty.Visibility -eq 'Visible' -and $txtGlobalCount.Text -eq '0 / 5 个联网') 'empty filter feedback missing'
  $script:globalFilter='all'
  'PASS DIRECT status and list refresh'
  . ([scriptblock]::Create((Get-Definitions 'Guard.Core.ps1' @('Test-ProtectedAiProcess','Test-ShouldEnforceApp','Resolve-ClashLeafNode','Test-ClashProtectedRules','Get-ClashChildPrefix','Get-ClashHealth'))))
  . ([scriptblock]::Create((Get-Definitions 'ClashForce.ps1' @('Resolve-AppGroupName'))))
  function Get-GuardChildRules { }
  $OAI_GROUP='OpenAI'
  $cfg=[pscustomobject]@{proxyPort=7897; apps=@(
    [pscustomobject]@{enabled=$true;process='Codex.exe';group='DIRECT';path='C:\fixture\Codex.exe'},
    [pscustomobject]@{enabled=$true;process='douyin.exe';group='DIRECT'}
  )}
  Assert (Test-ShouldEnforceApp $cfg.apps[0]) 'AI DIRECT exemption'
  Assert (-not (Test-ShouldEnforceApp $cfg.apps[1])) 'domestic exemption lost'
  Assert ((Resolve-AppGroupName 'Codex.exe' 'DIRECT' @()) -eq 'OpenAI') 'renderer let AI select DIRECT'
  Assert ((Resolve-AppGroupName 'douyin.exe' 'DIRECT' @()) -eq 'DIRECT') 'renderer broke domestic DIRECT'
  $rules=@(
    [pscustomobject]@{type='AND';payload='((ProcessName,Codex.exe) && (GeoSite,cn))';proxy='REJECT'}
    [pscustomobject]@{type='AND';payload='((ProcessName,Codex.exe) && (GeoIP,cn))';proxy='REJECT'}
    [pscustomobject]@{type='AND';payload='((ProcessName,Codex.exe) && (Network,udp))';proxy='REJECT'}
    [pscustomobject]@{type='ProcessName';payload='Codex.exe';proxy='Safe'}
  )
  $proxies=[pscustomobject]@{Safe=[pscustomobject]@{type='Vless'}; DirectChoice=[pscustomobject]@{type='Selector';now='DIRECT'}; DIRECT=[pscustomobject]@{type='Direct'}}
  Assert (Test-ClashProtectedRules $cfg $rules $proxies) 'valid prefix rejected'
  Assert (-not (Test-ClashProtectedRules $cfg $rules[1..3] $proxies)) 'missing reject was accepted'
  $shadow=[pscustomobject]@{type='GeoIP';payload='CN';proxy='DIRECT'}
  Assert (-not (Test-ClashProtectedRules $cfg (@($shadow)+$rules) $proxies)) 'earlier broad DIRECT was accepted'
  $rules[3].proxy='DirectChoice'
  Assert (-not (Test-ClashProtectedRules $cfg $rules $proxies)) 'selector pointing to DIRECT was accepted'
  $rules[3].proxy='Safe'
  function Test-ProxyAlive { $true }
  function Test-TunActive { $true }
  $testClashMode='rule'
  function Invoke-ClashPipe($method,$route){
    switch($route){
      '/configs' { @{mode=$testClashMode} | ConvertTo-Json }
      '/proxies' { @{proxies=$proxies} | ConvertTo-Json -Depth 5 }
      '/rules' { @{rules=$rules} | ConvertTo-Json -Depth 5 }
      '/connections' { if($null -ne $checkConns){ @{connections=@($checkConns)} | ConvertTo-Json -Depth 5 } }
    }
  }
  Assert (-not (Get-ClashHealth $cfg).safe) 'unavailable connection API treated as safe'
  $checkConns=@([pscustomobject]@{id='1';chains=@('DIRECT');metadata=@{processPath='C:\fixture\Codex.exe'}})
  Assert (-not (Get-ClashHealth $cfg).safe) 'DIRECT via processPath missed'
  $checkConns=@([pscustomobject]@{id='2';chains=@('DIRECT');metadata=@{process='douyin.exe'}})
  Assert ((Get-ClashHealth $cfg).safe) 'domestic DIRECT incorrectly tripped'
  'PASS protected rules and fail-closed health'
  & {
    $pinned = @(
      [pscustomobject]@{enabled=$true;process='Antigravity.exe';group='Auto';path='C:\Production\Antigravity.exe'},
      [pscustomobject]@{enabled=$true;process='language_server.exe';group='Auto';path='C:\Production\language_server.exe'}
    )
    function Get-TargetProcs {
      foreach ($app in $pinned) {
        [pscustomobject]@{Name=$app.process;Path=$app.path}
        [pscustomobject]@{Name=$app.process;Path="C:\Replica\$($app.process)"}
      }
    }
    $targets = @(Get-ManagedTargetProcs $pinned)
    Assert ($targets.Count -eq 2 -and -not ($targets.Path -match 'Replica')) 'same-name replica was selected'
    Assert (-not (Test-ManagedProcess $pinned 'language_server.exe' '')) 'name-only connection metadata was accepted'
    $pinnedRules = @(foreach ($app in $pinned) {
      foreach ($predicate in 'GeoSite,cn','GeoIP,cn','Network,udp') {
        [pscustomobject]@{type='AND';proxy='REJECT';payload="((ProcessPath,$($app.path)) && ($predicate))"}
      }
      [pscustomobject]@{type='ProcessPath';payload=$app.path;proxy='Safe'}
    })
    Assert (Test-ClashProtectedRules @{apps=$pinned} $pinnedRules $proxies) 'valid full-path rules rejected'
    $pinnedRules[3].type='ProcessName'
    $pinnedRules[3].payload='Antigravity.exe'
    Assert (-not (Test-ClashProtectedRules @{apps=$pinned} $pinnedRules $proxies)) 'old name-only rule accepted'
    $pinnedRules[3].type='ProcessPath'
    $pinnedRules[3].payload=$pinned[0].path
    $replica = [pscustomobject]@{enabled=$true;process='Antigravity.exe';group='Auto';path='C:\Replica\Antigravity.exe'}
    $pathApps = @($pinned) + @($replica,$pinned[0])
    $proxies | Add-Member -NotePropertyName ReplicaNode -NotePropertyValue ([pscustomobject]@{type='Vless'})
    $rules = @($pinnedRules) + @(foreach ($predicate in 'GeoSite,cn','GeoIP,cn','Network,udp') {
      [pscustomobject]@{type='AND';proxy='REJECT';payload="((ProcessPath,$($replica.path)) && ($predicate))"}
    }) + @([pscustomobject]@{type='ProcessPath';payload=$replica.path;proxy='ReplicaNode'})
    $checkConns = @()
    $pathHealth = Get-ClashHealth @{proxyPort=7897;apps=$pathApps}
    if (-not $pathHealth.safe -or $pathHealth.outletRoutes["path:$($pinned[0].path)"] -ne 'Safe' -or
        $pathHealth.outletRoutes["path:$($replica.path)"] -ne 'ReplicaNode') {
      $pathFailures.Add('same-name paths did not resolve to their individual outlet nodes')
    }
    'PASS Antigravity and language_server full-path identity'
    $rendered = Join-Path $testDir 'pinned.yaml'
    $toolCfg = Join-Path $testDir 'pinned-apps.json'
    @{apps=$pathApps} | ConvertTo-Json | Set-Content -LiteralPath $toolCfg -Encoding UTF8
    $NL = [Environment]::NewLine
    $GEM_GROUP='Gemini'; $OAI_GROUP='OpenAI'; $AGROUP='Anthropic'; $GEN_GROUP='AEG'; $CN_GROUP='CN 直连'
    $RB='# AEG-BEGIN'; $RE='# AEG-END'; $GB='# AEG-GROUP-BEGIN'; $GE='# AEG-GROUP-END'
    $DB='# AEG-DOMESTIC-BEGIN'; $DE='# AEG-DOMESTIC-END'
    $ALL_START=@($RB,$GB,$DB); $ALL_END=@($RE,$GE,$DE)
    function Get-EgressCandidates { 'Fixture' }
    function Get-UsNodes { }
    function Get-FileProxyTargets ($lines) { 'Fixture'; if ($lines -match 'name:.*Gemini') { 'Gemini' } }
    function Resolve-AppGroupName { 'Gemini' }
    . ([scriptblock]::Create((Get-Definitions 'ClashForce.ps1' @('Patch-File','Remove-AegBlocks','Get-SectionStyle','Get-ManagedApps','Get-ChildRouteLines','Get-CanonicalRuleSpecs','Add-Group'))))
    $keep = @('- PROCESS-NAME,WeChat.exe,DIRECT','- AND,((PROCESS-NAME,QQ.exe),(NETWORK,udp)),REJECT','- DOMAIN-SUFFIX,example.org,Existing')
    @('mode: rule','tun: { enable: false }','dns:','  default-nameserver: [223.5.5.5, 119.29.29.29]','proxies:','- {name: Fixture, type: socks5, server: 127.0.0.1, port: 1}','proxy-groups:','- {name: Existing, type: select, proxies: [DIRECT]}','rules:') + $keep + @('- AND,((PROCESS-NAME,Antigravity.exe),(NETWORK,udp)),REJECT','- MATCH,DIRECT') | Set-Content -LiteralPath $rendered -Encoding UTF8
    Patch-File $rendered | Out-Null
    $yaml = Get-Content -LiteralPath $rendered -Raw -Encoding UTF8
    foreach ($app in $pinned) {
      Assert ($yaml.Contains("PROCESS-PATH,$($app.path),Gemini")) "missing path rule: $($app.process)"
      Assert (-not $yaml.Contains("PROCESS-NAME,$($app.process)")) "name rule emitted: $($app.process)"
    }
    foreach ($app in @($pinned[0],$replica)) {
      $route = [regex]::Escape("PROCESS-PATH,$($app.path),Gemini")
      if ([regex]::Matches($yaml, $route).Count -ne 1) {
        $pathFailures.Add("expected one rendered route for $($app.path)")
      }
    }
    Assert ($yaml.Contains('default-nameserver: [223.5.5.5, 119.29.29.29]')) 'DNS bootstrap changed'
    foreach ($line in $keep) { Assert ($yaml.Contains($line)) 'unmanaged rule changed' }
    Assert (-not $yaml.Contains('PROCESS-NAME,Doubao.exe')) 'unmanaged domestic rule added'
    Patch-File $rendered | Out-Null
    Assert ((Get-Content -LiteralPath $rendered -Raw -Encoding UTF8) -eq $yaml) 'second apply changed already rendered YAML'
    if ($env:AEG_TEST_YAML) { Copy-Item -LiteralPath $rendered -Destination $env:AEG_TEST_YAML }
    Patch-File $rendered -RemoveOnly | Out-Null
    Assert (-not ((Get-Content -LiteralPath $rendered -Raw).Contains('PROCESS-PATH'))) 'managed path rule survived removal'
    $removed = Get-Content -LiteralPath $rendered -Raw -Encoding UTF8
    foreach ($line in $keep) { Assert ($removed.Contains($line)) 'remove changed unmanaged rule' }
    'PASS Clash path rendering and removal'
  }
  & {
    . ([scriptblock]::Create((Get-Definitions 'Guard.Core.ps1' @('Test-ClashOutlet','Update-ClashOutletTrips'))))
    $firewall = @{}
    $history = @{}
    $diagnostics = [Collections.Generic.List[object]]::new()
    function Write-GuardLog($level, $msg) {
      if ($level -in 'outlet-dual-timeout','outlet-doh-failure') {
        $record = $msg | ConvertFrom-Json
        $diagnostics.Add(($record | Add-Member -NotePropertyName event -NotePropertyValue $level -PassThru))
      }
    }
    function Resolve-AppPath($app) { $app.path }
    function Get-NetFirewallRule($Group) { $firewall.Values | Where-Object Group -eq $Group }
    function Remove-NetFirewallRule { process { $firewall.Remove($_.Name) } }
    function New-NetFirewallRule($DisplayName,$Group,$Direction,$Program,$Protocol,$Action,$Profile) {
      Assert ($Program -in $outletConfig.apps.path -and $Program -ne 'C:\douyin.exe') 'firewall rule escaped affected app'
      $firewall[$DisplayName]=[pscustomobject]@{Name=$DisplayName;DisplayName=$DisplayName;Group=$Group;Program=$Program}
    }
    function Invoke-ClashPipe($method,$route) {
      if ($route -match '/Broken/') { return '{"message":"node timeout"}' }
      if ($route -match '/(Fallback|MixedFailure)/' -and $route -match 'gstatic') { return '{"message":"Timeout"}' }
      if ($route -match '/MixedFailure/' -and $route -match 'cloudflare') { return '{"message":"HTTP status mismatch"}' }
      if ($route -match '/DnsBad/' -and $route -match 'dns-query') { return '{"message":"DoH timeout"}' }
      return '{"delay":12}'
    }
    $outletConfig=@{apps=@(
      [pscustomobject]@{enabled=$true;process='Codex.exe';group='Auto';path='C:\Codex.exe'},
      [pscustomobject]@{enabled=$true;process='douyin.exe';group='DIRECT';path='C:\douyin.exe'}
    )}
    $firewall.other=[pscustomobject]@{Name='other';DisplayName='AEG TRIP outlet C:\Other.exe';Group=$Group;Program='C:\Other.exe'}
    $routes=@{Codex='Broken';douyin='Broken'}
    $health = @{outletStates=@{Broken=@{mode='rule';proxyAlive=$true;tunActive=$true;nodeType='Vless';nodeAlive=$false}}}
    Assert ((Update-ClashOutletTrips $outletConfig $routes $history $health) -match 'HTTPS.*node timeout') 'missing node failure'
    Assert ($diagnostics.Count -eq 1) 'expected one record for dual HTTPS timeout'
    $record = $diagnostics[0]
    Assert ($record.event -eq 'outlet-dual-timeout') 'wrong event type for dual HTTPS timeout'
    Assert ($record.node -eq 'Broken' -and $record.outletBeforeProbes.nodeType -eq 'Vless' -and
            $record.outletBeforeProbes.mode -eq 'rule' -and $record.outletBeforeProbes.proxyAlive -and
            $record.outletBeforeProbes.tunActive -and $record.outletBeforeProbes.nodeAlive -eq $false) 'missing outlet snapshot'
    Assert (($record.probes.host -join ',') -eq 'www.gstatic.com,cp.cloudflare.com' -and
            @($record.probes | Where-Object { $_.timeout -and $_.error -eq 'node timeout' -and $null -ne $_.elapsedMs -and $_.elapsedMs -ge 0 }).Count -eq 2) 'missing per-probe elapsed time or errors'
    Assert (-not (Test-ClashOutlet 'Fallback')) 'healthy fallback failed'
    Assert ((Test-ClashOutlet 'MixedFailure') -match 'HTTPS.*HTTP status mismatch') 'mixed failure should still trip'
    Assert ($diagnostics.Count -eq 1) 'logged a successful fallback or mixed HTTPS failure'
    $routes.Codex='DnsBad'
    $health.outletStates.DnsBad = $health.outletStates.Broken
    Assert ((Update-ClashOutletTrips $outletConfig $routes $history $health) -match 'DoH.*DoH timeout') 'missing DoH failure'
    Assert ($diagnostics.Count -eq 2 -and $diagnostics[1].event -eq 'outlet-doh-failure') 'missing standalone DoH diagnostic'
    $record = $diagnostics[1]
    Assert ($record.node -eq 'DnsBad' -and $record.outletBeforeProbes.mode -eq 'rule' -and
            $record.outletBeforeProbes.nodeType -eq 'Vless' -and $record.outletBeforeProbes.nodeAlive -eq $false -and
            $record.outletBeforeProbes.proxyAlive -and $record.outletBeforeProbes.tunActive) 'missing DoH outlet snapshot'
    Assert (($record.probes.host -join ',') -eq 'dns.google,cloudflare-dns.com' -and
            @($record.probes | Where-Object { $_.error -eq 'DoH timeout' -and $_.timeout -and $null -ne $_.elapsedMs -and $_.elapsedMs -ge 0 }).Count -eq 2) 'missing DoH elapsed time or error'
    'PASS HTTPS and DoH outlet diagnostics'
    $routes.Codex='Good'
    Assert ((Update-ClashOutletTrips $outletConfig $routes $history) -match '1/2') 'missing first recovery pass'
    $routes.Codex='Better'
    Assert ((Update-ClashOutletTrips $outletConfig $routes $history) -match '1/2') 'node change did not reset recovery'
    Assert ((Update-ClashOutletTrips $outletConfig $routes $history) -match '2/2.*已自动解除') 'missing scoped recovery'
    Assert ($firewall.Count -eq 1 -and $firewall.ContainsKey('other')) 'unrelated trip removed'
    $outletConfig.apps = @($outletConfig.apps[0],$outletConfig.apps[0])
    $routes.Codex='Broken'
    Update-ClashOutletTrips $outletConfig $routes $history | Out-Null
    $target='AEG TRIP outlet C:\Codex.exe'
    $routes.Codex='Good'
    Update-ClashOutletTrips $outletConfig $routes $history | Out-Null
    if (-not $firewall.ContainsKey($target) -or $history['C:\Codex.exe'].count -ne 1) {
      $pathFailures.Add('duplicate configuration unlocked the target during the first healthy round')
    }
    Update-ClashOutletTrips $outletConfig $routes $history | Out-Null
    Assert ($firewall.Count -eq 1 -and $firewall.ContainsKey('other')) 'second round did not preserve only the unrelated rule'

    $primary = [pscustomobject]@{enabled=$true;process='Antigravity.exe';group='Auto';path='C:\Production\Antigravity.exe'}
    $replica = [pscustomobject]@{enabled=$true;process='Antigravity.exe';group='Auto';path='C:\Replica\Antigravity.exe'}
    $duplicate = [pscustomobject]@{enabled=$true;process='Antigravity.exe';group='Auto';path=$replica.path.ToUpperInvariant()}
    $outletConfig.apps = @($primary,$replica,$duplicate)
    $primaryRule = 'AEG TRIP outlet ' + $primary.path
    $replicaRule = 'AEG TRIP outlet ' + $replica.path
    $routes = @{ "path:$($primary.path)" = 'Broken'; "path:$($replica.path)" = 'Broken' }
    Update-ClashOutletTrips $outletConfig $routes $history | Out-Null
    Assert ($firewall.ContainsKey($primaryRule) -and $firewall.ContainsKey($replicaRule)) 'same-name paths did not trip independently'
    $firewall.otherGroup=[pscustomobject]@{Name='otherGroup';DisplayName=$replicaRule;Group='Other';Program=$replica.path}
    $routes["path:$($replica.path)"] = 'Good'
    Update-ClashOutletTrips $outletConfig $routes $history | Out-Null
    Assert ($firewall.ContainsKey($replicaRule)) 'case-insensitive duplicate unlocked the replica early'
    $routes.Remove("path:$($replica.path)")
    Update-ClashOutletTrips $outletConfig $routes $history | Out-Null
    $routes["path:$($replica.path)"] = 'Good'
    Update-ClashOutletTrips $outletConfig $routes $history | Out-Null
    Assert ($firewall.ContainsKey($replicaRule)) 'missing route did not break the healthy streak'
    Update-ClashOutletTrips $outletConfig $routes $history | Out-Null
    Assert (-not $firewall.ContainsKey($replicaRule) -and $firewall.Count -eq 3 -and
      $firewall.ContainsKey($primaryRule) -and $firewall.ContainsKey('other') -and
      $firewall.ContainsKey('otherGroup')) 'replica recovery removed a non-target rule'
    'PASS selected outlet outage, DoH failure and scoped recovery'
  }
  & {
  # Execute the watcher's actual trip and recovery branches with an in-memory firewall.
  . ([scriptblock]::Create((Get-Definitions 'Guard.Core.ps1' @('Disable-KillSwitchTrip'))))
  $watchSource=Get-Definitions 'Guard.Core.ps1' @('Invoke-WatchLoop')
  $tripBranch=[regex]::Match($watchSource,'(?ms)^        \$effectiveTripReason = if .*?^        }').Value
  $recoverBranch=[regex]::Match($watchSource,'(?ms)^        if \(-not \$effectiveTripReason\) \{.*?^        }').Value
  Assert ($tripBranch -and $recoverBranch) 'watcher recovery branches missing'
  $tick=[scriptblock]::Create($tripBranch+[Environment]::NewLine+$recoverBranch)
  $ruleSnapshot=$rules
  $firewall=@{
    nic=[pscustomobject]@{Name='nic';Group=$Group;DisplayName='AEG nic-lock Codex'}
    child=[pscustomobject]@{Name='child';Group=$Group;DisplayName='AEG child-block helper'}
    other=[pscustomobject]@{Name='other';Group='Other';DisplayName='AEG TRIP independent'}
  }
  function Get-NetFirewallRule($Group) { $firewall.Values | Where-Object Group -eq $Group }
  function Remove-NetFirewallRule { process { $firewall.Remove($_.Name) } }
  function Get-TripRuleCount { [int]$firewall.ContainsKey('trip') }
  function Enable-KillSwitchTrip($cfg,[string]$reason) {
    $firewall.trip=[pscustomobject]@{Name='trip';Group=$Group;DisplayName='AEG TRIP Codex'}
  }
  $cfg2=$cfg
  $lastFw=@{ok=$true}
  $proxyUp=$true
  $safeStreak=0
  $tripRecoveredAt=$null
  . ([scriptblock]::Create((Get-Definitions 'AgentEgressGuard.Gui.ps1' @('Format-TripStatus'))))
  $proxies | Add-Member -NotePropertyName Backup -NotePropertyValue ([pscustomobject]@{type='Vless'})
  $proxies | Add-Member -NotePropertyName Choice -NotePropertyValue ([pscustomobject]@{type='Selector';now='Safe'})
  $rules[3].proxy='Choice'
  foreach ($step in @(
    @{label='rule baseline';mode='rule';node='Safe';trip=$false},
    @{label='global';mode='global';node='Safe';trip=$true},
    @{label='global node switch';mode='global';node='Backup';trip=$true},
    @{label='rule healthy 1/2';mode='rule';node='Backup';trip=$true},
    @{label='rule healthy 2/2';mode='rule';node='Backup';trip=$false}
  )) {
    $testClashMode=$step.mode
    $proxies.Choice.now=$step.node
    $health=Get-ClashHealth $cfg
    . $tick
    $expectedReason=if($step.mode -eq 'global'){'Clash 未运行在规则模式 (global)'}else{''}
    Assert ($effectiveTripReason -eq $expectedReason) "unexpected blocker at $($step.label): $effectiveTripReason"
    Assert ($firewall.ContainsKey('trip') -eq $step.trip) "unexpected trip state at $($step.label)"
    foreach($key in 'nic','child','other'){ Assert ($firewall.ContainsKey($key)) "removed unrelated rule $key" }
    $label=Format-TripStatus @{mode='KillSwitch';clashMode=$health.mode;tripped=$firewall.ContainsKey('trip');tripReason=$effectiveTripReason;recoveryChecks=$safeStreak;tripRecoveredAt=$tripRecoveredAt}
    switch ($step.label) {
      'rule baseline' { Assert (-not $label) 'healthy baseline should not show trip banner' }
      'rule healthy 1/2' { Assert ($label -match 'rule.*1/2') 'missing recovery progress' }
      'rule healthy 2/2' { Assert ($label -match 'rule.*2/2.*已自动解除熔断') 'missing recovery result' }
      default { Assert ($label -match 'global.*阻塞检查.*未运行在规则模式') 'missing actual mode or blocker' }
    }
    if($label){ $label }
    $blocker=if($effectiveTripReason){$effectiveTripReason}elseif($step.trip){"等待连续两次健康 ($safeStreak/2)"}else{'无'}
    "$($step.label) | 阻塞原因=$blocker | TRIP=$($step.trip)"
  }
  $rules[3].proxy='Safe'
  'PASS mode change and scoped automatic trip recovery'
  }
  . ([scriptblock]::Create((Get-Definitions 'Guard.Core.ps1' @('Get-GuardChildCoverage','Sync-GuardChildBlocks'))))
  $now=Get-Date
  function ProcessFixture($id,$parent,$name,$path,$created=$now) {
    [pscustomobject]@{ProcessId=$id;ParentProcessId=$parent;Name=$name;ExecutablePath=$path;CreationDate=$created}
  }
  $tree=@(
    (ProcessFixture 10 1 'Codex.exe' 'C:\Apps\Codex\Codex.exe')
    (ProcessFixture 11 10 'helper.exe' 'C:\Apps\Codex\resources\helper.exe')
    (ProcessFixture 12 11 'worker.exe' 'C:\Apps\Codex\resources\worker.exe')
    (ProcessFixture 13 10 'pwsh.exe' 'C:\Apps\Codex\pwsh.exe')
    (ProcessFixture 14 10 'douyin.exe' 'C:\Apps\Douyin\douyin.exe')
    (ProcessFixture 15 14 'player.exe' 'C:\Apps\Douyin\player.exe')
    (ProcessFixture 16 10 'old.exe' 'C:\Apps\Codex\old.exe' ($now.AddHours(-1)))
    (ProcessFixture 17 1 'worker.exe' 'C:\Apps\Codex\resources\worker.exe')
  )
  $coverage=Get-GuardChildCoverage $cfg $tree
  Assert ($coverage.Paths.Count -eq 1 -and $coverage.Paths[0] -like '*\helper.exe') 'private helper or PID identity check failed'
  Assert ('pwsh.exe' -in $coverage.Shared -and 'worker.exe' -in $coverage.Shared -and 'player.exe' -notin $coverage.Shared) 'shared program or DIRECT exclusion failed'
  $coverage=Get-GuardChildCoverage $cfg $tree[0..6]
  Assert ($coverage.Paths.Count -eq 2) 'private grandchild not tracked'
  'PASS child tree, shared paths, DIRECT exception and PID reuse'
  . ([scriptblock]::Create((Get-Definitions 'ClashForce.ps1' @('Get-ChildRouteLines'))))
  $helper='C:\Apps\Codex\resources\helper.exe'
  $lines=@(Get-ChildRouteLines @($helper,'C:\bad,(path)\foo.exe') '' 'AEG 专用出口')
  Assert ($lines.Count -eq 4 -and $lines[3] -like '*PROCESS-PATH,*') 'path rule generation failed'
  $pathRules=@(
    [pscustomobject]@{type='AND';payload="((ProcessPath,$helper) && (GeoSite,cn))";proxy='REJECT'}
    [pscustomobject]@{type='AND';payload="((ProcessPath,$helper) && (GeoIP,cn))";proxy='REJECT'}
    [pscustomobject]@{type='AND';payload="((ProcessPath,$helper) && (Network,udp))";proxy='REJECT'}
    [pscustomobject]@{type='ProcessPath';payload=$helper;proxy='AEG 专用出口'}
  )
  $proxies | Add-Member NoteProperty 'AEG 专用出口' ([pscustomobject]@{type='Fallback';all=@('Safe')})
  Assert ($helper -in (Get-ClashChildPrefix $pathRules $proxies @($helper)).Paths) 'registered helper path failed verification'
  Assert (-not (Get-ClashChildPrefix (@($shadow)+$pathRules) $proxies @($helper)).Paths.Count) 'catch-all before helper was accepted'
  $proxies.'AEG 专用出口'.all=@('Safe','DIRECT')
  Assert (-not (Get-ClashChildPrefix $pathRules $proxies @($helper)).Paths.Count) 'helper group with DIRECT accepted'

  $childRules=@{}
  function Get-GuardChildRules { $childRules.Values }
  function Get-NetFirewallInterfaceFilter { process { $_ } }
  function Get-NetFirewallApplicationFilter { process { $_ } }
  function Get-NetFirewallRule($PolicyStore,$Name,$Group) { if($Name){$childRules[$Name]} }
  function New-NetFirewallRule($DisplayName,$Group,$Direction,$Program,$Action,$Profile,$Protocol,$InterfaceAlias) {
    $id=[guid]::NewGuid().ToString()
    if($InterfaceAlias -and $failChild){throw 'injected child NIC failure'}
    $childRules[$id]=[pscustomobject]@{Name=$id;DisplayName=$DisplayName;Program=$Program;InterfaceAlias=$(if($InterfaceAlias){$InterfaceAlias}else{'Any'});Enabled='True';Direction=$Direction;Action=$Action}
    $childRules[$id]
  }
  function Remove-NetFirewallRule($Name,$PolicyStore) { $childRules.Remove($Name) }
  $child=@{Paths=@($helper)}
  Sync-GuardChildBlocks $child | Out-Null
  Assert ($childRules.Count -eq 1 -and $childRules.Values.InterfaceAlias -eq 'Any') 'unknown path must start quarantined'
  $failChild=$true
  Sync-GuardChildBlocks $child @($helper) @('Ethernet','Wi-Fi') | Out-Null
  Assert ($childRules.Count -eq 1 -and $childRules.Values.InterfaceAlias -eq 'Any') 'failed promotion removed fallback block'
  $failChild=$false
  Sync-GuardChildBlocks $child @($helper) @('Ethernet','Wi-Fi') | Out-Null
  Assert ($childRules.Count -eq 1 -and 'Wi-Fi' -in $childRules.Values.InterfaceAlias) 'verified TUN transition failed'
  Sync-GuardChildBlocks $child | Out-Null
  Assert ($childRules.Count -eq 1 -and $childRules.Values.InterfaceAlias -eq 'Any') 'loss of valid route failed closed'
  'PASS child path routes, blocked DIRECT fallback, NIC promotion and re-quarantine'




  Assert ($pathFailures.Count -eq 0) ($pathFailures -join '; ')
  'PASS separate full-path outlets and one recovery count per path per round'
} finally {
  if ((Split-Path $testDir -Leaf) -match '^aeg-test-[0-9a-f-]{36}$' -and (Split-Path $testDir -Parent) -eq [IO.Path]::GetTempPath().TrimEnd('\')) {
    Remove-Item -LiteralPath $testDir -Recurse -Force
  }
}


