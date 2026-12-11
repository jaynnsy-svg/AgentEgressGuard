function Show-GuardPanel($title,$lines,[switch]$Confirm) {
  Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
  $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="780" Height="520" MinWidth="560" MinHeight="380"
        WindowStartupLocation="CenterScreen"
        FontFamily="Microsoft YaHei UI" Foreground="#0E1013"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Background>
    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
      <GradientStop Offset="0" Color="#DFE4EC"/>
      <GradientStop Offset="1" Color="#ECEFF4"/>
    </LinearGradientBrush>
  </Window.Background>
  <Grid Margin="18">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <DockPanel Grid.Row="0" Margin="2,0,2,12">
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Ellipse Width="8" Height="8" Fill="#D8F528" Stroke="#0B0C0E" StrokeThickness="0.6" Margin="0,0,8,0"/>
        <TextBlock x:Name="txtPanelTitle" FontSize="16" FontWeight="Bold" Foreground="#0E1013"/>
      </StackPanel>
    </DockPanel>
    <Border Grid.Row="1" Background="#FFFFFF" BorderBrush="#FFFFFF" BorderThickness="1" CornerRadius="16" Padding="12">
      <Border.Effect>
        <DropShadowEffect BlurRadius="18" ShadowDepth="4" Direction="270" Opacity="0.06" Color="#0E1013"/>
      </Border.Effect>
      <TextBox x:Name="txtPanelBody" IsReadOnly="True" TextWrapping="NoWrap"
               VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
               Background="#F6F7FA" Foreground="#1C1F26" BorderThickness="0"
               FontFamily="Consolas, Microsoft YaHei UI" FontSize="12" Padding="10"
               SelectionBrush="#DCE2EC"/>
    </Border>
    <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
      <Button x:Name="btnPanelCancel" Content="关闭" IsCancel="True" Cursor="Hand" Padding="16,8" Margin="0,0,8,0"
              Background="#FFFFFF" Foreground="#14161A" BorderThickness="0" FontSize="12.5">
        <Button.Template>
          <ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Button.Template>
      </Button>
      <Button x:Name="btnPanelOk" Content="确认并应用" IsDefault="True" Cursor="Hand" Padding="18,8" Visibility="Collapsed"
              Background="#0B0C0E" Foreground="#FFFFFF" BorderThickness="0" FontSize="12.5" FontWeight="SemiBold">
        <Button.Template>
          <ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Button.Template>
      </Button>
    </StackPanel>
  </Grid>
</Window>
'@
  $reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
  $win = [Windows.Markup.XamlReader]::Load($reader)
  $win.Title = [string]$title
  $win.FindName('txtPanelTitle').Text = [string]$title
  $body = $win.FindName('txtPanelBody')
  $body.Text = ([string[]]$lines) -join "`r`n"
  $body.SelectionLength = 0
  $okBtn = $win.FindName('btnPanelOk')
  $cancelBtn = $win.FindName('btnPanelCancel')
  if ($Confirm) {
    $okBtn.Visibility = 'Visible'
    $cancelBtn.Content = '取消'
    $okBtn.Add_Click({ param($s,$e) $script:__panelOk = $true; $w = [Windows.Window]::GetWindow($s); if ($w) { $w.Close() } })
  }
  $cancelBtn.Add_Click({ param($s,$e) $w = [Windows.Window]::GetWindow($s); if ($w) { $w.Close() } })
  $script:__panelOk = $false
  [void]$win.ShowDialog()
  if ($Confirm) { return [bool]$script:__panelOk }
}

function Confirm-GuardDiff($files,$firewall,$action) {
  $lines=@('关闭窗口即可取消。确认后将保存清单并应用所列变更。')
  if($action -eq 'Remove'){ $lines+='将关闭 Clash 强规则并解除熔断。' }
  if($firewall){ $lines+='防火墙'; $lines+=$firewall }
  $i=0
  foreach($f in $files){
    $label=@('当前订阅','运行配置','订阅扩展脚本')[$i++]
    if(-not $label){ $label = Split-Path -Leaf $f.Path }
    $old=if(Test-Path -LiteralPath $f.Path){ @([IO.File]::ReadAllLines($f.Path)) }else{ @() }
    $new=@([IO.File]::ReadAllLines($f.Stage))
    $delta=if($old.Count -eq 0){
      @($new | ForEach-Object { [pscustomobject]@{ InputObject = $_; SideIndicator = '=>' } })
    }elseif($new.Count -eq 0){
      @($old | ForEach-Object { [pscustomobject]@{ InputObject = $_; SideIndicator = '<=' } })
    }else{
      @(Compare-Object -ReferenceObject $old -DifferenceObject $new -CaseSensitive)
    }
    $lines+="$label · 校验通过 · 新增 $(@($delta | Where-Object SideIndicator -eq '=>').Count) 行，删除 $(@($delta | Where-Object SideIndicator -eq '<=').Count) 行"
    if($f.Changed -and !$delta.Count){$lines+='顺序或换行发生变化'}
    foreach($d in $delta){
      $s=$d.InputObject.Trim()
      if($s -match '^(-\s*[''"]?(PROCESS-NAME|PROCESS-PATH|DOMAIN(-SUFFIX)?|RULE-SET|AND|OR|MATCH),|# AEG-|-\s*name:\s*AEG|// AEG-|const AEG_)'){
        $lines+="$($d.SideIndicator) $s"
      }
    }
  }
  $lines+='=> 新增，<= 删除。仅展开受管规则，其他内容仅计数。'
  Show-GuardPanel '规则预览' $lines -Confirm
}

function Invoke-PanelApply($action,[switch]$WithFirewall){
  $fw=if($WithFirewall){@(Set-GuardRules $cfg -Preview)}
  $panelAction=$action
  $confirm={param($stages) Confirm-GuardDiff $stages $fw $panelAction}
  $pauseTimer=[bool]($timer -and $timer.IsEnabled)
  if($pauseTimer){ $timer.Stop() }
  try {
    $result=& (Join-Path $here 'ClashForce.ps1') -Action $action -Anthropic -UdpGuard Process -Region (Get-RegionCode) -PendingConfig $cfg -ConfirmChanges $confirm
  } finally {
    if($pauseTimer){ $timer.Start() }
  }
  if($action -eq 'Remove'){ $cfg.clashGuard=$false }
  Save-Config $cfg
  if($action -eq 'Remove'){ Disable-KillSwitchTrip }
  if($WithFirewall){ [void](Install-Rules $cfg) }
  $result
}

function Get-PanelHealth($status,$st) {
  $rows=[ordered]@{Watch=$status}
  foreach($key in 'proxyAlive','pipeOk','tunActive','rulesPresent','fwOk','childScanOk'){
    $rows[$key]=if($status -ne '监控中' -or $st.$key -isnot [bool]){'待确认'}elseif($st.$key){'通过'}else{'异常'}
  }
  $rows['规则模式']=if(!$st.clashMode -or $status -ne '监控中'){'待确认'}elseif($st.clashMode -eq 'rule'){'通过'}else{'异常'}
  $rows['熔断']=if($status -ne '监控中' -or $st.tripped -isnot [bool] -or $null -eq $st.tripRules){'待确认'}elseif($st.tripped -or $st.tripRules -or $st.tripReason){'异常'}else{'通过'}
  $hasChildDetails=$st -and $null -ne $st.childBlockFailed -and $null -ne $st.childUncoveredExternal
  $rows['子进程覆盖']=if($rows.childScanOk -ne '通过'){'待确认'}
    elseif(!$hasChildDetails){if($st.childUncovered){'异常'}else{'待确认'}}
    elseif($st.childBlockFailed -or $st.childUncoveredExternal){'异常'}
    elseif($st.childUncovered){'覆盖待确认'}
    else{'通过'}
  $rows
}

function Get-PanelSnapshot {
  $watch=Get-WatchProcess (Join-Path $here 'AgentEgressGuard.Gui.ps1')
  $st=Read-GuardStateFile $script:StatePath
  $status=Format-WatchHealth $watch $st $false ([datetime]::UtcNow)
  Get-PanelHealth $status $st
}

function Resolve-CheckedAppPath($app) {
  $package = Get-OpenAIPackageTarget $app
  if ($package) {
    $resolved = Resolve-AppPath $app
    if (-not $resolved -or $resolved -notmatch '^[A-Za-z]:\\.+\.exe$' -or
        [IO.Path]::GetFileName($resolved) -ne $app.process -or
        !(Test-Path -LiteralPath $resolved -PathType Leaf)) {
      return $null
    }
    if ($package.Relative -and -not $resolved.EndsWith('\' + $package.Relative, [StringComparison]::OrdinalIgnoreCase)) {
      return $null
    }
    return $resolved
  }
  $savedPath = [string]$app.path
  if (-not $savedPath -or $savedPath -notmatch '^[A-Za-z]:\\.+\.exe$' -or
      [IO.Path]::GetFileName($savedPath) -ne $app.process -or
      !(Test-Path -LiteralPath $savedPath -PathType Leaf) -or
      (Resolve-AppPath $app) -ne $savedPath) {
    return $null
  }
  return $savedPath
}

function Test-CheckedAppFirewallRule([string]$path) {
  $expectedNics = @(Get-NonTunInterfaceAliases)
  if (!$expectedNics.Count) { return $false }
  $label = 'AEG nic-lock ' + $path
  $rules = @(Get-NetFirewallRule -PolicyStore ActiveStore -Group $script:Group -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -eq $label -and $_.Enabled -eq 'True' -and $_.Action -eq 'Block' -and $_.Direction -eq 'Outbound' })
  foreach ($rule in $rules) {
    if (($rule | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue).Program -ine $path) { continue }
    $aliases = @($rule | Get-NetFirewallInterfaceFilter -ErrorAction SilentlyContinue |
      Select-Object -ExpandProperty InterfaceAlias)
    if (!$aliases.Count -or @(Compare-Object -ReferenceObject $expectedNics -DifferenceObject $aliases).Count) { continue }
    $ports = @($rule | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue)
    if ($ports.Count -eq 1 -and $ports[0].Protocol -eq 'Any' -and
        @($ports[0].LocalPort).Count -eq 1 -and $ports[0].LocalPort -eq 'Any' -and
        @($ports[0].RemotePort).Count -eq 1 -and $ports[0].RemotePort -eq 'Any') { return $true }
  }
  return $false
}

function Invoke-CheckedShellLaunch([string]$path) {
  # 交给现有桌面外壳启动，不继承管理面板的提升权限。
  $desktop=(New-Object -ComObject Shell.Application).Windows().FindWindowSW(0,$null,8,[ref]([int]0),1)
  if(!$desktop){throw '无法连接桌面外壳，已取消启动。'}
  $desktop.Document.Application.ShellExecute($path,'',[IO.Path]::GetDirectoryName($path),'open',1)
}

function Start-CheckedApp($row){
  if(!$row){throw '请先选中一个已保存的受管应用。'}
  $hash=(Get-FileHash -LiteralPath $script:ConfigPath).Hash
  $saved=Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
  $apps=@($saved.apps | Where-Object { $_.process -eq $row['进程名'] -and [string]$_.path -eq [string]$row['程序路径'] -and $_.group -eq $row['指定出口'] -and $_.enabled -and $row['启用'] })
  if($apps.Count -ne 1 -or !(Test-ShouldEnforceApp $apps[0]) -or $saved.mode -ne 'KillSwitch' -or !$saved.clashGuard){throw '需要已保存、已启用的受管应用及 KillSwitch 和 Clash 强规则。'}
  $app=$apps[0]
  $path=Resolve-CheckedAppPath $app
  if(!$path){throw '请核实并保存本机 exe 完整路径。'}
  $checks=Get-PanelSnapshot
  $bad=@($checks.Keys | Where-Object {
    if($_ -eq '子进程覆盖'){ $checks[$_] -notin '通过','覆盖待确认' }
    else { $checks[$_] -notin '通过','监控中' }
  })
  if($bad.Count){throw ('启动暂停，未通过或待确认：'+($bad -join '、'))}
  $health=Get-ClashHealth $saved
  $key=if(Test-PathPinnedProcess $app.process){'path:'+$path}else{[IO.Path]::GetFileNameWithoutExtension($path)}
  $node=$health.outletRoutes[$key]
  if(!$health.safe -or !$node -or $node -in 'DIRECT','REJECT','PASS','COMPATIBLE' -or (Test-ClashOutlet $node $health)){throw '应用出口或网络连通性未通过。'}
  if(!(Test-WatchReady $saved) -or !(Test-CheckedAppFirewallRule $path) -or (Get-TripRuleCount) -or (Get-FileHash -LiteralPath $script:ConfigPath).Hash -ne $hash -or (Resolve-CheckedAppPath $app) -ne $path){throw '规则、配置或防火墙状态变化，请重新检查。'}
  $last=Get-ClashHealth $saved
  $finalChecks=Get-PanelSnapshot
  $finalBad=@($finalChecks.Keys | Where-Object {
    if($_ -eq '子进程覆盖'){ $finalChecks[$_] -notin '通过','覆盖待确认' }
    else { $finalChecks[$_] -notin '通过','监控中' }
  })
  if(!$last.safe -or $last.outletRoutes[$key] -ne $node -or $finalBad.Count -or (Resolve-CheckedAppPath $app) -ne $path){throw 'Watch 或出口状态变化。'}
  Invoke-CheckedShellLaunch $path
}

function Get-PanelHistory {
  foreach($file in @("$script:LogPath.1",$script:LogPath)){
    if(!(Test-Path -LiteralPath $file)){continue}
    foreach($line in (Get-Content -LiteralPath $file -Encoding UTF8 -Tail 3000)){
      try {
        $evt=$line|ConvertFrom-Json -ErrorAction Stop
        if($evt.level -in 'route-change','trip','recover','outlet-dual-timeout','outlet-doh-failure'){
          Format-GuardLogLine $line 'all'
        }
      } catch {continue}
    }
  }
}

function Update-PanelTray($sample){
  $rows=Get-PanelHealth $sample.WatchHealth $sample.TripState
  $label=if($sample.WatchHealth -ne '监控中'){$sample.WatchHealth}elseif($rows.Values -contains '异常'){'检查异常'}elseif($rows.Values -contains '待确认'){'待确认'}elseif($rows['子进程覆盖'] -eq '覆盖待确认'){'监控中 · 覆盖待确认'}else{'监控中'}
  if($label -eq $script:trayLabel){return}
  $tray.Text="AgentEgressGuard · $label"
  $tray.Icon=if($label -like '监控中*'){[Drawing.SystemIcons]::Information}else{[Drawing.SystemIcons]::Warning}
  if($script:trayLabel -or $label -notlike '监控中*'){
    $kind=if($label -like '监控中*'){'Info'}else{'Warning'}
    $tray.ShowBalloonTip(4000,'AgentEgressGuard',$label,$kind)
  }
  $script:trayLabel=$label
}
