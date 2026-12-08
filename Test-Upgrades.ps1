$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$original=$env:LOCALAPPDATA
try {
  $env:LOCALAPPDATA=$root
  . "$PSScriptRoot\Guard.Core.ps1"
  $src=(Get-Command Start-GuardWatch).Definition.Replace('Global\AgentEgressGuard.Watch',('Local\AEG-test-'+[guid]::NewGuid()))
  Set-Item Function:Start-GuardWatch ([scriptblock]::Create($src))
  '{}'|Set-Content $ConfigPath
  $script:tries=0; $script:runs=0
  function Get-WatchProcess { if($script:tries -eq 0){'busy'} }
  function Start-Sleep { $script:tries++; if($script:tries -gt 3){throw 'timeout'} }
  function Load-Config { @{} }
  function Test-WatchReady { $script:waitReason='测试等待'; $script:tries -ge 2 }
  function Invoke-WatchLoop {
    if(!(Test-Path (Get-WatchPidFile))){throw 'missing pid'}
    $script:runs++; if($script:runs -eq 1){throw 'mock failure'}
  }
  try { Start-GuardWatch @{} -Scheduled } catch { if($_.Exception.Message -ne 'mock failure'){throw} }
  $pending=Read-GuardStateFile (Join-Path $script:DataDir 'watch-wait.json')
  if($pending.pid -ne $PID -or $pending.reason -ne '测试等待'){throw 'missing standby heartbeat'}
  $pause=Get-WatchPauseFile
  Set-Content -LiteralPath $pause -Value 'manual stop'
  $cli=Join-Path $PSScriptRoot 'guard-cli.ps1'
  $job=Start-Process powershell.exe -WindowStyle Hidden -ArgumentList ('-NoProfile -File "' + $cli + '" -Action Watch -Scheduled') -PassThru
  if(!$job.WaitForExit(10000) -or $job.ExitCode -ne 0){throw 'manual stop ignored'}
  'PASS standby heartbeat and manual pause'
  if((Test-Path (Get-WatchPidFile)) -or $script:tries -ne 2){throw 'cleanup'}
  Start-GuardWatch @{} -Scheduled
  if($script:runs -ne 2 -or (Test-Path (Get-WatchPidFile))){throw 'retry'}
  'PASS scheduled wait, duplicate, failure cleanup, simulated retry'
  Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms,System.Drawing
  . "$PSScriptRoot\Guard.Panel.ps1"
  foreach($file in 'Guard.Panel.ps1','AgentEgressGuard.Gui.ps1','Guard.Core.ps1','ClashForce.ps1'){
    $errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $file),[ref]$null,[ref]$errors)
    if($errors.Count){throw $errors[0]}
    if($file -like '*.Gui.ps1'){
      $xml=$ast.Find({param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$xaml'},$true)
      . ([scriptblock]::Create($xml.Extent.Text))
      $win=[Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader ([xml]$xaml)))
      foreach($button in 'btnLaunch','btnReport','btnHistory','btnHealth'){ if(!$win.FindName($button)){throw $button} }
      $win.Close()
    }
  }
  'PASS PS5 parser and WPF buttons'
  $st=@{proxyAlive=$true;pipeOk=$true;tunActive=$true;rulesPresent=$true;fwOk=$true;childScanOk=$true;clashMode='rule';tripped=$false;tripRules=0;tripReason='';childBlockFailed=@();childUncoveredExternal=@();raw='SECRET'}
  $healthy=Get-PanelHealth '监控中' $st
  if($healthy.Values -contains '异常' -or $healthy.Values -contains '待确认' -or ($healthy|ConvertTo-Json) -match 'SECRET'){throw 'health or redaction'}
  $st.tripReason='SECRET'
  if((Get-PanelHealth '监控中' $st)['熔断'] -ne '异常' -or (Get-PanelHealth '已停止' $st).fwOk -ne '待确认'){throw 'stale or trip'}
  $here=$PSScriptRoot
  $exe=(Get-Process -Id $PID).Path
  @{mode='KillSwitch';clashGuard=$true;apps=@(@{enabled=$true;path=$exe;process='powershell.exe';group='Auto'})}|ConvertTo-Json -Depth 4|Set-Content $ConfigPath -Encoding UTF8
  function Resolve-AppPath { $exe }
  function Get-WatchProcess { return $null }
  function Get-ClashHealth { throw 'unexpected network' }
  try { Start-CheckedApp @{'进程名'='powershell.exe';'程序路径'=$exe;'指定出口'='Auto';'启用'=$true};throw 'launch accepted' }
  catch { if($_.Exception.Message -notmatch '启动暂停'){throw} }
  Write-GuardLog 'route-change' 'app · A => B'
  Write-GuardLog 'recover' 'app'
  Write-GuardLog 'watch' 'ignored'
  if(@(Get-PanelHistory).Count -ne 2){throw 'timeline'}
  $tray=[pscustomobject]@{Icon=$null;Text=''}
  $st.tripReason=''
  Update-PanelTray @{WatchHealth='监控中';TripState=$st.Clone()+@{placeholder=$true}} 
  if($tray.Text -notmatch '监控中'){throw 'tray'}
  'PASS stale launch rejection, report redaction, history, tray'
  $here=$root
  function Get-RegionCode { 'us' }
  function Show-GuardPanel($title,$lines,[switch]$Confirm){
    if(!$Confirm -or ($lines -join ' ') -notmatch 'PROCESS-NAME' -or ($lines -join ' ') -match 'SECRET'){throw 'preview content'}
    return $false
  }
  Set-Content (Join-Path $root old) 'secret: SECRET'
  Set-Content (Join-Path $root new) '- PROCESS-NAME,test.exe,Auto'
  $stub={
    param($Action,[switch]$Anthropic,$UdpGuard,$Region,$PendingConfig,[scriptblock]$ConfirmChanges)
    $files=@(@{Path=(Join-Path $PSScriptRoot old);Stage=(Join-Path $PSScriptRoot new);Changed=$true})
    if(!(& $ConfirmChanges $files)){throw 'cancelled'}
    throw 'unexpected apply'
  }
  $stub.ToString() | Set-Content (Join-Path $root ClashForce.ps1)
  try { Invoke-PanelApply Apply }catch{ if($_.Exception.Message -notmatch 'cancelled'){throw} }
  'PASS GUI preview callback, cancellation and redaction'
} finally {
  $env:LOCALAPPDATA=$original
  if(Test-Path $root){Remove-Item -LiteralPath $root -Recurse -Force}
}
