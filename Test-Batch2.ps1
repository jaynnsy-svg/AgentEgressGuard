#Requires -PSEdition Desktop
$ErrorActionPreference = 'Stop'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('aeg-batch2-' + [guid]::NewGuid().ToString('N'))

function Assert($ok, $why) { if (-not $ok) { throw $why } }

try {
  New-Item -ItemType Directory -Path $fixture -Force | Out-Null

  # 1. PS 5.1 syntax parse check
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

  # 2. Enable-KillSwitchTrip deduplication & -SkipPipeClose
  & {
    . ([scriptblock]::Create((Get-Defs 'Guard.Core.ps1' @('Enable-KillSwitchTrip', 'Disable-KillSwitchTrip', 'Test-ShouldEnforceApp', 'Test-ProtectedAiProcess'))))
    $script:Group = 'AgentEgressGuard'
    $script:lastTripLogKey = ''
    $script:tripLogs = [Collections.Generic.List[string]]::new()
    $script:pipeCalls = 0
    $script:closedConns = [Collections.Generic.List[string]]::new()
    $script:fwRules = @{}

    function Resolve-AppPath($app) { $app.path }
    function Get-ManagedTargetProcs($apps) { @() }
    function Get-GuardChildRules { @() }
    function Get-NetFirewallApplicationFilter { process { [pscustomobject]@{ Program = $_.Program } } }
    function Get-NetFirewallRule($PolicyStore, $Group, $Name) {
      if ($Name) { return $script:fwRules[$Name] }
      $script:fwRules.Values | Where-Object { $_.Group -eq $Group }
    }
    function New-NetFirewallRule($DisplayName, $Group, $Direction, $Program, $Protocol, $Action, $Profile) {
      $id = [guid]::NewGuid().ToString()
      $r = [pscustomobject]@{ Name = $id; DisplayName = $DisplayName; Group = $Group; Enabled = 'True'; Action = $Action; Direction = $Direction; Program = $Program }
      $script:fwRules[$id] = $r
      $r
    }
    function Remove-NetFirewallRule { process { [void]$script:fwRules.Remove($_.Name) } }
    function Write-GuardLog($level, $msg) { if ($level -eq 'trip') { $script:tripLogs.Add($msg) } }
    function Test-ManagedProcess($apps, $mp, $pp) { $mp -eq 'Codex.exe' }
    function Close-ClashConnection([string]$id) { $script:closedConns.Add($id) }
    function Invoke-ClashPipe($m, $r, $j, $t) {
      $script:pipeCalls++
      '{"connections":[{"id":"c1","metadata":{"process":"Codex.exe","processPath":"C:\\Codex.exe"}}]}'
    }

    $cfg = [pscustomobject]@{
      kill = $false
      apps = @([pscustomobject]@{ enabled = $true; process = 'Codex.exe'; path = 'C:\Codex.exe'; group = 'Auto' })
    }

    # First trip -> 1 log, closes conn
    Enable-KillSwitchTrip $cfg 'Clash 未运行在规则模式 (global)'
    Assert ($script:tripLogs.Count -eq 1) "Expected 1 trip log, got $($script:tripLogs.Count)"
    Assert ($script:pipeCalls -eq 1 -and $script:closedConns.Count -eq 1) 'Expected pipe close on first trip'

    # Repeated ticks with same reason & existing rule -> 0 new trip logs
    Enable-KillSwitchTrip $cfg 'Clash 未运行在规则模式 (global)' -SkipPipeClose
    Enable-KillSwitchTrip $cfg 'Clash 未运行在规则模式 (global)' -SkipPipeClose
    Assert ($script:tripLogs.Count -eq 1) "Duplicate trip logs written: $($script:tripLogs.Count)"
    Assert ($script:pipeCalls -eq 1) '-SkipPipeClose still called Invoke-ClashPipe'

    # Reason change -> 1 new trip log
    Enable-KillSwitchTrip $cfg '防火墙异常' -SkipPipeClose
    Assert ($script:tripLogs.Count -eq 2) 'Reason change did not log'

    # External removal of active trip rule -> recreates rule & logs
    $script:fwRules.Clear()
    Enable-KillSwitchTrip $cfg '防火墙异常' -SkipPipeClose
    Assert ($script:tripLogs.Count -eq 3 -and $script:fwRules.Count -eq 1) 'Recreated rule did not log'

    # After Disable-KillSwitchTrip, same reason logs again
    Disable-KillSwitchTrip
    Enable-KillSwitchTrip $cfg '防火墙异常' -SkipPipeClose
    Assert ($script:tripLogs.Count -eq 4) 'Post-recover trip did not log'
    'PASS 2: Enable-KillSwitchTrip deduplication and -SkipPipeClose'
  }

  # 3. ClashForce.ps1 Invoke-Pipe real NamedPipeServerStream timeout & UTF-8 chunking + Apply-All lock release
  & {
    . ([scriptblock]::Create((Get-Defs 'ClashForce.ps1' @('Invoke-Pipe', 'Get-Body', 'Apply-All', 'Reload-Config', 'Get-ClashConfigHash'))))
    $SECRET = 'test-secret'

    # 3a. True write-stall pipe server (4 KiB buffer, never reads, 1 MiB request) -> returns '' in < 1500ms
    $pipeName1 = 'aeg-hang-' + [guid]::NewGuid().ToString('N')
    $PIPE = $pipeName1
    $rs1 = [runspacefactory]::CreateRunspace()
    $rs1.Open()
    $ps1 = [powershell]::Create()
    $ps1.Runspace = $rs1
    [void]$ps1.AddScript({
      param($name)
      $srv = [IO.Pipes.NamedPipeServerStream]::new($name, [IO.Pipes.PipeDirection]::InOut, 1, [IO.Pipes.PipeTransmissionMode]::Byte, [IO.Pipes.PipeOptions]::Asynchronous, 4096, 4096)
      try {
        $srv.WaitForConnection()
        Start-Sleep -Milliseconds 3000
      } finally { $srv.Dispose() }
    }).AddArgument($pipeName1)
    $iar1 = $ps1.BeginInvoke()
    Start-Sleep -Milliseconds 150
    $bigBody = 'x' * 1048576
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $res1 = Invoke-Pipe 'PUT' '/configs' $bigBody 400
    $sw.Stop()
    Assert ($res1 -eq '') "Expected empty string on write-stall timeout, got: $res1"
    Assert ($sw.ElapsedMilliseconds -lt 1500) "Invoke-Pipe write-stall took too long: $($sw.ElapsedMilliseconds)ms"
    [void]$ps1.EndInvoke($iar1)
    $ps1.Dispose(); $rs1.Dispose()

    # 3a-2. Read-stall pipe server (reads request, then sleeps without responding) -> returns '' in < 1500ms
    $pipeName1b = 'aeg-readhang-' + [guid]::NewGuid().ToString('N')
    $PIPE = $pipeName1b
    $rs1b = [runspacefactory]::CreateRunspace()
    $rs1b.Open()
    $ps1b = [powershell]::Create()
    $ps1b.Runspace = $rs1b
    [void]$ps1b.AddScript({
      param($name)
      $srv = [IO.Pipes.NamedPipeServerStream]::new($name, [IO.Pipes.PipeDirection]::InOut, 1, [IO.Pipes.PipeTransmissionMode]::Byte, [IO.Pipes.PipeOptions]::Asynchronous, 4096, 4096)
      try {
        $srv.WaitForConnection()
        $in = New-Object byte[] 4096
        [void]$srv.Read($in, 0, $in.Length)
        Start-Sleep -Milliseconds 3000
      } finally { $srv.Dispose() }
    }).AddArgument($pipeName1b)
    $iar1b = $ps1b.BeginInvoke()
    Start-Sleep -Milliseconds 150
    $sw1b = [Diagnostics.Stopwatch]::StartNew()
    $res1b = Invoke-Pipe 'GET' '/configs' '' 400
    $sw1b.Stop()
    Assert ($res1b -eq '') "Expected empty string on read-stall timeout, got: $res1b"
    Assert ($sw1b.ElapsedMilliseconds -lt 1500) "Invoke-Pipe read-stall took too long: $($sw1b.ElapsedMilliseconds)ms"
    [void]$ps1b.EndInvoke($iar1b)
    $ps1b.Dispose(); $rs1b.Dispose()

    # 3b. Chunked multi-byte UTF-8 response across ReadAsync boundary
    $pipeName2 = 'aeg-utf8-' + [guid]::NewGuid().ToString('N')
    $PIPE = $pipeName2
    $expectedPayload = "HTTP/1.0 200 OK`r`n`r`n{""group"":""Gemini 专用出口 🇺🇸""}"
    $rs2 = [runspacefactory]::CreateRunspace()
    $rs2.Open()
    $ps2 = [powershell]::Create()
    $ps2.Runspace = $rs2
    [void]$ps2.AddScript({
      param($name, $text)
      $srv = [IO.Pipes.NamedPipeServerStream]::new($name, [IO.Pipes.PipeDirection]::InOut, 1, [IO.Pipes.PipeTransmissionMode]::Byte, [IO.Pipes.PipeOptions]::Asynchronous, 4096, 4096)
      try {
        $srv.WaitForConnection()
        $in = New-Object byte[] 4096
        [void]$srv.Read($in, 0, $in.Length)
        $bytes = [Text.Encoding]::UTF8.GetBytes($text)
        $split = $bytes.Length - 7
        $srv.Write($bytes, 0, $split)
        $srv.Flush()
        Start-Sleep -Milliseconds 40
        $srv.Write($bytes, $split, $bytes.Length - $split)
        $srv.Flush()
      } finally { $srv.Dispose() }
    }).AddArgument($pipeName2).AddArgument($expectedPayload)
    $iar2 = $ps2.BeginInvoke()
    Start-Sleep -Milliseconds 150
    $res2 = Invoke-Pipe 'GET' '/configs' '' 2000
    Assert ($res2 -eq $expectedPayload) "UTF-8 chunked response mismatch: $res2"
    [void]$ps2.EndInvoke($iar2)
    $ps2.Dispose(); $rs2.Dispose()

    # 3c. Candidate loaded in Mihomo but ack timed out -> disk + runtime rollback & .aeg-apply.lock release
    $BASE = Join-Path $fixture 'clash-base'
    New-Item -ItemType Directory -Path $BASE -Force | Out-Null
    $prof = Join-Path $BASE 'prof.yaml'
    $rt = Join-Path $BASE 'clash-verge.yaml'
    [IO.File]::WriteAllText($prof, 'orig')
    [IO.File]::WriteAllText($rt, 'orig')
    $script:loadedRuntime = 'orig'
    $script:reloadCalls = 0
    $script:sawCandidateLoaded = $false
    function Get-CurrentProfile { $prof }
    function Get-NetFirewallRule { @() }
    function Patch-File($path, [switch]$RemoveOnly, [string[]]$ChildPaths) { [IO.File]::AppendAllText($path, '-patched') }
    function Test-Config($path) { 'ok' }
    function Invoke-Pipe($m, $p, $j, $t) {
      $script:reloadCalls++
      $reqPath = ($j | ConvertFrom-Json).path
      $script:loadedRuntime = [IO.File]::ReadAllText($reqPath)
      if ($script:reloadCalls -eq 1) {
        $script:sawCandidateLoaded = ($script:loadedRuntime -eq 'orig-patched')
        return ''
      }
      return "HTTP/1.1 204 No Content`r`n`r`n"
    }
    $errMsg = ''
    try { Apply-All | Out-Null } catch { $errMsg = $_.Exception.Message }
    Assert ($errMsg -match 'Clash 重载失败' -and $errMsg -notmatch '原配置已恢复到磁盘，重载失败') "Unexpected Apply-All error: $errMsg"
    Assert ($script:sawCandidateLoaded -and $script:reloadCalls -eq 2) "Expected candidate loaded then rollback reload (saw=$($script:sawCandidateLoaded), calls=$($script:reloadCalls))"
    Assert ([IO.File]::ReadAllText($prof) -eq 'orig' -and [IO.File]::ReadAllText($rt) -eq 'orig') 'Apply-All did not roll back disk files'
    Assert ($script:loadedRuntime -eq 'orig') "Live runtime did not roll back: $($script:loadedRuntime)"
    $lockTest = [IO.File]::Open((Join-Path $BASE '.aeg-apply.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    $lockTest.Dispose()
    'PASS 3: Invoke-Pipe 1 MiB write-stall, read-stall, UTF-8 chunking, and Apply-All disk+runtime rollback/lock release'
  }

  # 4. Dual-DoH probe & scoped 2-round recovery
  & {
    . ([scriptblock]::Create((Get-Defs 'Guard.Core.ps1' @('Test-ClashOutlet', 'Update-ClashOutletTrips', 'Test-ShouldEnforceApp', 'Test-ProtectedAiProcess', 'Test-PathPinnedProcess'))))
    $Group = 'AgentEgressGuard'
    $firewall = @{}
    $history = @{}
    $logs = [Collections.Generic.List[object]]::new()
    function Write-GuardLog($level, $msg) { $logs.Add([pscustomobject]@{ level = $level; msg = $msg }) }
    function Resolve-AppPath($app) { $app.path }
    function Get-NetFirewallRule($Group) { $firewall.Values | Where-Object Group -eq $Group }
    function Remove-NetFirewallRule { process { $firewall.Remove($_.Name) } }
    function New-NetFirewallRule($DisplayName, $Group, $Direction, $Program, $Protocol, $Action, $Profile) {
      $firewall[$DisplayName] = [pscustomobject]@{ Name = $DisplayName; DisplayName = $DisplayName; Group = $Group; Program = $Program }
    }
    function Get-NetFirewallApplicationFilter { process { [pscustomobject]@{ Program = $_.Program } } }

    $script:calledUrls = [Collections.Generic.List[string]]::new()
    function Invoke-ClashPipe($m, $route) {
      $script:calledUrls.Add($route)
      if ($route -match '/PrimaryOk/' -and $route -match 'dns\.google') { return '{"delay":15}' }
      if ($route -match '/BackupOk/' -and $route -match 'dns\.google') { return '{"message":"Timeout"}' }
      if ($route -match '/BackupOk/' -and $route -match 'cloudflare-dns\.com') { return '{"delay":22}' }
      if ($route -match '/BothBad/' -and $route -match 'dns\.google') { return '{"message":"Timeout"}' }
      if ($route -match '/BothBad/' -and $route -match 'cloudflare-dns\.com') { return '{"message":"HTTP status mismatch"}' }
      return '{"delay":10}'
    }

    $script:calledUrls.Clear()
    Assert (-not (Test-ClashOutlet 'PrimaryOk')) 'PrimaryOk failed'
    Assert (-not ($script:calledUrls | Where-Object { $_ -match 'cloudflare-dns\.com' })) 'Backup DoH called when primary succeeded'

    Assert (-not (Test-ClashOutlet 'BackupOk')) 'BackupOk should pass without tripping'
    Assert (@($logs | Where-Object level -eq 'outlet-doh-failure').Count -eq 0) 'BackupOk logged outlet-doh-failure'

    $cfg = @{ apps = @(
      [pscustomobject]@{ enabled = $true; process = 'Codex.exe'; group = 'Auto'; path = 'C:\Codex.exe' },
      [pscustomobject]@{ enabled = $true; process = 'ego.exe'; group = 'Auto'; path = 'C:\ego.exe' }
    )}
    $routes = @{ Codex = 'BothBad'; ego = 'PrimaryOk' }
    $mockHealth = @{ outletStates = @{ BothBad = @{ mode='rule'; proxyAlive=$true; tunActive=$true; nodeType='Vless'; nodeAlive=$false } } }
    $out1 = Update-ClashOutletTrips $cfg $routes $history $mockHealth
    Assert ($out1 -match 'Codex\.exe.*DoH失败.*dns\.google.*cloudflare-dns\.com') "Unexpected BothBad output: $out1"
    Assert ($firewall.ContainsKey('AEG TRIP outlet C:\Codex.exe') -and -not $firewall.ContainsKey('AEG TRIP outlet C:\ego.exe')) 'Scoped trip failed'
    Assert (@($logs | Where-Object level -eq 'outlet-doh-failure').Count -eq 1) 'Missing outlet-doh-failure log'

    # 2-round recovery
    $routes.Codex = 'BackupOk'
    Assert ((Update-ClashOutletTrips $cfg $routes $history @{}) -match '1/2') 'Missing 1/2 recovery'
    Assert ($firewall.ContainsKey('AEG TRIP outlet C:\Codex.exe')) 'Unlocked early at 1/2'
    Assert ((Update-ClashOutletTrips $cfg $routes $history @{}) -match '2/2.*已自动解除') 'Missing 2/2 recovery'
    Assert (-not $firewall.ContainsKey('AEG TRIP outlet C:\Codex.exe')) 'Rule not removed at 2/2'
    'PASS 4: Dual-DoH probe fallback, dual-failure trip, and 2-round recovery'
  }

  'ALL BATCH 2 CHECKS PASSED'
} finally {
  if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}
