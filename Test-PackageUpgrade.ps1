$ErrorActionPreference='Stop'
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('aeg-package-upgrade-'+[guid]::NewGuid().ToString('N'))
$original=$env:LOCALAPPDATA
try {
  $env:LOCALAPPDATA=$fixture
  . "$PSScriptRoot\Guard.Core.ps1"

  $chat=Join-Path $fixture 'ChatGPT_2'
  $codex=Join-Path $fixture 'Codex_2'
  $desktop=Join-Path $codex 'app\Codex.exe'
  $cli=Join-Path $codex 'app\resources\codex.exe'
  $chatExe=Join-Path $chat 'ChatGPT.exe'
  $bundledChat=Join-Path $codex 'app\ChatGPT.exe'
  foreach($exe in $chatExe,$desktop,$cli,$bundledChat){
    New-Item -ItemType Directory -Force (Split-Path $exe)|Out-Null
    New-Item -ItemType File -Path $exe|Out-Null
  }
  $oldDesktop='C:\Program Files\WindowsApps\OpenAI.Codex_1.0.0.0_x64__2p2nqsd0c76g0\app\Codex.exe'
  $oldCli='C:\Program Files\WindowsApps\OpenAI.Codex_1.0.0.0_x64__2p2nqsd0c76g0\app\resources\codex.exe'
  $cfg=[pscustomobject]@{mode='KillSwitch';apps=@(
    @{enabled=$true;name='ChatGPT';process='ChatGPT.exe';path=''}
    @{enabled=$true;name='Codex';process='Codex.exe';path=$oldDesktop}
    @{enabled=$true;name='Codex CLI';process='codex.exe';path=$oldCli}
  )}
  function Get-AppxPackage($Name){ 
    if($Name -eq 'OpenAI.Codex'){
      [pscustomobject]@{PackageFamilyName='OpenAI.Codex_wrong';InstallLocation=$chat;Version=[version]'99.0'}
      [pscustomobject]@{PackageFamilyName='OpenAI.Codex_2p2nqsd0c76g0';InstallLocation=$codex;Version=[version]'2.0'}
    }
    if($Name -eq 'OpenAI.ChatGPT-Desktop' -and !$script:mockBundleOnly){
      [pscustomobject]@{PackageFamilyName='OpenAI.ChatGPT-Desktop_2p2nqsd0c76g0';InstallLocation=$chat;Version=[version]'2.0'}
    }
  }
  $script:mockBundleOnly=$true
  if((Resolve-AppPath $cfg.apps[0]) -ne $bundledChat){throw 'ChatGPT bundled with Codex was missed'}
  $script:mockBundleOnly=$false
  function Get-TargetProcs { throw 'package path must not be chosen by process name' }
  function Get-ClashHealth { @{safe=$true;proxyAlive=$true;tunActive=$true;mode='rule';rulesPresent=$script:allowRoutes} }
  function Get-FirewallHealth { @{ok=$true} }
  function Get-NonTunInterfaceAliases { 'Ethernet'; 'WLAN' }
  $script:rules=[Collections.Generic.List[object]]::new()
  function Get-NetFirewallRule($PolicyStore,$Group,$DisplayName) {
    if($DisplayName){ $script:rules | Where-Object DisplayName -eq $DisplayName }
    else { $script:rules }
  }
  function New-NetFirewallRule($DisplayName,$Group,$Direction,$Program,$Protocol,$InterfaceAlias,$Action,$Profile){
    if ($script:failWrite -and $Program -eq $desktop) { throw 'injected write failure' }
    $rule=[pscustomobject]@{DisplayName=$DisplayName;Enabled='True';Direction=$Direction;Action=$Action;Program=$Program;InterfaceAlias=$InterfaceAlias}
    $script:rules.Add($rule)
    $rule
  }
  function Remove-NetFirewallRule { process { [void]$script:rules.Remove($_) } }
  function Get-NetFirewallApplicationFilter { process { @{Program=$_.Program} } }
  function Get-NetFirewallInterfaceFilter { process { [pscustomobject]@{InterfaceAlias=$_.InterfaceAlias} } }
  function Get-WatchProcess { }
  function Load-Config { $cfg }
  function Start-Sleep { throw 'Watch did not recover' }
  function Invoke-WatchLoop {
    if(!(Test-Path (Get-WatchPidFile))){throw 'Watch did not publish PID'}
    $script:entered=$true
  }
  New-NetFirewallRule -DisplayName "AEG nic-lock $oldDesktop" -Direction Outbound -Action Block -Program $oldDesktop
  $script:allowRoutes=$true
  $script:failWrite=$true
  if((Test-WatchReady $cfg -RepairPackagePaths) -or $rules.Count -ne 1 -or $oldDesktop -notin $rules.Program){throw 'partial repair did not roll back'}
  $script:failWrite=$false
  if(Test-ManagedProcess $cfg.apps 'codex.exe' 'C:\Unrelated\codex.exe'){throw 'unrelated same-name executable'}
  $newRoot=Join-Path $env:ProgramFiles 'WindowsApps\OpenAI.Codex_2.0.0.0_x64__2p2nqsd0c76g0'
  if(!(Test-ManagedProcess @($cfg.apps[1]) 'Codex.exe' (Join-Path $newRoot 'app\Codex.exe')) -or
      (Test-ManagedProcess @($cfg.apps[1]) 'codex.exe' (Join-Path $newRoot 'app\resources\codex.exe'))){throw 'desktop and CLI mixed'}
  $script:allowRoutes=$false
  if((Test-WatchReady $cfg -RepairPackagePaths) -or $rules.Count -ne 1){throw 'Clash not ready, firewall mutated'}
  $script:allowRoutes=$true
  if((Test-WatchReady $cfg) -or $rules.Count -ne 1){throw 'read-only check changed firewall'}
  '{}'|Set-Content $ConfigPath
  $src=(Get-Command Start-GuardWatch).Definition.Replace('Global\AgentEgressGuard.Watch',('Local\AEG-package-test-'+[guid]::NewGuid()))
  Set-Item Function:Start-GuardWatch ([scriptblock]::Create($src))
  Start-GuardWatch $cfg -Scheduled
  if(!$script:entered -or $rules.Count -ne 4 -or !(Test-WatchReady $cfg)){throw 'scheduled recovery failed'}
  foreach($exe in $chatExe,$desktop,$cli,$oldDesktop){if($exe -notin $rules.Program){throw 'expected path rule missing'}}
  'PASS ChatGPT/Codex upgrade, package identity, desktop/CLI separation, gate, rule verification and Watch takeover'
} finally {
  $env:LOCALAPPDATA=$original
  if(Test-Path -LiteralPath $fixture){Remove-Item -LiteralPath $fixture -Recurse -Force}
}
