param($Project)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework
function Assert($ok,$msg){if(-not $ok){throw $msg}}
function Nodes($file){
  [Management.Automation.Language.Parser]::ParseFile((Join-Path $Project $file),[ref]$null,[ref]$null)
}
$core=Nodes 'Guard.Core.ps1'
foreach($fn in $core.FindAll({param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in 'Clear-Rules','Disable-KillSwitchTrip'},$true)){. ([scriptblock]::Create($fn.Extent.Text))}
$gui=Nodes 'AgentEgressGuard.Gui.ps1'
$here=$PSScriptRoot
$stub=Join-Path $here 'ClashForce.ps1'
if(Test-Path $stub){throw 'fixture name already in use'}
Set-Content -LiteralPath $stub -Value 'param($Action) if ($Action -ne ''Remove'') {throw ''unexpected action''}; $trace.Add(''Clash Remove'')'
try {
  $Group='AgentEgressGuard'
  $cfg=@{clashGuard=$true}
  $state=@{tripped=$true;tripRules=1;tripReason='fixture'}
  $trace=[Collections.Generic.List[string]]::new()
  $rules=@{trip=$Group;nic=$Group;hardening='AgentEgressGuard-Hardening-DNS';other='Other'}
  function Get-NetFirewallRule($Group){@($rules.Keys) | Where-Object {$rules[$_] -eq $Group} | ForEach-Object {[pscustomobject]@{Name=$_;DisplayName=if($_ -eq 'trip'){'AEG TRIP fixture'}else{$_}}}}
  function Remove-NetFirewallRule {process {$rules.Remove($_.Name)}}
  function Get-WatchProcess { $null }
  function Load-GuardState { $state }
  function Save-GuardState($value){$trace.Add('Save state')}
  function Save-Config($value){$trace.Add('Save config')}
  function Write-GuardLog {}
  function Update-State([switch]$ForceRules){$trace.Add('Refresh')}
  foreach($name in 'btnClashOff','btnClear'){
    $button=New-Object Windows.Controls.Button
    $ast=$gui.FindAll({param($a) $a -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $a.Member.Value -eq 'Add_Click' -and $a.Expression.VariablePath.UserPath -eq $name},$true)
    Assert ($ast.Count -eq 1) "missing handler $name"
    $code=$ast[0].Arguments[0].ScriptBlock.Extent.Text.TrimStart('{').TrimEnd('}')
    $code=$code -replace '(?m)^ *\[System\.Windows\.MessageBox\]::Show\(.*\) \| Out-Null *$',''
    $code=$code -replace 'catch \{ \[System\.Windows\.MessageBox\].*','catch { throw }'
    $button.Add_Click([scriptblock]::Create($code))
    $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    if($name -eq 'btnClashOff'){
      Assert (-not $cfg.clashGuard -and $trace.Contains('Clash Remove') -and -not $rules.ContainsKey('trip') -and $rules.ContainsKey('nic') -and $rules.ContainsKey('other')) 'Clash remove scope failed'
    }else{
      Assert ($rules.Count -eq 1 -and $rules.ContainsKey('other') -and -not $state.tripped -and $state.tripRules -eq 0) 'Clear Rules scope failed'
    }
    "PASS WPF Click: $name"
  }
} finally {Remove-Item -LiteralPath $stub}
