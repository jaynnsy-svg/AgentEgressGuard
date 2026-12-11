param([switch]$Watch)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Guard.Core.ps1')

if ($Watch) { Start-GuardWatch (Load-Config); exit }

# ---- 需要管理员 ----
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object Security.Principal.WindowsPrincipal($id)
if (-not $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  $vbs = Join-Path $here 'AgentEgressGuard.vbs'
  if (Test-Path $vbs) {
    Start-Process -FilePath 'wscript.exe' -ArgumentList ('"' + $vbs + '"') -Verb RunAs | Out-Null
  } else {
    $arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '"'
    Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -Verb RunAs | Out-Null
  }
  exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

. (Join-Path $here 'Guard.Panel.ps1')
$cfg = Load-Config

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AgentEgressGuard · AI Agent 出口守门与全机进程监测"
        Width="1380" Height="850" MinWidth="1100" MinHeight="720"
        WindowStartupLocation="CenterScreen"
        Foreground="#0E1013"
        FontFamily="Microsoft YaHei UI" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Background>
    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
      <GradientStop Offset="0" Color="#E3E7EE"/>
      <GradientStop Offset="0.52" Color="#EEF1F6"/>
      <GradientStop Offset="1" Color="#DCE1EA"/>
    </LinearGradientBrush>
  </Window.Background>
  <Window.Resources>
    <DropShadowEffect x:Key="CardShadow" BlurRadius="20" ShadowDepth="4" Direction="270" Opacity="0.06" Color="#0E1013"/>
    <DropShadowEffect x:Key="DrawerShadow" BlurRadius="34" ShadowDepth="6" Direction="180" Opacity="0.16" Color="#0E1013"/>
    <LinearGradientBrush x:Key="ModeSurface" StartPoint="0,0" EndPoint="1,1">
      <GradientStop Offset="0" Color="#FFFFFF"/>
      <GradientStop Offset="1" Color="#F9FAFC"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ProxySurface" StartPoint="0,0" EndPoint="1,1">
      <GradientStop Offset="0" Color="#FFFFFF"/>
      <GradientStop Offset="1" Color="#F8FAFC"/>
    </LinearGradientBrush>
    <SolidColorBrush x:Key="RiskQuiet" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="RiskDirect" Color="#FFF7E8"/>
    <SolidColorBrush x:Key="RiskLeak" Color="#FFF1EF"/>

    <!-- 现代细滚动条 -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/>
      <Setter Property="MinWidth" Value="8"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.Thumb>
                  <Thumb>
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Border x:Name="thumbBd" Background="#C4CCD8" CornerRadius="4" Margin="1,2"/>
                        <ControlTemplate.Triggers>
                          <Trigger Property="IsMouseOver" Value="True">
                            <Setter TargetName="thumbBd" Property="Background" Value="#8E97A6"/>
                          </Trigger>
                        </ControlTemplate.Triggers>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="Height" Value="8"/>
          <Setter Property="MinHeight" Value="8"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Grid Background="Transparent">
                  <Track x:Name="PART_Track" IsDirectionReversed="False">
                    <Track.Thumb>
                      <Thumb>
                        <Thumb.Template>
                          <ControlTemplate TargetType="Thumb">
                            <Border x:Name="thumbBd" Background="#C4CCD8" CornerRadius="4" Margin="2,1"/>
                            <ControlTemplate.Triggers>
                              <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="thumbBd" Property="Background" Value="#8E97A6"/>
                              </Trigger>
                            </ControlTemplate.Triggers>
                          </ControlTemplate>
                        </Thumb.Template>
                      </Thumb>
                    </Track.Thumb>
                  </Track>
                </Grid>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style x:Key="PillBtn" TargetType="Button">
      <Setter Property="Background" Value="#F1F3F7"/>
      <Setter Property="Foreground" Value="#14161A"/>
      <Setter Property="BorderBrush" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="11,6"/>
      <Setter Property="Tag" Value="{DynamicResource {x:Static SystemParameters.ClientAreaAnimationKey}}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.86"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.72"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="bd" Property="BorderBrush" Value="#0B0C0E"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="TabPill" TargetType="Button" BasedOn="{StaticResource PillBtn}">
      <Setter Property="Background" Value="#ECFFFFFF"/>
      <Setter Property="Foreground" Value="#3E434D"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Padding" Value="18,8"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
    </Style>

    <Style x:Key="FilterPill" TargetType="Button" BasedOn="{StaticResource PillBtn}">
      <Setter Property="Background" Value="#F1F3F7"/>
      <Setter Property="Foreground" Value="#525866"/>
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="Padding" Value="8,3"/>
    </Style>

    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="#0E1013"/>
      <Setter Property="Background" Value="#F5F7FA"/>
      <Setter Property="BorderBrush" Value="#DDE2EA"/>
      <Setter Property="Padding" Value="8,4"/>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="Foreground" Value="#0E1013"/>
      <Setter Property="Padding" Value="8,6"/>
    </Style>

    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="#F7F8FB"/>
      <Setter Property="Foreground" Value="#525866"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Padding" Value="9,9"/>
      <Setter Property="BorderBrush" Value="#EEF0F5"/>
      <Setter Property="BorderThickness" Value="0,0,0,1"/>
    </Style>
    <Style TargetType="DataGridRow">
      <Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="Foreground" Value="#1C1F26"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Style.Triggers>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="#EEF1F6"/>
          <Setter Property="Foreground" Value="#0E1013"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="Padding" Value="8,6"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridCell">
            <Border Padding="{TemplateBinding Padding}" Background="{TemplateBinding Background}">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="#EEF1F6"/>
          <Setter Property="Foreground" Value="#0E1013"/>
        </Trigger>
      </Style.Triggers>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid x:Name="mainShell" Margin="20,14,20,10">
      <Grid.RowDefinitions>
        <RowDefinition Height="60"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="24"/>
      </Grid.RowDefinitions>

      <!-- 顶部栏 -->
      <Grid Grid.Row="0" Margin="2,0,2,10">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>

        <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
          <Border Width="36" Height="36" Background="#0B0C0E" CornerRadius="10" Margin="0,0,11,0" Effect="{StaticResource CardShadow}">
            <Grid>
              <Path Width="19" Height="20" Stretch="Uniform" Stroke="#FFFFFF" StrokeThickness="1.6" StrokeLineJoin="Round"
                    Data="M12,2 L21,5 L21,11 C21,16 17,20 12,23 C7,20 3,16 3,11 L3,5 Z"/>
              <Path Width="11" Height="11" Stretch="Uniform" Stroke="#D8F528" StrokeThickness="2" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                    Data="M8,15 L16,7 M10,7 L16,7 L16,13"/>
            </Grid>
          </Border>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="AgentEgressGuard" FontSize="16" FontWeight="Bold" Foreground="#0E1013"/>
            <TextBlock Text="出站连接与规则监控" FontSize="11.5" Foreground="#525866"/>
          </StackPanel>
        </StackPanel>

        <StackPanel Grid.Column="1" Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
          <Button x:Name="btnTabOverview" Style="{StaticResource TabPill}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="Bold" Content="守门总览"/>
          <Button x:Name="btnTabApps" Style="{StaticResource TabPill}" Content="受管应用"/>
          <Button x:Name="btnHealth" Style="{StaticResource TabPill}" Content="健康检查"/>
          <Button x:Name="btnTabSupply" Style="{StaticResource TabPill}" Content="文件补给站"/>
          <Button x:Name="btnTabSettings" Style="{StaticResource TabPill}" Content="设置"/>
          <Button x:Name="btnTabLogs" Style="{StaticResource TabPill}" Content="审计日志" Margin="0"/>
        </StackPanel>

        <Border Grid.Column="2" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="14" Padding="13,7" VerticalAlignment="Center" Effect="{StaticResource CardShadow}">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Ellipse x:Name="dotTopProxy" Width="8" Height="8" Fill="#666D7A" Margin="0,0,8,0" VerticalAlignment="Center"/>
            <TextBlock x:Name="txtTopProxy" Text="代理: 检测中" FontSize="11.5" FontWeight="SemiBold" Foreground="#14161A" Margin="0,0,10,0"/>
            <Border Width="1" Height="12" Background="#E4E8F0" Margin="0,0,10,0"/>
            <TextBlock x:Name="txtTopRules" Text="规则: --" FontSize="11.5" Foreground="#525866"/>
          </StackPanel>
        </Border>
      </Grid>

      <!-- Row 1: 顶部 TUN 冲突告警横幅 -->
      <Border x:Name="tunAlertBanner" Grid.Row="1" Visibility="Collapsed" Background="#FFF4DE" BorderBrush="#F2CFA0" BorderThickness="1" CornerRadius="12" Padding="14,8" Margin="0,0,0,10">
        <TextBlock x:Name="txtTunAlertBanner" Text="" FontSize="12" FontWeight="SemiBold" Foreground="#8B4C0A" VerticalAlignment="Center"/>
      </Border>

      <!-- Row 2: 主内容区 -->
      <Grid Grid.Row="2" x:Name="pageContent">
        <Grid.RowDefinitions>
          <RowDefinition x:Name="rowWorkspace" Height="*"/>
          <RowDefinition x:Name="rowHealth" Height="0"/>
          <RowDefinition x:Name="rowSupply" Height="0"/>
          <RowDefinition x:Name="rowSettings" Height="0"/>
          <RowDefinition x:Name="rowLogs" Height="46"/>
        </Grid.RowDefinitions>

        <!-- 三栏工作室主舞台（左 244px | 中 * | 右 292px） -->
        <Grid x:Name="threeColWorkspace" Grid.Row="0" Margin="0,0,0,10">
          <Grid.ColumnDefinitions>
            <ColumnDefinition x:Name="colLeftRail" Width="244"/>
            <ColumnDefinition x:Name="colLeftGap" Width="14"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition x:Name="colRightGap" Width="14"/>
            <ColumnDefinition x:Name="colRightRail" Width="292"/>
          </Grid.ColumnDefinitions>

          <!-- ===== 左栏：紧凑合体「守门模式 + 指标」卡 + 底部「守门控制」卡 ===== -->
          <Grid x:Name="leftRail" Grid.Column="0">
            <Grid.RowDefinitions>
              <RowDefinition Height="*"/>
              <RowDefinition Height="12"/>
              <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- 左上合体卡：模式 + 关键指标（无冗余大留白） -->
            <Border Grid.Row="0" Background="{StaticResource ModeSurface}" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="20" Padding="18,16" Effect="{StaticResource CardShadow}">
              <Grid>
                <Grid.RowDefinitions>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="*"/>
                  <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <DockPanel Grid.Row="0">
                  <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                    <Ellipse x:Name="dotHeroOn" Width="8" Height="8" Fill="#666D7A" Margin="0,0,5,0"/>
                    <TextBlock x:Name="txtHeroOn" Text="检测中" FontSize="11.5" FontWeight="SemiBold" Foreground="#525866"/>
                  </StackPanel>
                  <TextBlock Text="守门模式" FontSize="11.5" FontWeight="SemiBold" Foreground="#525866"/>
                </DockPanel>

                <StackPanel Grid.Row="1" Margin="0,8,0,0">
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock x:Name="txtHeroMode" Text="KillSwitch" FontFamily="Segoe UI, Microsoft YaHei UI" FontSize="30" FontWeight="Light" Foreground="#0E1013"/>
                    <Border x:Name="badgeModePending" Visibility="Collapsed" Background="#FFF4DE" BorderBrush="#F2CFA0" BorderThickness="1" CornerRadius="7" Padding="6,2" Margin="8,4,0,0" VerticalAlignment="Center">
                      <TextBlock Text="待应用" FontSize="10.5" FontWeight="SemiBold" Foreground="#8B4C0A"/>
                    </Border>
                  </StackPanel>
                  <TextBlock x:Name="txtHeroWatch" Text="检测中" FontSize="11.5" Foreground="#525866" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>

                <StackPanel Grid.Row="2" Margin="0,16,0,0">
                  <TextBlock x:Name="txtHeroManagedCount" Text="-- 个受管进程" FontSize="14.5" FontWeight="Bold" Foreground="#0E1013"/>
                  <TextBlock x:Name="txtHeroExitPin" Text="出口代理 · 端口 7897" FontFamily="Consolas, Microsoft YaHei UI" FontSize="11.5" Foreground="#525866" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>

                <!-- 底部双指标内嵌区：仅代理进程 + 防火墙规则 -->
                <Border Grid.Row="4" BorderBrush="#EEF0F5" BorderThickness="0,1,0,0" Padding="0,14,0,0" Margin="0,14,0,0">
                  <UniformGrid Columns="2">
                    <StackPanel Margin="0,0,8,0">
                      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <Ellipse x:Name="dotProxySafe" Width="7" Height="7" Fill="#666D7A" Margin="0,0,5,0"/>
                        <TextBlock Text="仅代理进程" FontSize="11" Foreground="#525866"/>
                      </StackPanel>
                      <StackPanel Orientation="Horizontal" Margin="0,5,0,0">
                        <TextBlock x:Name="txtHeroSafe" Text="—" FontFamily="Segoe UI" FontSize="26" FontWeight="Bold" Foreground="#0E1013"/>
                        <TextBlock Text="个" FontSize="11.5" Foreground="#525866" VerticalAlignment="Bottom" Margin="4,0,0,4"/>
                      </StackPanel>
                    </StackPanel>
                    <Border BorderBrush="#EEF0F5" BorderThickness="1,0,0,0" Padding="12,0,0,0">
                      <StackPanel>
                        <TextBlock Text="防火墙规则" FontSize="11" Foreground="#525866"/>
                        <StackPanel Orientation="Horizontal" Margin="0,5,0,0">
                          <TextBlock x:Name="txtHeroRuleNum" Text="—" FontFamily="Segoe UI" FontSize="26" FontWeight="Bold" Foreground="#0E1013"/>
                          <TextBlock Text="条" FontSize="11.5" Foreground="#525866" VerticalAlignment="Bottom" Margin="4,0,0,4"/>
                        </StackPanel>
                      </StackPanel>
                    </Border>
                  </UniformGrid>
                </Border>
              </Grid>
            </Border>

            <!-- 左下：守门控制主卡（释放右栏空间给进程列表） -->
            <Border Grid.Row="2" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="18" Padding="16,14" Effect="{StaticResource CardShadow}">
              <StackPanel>
                <DockPanel Margin="0,0,0,4">
                  <Ellipse x:Name="dotCtrlWatch" DockPanel.Dock="Right" Width="8" Height="8" Fill="#666D7A" VerticalAlignment="Center"/>
                  <TextBlock Text="守门控制" FontSize="13.5" FontWeight="Bold" Foreground="#0E1013"/>
                </DockPanel>
                <CheckBox x:Name="chkWatchLogon" Content="登录自启 · 每分钟恢复检查" Foreground="#525866" FontSize="11.5" Margin="0,2,0,10" ToolTip="控制登录启动和每分钟恢复检查，不停止当前 Watch。"/>
                <Button x:Name="btnApply" Style="{StaticResource PillBtn}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="Bold" FontSize="12.5" Content="应用规则" Padding="12,10" Margin="0,0,0,8"/>
                <UniformGrid Columns="3">
                  <Button x:Name="btnWatch" Style="{StaticResource PillBtn}" Content="启动监视" Padding="4,6" Margin="0,0,3,0"/>
                  <Button x:Name="btnStop" Style="{StaticResource PillBtn}" Content="停止监视" Padding="4,6" Margin="2,0,2,0"/>
                  <Button x:Name="btnClear" Style="{StaticResource PillBtn}" Background="#FFF0EE" Foreground="#A22735" Content="解除规则" Padding="4,6" Margin="3,0,0,0"/>
                </UniformGrid>
              </StackPanel>
            </Border>
          </Grid>

          <!-- ===== 中栏：全高受管应用主舞台卡（无重复底部规格条） ===== -->
          <Grid Grid.Column="2">
            <Grid.RowDefinitions>
              <RowDefinition x:Name="rowAppsKpi" Height="0"/>
              <RowDefinition x:Name="rowApps" Height="*"/>
            </Grid.RowDefinitions>

            <!-- 受管应用独立页顶部 4 枚 KPI 摘要胶囊 -->
            <Grid x:Name="appsKpiStrip" Grid.Row="0" Visibility="Collapsed" Margin="0,0,0,12">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="12"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="12"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="12"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Border Grid.Column="0" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="16" Padding="14,11" Effect="{StaticResource CardShadow}">
                <StackPanel>
                  <TextBlock Text="受管应用总数" FontSize="11.5" Foreground="#525866"/>
                  <TextBlock x:Name="txtKpiTotalApps" Text="-- 个" FontSize="18" FontWeight="Bold" Foreground="#0E1013" Margin="0,3,0,0"/>
                </StackPanel>
              </Border>
              <Border Grid.Column="2" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="16" Padding="14,11" Effect="{StaticResource CardShadow}">
                <StackPanel>
                  <TextBlock Text="仅代理安全" FontSize="11.5" Foreground="#525866"/>
                  <TextBlock x:Name="txtKpiSafeApps" Text="-- 个" FontSize="18" FontWeight="Bold" Foreground="#176748" Margin="0,3,0,0"/>
                </StackPanel>
              </Border>
              <Border Grid.Column="4" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="16" Padding="14,11" Effect="{StaticResource CardShadow}">
                <StackPanel>
                  <TextBlock Text="当前守门模式" FontSize="11.5" Foreground="#525866"/>
                  <TextBlock x:Name="txtKpiMode" Text="KillSwitch" FontSize="18" FontWeight="Bold" Foreground="#0E1013" Margin="0,3,0,0"/>
                </StackPanel>
              </Border>
              <Border Grid.Column="6" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="16" Padding="14,11" Effect="{StaticResource CardShadow}">
                <StackPanel>
                  <TextBlock Text="防火墙规则" FontSize="11.5" Foreground="#525866"/>
                  <TextBlock x:Name="txtKpiRules" Text="-- 条" FontSize="18" FontWeight="Bold" Foreground="#0E1013" Margin="0,3,0,0"/>
                </StackPanel>
              </Border>
            </Grid>

            <!-- 中央主舞台白卡 -->
            <Border x:Name="cardApps" Grid.Row="1" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="22" Padding="18,16" Effect="{StaticResource CardShadow}">
              <Grid>
                <Grid.RowDefinitions>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="*"/>
                  <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <StackPanel Grid.Row="0" Margin="0,0,0,10">
                  <DockPanel>
                    <Button DockPanel.Dock="Right" x:Name="btnSave" Style="{StaticResource PillBtn}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="SemiBold" Content="保存清单 (Ctrl+S)" Padding="14,7"/>
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                      <TextBlock Text="受管应用" FontSize="18" FontWeight="Bold" Foreground="#0E1013" VerticalAlignment="Center"/>
                      <TextBlock Text=" · 点击行展开路径与备注" FontSize="11.5" Foreground="#525866" VerticalAlignment="Center" Margin="6,2,0,0"/>
                    </StackPanel>
                  </DockPanel>
                  <WrapPanel Margin="0,10,0,0">
                    <TextBlock Text="目标出口" Foreground="#525866" FontSize="11.5" VerticalAlignment="Center" Margin="0,0,6,5"/>
                    <ComboBox x:Name="cboAppExit" Width="178" Margin="0,0,6,5" ToolTip="选择软件专属出口 IP / 节点"/>
                    <Button x:Name="btnSetExit" Style="{StaticResource PillBtn}" Content="应用出口" Margin="0,0,6,5"/>
                    <Button x:Name="btnAdd" Style="{StaticResource PillBtn}" Content="添加应用" Margin="0,0,5,5"/>
                    <Button x:Name="btnDel" Style="{StaticResource PillBtn}" Content="删除" Margin="0,0,5,5"/>
                    <Button x:Name="btnScan" Style="{StaticResource PillBtn}" Content="扫描已安装" Margin="0,0,5,5"/>
                    <Button x:Name="btnLaunch" Style="{StaticResource PillBtn}" Content="受保护启动" Margin="0,0,5,5"/>
                    <Button x:Name="btnPick" Style="{StaticResource PillBtn}" Content="浏览 exe" Margin="0,0,5,5"/>
                    <Button x:Name="btnHistory" Style="{StaticResource PillBtn}" Content="出口时间线" Margin="0,0,5,5"/>
                    <Button x:Name="btnReport" Style="{StaticResource PillBtn}" Content="脱敏报告" Margin="0,0,5,5"/>
                    <Button x:Name="btnOpenLog" Style="{StaticResource PillBtn}" Content="日志"/>
                  </WrapPanel>
                </StackPanel>

                <!-- 表格撑满卡片（HorizontalScrollBarVisibility="Disabled" 使星号列宽生效）+ 彩色状态胶囊 -->
                <DataGrid x:Name="gridApps" Grid.Row="1" AutoGenerateColumns="False" CanUserAddRows="False" CanUserDeleteRows="False"
                          HeadersVisibility="Column" AlternationCount="2" AlternatingRowBackground="#FAFBFD" GridLinesVisibility="Horizontal" HorizontalGridLinesBrush="#F0F2F6"
                          Background="#FFFFFF" BorderThickness="0" RowHeight="38" RowDetailsVisibilityMode="VisibleWhenSelected"
                          ColumnWidth="*" HorizontalAlignment="Stretch" ScrollViewer.HorizontalScrollBarVisibility="Auto">
                  <DataGrid.Resources>
                    <SolidColorBrush x:Key="{x:Static SystemColors.HighlightBrushKey}" Color="#EEF1F6"/>
                    <SolidColorBrush x:Key="{x:Static SystemColors.HighlightTextBrushKey}" Color="#0E1013"/>
                    <SolidColorBrush x:Key="{x:Static SystemColors.InactiveSelectionHighlightBrushKey}" Color="#F3F5F9"/>
                    <SolidColorBrush x:Key="{x:Static SystemColors.InactiveSelectionHighlightTextBrushKey}" Color="#0E1013"/>
                  </DataGrid.Resources>
                  <DataGrid.RowDetailsTemplate>
                    <DataTemplate>
                      <Border Background="#F6F8FB" BorderBrush="#E8ECF2" BorderThickness="0,1,0,1" Padding="42,8,12,8">
                        <Grid>
                          <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="2*"/>
                            <ColumnDefinition Width="12"/>
                            <ColumnDefinition Width="1*"/>
                          </Grid.ColumnDefinitions>
                          <DockPanel Grid.Column="0">
                            <TextBlock DockPanel.Dock="Left" Text="路径:" FontSize="11.5" Foreground="#525866" VerticalAlignment="Center" Margin="0,0,6,0"/>
                            <TextBox Text="{Binding 程序路径, UpdateSourceTrigger=PropertyChanged}" FontFamily="Consolas" FontSize="11.5" Foreground="#14161A" Background="#FFFFFF" BorderBrush="#DDE2EA" Padding="6,3"/>
                          </DockPanel>
                          <DockPanel Grid.Column="2">
                            <TextBlock DockPanel.Dock="Left" Text="备注:" FontSize="11.5" Foreground="#525866" VerticalAlignment="Center" Margin="0,0,6,0"/>
                            <TextBox Text="{Binding 备注, UpdateSourceTrigger=PropertyChanged}" FontSize="11.5" Foreground="#14161A" Background="#FFFFFF" BorderBrush="#DDE2EA" Padding="6,3"/>
                          </DockPanel>
                        </Grid>
                      </Border>
                    </DataTemplate>
                  </DataGrid.RowDetailsTemplate>
                  <DataGrid.Columns>
                    <DataGridCheckBoxColumn Header="启用" Binding="{Binding 启用, UpdateSourceTrigger=PropertyChanged}" Width="42"/>
                    <DataGridTextColumn Header="名称" Binding="{Binding 名称, UpdateSourceTrigger=PropertyChanged}" Width="0.9*" MinWidth="85"/>
                    <DataGridTextColumn Header="进程名" Binding="{Binding 进程名, UpdateSourceTrigger=PropertyChanged}" Width="1.15*" MinWidth="115"/>
                    <DataGridTextColumn Header="指定出口" Binding="{Binding 指定出口, UpdateSourceTrigger=PropertyChanged}" Width="1.0*" MinWidth="96"/>
                    <DataGridTemplateColumn Header="实时状态" IsReadOnly="True" Width="1.25*" MinWidth="118">
                      <DataGridTemplateColumn.CellTemplate>
                        <DataTemplate>
                          <Border HorizontalAlignment="Left" CornerRadius="7" Padding="7,2.5">
                            <Border.Style>
                              <Style TargetType="Border">
                                <Setter Property="Background" Value="#F1F3F7"/>
                                <Style.Triggers>
                                  <DataTrigger Binding="{Binding 状态级别}" Value="ok">
                                    <Setter Property="Background" Value="#E3F5EB"/>
                                  </DataTrigger>
                                  <DataTrigger Binding="{Binding 状态级别}" Value="tun">
                                    <Setter Property="Background" Value="#DFEDFB"/>
                                  </DataTrigger>
                                  <DataTrigger Binding="{Binding 状态级别}" Value="warn">
                                    <Setter Property="Background" Value="#FFEDD9"/>
                                  </DataTrigger>
                                  <DataTrigger Binding="{Binding 状态级别}" Value="bad">
                                    <Setter Property="Background" Value="#FCE4E7"/>
                                  </DataTrigger>
                                </Style.Triggers>
                              </Style>
                            </Border.Style>
                            <TextBlock Text="{Binding 实时状态}" FontSize="11" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" ToolTip="{Binding 实时状态}">
                              <TextBlock.Style>
                                <Style TargetType="TextBlock">
                                  <Setter Property="Foreground" Value="#525866"/>
                                  <Style.Triggers>
                                    <DataTrigger Binding="{Binding 状态级别}" Value="ok">
                                      <Setter Property="Foreground" Value="#176748"/>
                                    </DataTrigger>
                                    <DataTrigger Binding="{Binding 状态级别}" Value="tun">
                                      <Setter Property="Foreground" Value="#255688"/>
                                    </DataTrigger>
                                    <DataTrigger Binding="{Binding 状态级别}" Value="warn">
                                      <Setter Property="Foreground" Value="#794012"/>
                                    </DataTrigger>
                                    <DataTrigger Binding="{Binding 状态级别}" Value="bad">
                                      <Setter Property="Foreground" Value="#992A3B"/>
                                    </DataTrigger>
                                  </Style.Triggers>
                                </Style>
                              </TextBlock.Style>
                            </TextBlock>
                          </Border>
                        </DataTemplate>
                      </DataGridTemplateColumn.CellTemplate>
                    </DataGridTemplateColumn>
                    <DataGridTextColumn Header="当前出口 IP" Binding="{Binding 当前出口IP}" IsReadOnly="True" Width="1.45*" MinWidth="140">
                      <DataGridTextColumn.ElementStyle>
                        <Style TargetType="TextBlock">
                          <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                          <Setter Property="ToolTip" Value="{Binding 当前出口IP}"/>
                        </Style>
                      </DataGridTextColumn.ElementStyle>
                    </DataGridTextColumn>
                  </DataGrid.Columns>
                </DataGrid>

                <!-- 底部折叠策略栏 -->
                <Border x:Name="cardPolicy" Grid.Row="2" BorderBrush="#EEF1F6" BorderThickness="0,1,0,0" Padding="0,9,0,0" Margin="0,8,0,0">
                  <Expander x:Name="policyDisclosure" Header="策略设置与诊断 · Clash Rule + Windows Firewall" IsExpanded="False" Foreground="#525866" FontSize="11.5" FontWeight="SemiBold">
                    <WrapPanel Margin="2,8,0,2" Orientation="Horizontal" VerticalAlignment="Center">
                      <StackPanel Orientation="Horizontal" Margin="0,2,0,2">
                        <TextBlock Text="模式" Foreground="#525866" FontWeight="Normal" VerticalAlignment="Center" Margin="0,0,5,0"/>
                        <ComboBox x:Name="cboMode" Width="180" Margin="0,0,10,0">
                          <ComboBoxItem Content="KillSwitch (三层闭环熔断)"/>
                          <ComboBoxItem Content="Guard (落CN即断)"/>
                          <ComboBoxItem Content="Lock  (仅允许代理)"/>
                        </ComboBox>
                      </StackPanel>
                      <StackPanel Orientation="Horizontal" Margin="0,2,0,2">
                        <TextBlock Text="端口" Foreground="#525866" FontWeight="Normal" VerticalAlignment="Center" Margin="0,0,5,0"/>
                        <TextBox x:Name="txtPort" Width="52" Background="#F5F7FA" Foreground="#0E1013" BorderBrush="#DDE2EA" Padding="5,3" Margin="0,0,10,0"/>
                      </StackPanel>
                      <StackPanel Orientation="Horizontal" Margin="0,2,0,2">
                        <TextBlock Text="间隔(ms)" Foreground="#525866" FontWeight="Normal" VerticalAlignment="Center" Margin="0,0,5,0"/>
                        <TextBox x:Name="txtInterval" Width="52" Background="#F5F7FA" Foreground="#0E1013" BorderBrush="#DDE2EA" Padding="5,3" Margin="0,0,10,0"/>
                      </StackPanel>
                      <CheckBox x:Name="chkKill" Content="命中CN杀进程" Foreground="#14161A" FontWeight="Normal" VerticalAlignment="Center" Margin="0,0,10,0"/>
                      <StackPanel Orientation="Horizontal" Margin="0,2,0,2">
                        <TextBlock Text="地区" Foreground="#525866" FontWeight="Normal" VerticalAlignment="Center" Margin="0,0,5,0"/>
                        <ComboBox x:Name="cboRegion" Width="86" Margin="0,0,6,0">
                          <ComboBoxItem Content="美国"/>
                          <ComboBoxItem Content="日本"/>
                          <ComboBoxItem Content="新加坡"/>
                          <ComboBoxItem Content="美国+日本"/>
                          <ComboBoxItem Content="不过滤"/>
                        </ComboBox>
                        <Button x:Name="btnRegionApply" Style="{StaticResource PillBtn}" Content="套用候选" Margin="0,0,5,0"/>
                      </StackPanel>
                      <StackPanel Orientation="Horizontal" Margin="0,2,0,2">
                        <Button x:Name="btnClashOn" Style="{StaticResource PillBtn}" Content="写入 Clash 强规则" Margin="0,0,5,0"/>
                        <Button x:Name="btnClashOff" Style="{StaticResource PillBtn}" Content="移除 Clash 强规则" Margin="0,0,5,0"/>
                        <Button x:Name="btnCheck" Style="{StaticResource PillBtn}" Content="网络自检" Margin="0,0,5,0"/>
                        <Button x:Name="btnAudit" Style="{StaticResource PillBtn}" Content="审计并清除" Margin="0,0,5,0"/>
                        <Button x:Name="btnDiag" Style="{StaticResource PillBtn}" Content="异常检测"/>
                      </StackPanel>
                    </WrapPanel>
                  </Expander>
                </Border>
              </Grid>
            </Border>
          </Grid>

          <!-- ===== 右栏：顶部风险卡 + 全高实时联网进程列表 ===== -->
          <Grid x:Name="rightRail" Grid.Column="4">
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/>
              <RowDefinition Height="12"/>
              <RowDefinition Height="*"/>
            </Grid.RowDefinitions>

            <!-- 右上：出口风险卡（内嵌 TUN 简况，无重复卡） -->
            <Border x:Name="riskCard" Grid.Row="0" Background="{StaticResource RiskQuiet}" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="18" Padding="16,13" Effect="{StaticResource CardShadow}">
              <Grid>
                <Grid.RowDefinitions>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <DockPanel Grid.Row="0">
                  <Button x:Name="btnRiskDetails" DockPanel.Dock="Right" Style="{StaticResource FilterPill}" Background="Transparent" Foreground="#14161A" FontWeight="SemiBold" Content="详情 ›" Padding="4,1" AutomationProperties.Name="查看出口状态详情"/>
                  <TextBlock Text="出口风险" FontSize="11.5" Foreground="#525866" VerticalAlignment="Center"/>
                </DockPanel>
                <StackPanel Grid.Row="1" Orientation="Horizontal" Margin="0,6,0,0" VerticalAlignment="Center">
                  <Ellipse x:Name="dotRisk" Width="8" Height="8" Fill="#666D7A" Margin="0,0,7,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="txtHeroRisk" Text="待确认" FontSize="15.5" FontWeight="Bold" Foreground="#0E1013" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
                <TextBlock x:Name="txtHeroTun" Grid.Row="2" Text="等待首次采样" FontSize="11" Foreground="#525866" Margin="0,5,0,0" TextTrimming="CharacterEllipsis"/>
              </Grid>
            </Border>

            <!-- 右下：全高实时联网进程列表（可同时看 9-10 个进程 + 底部双快捷操作） -->
            <Border Grid.Row="2" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="18" Padding="14,13" Effect="{StaticResource CardShadow}">
              <Grid>
                <Grid.RowDefinitions>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="*"/>
                  <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <DockPanel Grid.Row="0" Margin="0,0,0,8">
                  <TextBlock x:Name="txtGlobalCount" DockPanel.Dock="Right" Text="0 个联网" FontSize="11.5" FontWeight="Bold" Foreground="#0E1013" VerticalAlignment="Center"/>
                  <TextBlock Text="实时联网进程" FontSize="12" FontWeight="Bold" Foreground="#0E1013" VerticalAlignment="Center"/>
                </DockPanel>

                <Border Grid.Row="1" Background="#F4F6F9" BorderBrush="#E8ECF2" BorderThickness="1" CornerRadius="9" Padding="8,4" Margin="0,0,0,7">
                  <Grid>
                    <TextBox x:Name="txtProcSearch" Background="Transparent" BorderThickness="0" Foreground="#0E1013" CaretBrush="#0E1013" FontSize="11.5"/>
                    <TextBlock x:Name="txtSearchHint" Text="搜索进程名或 IP" Foreground="#666D7A" FontSize="11.5" IsHitTestVisible="False" VerticalAlignment="Center"/>
                  </Grid>
                </Border>

                <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,0,0,7">
                  <Button x:Name="btnFltAll" Style="{StaticResource FilterPill}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="Bold" Content="全部" Margin="0,0,4,0"/>
                  <Button x:Name="btnFltCn" Style="{StaticResource FilterPill}" Content="CN" Margin="0,0,4,0"/>
                  <Button x:Name="btnFltDir" Style="{StaticResource FilterPill}" Content="海外" Margin="0,0,4,0"/>
                  <Button x:Name="btnFltProxy" Style="{StaticResource FilterPill}" Content="代理/TUN"/>
                </StackPanel>

                <ListBox x:Name="lstGlobalProcs" Grid.Row="3" Background="Transparent" BorderThickness="0"
                         ScrollViewer.HorizontalScrollBarVisibility="Disabled" VirtualizingPanel.IsVirtualizing="True">
                  <ListBox.ItemContainerStyle>
                    <Style TargetType="ListBoxItem">
                      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                      <Setter Property="Padding" Value="0"/>
                      <Setter Property="Margin" Value="0,0,0,5"/>
                      <Setter Property="Background" Value="Transparent"/>
                      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
                      <Setter Property="Template">
                        <Setter.Value>
                          <ControlTemplate TargetType="ListBoxItem">
                            <Border x:Name="itemBd" Background="#F8F9FB" BorderBrush="#EFF1F6" BorderThickness="1" CornerRadius="9" Padding="8,6">
                              <ContentPresenter/>
                            </Border>
                            <ControlTemplate.Triggers>
                              <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="itemBd" Property="Background" Value="#FFFFFF"/>
                                <Setter TargetName="itemBd" Property="BorderBrush" Value="#0B0C0E"/>
                              </Trigger>
                            </ControlTemplate.Triggers>
                          </ControlTemplate>
                        </Setter.Value>
                      </Setter>
                    </Style>
                  </ListBox.ItemContainerStyle>
                  <ListBox.ItemTemplate>
                    <DataTemplate>
                      <Grid>
                        <Grid.RowDefinitions>
                          <RowDefinition Height="Auto"/>
                          <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>
                        <Grid Grid.Row="0">
                          <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                          <DockPanel VerticalAlignment="Center">
                            <TextBlock DockPanel.Dock="Right" Text="{Binding ManagedBadge}" FontSize="10" FontWeight="SemiBold" Foreground="#0B0C0E"/>
                            <TextBlock Text="{Binding ProcessName}" FontWeight="SemiBold" FontSize="11.5" Foreground="#0E1013" TextTrimming="CharacterEllipsis" ToolTip="{Binding ProcessName}"/>
                          </DockPanel>
                          <Button Grid.Column="1" VerticalAlignment="Center" Margin="4,0,0,0" Background="{Binding BadgeBg}" Foreground="{Binding BadgeFg}"
                                  BorderThickness="0" Padding="6,1.5" Cursor="Hand" Tag="{Binding ProcessName}"
                                  ToolTip="点击设为 CN 直连">
                            <Button.Template>
                              <ControlTemplate TargetType="Button">
                                <Border Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                                  <TextBlock Text="{Binding BadgeText}" FontSize="10" FontWeight="SemiBold" Foreground="{TemplateBinding Foreground}"/>
                                </Border>
                              </ControlTemplate>
                            </Button.Template>
                          </Button>
                        </Grid>
                        <TextBlock Grid.Row="1" Text="{Binding EndpointSummary}" ToolTip="{Binding EndpointSummary}" FontFamily="Consolas" FontSize="10.5" Foreground="#525866" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                      </Grid>
                    </DataTemplate>
                  </ListBox.ItemTemplate>
                </ListBox>
                <TextBlock x:Name="txtGlobalEmpty" Grid.Row="3" Text="等待采样" Foreground="#525866" FontSize="11.5" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>

                <Grid Grid.Row="4" Margin="0,8,0,0">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="8"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <Button x:Name="btnAddFromMonitor" Grid.Column="0" Style="{StaticResource PillBtn}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="SemiBold" Content="加入受管" Padding="8,7"/>
                  <Button x:Name="btnSetCnFromMonitor" Grid.Column="2" Style="{StaticResource PillBtn}" Background="#F3F5F8" BorderBrush="#DCE1EA" BorderThickness="1" Foreground="#0E1013" FontWeight="SemiBold" Content="一键 CN 直连" Padding="8,7" ToolTip="将选中软件设为【CN 直连】，绕过 TUN 防止国内软件卡顿"/>
                </Grid>
              </Grid>
            </Border>
          </Grid>
        </Grid>

        <!-- 内嵌健康检查页 -->
        <Grid x:Name="cardHealth" Grid.Row="1" Visibility="Collapsed" Margin="0,0,0,10">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="268"/>
            <ColumnDefinition Width="14"/>
            <ColumnDefinition Width="*"/>
          </Grid.ColumnDefinitions>

          <Border Grid.Column="0" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="20" Padding="20" Effect="{StaticResource CardShadow}">
            <Grid>
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
              </Grid.RowDefinitions>
              <StackPanel Grid.Row="0">
                <TextBlock Text="实时诊断" FontSize="11.5" FontWeight="SemiBold" Foreground="#525866"/>
                <TextBlock Text="系统健康" FontSize="28" FontWeight="Light" Foreground="#0E1013" Margin="0,6,0,4"/>
                <TextBlock x:Name="txtHealthScore" Text="等待采样..." FontSize="14" FontWeight="Bold" Foreground="#0E1013"/>
                <TextBlock x:Name="txtHealthTime" Text="上次检查: --" FontSize="11.5" Foreground="#525866" Margin="0,4,0,0"/>
              </StackPanel>
              <StackPanel Grid.Row="2">
                <Button x:Name="btnHealthRefresh" Style="{StaticResource PillBtn}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="Bold" Content="重新全面体检" Padding="12,10" Margin="0,0,0,8"/>
                <Button x:Name="btnHealthNetCheck" Style="{StaticResource PillBtn}" Content="网络自检" Padding="12,8" Margin="0,0,0,6"/>
                <Button x:Name="btnHealthAudit" Style="{StaticResource PillBtn}" Content="审计并清除" Padding="12,8" Margin="0,0,0,6"/>
                <Button x:Name="btnHealthDiag" Style="{StaticResource PillBtn}" Content="异常检测" Padding="12,8"/>
              </StackPanel>
            </Grid>
          </Border>

          <ScrollViewer Grid.Column="2" VerticalScrollBarVisibility="Auto">
            <ItemsControl x:Name="lstHealthChecks">
              <ItemsControl.ItemsPanel>
                <ItemsPanelTemplate><UniformGrid Columns="2"/></ItemsPanelTemplate>
              </ItemsControl.ItemsPanel>
              <ItemsControl.ItemTemplate>
                <DataTemplate>
                  <Border Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="18" Padding="16,14" Margin="0,0,10,10" Effect="{StaticResource CardShadow}">
                    <Grid>
                      <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                      </Grid.RowDefinitions>
                      <DockPanel Grid.Row="0">
                        <Border DockPanel.Dock="Right" Background="{Binding StatusBg}" CornerRadius="9" Padding="9,3" VerticalAlignment="Center">
                          <StackPanel Orientation="Horizontal">
                            <Ellipse Width="6" Height="6" Fill="{Binding DotColor}" Margin="0,0,5,0" VerticalAlignment="Center"/>
                            <TextBlock Text="{Binding StatusText}" FontSize="11" FontWeight="SemiBold" Foreground="{Binding StatusFg}"/>
                          </StackPanel>
                        </Border>
                        <TextBlock Text="{Binding Title}" FontSize="14" FontWeight="Bold" Foreground="#0E1013" VerticalAlignment="Center"/>
                      </DockPanel>
                      <TextBlock Grid.Row="1" Text="{Binding SubText}" FontFamily="Consolas, Microsoft YaHei UI" FontSize="11.5" Foreground="#525866" Margin="0,8,0,0"/>
                    </Grid>
                  </Border>
                </DataTemplate>
              </ItemsControl.ItemTemplate>
            </ItemsControl>
          </ScrollViewer>
        </Grid>

        <!-- 文件补给站独立视图 -->
        <Grid x:Name="cardSupply" Grid.Row="2" Visibility="Collapsed" Margin="0,0,0,10">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
          </Grid.RowDefinitions>
          <Border Grid.Row="0" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="18" Padding="20,16" Margin="0,0,0,12" Effect="{StaticResource CardShadow}">
            <DockPanel>
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="btnSupplyScan" Style="{StaticResource PillBtn}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="SemiBold" Content="一键扫描 AI 软件" Margin="0,0,8,0"/>
                <Button x:Name="btnSupplyRefresh" Style="{StaticResource PillBtn}" Content="刷新检测"/>
              </StackPanel>
              <StackPanel>
                <TextBlock Text="文件补给站" FontSize="18" FontWeight="Bold" Foreground="#0E1013"/>
                <TextBlock x:Name="txtSupplySummary" Text="代理底座、AI 客户端与离线数据一键检测与直达" FontSize="12" Foreground="#525866" Margin="0,3,0,0"/>
              </StackPanel>
            </DockPanel>
          </Border>
          <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
            <ItemsControl x:Name="lstSupplyCards">
              <ItemsControl.ItemsPanel>
                <ItemsPanelTemplate><UniformGrid Columns="3"/></ItemsPanelTemplate>
              </ItemsControl.ItemsPanel>
              <ItemsControl.ItemTemplate>
                <DataTemplate>
                  <Border Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="18" Padding="16,14" Margin="0,0,10,10" Effect="{StaticResource CardShadow}">
                    <Grid>
                      <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                      </Grid.RowDefinitions>
                      <DockPanel Grid.Row="0">
                        <Border DockPanel.Dock="Right" Background="{Binding BadgeBg}" CornerRadius="9" Padding="8,3" VerticalAlignment="Center">
                          <TextBlock Text="{Binding BadgeText}" FontSize="11" FontWeight="SemiBold" Foreground="{Binding BadgeFg}"/>
                        </Border>
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                          <Border Background="#F2F4F8" CornerRadius="7" Padding="6,2" Margin="0,0,7,0">
                            <TextBlock Text="{Binding Category}" FontSize="10.5" FontWeight="SemiBold" Foreground="#525866"/>
                          </Border>
                          <TextBlock Text="{Binding Title}" FontSize="14" FontWeight="Bold" Foreground="#0E1013" VerticalAlignment="Center"/>
                        </StackPanel>
                      </DockPanel>
                      <StackPanel Grid.Row="1" Margin="0,10,0,12">
                        <TextBlock Text="{Binding Desc}" FontSize="11.5" Foreground="#525866" TextWrapping="Wrap"/>
                        <TextBlock Text="{Binding SubPath}" FontFamily="Consolas, Microsoft YaHei UI" FontSize="10.5" Foreground="#666D7A" TextTrimming="CharacterEllipsis" Margin="0,6,0,0"/>
                      </StackPanel>
                      <DockPanel Grid.Row="2">
                        <Button DockPanel.Dock="Right" Style="{StaticResource PillBtn}" Background="{Binding BtnBg}" Foreground="{Binding BtnFg}" FontWeight="SemiBold" Content="{Binding ActionText}" Tag="{Binding ActionTag}" Padding="12,6"/>
                        <TextBlock Text="{Binding SourceNote}" FontSize="11" Foreground="#666D7A" VerticalAlignment="Center"/>
                      </DockPanel>
                    </Grid>
                  </Border>
                </DataTemplate>
              </ItemsControl.ItemTemplate>
            </ItemsControl>
          </ScrollViewer>
        </Grid>

        <!-- 设置独立视图 -->
        <Grid x:Name="cardSettings" Grid.Row="3" Visibility="Collapsed" Margin="0,0,0,10">
          <Border Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="20" Padding="24,20" Effect="{StaticResource CardShadow}">
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <StackPanel MaxWidth="680" HorizontalAlignment="Left">
                <TextBlock Text="守护与系统设置" FontSize="18" FontWeight="Bold" Foreground="#0E1013"/>
                <TextBlock Text="配置默认守门模式、代理端口、Clash 守护与新机 AI 软件扫描" FontSize="12" Foreground="#525866" Margin="0,4,0,16"/>

                <Grid Margin="0,0,0,12">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="160"/>
                    <ColumnDefinition Width="220"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="默认守门模式" FontSize="12.5" FontWeight="SemiBold" Foreground="#14161A" VerticalAlignment="Center"/>
                  <ComboBox x:Name="cboSetMode" Grid.Column="1" SelectedIndex="0">
                    <ComboBoxItem Content="KillSwitch（推荐闭环）"/>
                    <ComboBoxItem Content="Guard（仅监测）"/>
                    <ComboBoxItem Content="Lock（纯代理硬锁）"/>
                  </ComboBox>
                </Grid>

                <Grid Margin="0,0,0,12">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="160"/>
                    <ColumnDefinition Width="220"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="Clash 出口地区偏好" FontSize="12.5" FontWeight="SemiBold" Foreground="#14161A" VerticalAlignment="Center"/>
                  <ComboBox x:Name="cboSetRegion" Grid.Column="1" SelectedIndex="0">
                    <ComboBoxItem Content="美国 (us)"/>
                    <ComboBoxItem Content="日本 (jp)"/>
                    <ComboBoxItem Content="新加坡 (sg)"/>
                    <ComboBoxItem Content="美日 (us_jp)"/>
                    <ComboBoxItem Content="全部 (all)"/>
                  </ComboBox>
                </Grid>

                <Grid Margin="0,0,0,12">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="160"/>
                    <ColumnDefinition Width="260"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="指定 Clash 默认出口节点" FontSize="12.5" FontWeight="SemiBold" Foreground="#14161A" VerticalAlignment="Center"/>
                  <ComboBox x:Name="cboSetEgressNode" Grid.Column="1" Margin="0,0,8,0"/>
                  <Button x:Name="btnSetRefreshNodes" Grid.Column="2" Style="{StaticResource PillBtn}" Content="刷新节点" Padding="10,5"/>
                </Grid>

                <Grid Margin="0,0,0,12">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="160"/>
                    <ColumnDefinition Width="120"/>
                    <ColumnDefinition Width="120"/>
                    <ColumnDefinition Width="100"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="本地代理端口 / 采样(ms)" FontSize="12.5" FontWeight="SemiBold" Foreground="#14161A" VerticalAlignment="Center"/>
                  <TextBox x:Name="txtSetPort" Grid.Column="1" Text="7897" Padding="8,5" Margin="0,0,8,0"/>
                  <TextBox x:Name="txtSetInterval" Grid.Column="3" Text="400" Padding="8,5"/>
                </Grid>

                <StackPanel Margin="0,6,0,16">
                  <CheckBox x:Name="chkSetClashGuard" Content="启用 Clash 闭环守护（规则丢失自动重注、节点故障触发保护）" Foreground="#14161A" Margin="0,0,0,8"/>
                  <CheckBox x:Name="chkSetKill" Content="命中 CN 直连或越界时直接结束进程（不勾选则仅阻断网络）" Foreground="#14161A" Margin="0,0,0,8"/>
                  <CheckBox x:Name="chkSetAutoStart" Content="开机登录自启 Watch 后台守护" Foreground="#14161A"/>
                </StackPanel>

                <WrapPanel>
                  <Button x:Name="btnSaveSettings" Style="{StaticResource PillBtn}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="SemiBold" Content="保存设置" Padding="16,8" Margin="0,0,10,8"/>
                  <Button x:Name="btnSettingsApplyClash" Style="{StaticResource PillBtn}" Background="#176748" Foreground="#FFFFFF" FontWeight="SemiBold" Content="保存并写入 Clash" Padding="14,8" Margin="0,0,10,8"/>
                  <Button x:Name="btnSettingsScan" Style="{StaticResource PillBtn}" Content="一键扫描并勾选 AI 软件" Padding="14,8" Margin="0,0,10,8"/>
                  <Button x:Name="btnOpenDataDir" Style="{StaticResource PillBtn}" Content="打开配置与日志目录" Padding="14,8" Margin="0,0,10,8"/>
                </WrapPanel>
                <TextBlock x:Name="txtSettingsStatus" Text="" FontSize="12" Foreground="#525866" Margin="0,8,0,0"/>
              </StackPanel>
            </ScrollViewer>
          </Border>
        </Grid>

        <!-- 底部紧凑悬浮审计日志条 -->
        <Border x:Name="cardLogs" Grid.Row="4" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="16" Padding="12,7" Effect="{StaticResource CardShadow}">
          <Grid>
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/>
              <RowDefinition x:Name="rowLogFullBody" Height="0"/>
            </Grid.RowDefinitions>
            <DockPanel Grid.Row="0" VerticalAlignment="Center">
              <Border DockPanel.Dock="Left" Background="#0B0C0E" CornerRadius="9" Padding="10,4" Margin="0,0,10,0" VerticalAlignment="Center">
                <TextBlock Text="审计日志" FontSize="11" FontWeight="SemiBold" Foreground="#FFFFFF"/>
              </Border>
              <ComboBox x:Name="cboLogFilter" DockPanel.Dock="Left" SelectedIndex="0" Margin="0,0,12,0" MinWidth="84" VerticalAlignment="Center">
                <ComboBoxItem Content="全部" Tag="all"/>
                <ComboBoxItem Content="启动" Tag="watch"/>
                <ComboBoxItem Content="熔断" Tag="trip"/>
                <ComboBoxItem Content="恢复" Tag="recover"/>
                <ComboBoxItem Content="探测与错误" Tag="diagnostics"/>
              </ComboBox>
              <TextBlock x:Name="txtLogPreview" Text="等待首次采样..." FontFamily="Consolas, Microsoft YaHei UI" FontSize="11.5" Foreground="#525866" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            </DockPanel>
            <TextBox x:Name="txtLog" Grid.Row="1" Visibility="Collapsed" IsReadOnly="True" TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto"
                     HorizontalScrollBarVisibility="Auto" Background="#F5F7FA" Foreground="#1C1F26" BorderThickness="0"
                     FontFamily="Consolas" FontSize="11.5" Padding="10" Margin="0,10,0,0" SelectionBrush="#DCE2EC"/>
          </Grid>
        </Border>
      </Grid>

      <!-- Row 3: 底部状态栏 -->
      <StackPanel Grid.Row="3" Margin="2,4,2,0">
        <TextBlock x:Name="txtTripStatus" FontSize="11.5" TextWrapping="Wrap" Visibility="Collapsed" Margin="0,0,0,2"/>
        <Grid>
          <TextBlock x:Name="txtBottomStatus" Text="就绪 · 关闭窗口不会停止后台 Watch" FontSize="11.5" Foreground="#525866" VerticalAlignment="Center"/>
          <TextBlock x:Name="txtTunBanner" HorizontalAlignment="Right" Text="" FontSize="11.5" Foreground="#8B4C0A" VerticalAlignment="Center"/>
        </Grid>
      </StackPanel>
    </Grid>

    <!-- 出口风险详情：右侧悬浮白玻璃抽屉 -->
    <Grid x:Name="riskDrawerOverlay" Visibility="Collapsed">
      <Border x:Name="riskDrawerBackdrop" Background="#480E1013"/>
      <Border HorizontalAlignment="Right" Width="410" Margin="0,16,16,16" Background="#FFFFFF" BorderBrush="#EEF1F6" BorderThickness="1" CornerRadius="22" Padding="24,22" Effect="{StaticResource DrawerShadow}">
        <Grid>
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <DockPanel Grid.Row="0" Margin="0,0,0,18">
            <Button x:Name="btnCloseDrawer" DockPanel.Dock="Right" Style="{StaticResource PillBtn}" Width="28" Height="28" Padding="0" Background="Transparent" Foreground="#525866" FontSize="14" Content="✕"/>
            <StackPanel>
              <TextBlock Text="出口状态详情" FontSize="18" FontWeight="Bold" Foreground="#0E1013"/>
              <StackPanel Orientation="Horizontal" Margin="0,6,0,0">
                <Ellipse x:Name="dotDrawerRisk" Width="8" Height="8" Fill="#666D7A" Margin="0,0,6,0" VerticalAlignment="Center"/>
                <TextBlock x:Name="drawerBadgeText" Text="待确认" Foreground="#525866" FontSize="12" FontWeight="SemiBold"/>
              </StackPanel>
            </StackPanel>
          </DockPanel>

          <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
            <StackPanel>
              <Border BorderBrush="#EEF0F5" BorderThickness="0,1,0,0" Padding="0,14,0,16">
                <StackPanel>
                  <TextBlock Text="代理通道状态" FontSize="11.5" Foreground="#525866"/>
                  <TextBlock x:Name="drawerProxy" Text="--" FontFamily="Consolas, Microsoft YaHei UI" FontSize="13" FontWeight="Bold" Foreground="#0E1013" Margin="0,6,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </Border>
              <Border BorderBrush="#EEF0F5" BorderThickness="0,1,0,0" Padding="0,14,0,16">
                <StackPanel>
                  <TextBlock Text="防火墙与强规则" FontSize="11.5" Foreground="#525866"/>
                  <TextBlock x:Name="drawerRules" Text="--" FontSize="13" FontWeight="SemiBold" Foreground="#0E1013" Margin="0,6,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </Border>
              <Border BorderBrush="#EEF0F5" BorderThickness="0,1,0,0" Padding="0,14,0,16">
                <StackPanel>
                  <TextBlock Text="TUN 接管与 DNS" FontSize="11.5" Foreground="#525866"/>
                  <TextBlock x:Name="drawerTun" Text="--" FontSize="13" FontWeight="SemiBold" Foreground="#0E1013" Margin="0,6,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </Border>
              <Border BorderBrush="#EEF0F5" BorderThickness="0,1,0,0" Padding="0,14,0,12">
                <StackPanel>
                  <TextBlock Text="近 1 小时越界审计（真实日志分桶）" FontSize="11.5" Foreground="#525866"/>
                  <TextBlock x:Name="drawerRisk" Text="--" FontSize="13" FontWeight="Bold" Foreground="#0E1013" Margin="0,6,0,10" TextWrapping="Wrap"/>
                  <ItemsControl x:Name="lstDrawerTimeline">
                    <ItemsControl.ItemsPanel>
                      <ItemsPanelTemplate><UniformGrid Columns="16" Height="10"/></ItemsPanelTemplate>
                    </ItemsControl.ItemsPanel>
                    <ItemsControl.ItemTemplate>
                      <DataTemplate>
                        <Border Background="{Binding Color}" CornerRadius="3" Margin="0,0,3,0" ToolTip="{Binding Tip}"/>
                      </DataTemplate>
                    </ItemsControl.ItemTemplate>
                  </ItemsControl>
                </StackPanel>
              </Border>
            </StackPanel>
          </ScrollViewer>

          <StackPanel Grid.Row="2" Margin="0,16,0,0">
            <Button x:Name="btnDrawerAudit" Style="{StaticResource PillBtn}" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="Bold" FontSize="12.5" Content="立即审计并清除越界规则" Padding="12,11" Margin="0,0,0,8"/>
            <Button x:Name="btnDrawerReport" Style="{StaticResource PillBtn}" Background="#FFFFFF" BorderBrush="#E4E8F0" BorderThickness="1" Foreground="#14161A" FontWeight="SemiBold" Content="导出脱敏报告" Padding="12,10"/>
          </StackPanel>
        </Grid>
      </Border>
    </Grid>
  </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$window = [Windows.Markup.XamlReader]::Load($reader)
$iconPath = Join-Path $here 'AgentEgressGuard.ico'
if (Test-Path -LiteralPath $iconPath -PathType Leaf) {
  $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([uri]$iconPath)
}

# ---- 绑定控件 ----
$btnTabOverview   = $window.FindName('btnTabOverview')
$btnTabApps       = $window.FindName('btnTabApps')
$btnTabSupply     = $window.FindName('btnTabSupply')
$btnTabSettings   = $window.FindName('btnTabSettings')
$btnTabLogs       = $window.FindName('btnTabLogs')
$rowSupply        = $window.FindName('rowSupply')
$rowSettings      = $window.FindName('rowSettings')
$cardSupply       = $window.FindName('cardSupply')
$cardSettings     = $window.FindName('cardSettings')
$lstSupplyCards   = $window.FindName('lstSupplyCards')
$btnSupplyScan    = $window.FindName('btnSupplyScan')
$btnSupplyRefresh = $window.FindName('btnSupplyRefresh')
$txtSupplySummary = $window.FindName('txtSupplySummary')
$cboSetMode       = $window.FindName('cboSetMode')
$cboSetRegion     = $window.FindName('cboSetRegion')
$cboSetEgressNode = $window.FindName('cboSetEgressNode')
$btnSetRefreshNodes = $window.FindName('btnSetRefreshNodes')
$btnSettingsApplyClash = $window.FindName('btnSettingsApplyClash')
$txtSetPort       = $window.FindName('txtSetPort')
$txtSetInterval   = $window.FindName('txtSetInterval')
$chkSetClashGuard = $window.FindName('chkSetClashGuard')
$chkSetKill       = $window.FindName('chkSetKill')
$chkSetAutoStart  = $window.FindName('chkSetAutoStart')
$btnSaveSettings  = $window.FindName('btnSaveSettings')
$btnSettingsScan  = $window.FindName('btnSettingsScan')
$btnOpenDataDir   = $window.FindName('btnOpenDataDir')
$txtSettingsStatus = $window.FindName('txtSettingsStatus')
$txtTopProxy      = $window.FindName('txtTopProxy')
$txtTopRules      = $window.FindName('txtTopRules')

$txtGlobalEmpty   = $window.FindName('txtGlobalEmpty')
$txtGlobalCount   = $window.FindName('txtGlobalCount')
$txtProcSearch    = $window.FindName('txtProcSearch')
$txtSearchHint    = $window.FindName('txtSearchHint')
$btnFltAll        = $window.FindName('btnFltAll')
$btnFltCn         = $window.FindName('btnFltCn')
$btnFltDir        = $window.FindName('btnFltDir')
$btnFltProxy      = $window.FindName('btnFltProxy')
$lstGlobalProcs   = $window.FindName('lstGlobalProcs')
$btnAddFromMonitor = $window.FindName('btnAddFromMonitor')
$btnSetCnFromMonitor = $window.FindName('btnSetCnFromMonitor')

$mainShell         = $window.FindName('mainShell')
$threeColWorkspace = $window.FindName('threeColWorkspace')
$rowWorkspace      = $window.FindName('rowWorkspace')
$colLeftRail       = $window.FindName('colLeftRail')
$colLeftGap        = $window.FindName('colLeftGap')
$colRightGap       = $window.FindName('colRightGap')
$colRightRail      = $window.FindName('colRightRail')
$leftRail          = $window.FindName('leftRail')
$rightRail         = $window.FindName('rightRail')
$rowApps           = $window.FindName('rowApps')
$rowLogs           = $window.FindName('rowLogs')
$rowLogFullBody    = $window.FindName('rowLogFullBody')
$cardApps          = $window.FindName('cardApps')
$cardLogs          = $window.FindName('cardLogs')
$btnHealth         = $window.FindName('btnHealth')
$rowAppsKpi        = $window.FindName('rowAppsKpi')
$rowHealth         = $window.FindName('rowHealth')
$appsKpiStrip      = $window.FindName('appsKpiStrip')
$cardPolicy        = $window.FindName('cardPolicy')
$cardHealth        = $window.FindName('cardHealth')
$lstHealthChecks   = $window.FindName('lstHealthChecks')
$txtHealthScore    = $window.FindName('txtHealthScore')
$txtHealthTime     = $window.FindName('txtHealthTime')
$txtKpiTotalApps   = $window.FindName('txtKpiTotalApps')
$txtKpiSafeApps    = $window.FindName('txtKpiSafeApps')
$txtKpiMode        = $window.FindName('txtKpiMode')
$txtKpiRules       = $window.FindName('txtKpiRules')
$txtHeroRuleNum    = $window.FindName('txtHeroRuleNum')
$txtHeroManagedCount = $window.FindName('txtHeroManagedCount')
$txtHeroExitPin    = $window.FindName('txtHeroExitPin')
$txtLogPreview     = $window.FindName('txtLogPreview')
$dotTopProxy       = $window.FindName('dotTopProxy')
$dotHeroOn         = $window.FindName('dotHeroOn')
$txtHeroOn         = $window.FindName('txtHeroOn')
$badgeModePending  = $window.FindName('badgeModePending')
$dotProxySafe      = $window.FindName('dotProxySafe')
$dotRisk           = $window.FindName('dotRisk')
$dotCtrlWatch      = $window.FindName('dotCtrlWatch')
$dotDrawerRisk     = $window.FindName('dotDrawerRisk')
$lstDrawerTimeline = $window.FindName('lstDrawerTimeline')
$tunAlertBanner    = $window.FindName('tunAlertBanner')
$txtTunAlertBanner = $window.FindName('txtTunAlertBanner')
$riskDrawerOverlay = $window.FindName('riskDrawerOverlay')
$riskDrawerBackdrop = $window.FindName('riskDrawerBackdrop')
$btnCloseDrawer    = $window.FindName('btnCloseDrawer')
$drawerProxy       = $window.FindName('drawerProxy')
$drawerRules       = $window.FindName('drawerRules')
$drawerTun         = $window.FindName('drawerTun')
$drawerRisk        = $window.FindName('drawerRisk')
$drawerBadgeText   = $window.FindName('drawerBadgeText')

$txtHeroMode      = $window.FindName('txtHeroMode')
$txtHeroWatch     = $window.FindName('txtHeroWatch')
$txtHeroSafe      = $window.FindName('txtHeroSafe')
$txtHeroRisk      = $window.FindName('txtHeroRisk')
$txtHeroTun       = $window.FindName('txtHeroTun')

$btnWatch         = $window.FindName('btnWatch')
$chkWatchLogon    = $window.FindName('chkWatchLogon')
$btnStop          = $window.FindName('btnStop')
$btnApply         = $window.FindName('btnApply')
$btnClear         = $window.FindName('btnClear')

$cboMode          = $window.FindName('cboMode')
$txtPort          = $window.FindName('txtPort')
$txtInterval      = $window.FindName('txtInterval')
$chkKill          = $window.FindName('chkKill')
$cboRegion        = $window.FindName('cboRegion')
$btnRegionApply   = $window.FindName('btnRegionApply')
$btnClashOn       = $window.FindName('btnClashOn')
$btnClashOff      = $window.FindName('btnClashOff')
$btnCheck         = $window.FindName('btnCheck')
$btnAudit         = $window.FindName('btnAudit')
$btnDiag          = $window.FindName('btnDiag')

$gridApps         = $window.FindName('gridApps')
$cboAppExit       = $window.FindName('cboAppExit')
$btnSetExit       = $window.FindName('btnSetExit')
$btnSave          = $window.FindName('btnSave')
$btnAdd           = $window.FindName('btnAdd')
$btnDel           = $window.FindName('btnDel')
$btnScan          = $window.FindName('btnScan')
$btnPick          = $window.FindName('btnPick')
$btnOpenLog       = $window.FindName('btnOpenLog')

$cboLogFilter     = $window.FindName('cboLogFilter')
$txtLog           = $window.FindName('txtLog')
$txtTripStatus    = $window.FindName('txtTripStatus')
$txtBottomStatus  = $window.FindName('txtBottomStatus')
$txtTunBanner     = $window.FindName('txtTunBanner')

# ---- 初始化参数值 ----
$cboMode.SelectedIndex = switch ($cfg.mode) { 'Guard' { 1 } 'Lock' { 2 } default { 0 } }
$txtPort.Text = [string]$cfg.proxyPort
$txtInterval.Text = [string]$cfg.intervalMs
$chkKill.IsChecked = [bool]$cfg.kill
$cboRegion.SelectedIndex = switch ($cfg.region) { 'jp' { 1 } 'sg' { 2 } 'us_jp' { 3 } 'all' { 4 } default { 0 } }

$table = New-Object System.Data.DataTable
[void]$table.Columns.Add('启用', [bool])
[void]$table.Columns.Add('名称', [string])
[void]$table.Columns.Add('进程名', [string])
[void]$table.Columns.Add('指定出口', [string])
[void]$table.Columns.Add('实时状态', [string])
[void]$table.Columns.Add('当前出口IP', [string])
[void]$table.Columns.Add('程序路径', [string])
[void]$table.Columns.Add('备注', [string])
$colLv = $table.Columns.Add('状态级别', [string])
$colLv.DefaultValue = 'idle'
foreach ($a in $cfg.apps) {
  $grp = if ($a.PSObject.Properties['group'] -and $a.group) { [string]$a.group } else { 'Auto' }
  [void]$table.Rows.Add([bool]$a.enabled, [string]$a.name, [string]$a.process, $grp, '○ 检测中', '-', [string]$a.path, [string]$a.note)
}
$gridApps.ItemsSource = $table.DefaultView

function Init-ExitSelector {
  $cboAppExit.Items.Clear()
  $presets = @(
    @{ label = 'Auto (AI自动归类)'; value = 'Auto' },
    @{ label = 'CN 直连 (国内软件绕过TUN防卡顿)'; value = 'CN 直连' },
    @{ label = 'DIRECT (强制本地直连)'; value = 'DIRECT' },
    @{ label = 'Anthropic (Claude固定出口组)'; value = 'Anthropic' },
    @{ label = 'OpenAI (OpenAI专用出口组)'; value = 'OpenAI' },
    @{ label = 'Gemini (Gemini专用出口组)'; value = 'Gemini' }
  )
  $seen = New-Object 'System.Collections.Generic.HashSet[string]'
  foreach ($pr in $presets) {
    [void]$seen.Add($pr.value)
    $it = New-Object System.Windows.Controls.ComboBoxItem
    $it.Content = $pr.label
    $it.Tag = $pr.value
    [void]$cboAppExit.Items.Add($it)
  }
  $addedDynamic = $false
  try {
    $pxRaw = Invoke-ClashPipe 'GET' '/proxies' '' 2000
    $pj = if ($pxRaw) { $pxRaw | ConvertFrom-Json } else { $null }
    if ($pj -and $pj.proxies) {
      foreach ($k in $pj.proxies.PSObject.Properties.Name) {
        $t = [string]$pj.proxies.$k.type
        if ($t -in @('Selector','URLTest','Fallback','LoadBalance','Direct','Reject','RejectDrop','Pass','Compatible')) { continue }
        if ($seen.Add($k)) {
          $it = New-Object System.Windows.Controls.ComboBoxItem
          $it.Content = $k
          $it.Tag = $k
          [void]$cboAppExit.Items.Add($it)
          $addedDynamic = $true
        }
      }
    }
  } catch { }
  if (-not $addedDynamic) {
    try {
      $rtYaml = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml'
      if (Test-Path -LiteralPath $rtYaml) {
        $inProxies = $false
        foreach ($l in [IO.File]::ReadAllLines($rtYaml, [Text.Encoding]::UTF8)) {
          $tl = $l.Trim()
          if ($tl -eq 'proxies:') { $inProxies = $true; continue }
          if ($tl -match '^(proxy-groups|rules|rule-providers|dns|tun):') { $inProxies = $false; continue }
          if ($inProxies -and $tl -match '^-\s*(?:\{\s*)?name:\s*([''"]?)([^''",}]+)\1') {
            $n = $matches[2].Trim()
            if ($n -and $seen.Add($n)) {
              $it = New-Object System.Windows.Controls.ComboBoxItem
              $it.Content = $n; $it.Tag = $n
              [void]$cboAppExit.Items.Add($it)
            }
          }
        }
      }
    } catch { }
  }
  foreach ($a in $cfg.apps) {
    if ($a.PSObject.Properties['group'] -and $a.group -and $seen.Add([string]$a.group)) {
      $it = New-Object System.Windows.Controls.ComboBoxItem
      $it.Content = [string]$a.group; $it.Tag = [string]$a.group
      [void]$cboAppExit.Items.Add($it)
    }
  }
  $cboAppExit.SelectedIndex = 0
}
Init-ExitSelector

# ---- 颜色画刷 ----
$script:BrushWhite   = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString('#FFFFFF'))
$script:BrushDark    = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString('#0B0C0E'))
$script:BrushTabIdle = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString('#CCFFFFFF'))
$script:BrushMuted   = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString('#5C626E'))
$script:BrushPillBg  = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString('#EEF0F3'))
$script:BrushTrans   = [System.Windows.Media.Brushes]::Transparent
$script:BrushOk      = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString('#176748'))
$script:BrushWarn    = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString('#8B4C0A'))
$script:BrushDanger  = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString('#A22735'))

$script:activeTab = 'overview'
$script:globalFilter = 'all'
$script:globalItems = @()

function Set-Dot($ellipse, [ValidateSet('ok','warn','bad','idle')]$kind) {
  if (-not $ellipse) { return }
  $ellipse.Fill = switch ($kind) {
    'ok'   { $script:BrushOk }
    'warn' { $script:BrushWarn }
    'bad'  { $script:BrushDanger }
    default { $script:BrushMuted }
  }
}

function Get-ScrollViewer([System.Windows.DependencyObject]$obj) {
  if (-not $obj) { return $null }
  if ($obj -is [System.Windows.Controls.ScrollViewer]) { return $obj }
  $cnt = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($obj)
  for ($i = 0; $i -lt $cnt; $i++) {
    $res = Get-ScrollViewer ([System.Windows.Media.VisualTreeHelper]::GetChild($obj, $i))
    if ($res) { return $res }
  }
  return $null
}

function Get-RealTimelineBuckets {
  $now = [DateTimeOffset]::Now
  $buckets = @()
  for ($i = 0; $i -lt 16; $i++) { $buckets += @{ state='idle'; trips=0; warns=0; oks=0 } }
  $totalTrips = 0; $totalRecovers = 0
  if ($script:LogPath -and (Test-Path -LiteralPath $script:LogPath)) {
    foreach ($line in (Get-Content -LiteralPath $script:LogPath -Encoding UTF8 -Tail 1500 -ErrorAction SilentlyContinue)) {
      try {
        $ev = $line | ConvertFrom-Json -ErrorAction Stop
        $tsProp = if ($ev.PSObject.Properties['ts']) { $ev.ts } elseif ($ev.PSObject.Properties['time']) { $ev.time } else { $null }
        if (-not $tsProp) { continue }
        $dt = [DateTimeOffset]::Parse([string]$tsProp)
        $ageMin = ($now - $dt).TotalMinutes
        if ($ageMin -lt 0 -or $ageMin -gt 60) { continue }
        $idx = 15 - [int][Math]::Floor($ageMin / 3.75)
        if ($idx -lt 0) { $idx = 0 } elseif ($idx -gt 15) { $idx = 15 }
        $lv = [string]$ev.level
        if ($lv -in @('trip','outlet-dual-timeout','outlet-doh-failure','error')) {
          $buckets[$idx].trips++; $totalTrips++
          $buckets[$idx].state = 'bad'
        } elseif ($lv -eq 'route-change') {
          $buckets[$idx].warns++
          if ($buckets[$idx].state -ne 'bad') { $buckets[$idx].state = 'warn' }
        } else {
          $buckets[$idx].oks++
          if ($lv -eq 'recover') { $totalRecovers++ }
          if ($buckets[$idx].state -eq 'idle') { $buckets[$idx].state = 'ok' }
        }
      } catch { continue }
    }
  }
  $items = for ($i = 0; $i -lt 16; $i++) {
    $b = $buckets[$i]
    $minAgo = [int][Math]::Round((15 - $i) * 3.75)
    $col = switch ($b.state) { 'bad' { '#C93746' } 'warn' { '#D98218' } 'ok' { '#176748' } default { '#E4E8F0' } }
    [pscustomobject]@{
      Color = $col
      Tip   = "约 ${minAgo} 分钟前 · 熔断:$($b.trips) 变更:$($b.warns) 正常:$($b.oks)"
    }
  }
  return @{ Items=$items; Trips=$totalTrips; Recovers=$totalRecovers }
}
function Refresh-HealthView {
  try {
    $checks = Get-PanelSnapshot
    $liveFallbackNote = ''
    if ([string]$checks['Watch'] -ne '监控中') {
      # Watch 未运行时做一次只读实时探测，避免「重新全面体检」全显示待确认
      $portAlive = Test-ProxyAlive (Get-SafePort)
      $checks['proxyAlive'] = if ($portAlive) { '通过' } else { '异常' }
      $ch = Get-ClashHealth $cfg
      $checks['pipeOk'] = if ($ch.pipeOk) { '通过' } else { '异常' }
      $checks['tunActive'] = if ($ch.tunActive) { '通过' } else { '异常' }
      $checks['rulesPresent'] = if ($ch.rulesPresent) { '通过' } else { '异常' }
      $checks['规则模式'] = if ($ch.mode -eq 'rule') { '通过' } elseif ($ch.mode) { '异常' } else { '待确认' }
      $fwCnt = Get-RuleCount
      $checks['fwOk'] = if ($fwCnt -gt 0) { '通过' } else { '异常' }
      $liveFallbackNote = '（Watch 未运行，当前为单次实时探测）'
    }
    $meta = @{
      Watch          = @{ title='Watch 守护进程'; sub='后台进程存活与心跳监测' }
      proxyAlive     = @{ title='代理端口存活'; sub="本地代理端口 127.0.0.1:$($txtPort.Text)" }
      pipeOk         = @{ title='Clash 控制接口'; sub='Named Pipe / API 通信状态' }
      tunActive      = @{ title='TUN 虚拟网卡'; sub='Meta TUN 接管与路由状态' }
      rulesPresent   = @{ title='Clash 强规则'; sub='受管应用专属出站规则在位' }
      fwOk           = @{ title='防火墙规则'; sub='Windows 防火墙出站硬锁' }
      childScanOk    = @{ title='子进程扫描'; sub='AI 助手子进程树追踪' }
      '规则模式'     = @{ title='规则模式 (Rule)'; sub='Clash 当前运行模式校验' }
      '熔断'         = @{ title='熔断状态'; sub='三层闭环越界熔断守门' }
      '子进程覆盖'   = @{ title='子进程覆盖'; sub='受管进程派生链路完整度' }
    }
    $items = New-Object System.Collections.Generic.List[object]
    $okCnt = 0
    foreach ($key in $checks.Keys) {
      $val = [string]$checks[$key]
      $info = if ($meta.ContainsKey($key)) { $meta[$key] } else { @{ title=$key; sub='系统运行状态检查' } }
      $isOk = ($val -in @('通过','监控中'))
      $isBad = ($val -eq '异常')
      if ($isOk) { $okCnt++ }
      $items.Add([pscustomobject]@{
        Title      = $info.title
        SubText    = $info.sub
        StatusText = $val
        StatusBg   = if ($isOk) { '#0B0C0E' } elseif ($isBad) { '#FFE3E0' } else { '#EEF0F3' }
        StatusFg   = if ($isOk) { '#FFFFFF' } elseif ($isBad) { '#A22735' } else { '#5C626E' }
        DotColor   = if ($isOk) { '#D8F528' } elseif ($isBad) { '#A22735' } else { '#9AA2B1' }
      })
    }
    $lstHealthChecks.ItemsSource = $items
    $txtHealthScore.Text = "$okCnt / $($items.Count) 项核心检查通过"
    $txtHealthTime.Text = "上次检查: " + (Get-Date -Format 'HH:mm:ss') + $liveFallbackNote
  } catch {
    $txtHealthScore.Text = "读取失败: $($_.Exception.Message)"
  }
}

function Get-SupplyCatalog {
  $la = $env:LOCALAPPDATA
  $ap = $env:APPDATA
  $pf = ${env:ProgramFiles}
  $vergeCfgDir = Join-Path $ap 'io.github.clash-verge-rev.clash-verge-rev'
  $vergeExe = @((Join-Path $la 'Programs\Clash Verge\Clash Verge.exe'), (Join-Path $pf 'Clash Verge\Clash Verge.exe')) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
  $vergeProc = Get-Process -Name 'clash-verge','verge-mihomo' -ErrorAction SilentlyContinue | Select-Object -First 1
  $vergeInstalled = [bool]($vergeExe -or $vergeProc -or (Test-Path -LiteralPath (Join-Path $vergeCfgDir 'clash-verge.yaml')))

  $cands = @()
  try { $cands = @(Get-InstalledCandidates) } catch { }
  $findCand = {
    param([string]$rx)
    ($cands | Where-Object { $_.process -match $rx -or $_.name -match $rx } | Select-Object -First 1)
  }

  $anti = & $findCand '^Antigravity\.exe$'
  $chatgpt = & $findCand '^(ChatGPT|Codex)\.exe$'
  $claude = & $findCand '^claude\.exe$'
  $ego = & $findCand '^ego\.exe$'
  $cursor = & $findCand '^Cursor\.exe$'
  $cnReady = (Test-Path -LiteralPath $script:CnList) -and ((Get-Item $script:CnList).Length -gt 10000)
  $sevenZip = @((Join-Path $pf '7-Zip\7zFM.exe'), (Join-Path ${env:ProgramFiles(x86)} '7-Zip\7zFM.exe')) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1

  $makeCard = {
    param([string]$cat, [string]$title, [string]$desc, [bool]$ok, [string]$okText, [string]$missText, [string]$subPath, [string]$sourceNote, [string]$openTarget, [string]$urlTarget, [string]$customAction, [string]$customLabel)
    $actText = if ($customLabel -and -not $ok) { $customLabel } elseif ($ok -and $openTarget) { '打开' } else { '去官网' }
    $actTag = if ($customAction -and -not $ok) { $customAction } elseif ($ok -and $openTarget) { "open:$openTarget" } else { "url:$urlTarget" }
    [pscustomobject]@{
      Category   = $cat
      Title      = $title
      Desc       = $desc
      SubPath    = if ($subPath) { $subPath } else { '未在本机检测到安装路径' }
      BadgeText  = if ($ok) { $okText } else { $missText }
      BadgeBg    = if ($ok) { '#E8F7EE' } else { '#FFF4DE' }
      BadgeFg    = if ($ok) { '#176A3A' } else { '#8B4C0A' }
      BtnBg      = if ($ok -and $openTarget) { '#EEF0F3' } else { '#0B0C0E' }
      BtnFg      = if ($ok -and $openTarget) { '#14161A' } else { '#FFFFFF' }
      ActionText = $actText
      ActionTag  = $actTag
      SourceNote = $sourceNote
    }
  }

  $vergeTarget = if ($vergeExe) { $vergeExe } elseif (Test-Path -LiteralPath $vergeCfgDir) { $vergeCfgDir } else { '' }
  @(
    (& $makeCard '代理底座' 'Clash Verge Rev' '核心 TUN 与进程分流底座，需先导入订阅并开启规则/TUN 模式' $vergeInstalled '已安装' '未安装' $(if ($vergeExe) { $vergeExe } else { $vergeCfgDir }) 'GitHub Releases' $vergeTarget 'https://github.com/clash-verge-rev/clash-verge-rev/releases' '' '')
    (& $makeCard 'AI 客户端' 'Antigravity' 'Google Antigravity IDE（含 language_server Go 服务）' ($null -ne $anti) '已安装' '未安装' $(if ($anti) { $anti.path } else { '' }) '官网下载' $(if ($anti) { $anti.path } else { '' }) 'https://antigravity.google/' '' '')
    (& $makeCard 'AI 客户端' 'ChatGPT / Codex' 'OpenAI 桌面端与 Codex CLI/App（商店版自动跟踪升级路径）' ($null -ne $chatgpt) '已安装' '未安装' $(if ($chatgpt) { $chatgpt.path } else { '' }) 'OpenAI 官网' $(if ($chatgpt) { $chatgpt.path } else { '' }) 'https://openai.com/chatgpt/download/' '' '')
    (& $makeCard 'AI 客户端' 'Claude Desktop' 'Anthropic Claude 桌面客户端' ($null -ne $claude) '已安装' '未安装' $(if ($claude) { $claude.path } else { '' }) 'Anthropic 官网' $(if ($claude) { $claude.path } else { '' }) 'https://claude.ai/download' '' '')
    (& $makeCard 'AI 客户端' 'ego-lite' '隔离登录 AI 网页的桌面浏览器，支持独立受管出口' ($null -ne $ego) '已安装' '未安装' $(if ($ego) { $ego.path } else { '' }) 'Citro Labs' $(if ($ego) { $ego.path } else { '' }) 'https://github.com/clash-verge-rev/clash-verge-rev/releases' '' '')
    (& $makeCard 'AI 编辑器' 'Cursor' 'AI 代码编辑器（支持加入受管出站清单）' ($null -ne $cursor) '已安装' '未安装' $(if ($cursor) { $cursor.path } else { '' }) 'Cursor 官网' $(if ($cursor) { $cursor.path } else { '' }) 'https://www.cursor.com/downloads' '' '')
    (& $makeCard '离线数据' 'CN 网段表 (cn-cidr)' 'Guard 模式判断国内直连 IP 所需约 7400 条网段表' $cnReady '已就绪' '未下载' $script:CnList 'GitHub Raw' $script:DataDir '' 'action:cnlist' '在线拉取')
    (& $makeCard '辅助工具' '7-Zip' '解压绿色压缩包与安装包常用工具' ($null -ne $sevenZip) '已安装' '未安装' $sevenZip '7-Zip 官网' $sevenZip 'https://www.7-zip.org/download.html' '' '')
  )
}

function Refresh-SupplyView {
  $cards = @(Get-SupplyCatalog)
  $lstSupplyCards.ItemsSource = $cards
  $okCnt = @($cards | Where-Object { $_.BadgeText -in @('已安装','已就绪') }).Count
  $txtSupplySummary.Text = "已就绪 $okCnt / $($cards.Count) 项 · 未安装项目可直接跳转官网或一键拉取"
}

function Refresh-SettingsNodes {
  $cboSetEgressNode.Items.Clear()
  $seen = New-Object 'System.Collections.Generic.HashSet[string]'
  $autoIt = New-Object System.Windows.Controls.ComboBoxItem
  $autoIt.Content = '自动按地区匹配（默认）'; $autoIt.Tag = ''
  [void]$cboSetEgressNode.Items.Add($autoIt)
  [void]$seen.Add('')
  $excludeRe = '香港|HK|台湾|臺灣|TW|澳门|MO|剩余流量|套餐到期|距离下次重置|Emby|官网|群组|邀请|直连|DIRECT|REJECT'
  $added = $false
  try {
    $pxRaw = Invoke-ClashPipe 'GET' '/proxies' '' 2000
    $pj = if ($pxRaw) { $pxRaw | ConvertFrom-Json } else { $null }
    if ($pj -and $pj.proxies) {
      foreach ($k in $pj.proxies.PSObject.Properties.Name) {
        $t = [string]$pj.proxies.$k.type
        if ($t -in @('Selector','URLTest','Fallback','LoadBalance','Direct','Reject','RejectDrop','Pass','Compatible')) { continue }
        if ($k -match $excludeRe) { continue }
        if ($seen.Add($k)) {
          $it = New-Object System.Windows.Controls.ComboBoxItem
          $it.Content = $k; $it.Tag = $k
          [void]$cboSetEgressNode.Items.Add($it)
          $added = $true
        }
      }
    }
  } catch { }
  if (-not $added) {
    try {
      $rtYaml = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml'
      if (Test-Path -LiteralPath $rtYaml) {
        $inP = $false
        foreach ($l in [IO.File]::ReadAllLines($rtYaml, [Text.Encoding]::UTF8)) {
          $tl = $l.Trim()
          if ($tl -eq 'proxies:') { $inP = $true; continue }
          if ($tl -match '^(proxy-groups|rules|rule-providers|dns|tun):') { $inP = $false; continue }
          if ($inP -and $tl -match '^-\s*(?:\{\s*)?name:\s*([''"]?)([^''",}]+)\1') {
            $n = $matches[2].Trim()
            if ($n -and $n -notmatch $excludeRe -and $seen.Add($n)) {
              $it = New-Object System.Windows.Controls.ComboBoxItem
              $it.Content = $n; $it.Tag = $n
              [void]$cboSetEgressNode.Items.Add($it)
            }
          }
        }
      }
    } catch { }
  }
  $curNode = if ($cfg.PSObject.Properties['egressNode'] -and $cfg.egressNode) { [string]$cfg.egressNode } else { '' }
  if ($curNode -and $seen.Add($curNode)) {
    $it = New-Object System.Windows.Controls.ComboBoxItem
    $it.Content = "$curNode (已保存)"; $it.Tag = $curNode
    [void]$cboSetEgressNode.Items.Add($it)
  }
  $selIdx = 0
  for ($i = 0; $i -lt $cboSetEgressNode.Items.Count; $i++) {
    if ([string]$cboSetEgressNode.Items[$i].Tag -eq $curNode) { $selIdx = $i; break }
  }
  $cboSetEgressNode.SelectedIndex = $selIdx
}

function Refresh-SettingsView {
  $cboSetMode.SelectedIndex = $cboMode.SelectedIndex
  $cboSetRegion.SelectedIndex = $cboRegion.SelectedIndex
  Refresh-SettingsNodes
  $txtSetPort.Text = $txtPort.Text
  $txtSetInterval.Text = $txtInterval.Text
  $chkSetClashGuard.IsChecked = [bool]$cfg.clashGuard
  $chkSetKill.IsChecked = [bool]$chkKill.IsChecked
  $chkSetAutoStart.IsChecked = [bool]$chkWatchLogon.IsChecked
}

function Set-ActiveTab([string]$tab) {
  if ($script:activeTab -ne $tab -and [System.Windows.SystemParameters]::ClientAreaAnimation) {
    $fade = [System.Windows.Media.Animation.DoubleAnimation]::new(0.76, 1, [TimeSpan]::FromMilliseconds(150))
    $fade.FillBehavior = 'Stop'
    $window.FindName('pageContent').BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
  }
  $script:activeTab = $tab
  foreach ($tb in @($btnTabOverview, $btnTabApps, $btnHealth, $btnTabSupply, $btnTabSettings, $btnTabLogs)) {
    $tb.Background = $script:BrushTabIdle; $tb.Foreground = $script:BrushMuted; $tb.FontWeight = 'Normal'
  }
  $zero = New-Object System.Windows.GridLength(0)
  $star = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
  $auto = [System.Windows.GridLength]::Auto
  $cardSupply.Visibility = 'Collapsed'; $rowSupply.Height = $zero
  $cardSettings.Visibility = 'Collapsed'; $rowSettings.Height = $zero

  if ($tab -eq 'overview') {
    $btnTabOverview.Background = $script:BrushDark; $btnTabOverview.Foreground = $script:BrushWhite; $btnTabOverview.FontWeight = 'Bold'
    $threeColWorkspace.Visibility = 'Visible'; $rowWorkspace.Height = $star
    $leftRail.Visibility = 'Visible'; $colLeftRail.Width = New-Object System.Windows.GridLength(244); $colLeftGap.Width = New-Object System.Windows.GridLength(14)
    $rightRail.Visibility = 'Visible'; $colRightRail.Width = New-Object System.Windows.GridLength(292); $colRightGap.Width = New-Object System.Windows.GridLength(14)
    $appsKpiStrip.Visibility = 'Collapsed'; $rowAppsKpi.Height = $zero
    $cardHealth.Visibility = 'Collapsed'; $rowHealth.Height = $zero
    $cardLogs.Visibility = 'Visible'; $rowLogs.Height = New-Object System.Windows.GridLength(46)
    $txtLogPreview.Visibility = 'Visible'; $txtLog.Visibility = 'Collapsed'; $rowLogFullBody.Height = $zero
  } elseif ($tab -eq 'apps') {
    $btnTabApps.Background = $script:BrushDark; $btnTabApps.Foreground = $script:BrushWhite; $btnTabApps.FontWeight = 'Bold'
    $threeColWorkspace.Visibility = 'Visible'; $rowWorkspace.Height = $star
    $leftRail.Visibility = 'Collapsed'; $colLeftRail.Width = $zero; $colLeftGap.Width = $zero
    $rightRail.Visibility = 'Collapsed'; $colRightRail.Width = $zero; $colRightGap.Width = $zero
    $appsKpiStrip.Visibility = 'Visible'; $rowAppsKpi.Height = $auto
    $cardHealth.Visibility = 'Collapsed'; $rowHealth.Height = $zero
    $cardLogs.Visibility = 'Visible'; $rowLogs.Height = New-Object System.Windows.GridLength(46)
    $txtLogPreview.Visibility = 'Visible'; $txtLog.Visibility = 'Collapsed'; $rowLogFullBody.Height = $zero
  } elseif ($tab -eq 'health') {
    $btnHealth.Background = $script:BrushDark; $btnHealth.Foreground = $script:BrushWhite; $btnHealth.FontWeight = 'Bold'
    $threeColWorkspace.Visibility = 'Collapsed'; $rowWorkspace.Height = $zero
    $cardHealth.Visibility = 'Visible'; $rowHealth.Height = $star
    $cardLogs.Visibility = 'Visible'; $rowLogs.Height = New-Object System.Windows.GridLength(46)
    $txtLogPreview.Visibility = 'Visible'; $txtLog.Visibility = 'Collapsed'; $rowLogFullBody.Height = $zero
    Refresh-HealthView
  } elseif ($tab -eq 'supply') {
    $btnTabSupply.Background = $script:BrushDark; $btnTabSupply.Foreground = $script:BrushWhite; $btnTabSupply.FontWeight = 'Bold'
    $threeColWorkspace.Visibility = 'Collapsed'; $rowWorkspace.Height = $zero
    $cardHealth.Visibility = 'Collapsed'; $rowHealth.Height = $zero
    $cardSupply.Visibility = 'Visible'; $rowSupply.Height = $star
    $cardLogs.Visibility = 'Visible'; $rowLogs.Height = New-Object System.Windows.GridLength(46)
    $txtLogPreview.Visibility = 'Visible'; $txtLog.Visibility = 'Collapsed'; $rowLogFullBody.Height = $zero
    Refresh-SupplyView
  } elseif ($tab -eq 'settings') {
    $btnTabSettings.Background = $script:BrushDark; $btnTabSettings.Foreground = $script:BrushWhite; $btnTabSettings.FontWeight = 'Bold'
    $threeColWorkspace.Visibility = 'Collapsed'; $rowWorkspace.Height = $zero
    $cardHealth.Visibility = 'Collapsed'; $rowHealth.Height = $zero
    $cardSettings.Visibility = 'Visible'; $rowSettings.Height = $star
    $cardLogs.Visibility = 'Visible'; $rowLogs.Height = New-Object System.Windows.GridLength(46)
    $txtLogPreview.Visibility = 'Visible'; $txtLog.Visibility = 'Collapsed'; $rowLogFullBody.Height = $zero
    Refresh-SettingsView
  } else {
    $btnTabLogs.Background = $script:BrushDark; $btnTabLogs.Foreground = $script:BrushWhite; $btnTabLogs.FontWeight = 'Bold'
    $threeColWorkspace.Visibility = 'Collapsed'; $rowWorkspace.Height = $zero
    $cardHealth.Visibility = 'Collapsed'; $rowHealth.Height = $zero
    $cardLogs.Visibility = 'Visible'; $rowLogs.Height = $star
    $txtLogPreview.Visibility = 'Collapsed'; $txtLog.Visibility = 'Visible'; $rowLogFullBody.Height = $star
  }
}

function Set-GlobalFilter([string]$flt) {
  $script:globalFilter = $flt
  foreach ($b in @($btnFltAll, $btnFltCn, $btnFltDir, $btnFltProxy)) {
    $b.Background = $script:BrushPillBg; $b.Foreground = $script:BrushMuted; $b.FontWeight = 'Normal'
  }
  $target = switch ($flt) { 'cn' { $btnFltCn } 'dir' { $btnFltDir } 'proxy' { $btnFltProxy } default { $btnFltAll } }
  $target.Background = $script:BrushDark; $target.Foreground = $script:BrushWhite; $target.FontWeight = 'Bold'
  Render-GlobalList
}

function Render-GlobalList {
  $q = ([string]$txtProcSearch.Text).Trim().ToLower()
  $selProc = if ($lstGlobalProcs.SelectedItem) { [string]$lstGlobalProcs.SelectedItem.ProcessName } else { '' }

  $filtered = @($script:globalItems | Where-Object {
    $category = $_.Category
    $matchFlt = switch ($script:globalFilter) {
      'cn'    { $category -eq 'CN' }
      'dir'   { $category -eq 'Direct' }
      'proxy' { $category -in @('Proxy', 'TUN') }
      default { $true }
    }
    $matchQ = (-not $q) -or ($_.ProcessName.ToLower().Contains($q)) -or ($_.EndpointSummary.ToLower().Contains($q))
    $matchFlt -and $matchQ
  })

  $txtGlobalCount.Text = "$($filtered.Count) / $($script:globalItems.Count) 个联网"
  $txtGlobalEmpty.Text = if (!$script:globalItems.Count) { '暂无联网进程' } else { '没有符合当前筛选的连接' }
  $txtGlobalEmpty.Visibility = if ($filtered.Count) { 'Collapsed' } else { 'Visible' }

  $signature = $filtered | Select-Object ProcessName,SamplePid,ManagedBadge,Category,BadgeText,EndpointSummary,ConnCount | ConvertTo-Json -Compress
  if ($signature -ceq $script:lastGlobalListSignature) { return }
  $script:lastGlobalListSignature = $signature
  $sv = Get-ScrollViewer $lstGlobalProcs
  $scrollOff = if ($sv) { $sv.VerticalOffset } else { 0 }
  $lstGlobalProcs.ItemsSource = $filtered
  if ($selProc) {
    foreach ($it in $filtered) {
      if ($it.ProcessName -eq $selProc) { $lstGlobalProcs.SelectedItem = $it; break }
    }
  }
  if ($sv -and $scrollOff -gt 0) {
    $lstGlobalProcs.UpdateLayout()
    $sv.ScrollToVerticalOffset($scrollOff)
  }
}

function Get-RegionCode {
  switch ($cboRegion.SelectedIndex) {
    0 { return 'us' }
    1 { return 'jp' }
    2 { return 'sg' }
    3 { return 'us_jp' }
    default { return 'all' }
  }
}

function Get-SafePort {
  $p = 7897
  [void][int]::TryParse($txtPort.Text, [ref]$p)
  if ($p -lt 1 -or $p -gt 65535) { $p = 7897 }
  return $p
}

function Sync-Config([switch]$Draft) {
  $cfg.mode = switch ($cboMode.SelectedIndex) { 1 { 'Guard' } 2 { 'Lock' } default { 'KillSwitch' } }
  $cfg.proxyPort = Get-SafePort
  $iv = 400
  [void][int]::TryParse($txtInterval.Text, [ref]$iv)
  $cfg.intervalMs = [Math]::Max(100, [Math]::Min(10000, $iv))
  $cfg.kill = [bool]$chkKill.IsChecked
  if ($cfg.PSObject.Properties['region']) { $cfg.region = Get-RegionCode }
  else { $cfg | Add-Member -NotePropertyName region -NotePropertyValue (Get-RegionCode) -Force }

  $apps = @()
  foreach ($r in $table.Rows) {
    if ($r.RowState -eq 'Deleted') { continue }
    $apps += [pscustomobject]@{
      enabled = [bool]$r['启用']
      name    = [string]$r['名称']
      process = [string]$r['进程名']
      group   = $(if ([string]$r['指定出口']) { ([string]$r['指定出口']).Trim() } else { 'Auto' })
      path    = [string]$r['程序路径']
      note    = [string]$r['备注']
    }
  }
  $cfg.apps = $apps
  if (!$Draft) { Save-Config $cfg }
}

$script:sampler = [powershell]::Create()
$script:sampleTask = $null
$script:forceSample = $true
$script:nextSample = [DateTime]::MinValue
$sampleCode = {
  param($corePath,$port,$force,$watchScript,$logFilter)
  if (-not (Get-Command Get-RuleCount -CommandType Function -ErrorAction SilentlyContinue)) {
    . $corePath
    $script:lastRuleCheck = $script:lastProxyCheck = [DateTime]::MinValue
    if ($CnList -and (Test-Path -LiteralPath $CnList)) {
      try { $script:sampleCnRanges = Load-CnRanges } catch { $script:sampleCnRanges = $null }
    }
  }
  $now = [DateTime]::UtcNow
  if ($force -or ($now - $script:lastRuleCheck).TotalSeconds -ge 10) {
    $script:ruleCount = Get-RuleCount
    $script:lastRuleCheck = $now
  }
  if ($script:samplePort -ne $port -or ($now - $script:lastProxyCheck).TotalSeconds -ge 4) {
    $script:proxyAlive = Test-ProxyAlive $port 250
    $script:samplePort = $port
    $script:lastProxyCheck = $now
  }
  $text = ''
  if (Test-Path $LogPath) {
    $lines = @(Get-Content -LiteralPath $LogPath -Tail 300 -Encoding UTF8 -ErrorAction SilentlyContinue)
    $text = ($lines | ForEach-Object { Format-GuardLogLine $_ $logFilter }) -join [Environment]::NewLine
  }
  $watch = Get-WatchProcess $watchScript
  $waiting = $false
  if (!$watch) {
    $task = Get-ScheduledTask -TaskName $script:WatchTaskName -TaskPath '\' -ErrorAction SilentlyContinue
    $waiting = $task.State -in 'Running','Queued'
  }
  $state = Load-GuardState
  $watchHealth = Format-WatchHealth $watch $state $waiting $now
  if (!$watch -and $waiting) {
    $pending = Read-GuardStateFile (Join-Path $script:DataDir 'watch-wait.json')
    if ($pending -and ($now - ([datetimeoffset]$pending.time).UtcDateTime).TotalSeconds -lt 45) {
      $watchHealth = "只读等待 · $($pending.reason)"
    }
  }
  $allConns = @(Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue | Where-Object {
    $_.RemoteAddress -and $_.RemoteAddress -ne '0.0.0.0' -and $_.RemoteAddress -ne '::'
  })

  $addressKinds = @{}
  foreach ($conn in $allConns) {
    $ip = [string]$conn.RemoteAddress
    if ($addressKinds.ContainsKey($ip)) { continue }
    $addressKinds[$ip] = if (Test-Loopback $ip) { 'Proxy' }
      elseif (Test-FakeIp $ip) { 'TUN' }
      elseif (-not $script:sampleCnRanges -or $ip.Contains(':')) { 'Unknown' }
      elseif (Test-CnIp $ip $script:sampleCnRanges) { 'CN' }
      else { 'Direct' }
  }

  $clashExitByProc = @{}
  $clashTcpExits = @{}
  try {
    $cRaw = Invoke-ClashPipe 'GET' '/connections' '' 2500
    if ($cRaw) {
      $cj = $cRaw | ConvertFrom-Json
      foreach ($conn in $cj.connections) {
        $mp = [string]$conn.metadata.process
        if (-not $mp -and $conn.metadata.processPath) { $mp = Split-Path -Leaf $conn.metadata.processPath }
        if (-not $mp -or -not $conn.chains -or $conn.chains.Count -eq 0) { continue }
        $pl = $mp.ToLower()
        $leaf = [string]$conn.chains[0]
        $meta = $conn.metadata
        if ($meta.network -eq 'tcp' -and $meta.sourceIP -and $meta.sourcePort -and $meta.destinationPort) {
          $key = "$pl|$($meta.sourceIP)|$($meta.sourcePort)|$($meta.destinationPort)"
          $clashTcpExits[$key] = if ($clashTcpExits.ContainsKey($key) -and $clashTcpExits[$key] -cne $leaf) { '' } else { $leaf }
        }
        if (-not $clashExitByProc.ContainsKey($pl) -or $leaf -ne 'DIRECT') {
          $clashExitByProc[$pl] = $leaf
        }
      }
    }
  } catch { }

  [pscustomobject]@{
    WatchId = $watch.Id
    WatchHealth = $watchHealth
    TripState = $(if ($watchHealth -eq '监控中') { $state });
    Processes = @(Get-Process | Select-Object Id,Name)
    Connections = $allConns
    AddressKinds = $addressKinds
    Exits = $clashExitByProc
    TcpExits = $clashTcpExits
    Log = $text
    Port = $port
    RuleCount = $script:ruleCount
    ProxyAlive = $script:proxyAlive
  }
}

function Format-TripStatus($state) {
  if (-not $state -or $state.mode -ne 'KillSwitch') { return '' }
  $mode = if ($state.clashMode -and $state.clashMode -ne 'unknown') { $state.clashMode } else { '未确认' }
  if ($state.outletStatus -and -not $state.tripReason) { return "Clash 实际模式：$mode · $($state.outletStatus)" }
  if ($state.tripped) {
    $detail = if ($state.tripReason) { "阻塞检查：$($state.tripReason)" }
      elseif ($state.recoveryChecks -eq 1) { '健康检查 1/2，等待下一次检查' }
      else { '等待恢复检查' }
    return "Clash 实际模式：$mode · 熔断中 · $detail"
  }
  if ($state.tripRecoveredAt) { return "Clash 实际模式：$mode · 健康检查 2/2 · 已自动解除熔断 $($state.tripRecoveredAt)" }
  return ''
}

function Update-State([switch]$ForceRules) {
  if (-not $script:sampler) { return }
  if ($ForceRules) { $script:forceSample = $true }
  if ($script:sampleTask) {
    if (-not $script:sampleTask.IsCompleted) { return }
    try {
      $result = $script:sampler.EndInvoke($script:sampleTask)
      if ($script:sampler.HadErrors -and -not $result.Count) { throw '后台采样失败' }
      if ($result.Count -and $result[0].Port -eq (Get-SafePort)) { Show-Sample $result[0] }
    } catch { Update-PanelTray @{WatchHealth='采样失败'}; $txtBottomStatus.Text = "采样失败: $($_.Exception.Message)" }
    finally { $script:sampleTask = $null }
  }
  if (-not $script:forceSample -and [DateTime]::UtcNow -lt $script:nextSample) { return }
  $script:sampler.Commands.Clear()
  $script:sampler.Streams.Error.Clear()
  [void]$script:sampler.AddScript($sampleCode).AddArgument((Join-Path $here 'Guard.Core.ps1')).AddArgument((Get-SafePort)).AddArgument($script:forceSample).AddArgument($PSCommandPath).AddArgument([string]$cboLogFilter.SelectedItem.Tag)
  $script:sampleTask = $script:sampler.BeginInvoke()
  $script:forceSample = $false
  $script:nextSample = [DateTime]::UtcNow.AddMilliseconds(1500)
}

function Get-DirectStatus($connections, [string]$processName, $tcpExits, $addressKinds) {
  $directTun = 0
  $pending = $null
  $local = $null
  foreach ($c in $connections) {
    $ip = [string]$c.RemoteAddress
    $endpoint = "${ip}:$($c.RemotePort)"
    $key = "$processName|$($c.LocalAddress)|$($c.LocalPort)|$($c.RemotePort)"
    $exit = if ($tcpExits) { $tcpExits[$key] }
    if ($exit -ieq 'DIRECT' -or $exit -ieq 'CN 直连') { $directTun++; continue }
    if ($exit) { return @{ Status='⚠ 仍走代理'; Detail=$exit; Risk=$true } }
    $kind = $addressKinds[$ip]
    if ($kind -ne 'Direct' -and $kind -ne 'CN') {
      $pending = $endpoint
    } elseif ($kind -eq 'CN') {
      $local = $endpoint
    } else {
      return @{ Status='⚠ 含海外直连'; Detail=$endpoint; Risk=$true }
    }
  }
  if ($pending) { return @{ Status='◐ 出口待确认'; Detail=$pending; Risk=$false } }
  $detail = if ($directTun) { 'DIRECT · 经 Clash 转发' } else { "本地直连 $local" }
  return @{ Status="● 直连正常 ($($connections.Count))"; Detail=$detail; Risk=$false }
}

function Show-Sample($sample) {
  Update-PanelTray $sample
  $port = $sample.Port
  $rc = $sample.RuleCount
  $allProcs = $sample.Processes
  $allConns = $sample.Connections
  $clashExitByProc = $sample.Exits
  $selectedMode = switch ($cboMode.SelectedIndex) { 1 { 'Guard' } 2 { 'Lock' } default { 'KillSwitch' } }
  $modeName = if ($cfg -and $cfg.mode) { [string]$cfg.mode } else { $selectedMode }
  $modePending = ($selectedMode -ne $modeName)
  if ($sample.Log -ne $script:lastLogText) {
    $atBottom = ($txtLog.ExtentHeight -le $txtLog.ViewportHeight) -or (($txtLog.VerticalOffset + $txtLog.ViewportHeight) -ge ($txtLog.ExtentHeight - 24))
    $script:lastLogText = $sample.Log
    $txtLog.Text = $sample.Log
    if ($atBottom) { $txtLog.ScrollToEnd() }
  }
  $pidMap = @{}
  $namePids = @{}
  foreach ($p in $allProcs) {
    $pidMap[$p.Id] = $p
    $low = $p.Name.ToLower()
    if (-not $namePids.ContainsKey($low)) { $namePids[$low] = New-Object System.Collections.Generic.List[int] }
    [void]$namePids[$low].Add($p.Id)
  }

  $connByPid = @{}
  foreach ($c in $allConns) {
    $procId = [int]$c.OwningProcess
    if (-not $connByPid.ContainsKey($procId)) { $connByPid[$procId] = New-Object System.Collections.Generic.List[object] }
    [void]$connByPid[$procId].Add($c)
  }

  $managedSet = New-Object 'System.Collections.Generic.HashSet[string]'
  $cntSafe = 0; $cntDirect = 0; $cntTun = 0; $cntLeak = 0; $tun = $false

  foreach ($r in $table.Rows) {
    if ($r.RowState -eq 'Deleted') { continue }
    $enabled = [bool]$r['启用']
    $procRaw = [string]$r['进程名']
    $grpRaw  = [string]$r['指定出口']
    $baseLow = ($procRaw -replace '\.exe$', '').Trim().ToLower()
    $exeLow  = $procRaw.Trim().ToLower()
    if ($baseLow) { [void]$managedSet.Add($baseLow) }

    $stText = '○ 未运行'; $detail = '-'
    if (-not $enabled) {
      $stText = '○ 已停用'
    } elseif ($baseLow -and $namePids.ContainsKey($baseLow)) {
      $pids = $namePids[$baseLow]
      $conns = @()
      foreach ($procId in $pids) { if ($connByPid.ContainsKey($procId)) { $conns += $connByPid[$procId] } }
      $clashLeaf = if ($exeLow -and $clashExitByProc.ContainsKey($exeLow)) { $clashExitByProc[$exeLow] } else { '' }
      $leafHint = if ($clashLeaf) { Get-ClashNodeIpHint $clashLeaf } else { '' }
      $clashLabel = if ($clashLeaf) { if ($leafHint) { "$clashLeaf ($leafHint)" } else { $clashLeaf } } else { '' }

      if ($conns.Count -eq 0) {
        $stText = '◐ 运行中 · 出口待确认'
        $detail = if ($clashLabel) { $clashLabel } else { "PID $($pids[0])" }
      } else {
        $hitCn = @(); $hitFake = @(); $hitDir = @(); $hitPx = @(); $hitUnknown = @()
        foreach ($c in $conns) {
          $ip = [string]$c.RemoteAddress
          $ep = "${ip}:$($c.RemotePort)"
          switch ($sample.AddressKinds[$ip]) {
            'Proxy' { $hitPx += $ep }
            'TUN' { $hitFake += $ep; $tun = $true }
            'CN' { $hitCn += $ep }
            'Direct' { $hitDir += $ep }
            default { $hitUnknown += $ep }
          }
        }
        if ($grpRaw -ieq 'DIRECT' -or $grpRaw -ieq 'CN 直连') {
          $direct = Get-DirectStatus $conns ($baseLow + '.exe') $sample.TcpExits $sample.AddressKinds
          $stText = $direct.Status
          $detail = $direct.Detail
          if ($direct.Risk) { $cntLeak++ }
        } elseif ($hitCn.Count -gt 0) {
          $cntLeak++; $stText = "✖ 泄露CN! ($($hitCn.Count))"; $detail = "直连CN $($hitCn[0])"
        } elseif ($hitFake.Count -gt 0) {
          $cntTun++; $stText = "◐ TUN接管 ($($hitFake.Count))"; $detail = if ($clashLabel) { $clashLabel } else { "fake-ip $($hitFake[0])" }
        } elseif ($hitDir.Count -gt 0) {
          $cntDirect++; $stText = "▲ 直连海外 ($($hitDir.Count))"; $detail = "直连 $($hitDir[0])"
        } elseif ($hitUnknown.Count -gt 0) {
          $stText = '◐ IP 地区待确认'; $detail = $hitUnknown[0]
        } else {
          $cntSafe++; $stText = "● 仅观察到代理 ($($hitPx.Count))"; $detail = if ($clashLabel) { $clashLabel } else { "代理 $($hitPx[0])" }
        }
      }
    }

    if ([string]$r['实时状态'] -ne $stText) { $r['实时状态'] = $stText }
    if ($table.Columns.Contains('状态级别')) {
      $stLv = if ($stText.StartsWith('✖')) { 'bad' } elseif ($stText.StartsWith('▲') -or $stText.StartsWith('⚠')) { 'warn' } elseif ($stText.StartsWith('◐')) { 'tun' } elseif ($stText.StartsWith('●')) { 'ok' } else { 'idle' }
      if ([string]$r['状态级别'] -ne $stLv) { $r['状态级别'] = $stLv }
    }
    if ([string]$r['当前出口IP'] -ne $detail) { $r['当前出口IP'] = $detail }
  }

  # ---- 2. 更新左侧全机软件实时 IP 监测 ----
  $byProc = @{}
  foreach ($c in $allConns) {
    $ip = [string]$c.RemoteAddress
    $rport = [int]$c.RemotePort
    # 对全机监测：回环地址只统计连接到代理端口的流量，忽略内部 IPC
    if ($sample.AddressKinds[$ip] -eq 'Proxy' -and $rport -ne $port) { continue }
    $procId = [int]$c.OwningProcess
    $pObj = $pidMap[$procId]
    $pName = if ($pObj) { $pObj.Name + '.exe' } else { "pid-$procId" }
    $pKey = $pName.ToLower()
    if (-not $byProc.ContainsKey($pKey)) {
      $byProc[$pKey] = @{
        Name = $pName
        Base = if ($pObj) { $pObj.Name.ToLower() } else { '' }
        Pid  = $procId
        CN   = New-Object System.Collections.Generic.List[string]
        Dir  = New-Object System.Collections.Generic.List[string]
        Tun  = New-Object System.Collections.Generic.List[string]
        Px   = New-Object System.Collections.Generic.List[string]
        Unknown = New-Object System.Collections.Generic.List[string]
      }
    }
    $ep = "${ip}:$rport"
    $bucket = $byProc[$pKey]
    switch ($sample.AddressKinds[$ip]) {
      'Proxy' { [void]$bucket.Px.Add($ep) }
      'TUN' { [void]$bucket.Tun.Add($ep); $tun = $true }
      'CN' { [void]$bucket.CN.Add($ep) }
      'Direct' { [void]$bucket.Dir.Add($ep) }
      default { [void]$bucket.Unknown.Add($ep) }
    }
  }

  $gList = New-Object System.Collections.Generic.List[object]
  foreach ($k in $byProc.Keys) {
    $b = $byProc[$k]
    $total = $b.CN.Count + $b.Dir.Count + $b.Tun.Count + $b.Px.Count + $b.Unknown.Count
    if ($total -eq 0) { continue }

    $cat = 'Proxy'; $bText = "代理:$port"; $bBg = '#DCF2DF'; $bFg = '#216244'; $pri = 3; $epList = $b.Px
    if ($b.CN.Count -gt 0) {
      $cat = 'CN'; $bText = "直连CN ($($b.CN.Count))"; $bBg = '#FCE4E7'; $bFg = '#992A3B'; $pri = 0; $epList = $b.CN
    } elseif ($b.Dir.Count -gt 0) {
      $cat = 'Direct'; $bText = "直连海外 ($($b.Dir.Count))"; $bBg = '#FFEDD9'; $bFg = '#794012'; $pri = 1; $epList = $b.Dir
    } elseif ($b.Tun.Count -gt 0) {
      $cat = 'TUN'; $bText = "TUN虚拟IP ($($b.Tun.Count))"; $bBg = '#DFEDFB'; $bFg = '#255688'; $pri = 2; $epList = $b.Tun
    } elseif ($b.Unknown.Count -gt 0) {
      $cat = 'Unknown'; $bText = 'IP 地区待确认'; $bBg = '#F0F0F3'; $bFg = '#55555D'; $pri = 4; $epList = $b.Unknown
    }

    $firstEp = $epList[0]
    $extra = if ($total -gt 1) { " (+$($total - 1))" } else { '' }
    $mBadge = if ($b.Base -and $managedSet.Contains($b.Base)) { '[受管]' } else { '' }

    $gList.Add([pscustomobject]@{
      ProcessName     = $b.Name
      BaseName        = $b.Base
      SamplePid       = $b.Pid
      ManagedBadge    = $mBadge
      Category        = $cat
      Priority        = $pri
      ConnCount       = $total
      BadgeText       = $bText
      BadgeBg         = $bBg
      BadgeFg         = $bFg
      EndpointSummary = "$firstEp$extra"
    })
  }

  $script:globalItems = @($gList | Sort-Object Priority, @{Expression='ConnCount'; Descending=$true}, ProcessName)
  Render-GlobalList

  # ---- 3. 更新顶部卡片、真实状态点与状态栏 ----
  $watchOk = ($sample.WatchHealth -eq '监控中')
  $txtHeroMode.Text = $modeName
  if ($badgeModePending) { $badgeModePending.Visibility = if ($modePending) { 'Visible' } else { 'Collapsed' } }
  Set-Dot $dotHeroOn  $(if ($watchOk) { 'ok' } else { 'bad' })
  Set-Dot $dotCtrlWatch $(if ($watchOk) { 'ok' } else { 'bad' })
  if ($txtHeroOn) { $txtHeroOn.Text = if ($watchOk) { '运行中' } else { '未运行' } }

  $txtTripStatus.Text = Format-TripStatus $sample.TripState
  $txtTripStatus.Visibility = if ($txtTripStatus.Text) { 'Visible' } else { 'Collapsed' }
  $txtHeroWatch.Text = if ($sample.WatchId) { "$($sample.WatchHealth) (PID $($sample.WatchId))" } else { "$($sample.WatchHealth)" }
  $txtHeroSafe.Text = [string]$cntSafe
  Set-Dot $dotProxySafe $(if ($cntSafe -gt 0) { 'ok' } else { 'idle' })
  $pxTag = if ($sample.ProxyAlive) { '在线' } else { '离线' }
  $script:lastRuleSummary = "端口 $port $pxTag · 防火墙规则 $rc 条"

  $riskKind = if ($cntLeak -gt 0) { 'bad' } elseif ($cntDirect -gt 0) { 'warn' } else { 'ok' }
  $script:lastRiskKind = $riskKind
  $window.FindName('riskCard').Background = if ($cntLeak -gt 0) { $window.Resources['RiskLeak'] } elseif ($cntDirect -gt 0) { $window.Resources['RiskDirect'] } else { $window.Resources['RiskQuiet'] }
  Set-Dot $dotRisk $riskKind
  $txtHeroRisk.Text = "CN 泄露 $cntLeak · 直连 $cntDirect"
  $txtHeroRisk.Foreground = if ($cntLeak -gt 0) { $script:BrushDanger } elseif ($cntDirect -gt 0) { $script:BrushWarn } else { $script:BrushDark }
  $txtHeroTun.Text = if ($tun) { "⚠ TUN已开启 (198.18.x 虚拟IP)" } else { '系统代理 / 显式代理正常' }

  Set-Dot $dotTopProxy $(if ($sample.ProxyAlive) { 'ok' } else { 'bad' })
  $txtTopProxy.Text = "代理 $port · $pxTag"
  $txtTopProxy.Foreground = if ($sample.ProxyAlive) { $script:BrushOk } else { $script:BrushDanger }
  $txtTopRules.Text = "规则: $rc 条"
  if ($txtKpiTotalApps)     { $txtKpiTotalApps.Text     = "$($table.Rows.Count) 个" }
  if ($txtKpiSafeApps)      { $txtKpiSafeApps.Text      = "$cntSafe 个" }
  if ($txtKpiMode)          { $txtKpiMode.Text          = $modeName }
  if ($txtKpiRules)         { $txtKpiRules.Text         = "$rc 条" }
  if ($txtHeroRuleNum)      { $txtHeroRuleNum.Text      = [string]$rc }
  if ($txtHeroManagedCount) { $txtHeroManagedCount.Text = "$($table.Rows.Count) 个受管进程" }
  if ($txtHeroExitPin)      { $txtHeroExitPin.Text      = "出口代理 · 端口 $port ($pxTag)" }

  if ($tun) {
    if ($modeName -eq 'KillSwitch') {
      $txtTunBanner.Text = '✓ Clash TUN 已开启 · KillSwitch 兼容'
      $txtTunBanner.Foreground = $script:BrushOk
      if ($tunAlertBanner) { $tunAlertBanner.Visibility = 'Collapsed' }
    } else {
      $warnMsg = '⚠ 检测到 Clash TUN (198.18.x.x)，当前模式下 CN 判定与 Lock 规则将失效，请切回 KillSwitch 或关闭 TUN。'
      $txtTunBanner.Text = '⚠ TUN 与当前模式冲突'
      $txtTunBanner.Foreground = $script:BrushWarn
      if ($tunAlertBanner) { $txtTunAlertBanner.Text = $warnMsg; $tunAlertBanner.Visibility = 'Visible' }
    }
  } else {
    $txtTunBanner.Text = ''
    if ($tunAlertBanner) { $tunAlertBanner.Visibility = 'Collapsed' }
  }
  if ($txtLogPreview -and (-not $txtLog.Text -or -not $txtLog.Text.Trim())) { $txtLogPreview.Text = "上次采样: " + (Get-Date -Format "HH:mm:ss") + " · 暂无新日志" }
  $txtBottomStatus.Text = "关闭窗口不会停止后台 Watch   |   CN 网段表: " + $(if (Test-Path $CnList) { '已缓存' } else { '未下载' }) + "   |   全机联网进程: $($script:globalItems.Count)"
}

# ---- 事件绑定 ----
$closeDrawer = { $riskDrawerOverlay.Visibility = 'Collapsed' }
$window.FindName('btnRiskDetails').Add_Click({
  $drawerProxy.Text = $txtTopProxy.Text
  $drawerRules.Text = if ($script:lastRuleSummary) { $script:lastRuleSummary } else { $txtTopRules.Text }
  $drawerTun.Text   = if ($txtTunBanner.Text) { $txtTunBanner.Text } else { $txtHeroTun.Text }
  $tl = Get-RealTimelineBuckets
  if ($lstDrawerTimeline) { $lstDrawerTimeline.ItemsSource = $tl.Items }
  $drawerRisk.Text  = "$($txtHeroRisk.Text) · 近1小时熔断 $($tl.Trips) 次 / 恢复 $($tl.Recovers) 次"
  $rk = if ($script:lastRiskKind) { $script:lastRiskKind } else { 'idle' }
  Set-Dot $dotDrawerRisk $rk
  $drawerBadgeText.Text = switch ($rk) { 'ok' { '安全 · 未发现越界' } 'warn' { '存在直连 · 建议复核' } 'bad' { '告警 · 存在 CN 泄露' } default { '待确认' } }
  $riskDrawerOverlay.Visibility = 'Visible'
})
$btnCloseDrawer.Add_Click($closeDrawer)
$riskDrawerBackdrop.Add_MouseLeftButtonDown($closeDrawer)
$txtLog.Add_TextChanged({
  if ($txtLogPreview -and $txtLog.Text) {
    $lines = $txtLog.Text -split "`r?`n" | Where-Object { $_.Trim() }
    if ($lines.Count -gt 0) { $txtLogPreview.Text = $lines[-1] }
  }
})
$window.FindName('btnDrawerAudit').Add_Click({
  & $closeDrawer
  $btnAudit.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
})
$window.FindName('btnDrawerReport').Add_Click({
  & $closeDrawer
  $window.FindName('btnReport').RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
})
$window.FindName('btnHealthRefresh').Add_Click({ Refresh-HealthView })
$window.FindName('btnHealthNetCheck').Add_Click({ $btnCheck.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)) })
$window.FindName('btnHealthAudit').Add_Click({ $btnAudit.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)) })
$window.FindName('btnHealthDiag').Add_Click({ $btnDiag.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)) })
$window.Add_PreviewKeyDown({
  param($sender, $eventArgs)
  if ($eventArgs.Key -eq 'Escape' -and $riskDrawerOverlay.Visibility -eq 'Visible') {
    & $closeDrawer
    $eventArgs.Handled = $true
  } elseif (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0) {
    switch ($eventArgs.Key) {
      'S'  { $btnSave.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)); $eventArgs.Handled = $true }
      'D1' { Set-ActiveTab 'overview'; $eventArgs.Handled = $true }
      'D2' { Set-ActiveTab 'apps'; $eventArgs.Handled = $true }
      'D3' { Set-ActiveTab 'health'; $eventArgs.Handled = $true }
      'D4' { Set-ActiveTab 'supply'; $eventArgs.Handled = $true }
      'D5' { Set-ActiveTab 'settings'; $eventArgs.Handled = $true }
      'D6' { Set-ActiveTab 'logs'; $eventArgs.Handled = $true }
    }
  }
})
$btnTabOverview.Add_Click({ Set-ActiveTab 'overview' })
$btnTabApps.Add_Click({ Set-ActiveTab 'apps' })
$btnTabSupply.Add_Click({ Set-ActiveTab 'supply' })
$btnTabSettings.Add_Click({ Set-ActiveTab 'settings' })
$btnTabLogs.Add_Click({ Set-ActiveTab 'logs' })

$btnSupplyRefresh.Add_Click({ Refresh-SupplyView })
$btnSupplyScan.Add_Click({ Show-ScanAiDialog })
$btnSettingsScan.Add_Click({ Show-ScanAiDialog })
$btnOpenDataDir.Add_Click({ try { Start-Process explorer.exe $script:DataDir } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null } })

$btnSetRefreshNodes.Add_Click({ Refresh-SettingsNodes; Init-ExitSelector; $txtSettingsStatus.Text = '已从当前 Clash 订阅刷新节点列表 · ' + (Get-Date -Format 'HH:mm:ss') })

function Save-SettingsCore {
  $cboMode.SelectedIndex = $cboSetMode.SelectedIndex
  $cboRegion.SelectedIndex = $cboSetRegion.SelectedIndex
  $txtPort.Text = $txtSetPort.Text
  $txtInterval.Text = $txtSetInterval.Text
  $chkKill.IsChecked = [bool]$chkSetKill.IsChecked
  $cfg.clashGuard = [bool]$chkSetClashGuard.IsChecked
  $pickedNode = if ($cboSetEgressNode.SelectedItem) { [string]$cboSetEgressNode.SelectedItem.Tag } else { '' }
  $cfg | Add-Member -NotePropertyName egressNode -NotePropertyValue $pickedNode -Force
  if ($chkSetAutoStart.IsChecked -ne $chkWatchLogon.IsChecked) {
    $chkWatchLogon.IsChecked = [bool]$chkSetAutoStart.IsChecked
  }
  $btnSave.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
}

$btnSaveSettings.Add_Click({
  try {
    Save-SettingsCore
    $txtSettingsStatus.Text = '设置已保存 · ' + (Get-Date -Format 'HH:mm:ss')
  } catch {
    $txtSettingsStatus.Text = '保存失败: ' + $_.Exception.Message
  }
})

$btnSettingsApplyClash.Add_Click({
  try {
    Save-SettingsCore
    $r = Invoke-PanelApply Apply
    $txtSettingsStatus.Text = '已保存并写入 Clash · ' + (Get-Date -Format 'HH:mm:ss')
    [System.Windows.MessageBox]::Show(($r -join [Environment]::NewLine), '写入 Clash 规则') | Out-Null
    Update-State
  } catch [System.OperationCanceledException] {
    $txtSettingsStatus.Text = '已取消，未写入 Clash · ' + (Get-Date -Format 'HH:mm:ss')
  } catch {
    $txtSettingsStatus.Text = '写入失败: ' + $_.Exception.Message
    [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null
  }
})

$lstSupplyCards.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
  param($s, $e)
  $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
  if (-not $btn -or -not $btn.Tag) { return }
  $tag = [string]$btn.Tag
  try {
    if ($tag.StartsWith('open:')) {
      $target = $tag.Substring(5)
      if (Test-Path -LiteralPath $target) { Start-Process $target }
      else { [System.Windows.MessageBox]::Show("目标不存在：$target", '文件补给站') | Out-Null }
    } elseif ($tag.StartsWith('url:')) {
      Start-Process $tag.Substring(4)
    } elseif ($tag -eq 'action:cnlist') {
      Ensure-CnList -Force
      Refresh-SupplyView
      [System.Windows.MessageBox]::Show('CN 网段表已更新到最新。', '文件补给站') | Out-Null
    }
  } catch {
    [System.Windows.MessageBox]::Show($_.Exception.Message, '文件补给站') | Out-Null
  }
})

$btnFltAll.Add_Click({ Set-GlobalFilter 'all' })
$btnFltCn.Add_Click({ Set-GlobalFilter 'cn' })
$btnFltDir.Add_Click({ Set-GlobalFilter 'dir' })
$btnFltProxy.Add_Click({ Set-GlobalFilter 'proxy' })

$txtProcSearch.Add_TextChanged({
  $txtSearchHint.Visibility = if ([string]::IsNullOrEmpty($txtProcSearch.Text)) { 'Visible' } else { 'Collapsed' }
  Render-GlobalList
})

function Set-ProcessCnDirect([string]$procName, [int]$samplePid) {
  if (-not $procName) { return }
  if (Test-ProtectedAiProcess $procName) {
    [System.Windows.MessageBox]::Show("[$procName] 是受保护的 AI 软件，禁止设为 CN 直连。", 'AgentEgressGuard') | Out-Null
    return
  }
  $hitRow = $null
  foreach ($r in $table.Rows) {
    if ($r.RowState -ne 'Deleted' -and ([string]$r['进程名']).Equals($procName, [StringComparison]::OrdinalIgnoreCase)) {
      $hitRow = $r; break
    }
  }
  $addedRow = $null
  $prevEnabled = $null
  $prevExit = $null
  if ($hitRow) {
    $prevEnabled = $hitRow['启用']
    $prevExit = $hitRow['指定出口']
    $hitRow['启用'] = $true
    $hitRow['指定出口'] = 'CN 直连'
  } else {
    $fullPath = ''
    if ($samplePid -gt 0) {
      try {
        $pObj = Get-Process -Id $samplePid -ErrorAction SilentlyContinue
        if ($pObj -and $pObj.Path) { $fullPath = [string]$pObj.Path }
      } catch { }
    }
    $dispName = [IO.Path]::GetFileNameWithoutExtension($procName)
    $addedRow = $table.Rows.Add($true, $dispName, $procName, 'CN 直连', '○ 检测中', '-', $fullPath, '国内直连防卡顿')
  }
  $rollbackRow = {
    if ($addedRow) { $table.Rows.Remove($addedRow) }
    elseif ($hitRow) { $hitRow['启用'] = $prevEnabled; $hitRow['指定出口'] = $prevExit }
    Sync-Config -Draft
  }
  try {
    Sync-Config -Draft
    $r = Invoke-PanelApply Apply -WithFirewall:((Get-RuleCount) -gt 0)
    Update-State -ForceRules
    [System.Windows.MessageBox]::Show("已将 [$procName] 设为【CN 直连】并写入 Clash 规则。`n`n" + (($r | Select-Object -First 3) -join [Environment]::NewLine), '⚡ CN 直连') | Out-Null
  } catch [System.OperationCanceledException] {
    & $rollbackRow
  } catch {
    & $rollbackRow
    [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null
  }
}

$btnSetCnFromMonitor.Add_Click({
  $sel = $lstGlobalProcs.SelectedItem
  if (-not $sel) {
    [System.Windows.MessageBox]::Show('请先在右侧「实时联网进程」列表选中一个运行中的软件。', 'AgentEgressGuard') | Out-Null
    return
  }
  Set-ProcessCnDirect ([string]$sel.ProcessName) ([int]$sel.SamplePid)
})

$lstGlobalProcs.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
  param($sender, $e)
  $src = $e.OriginalSource
  while ($src -and -not ($src -is [System.Windows.Controls.Button])) {
    $src = [System.Windows.Media.VisualTreeHelper]::GetParent($src)
  }
  if ($src -is [System.Windows.Controls.Button] -and $src.Tag) {
    $e.Handled = $true
    $pName = [string]$src.Tag
    $itemPid = 0
    foreach ($it in $script:globalItems) {
      if ($it.ProcessName -eq $pName) { $itemPid = [int]$it.SamplePid; break }
    }
    Set-ProcessCnDirect $pName $itemPid
  }
})

$btnAddFromMonitor.Add_Click({
  $sel = $lstGlobalProcs.SelectedItem
  if (-not $sel) {
    [System.Windows.MessageBox]::Show('请先在右侧「实时联网进程」列表选中一个运行中的软件。', 'AgentEgressGuard') | Out-Null
    return
  }
  $procName = [string]$sel.ProcessName
  foreach ($r in $table.Rows) {
    if ($r.RowState -ne 'Deleted' -and ([string]$r['进程名']).Equals($procName, [StringComparison]::OrdinalIgnoreCase)) {
      [System.Windows.MessageBox]::Show("$procName 已在受管清单中。", 'AgentEgressGuard') | Out-Null
      return
    }
  }
  $fullPath = ''
  try {
    $pObj = Get-Process -Id ([int]$sel.SamplePid) -ErrorAction SilentlyContinue
    if ($pObj -and $pObj.Path) { $fullPath = [string]$pObj.Path }
  } catch { }
  $dispName = [IO.Path]::GetFileNameWithoutExtension($procName)
  [void]$table.Rows.Add($true, $dispName, $procName, 'Auto', '○ 检测中', '-', $fullPath, '从全机监测加入')
  Update-State
  [System.Windows.MessageBox]::Show("已加入受管清单：$procName`n记得点击【保存清单】并【应用防火墙规则】。", 'AgentEgressGuard') | Out-Null
})

$btnSave.Add_Click({
  Sync-Config
  [System.Windows.MessageBox]::Show('清单已保存。改动会在监视进程下一轮采样生效。', 'AgentEgressGuard') | Out-Null
})

$btnApply.Add_Click({
  try {
    Sync-Config -Draft
    $changes=@(Set-GuardRules $cfg -Preview)
    if (!(Show-GuardPanel '防火墙规则预览' (@("保存清单并应用 $($changes.Count) 项变更。关闭窗口取消。")+$changes) -Confirm)) { return }
    if ($cfg.mode -eq 'Lock' -and -not (Test-ProxyAlive ([int]$cfg.proxyPort))) {
      $ans = [System.Windows.MessageBox]::Show('代理端口 ' + $cfg.proxyPort + ' 没有监听。Lock 模式下这些程序会完全失去网络。仍然继续？', '确认', 'YesNo', 'Warning')
      if ($ans -ne 'Yes') { return }
    }
    Save-Config $cfg
    $made = Install-Rules $cfg
    Update-State -ForceRules
    [System.Windows.MessageBox]::Show(('已应用 ' + $made.Count + ' 个程序，规则共 ' + (Get-RuleCount) + ' 条。' + [Environment]::NewLine + ($made -join [Environment]::NewLine)), 'AgentEgressGuard') | Out-Null
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null }
})

function Get-WatchLogonTask {
  Get-ScheduledTask -TaskName $script:WatchTaskName -TaskPath '\' -ErrorAction SilentlyContinue
}

function Set-WatchLogonEnabled($task, [bool]$enabled) {
  $logon = @($task.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' })
  if ($logon.Count -ne 1) { throw '计划任务缺少唯一登录触发器。' }
  $logon[0].Enabled = $enabled
  foreach ($trigger in $task.Triggers) {
    if ($trigger.Id -eq 'WatchRecovery') { $trigger.Enabled = $enabled }
  }
  Set-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -Trigger $task.Triggers -ErrorAction Stop | Out-Null
}

function Update-WatchLogonToggle {
  $task = Get-WatchLogonTask
  $logon = @($task.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' })
  $chkWatchLogon.IsEnabled = ($logon.Count -eq 1 -and $task.Settings.Enabled)
  $chkWatchLogon.IsChecked = ($chkWatchLogon.IsEnabled -and $logon[0].Enabled)
  $chkWatchLogon.ToolTip = if ($chkWatchLogon.IsEnabled) {
    '控制登录启动和每分钟恢复检查，不停止当前 Watch。'
  } else {
    '需要先注册并启用 AgentEgressGuard Watch 计划任务。'
  }
}

$chkWatchLogon.Add_Click({
  try {
    $task = Get-WatchLogonTask
    if (!$task -or !$task.Settings.Enabled) { throw 'Watch 计划任务不存在或已禁用。' }
    Set-WatchLogonEnabled $task ([bool]$chkWatchLogon.IsChecked)
  } catch {
    [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null
  } finally {
    Update-WatchLogonToggle
  }
})
Update-WatchLogonToggle

function Stop-WatchTask {
  Set-Content -LiteralPath (Get-WatchPauseFile) -Value 'manual stop' -Encoding ASCII
  $task = Get-ScheduledTask -ErrorAction Stop |
    Where-Object { $_.TaskPath -eq '\' -and $_.TaskName -eq $script:WatchTaskName }
  if ($task.State -in @('Running', 'Queued')) {
    Stop-ScheduledTask -InputObject $task
  }
}

$btnClear.Add_Click({
  $ans = [System.Windows.MessageBox]::Show("确认停止后台 Watch 并移除本工具创建的全部防火墙规则？`r`n此操作将解除所有出站保护。", '确认解除规则', 'YesNo', 'Warning')
  if ($ans -ne 'Yes') { return }
  try {
    Stop-WatchTask
    $w = Get-WatchProcess $PSCommandPath
    if ($w) {
      try { $w.Kill(); [void]$w.WaitForExit(3000) } catch { }
      Remove-Item -LiteralPath (Get-WatchPidFile) -ErrorAction SilentlyContinue
    }
    Clear-Rules
    Update-State -ForceRules
    [System.Windows.MessageBox]::Show('已停止后台守护并移除本工具创建的全部防火墙规则。', 'AgentEgressGuard') | Out-Null
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null }
})

$btnWatch.Add_Click({
  try {
    $watchLock = [IO.File]::Open(((Get-WatchPidFile) + '.lock'), 'OpenOrCreate','ReadWrite','None')
    Sync-Config
    $pause = Get-WatchPauseFile
    if (Test-Path -LiteralPath $pause) { Remove-Item -LiteralPath $pause }
    if (Get-WatchProcess $PSCommandPath) { [System.Windows.MessageBox]::Show('监视已在运行。', 'AgentEgressGuard') | Out-Null; return }
    $arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '" -Watch'
    Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -WindowStyle Hidden
    Update-State
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null }
    finally { if ($watchLock) { $watchLock.Dispose() } }
})

$btnStop.Add_Click({
  $ans = [System.Windows.MessageBox]::Show("确认停止后台监视守护进程？停止后将不再自动巡检与熔断。", '确认停止监视', 'YesNo', 'Question')
  if ($ans -ne 'Yes') { return }
  try {
    $watchLock = [IO.File]::Open(((Get-WatchPidFile) + '.lock'), 'OpenOrCreate','ReadWrite','None')
    Stop-WatchTask
    $w = Get-WatchProcess $PSCommandPath
    if ($w) { $w.Kill(); if (-not $w.WaitForExit(3000)) { throw '守护尚未退出' } }
    Remove-Item -LiteralPath (Get-WatchPidFile) -ErrorAction SilentlyContinue
    Update-State
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null }
    finally { if ($watchLock) { $watchLock.Dispose() } }
})

$btnAdd.Add_Click({
  [void]$table.Rows.Add($true, 'NewAgent', 'NewAgent.exe', 'Auto', '○ 未运行', '-', '', '手动添加')
})

$btnDel.Add_Click({
  $drv = $gridApps.SelectedItem
  if ($drv -is [System.Data.DataRowView]) { $drv.Row.Delete() }
})

function Show-ScanAiDialog {
  try {
    $cands = @(Get-InstalledCandidates)
    $existing = @{}
    foreach ($r in $table.Rows) {
      if ($r.RowState -eq 'Deleted') { continue }
      $existing[[string]$r['程序路径']] = $true; $existing[[string]$r['进程名']] = $true
    }
    $scanItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
    foreach ($c in $cands) {
      $already = $existing.ContainsKey($c.path) -or $existing.ContainsKey($c.process)
      $scanItems.Add([pscustomobject]@{
        Selected = (-not $already)
        Already  = $already
        Status   = if ($already) { '已在清单' } else { '待添加' }
        Name     = [string]$c.name
        Process  = [string]$c.process
        Path     = [string]$c.path
        Note     = [string]$c.note
      })
    }
    if ($scanItems.Count -eq 0) {
      [System.Windows.MessageBox]::Show('本机未扫描到受支持的 AI 软件。你可在「文件补给站」下载，或使用「浏览 exe...」手动添加。', '一键扫描 AI 软件') | Out-Null
      return
    }
    $dlgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="一键扫描 AI 软件 — 选择要添加的项目" Width="760" Height="460"
        WindowStartupLocation="CenterOwner" Background="#F5F7FA" FontFamily="Microsoft YaHei UI">
  <Grid Margin="18">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <StackPanel Grid.Row="0" Margin="0,0,0,12">
      <TextBlock Text="已扫描到本机 AI 软件" FontSize="16" FontWeight="Bold" Foreground="#0E1013"/>
      <TextBlock Text="勾选需要纳管的项目后点击「确认添加」；取消勾选的项目不会被加入清单" FontSize="12" Foreground="#525866" Margin="0,3,0,0"/>
    </StackPanel>
    <DataGrid x:Name="dgScan" Grid.Row="1" AutoGenerateColumns="False" CanUserAddRows="False"
              Background="#FFFFFF" BorderBrush="#E4E8F0" BorderThickness="1" RowHeight="34"
              GridLinesVisibility="Horizontal" HorizontalGridLinesBrush="#EEF1F6">
      <DataGrid.Columns>
        <DataGridCheckBoxColumn Header="添加" Binding="{Binding Selected, UpdateSourceTrigger=PropertyChanged}" Width="56"/>
        <DataGridTextColumn Header="状态" Binding="{Binding Status}" IsReadOnly="True" Width="76"/>
        <DataGridTextColumn Header="名称" Binding="{Binding Name}" IsReadOnly="True" Width="130"/>
        <DataGridTextColumn Header="进程名" Binding="{Binding Process}" IsReadOnly="True" Width="140"/>
        <DataGridTextColumn Header="程序路径" Binding="{Binding Path}" IsReadOnly="True" Width="*"/>
      </DataGrid.Columns>
    </DataGrid>
    <DockPanel Grid.Row="2" Margin="0,12,0,0">
      <StackPanel DockPanel.Dock="Left" Orientation="Horizontal">
        <Button x:Name="btnScanAll" Content="全选未添加" Padding="12,6" Margin="0,0,8,0"/>
        <Button x:Name="btnScanNone" Content="全不选" Padding="12,6"/>
      </StackPanel>
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="btnScanCancel" Content="取消" Padding="14,6" Margin="0,0,8,0"/>
        <Button x:Name="btnScanOk" Content="确认添加并保存" Background="#0B0C0E" Foreground="#FFFFFF" FontWeight="SemiBold" Padding="14,6"/>
      </StackPanel>
    </DockPanel>
  </Grid>
</Window>
"@
    $dlg = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader ([xml]$dlgXaml)))
    $dlg.Owner = $window
    $dgScan = $dlg.FindName('dgScan')
    $dgScan.ItemsSource = $scanItems
    $dlg.FindName('btnScanAll').Add_Click({ foreach ($it in $scanItems) { $it.Selected = (-not $it.Already) }; $dgScan.Items.Refresh() })
    $dlg.FindName('btnScanNone').Add_Click({ foreach ($it in $scanItems) { $it.Selected = $false }; $dgScan.Items.Refresh() })
    $dlg.FindName('btnScanCancel').Add_Click({ $dlg.DialogResult = $false; $dlg.Close() })
    $dlg.FindName('btnScanOk').Add_Click({ $dlg.DialogResult = $true; $dlg.Close() })
    if ($dlg.ShowDialog() -eq $true) {
      $added = 0
      foreach ($it in $scanItems) {
        if (-not $it.Selected -or $it.Already) { continue }
        if ($existing.ContainsKey($it.Path) -or $existing.ContainsKey($it.Process)) { continue }
        [void]$table.Rows.Add($true, $it.Name, $it.Process, 'Auto', '○ 检测中', '-', $it.Path, $it.Note)
        $existing[$it.Path] = $true; $existing[$it.Process] = $true
        $added++
      }
      if ($added -gt 0) {
        $btnSave.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
      }
      [System.Windows.MessageBox]::Show("已添加 $added 个选中项目。", '一键扫描 AI 软件') | Out-Null
    }
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null }
}

$btnScan.Add_Click({ Show-ScanAiDialog })

$btnPick.Add_Click({
  $dlg = New-Object System.Windows.Forms.OpenFileDialog
  $dlg.Filter = '可执行文件 (*.exe)|*.exe'
  if ($dlg.ShowDialog() -eq 'OK') {
    $drv = $gridApps.SelectedItem
    if ($drv -is [System.Data.DataRowView]) {
      $drv.Row['程序路径'] = $dlg.FileName
      $drv.Row['进程名'] = [IO.Path]::GetFileName($dlg.FileName)
      if (-not $drv.Row['名称']) { $drv.Row['名称'] = [IO.Path]::GetFileNameWithoutExtension($dlg.FileName) }
    } else {
      [void]$table.Rows.Add($true, [IO.Path]::GetFileNameWithoutExtension($dlg.FileName), [IO.Path]::GetFileName($dlg.FileName), 'Auto', '○ 检测中', '-', $dlg.FileName, '浏览添加')
    }
  }
})

$btnCheck.Add_Click({
  $btnCheck.IsEnabled = $false
  $btnCheck.Content = '自检中...'
  $port = Get-SafePort
  $corePath = Join-Path $here 'Guard.Core.ps1'
  $ps = [PowerShell]::Create()
  [void]$ps.AddScript({
    param($core, $p)
    . $core
    Get-EgressInfo $p
  }).AddArgument($corePath).AddArgument($port)
  $iar = $ps.BeginInvoke()

  $poll = New-Object System.Windows.Threading.DispatcherTimer
  $poll.Interval = [TimeSpan]::FromMilliseconds(200)
  $poll.Tag = @{ ps = $ps; iar = $iar }
  $poll.Add_Tick({
    param($sender, $e)
    $st = $sender.Tag
    if (-not $st.iar.IsCompleted) { return }
    $sender.Stop()
    try {
      $res = $st.ps.EndInvoke($st.iar)
      $info = $res | Select-Object -First 1
      $msg = '直连出口: ' + $info.direct + [Environment]::NewLine +
             '代理出口: ' + $info.proxy + [Environment]::NewLine + [Environment]::NewLine
      if ($info.directCn -eq $true) { $msg += '直连出口在 CN：Lock 模式必须依赖可用代理，否则会断网；且任何不经过代理的请求都会被对方判为 CN。' + [Environment]::NewLine }
      if ($info.proxyCn -eq $true) { $msg += '代理出口仍在 CN：这个节点不解决问题，换节点（住宅/家宽、非 CN 归属）再试。' + [Environment]::NewLine }
      if ($info.proxy -like 'port *') { $msg += '代理端口不通：先启动代理软件，或把“代理端口”改成实际监听端口。' }
      [System.Windows.MessageBox]::Show($msg, '网络自检') | Out-Null
    } catch {
      [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null
    } finally {
      $st.ps.Dispose()
      $btnCheck.Content = '网络自检'
      $btnCheck.IsEnabled = $true
    }
  })
  $poll.Start()
})

$btnAudit.Add_Click({
  $ans = [System.Windows.MessageBox]::Show("将扫描并直接清除越界防火墙规则，确认继续？", '审计并清除', 'YesNo', 'Question')
  if ($ans -ne 'Yes') { return }
  try {
    $bad = Invoke-Audit -Fix
    [System.Windows.MessageBox]::Show("越界规则 " + @($bad).Count + " 条已清除；当前规则 " + (Get-RuleCount) + " 条。", "越界审计") | Out-Null
    Update-State -ForceRules
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, "错误") | Out-Null }
})

$btnSetExit.Add_Click({
  $drv = $gridApps.SelectedItem
  if (-not ($drv -is [System.Data.DataRowView])) {
    [System.Windows.MessageBox]::Show('请先在下方受管应用表格中点击选中一个软件行。', '设置软件出口') | Out-Null
    return
  }
  $selItem = $cboAppExit.SelectedItem
  if (-not $selItem) { return }
  $targetVal = if ($selItem.Tag) { [string]$selItem.Tag } else { [string]$selItem.Content }
  if ($targetVal -ieq 'DIRECT' -and (Test-ProtectedAiProcess ([string]$drv.Row['进程名']))) {
    [System.Windows.MessageBox]::Show('受保护的 AI 程序不能选择本地直连。', '设置软件出口') | Out-Null
    return
  }
  $appName = [string]$drv.Row['名称']
  $prevExit = $drv.Row['指定出口']
  $drv.Row['指定出口'] = $targetVal
  try {
    Sync-Config -Draft
    $r = Invoke-PanelApply Apply -WithFirewall:((Get-RuleCount) -gt 0)
    Update-State -ForceRules
    [System.Windows.MessageBox]::Show("已将 [$appName] 的出口设置为: $targetVal`n`n" + (($r | Select-Object -First 4) -join [Environment]::NewLine), '设置软件出口') | Out-Null
  } catch [System.OperationCanceledException] {
    $drv.Row['指定出口'] = $prevExit
    Sync-Config -Draft
  } catch {
    $drv.Row['指定出口'] = $prevExit
    Sync-Config -Draft
    [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null
  }
})

$btnDiag.Add_Click({
  try {
    Sync-Config -Draft
    $d = Invoke-AnomalyDiagnostic $cfg
    $lines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($it in $d.items) {
      $icon = if ($it.ok) { '✅' } else { '❌' }
      $lines.Add("$icon [$($it.item)] $($it.detail)")
    }
    if ($d.ok) {
      $lines.Add('')
      $lines.Add('结论：本轮 5 项检查通过，仅代表当前采样。')
      [System.Windows.MessageBox]::Show(($lines -join [Environment]::NewLine), '🩺 异常检测报告') | Out-Null
    } else {
      $lines.Add('')
      $lines.Add("发现 $($d.issueCount) 项异常！是否立即执行一键修复（重写 Clash 分流规则、清理误熔断并刷新 DNS）？")
      $ans = [System.Windows.MessageBox]::Show(($lines -join [Environment]::NewLine), '🩺 异常检测报告', 'YesNo', 'Warning')
      if ($ans -eq 'Yes') {
        $r = Invoke-PanelApply Apply
        Disable-KillSwitchTrip
        [void](Invoke-Audit -Fix)
        ipconfig /flushdns | Out-Null
        Update-State -ForceRules
        [System.Windows.MessageBox]::Show("一键修复完成！`n`n" + (($r | Select-Object -First 4) -join [Environment]::NewLine), '🩺 异常修复') | Out-Null
      }
    }
  } catch {
    [System.Windows.MessageBox]::Show($_.Exception.Message, '错误') | Out-Null
  }
})

$btnClashOn.Add_Click({
  try {
    Sync-Config -Draft
    $r = Invoke-PanelApply Apply
    [System.Windows.MessageBox]::Show(($r -join [Environment]::NewLine) + [Environment]::NewLine + [Environment]::NewLine + "提醒：Clash 必须切到【规则】模式，Global 模式下 rules 不生效。", "写入 Clash 强规则") | Out-Null
    Update-State
  } catch [System.OperationCanceledException] {
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, "错误") | Out-Null }
})

$btnClashOff.Add_Click({
  try {
    $r = Invoke-PanelApply Remove
    [System.Windows.MessageBox]::Show(($r -join [Environment]::NewLine), "移除 Clash 强规则") | Out-Null
    Update-State -ForceRules
  } catch [System.OperationCanceledException] {
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, "错误") | Out-Null }
})

$btnRegionApply.Add_Click({
  try {
    Sync-Config -Draft
    $r = Invoke-PanelApply Apply
    [System.Windows.MessageBox]::Show(($r -join [Environment]::NewLine) + [Environment]::NewLine + [Environment]::NewLine + "只重写了候选列表，不会改你在 Clash 里选的节点。", "套用出口候选") | Out-Null
    Update-State
  } catch [System.OperationCanceledException] {
  } catch { [System.Windows.MessageBox]::Show($_.Exception.Message, "错误") | Out-Null }
})

$btnOpenLog.Add_Click({
  if (Test-Path $LogPath) { Start-Process notepad.exe $LogPath }
})

$cboMode.Add_SelectionChanged({ Update-State })

$tray=New-Object Windows.Forms.NotifyIcon
$tray.Icon=[Drawing.SystemIcons]::Application
$tray.Text='AgentEgressGuard · 等待采样'
$tray.Visible=$true
$tray.Add_DoubleClick({ $window.ShowInTaskbar=$true; $window.WindowState='Normal'; [void]$window.Activate() })
$window.Add_StateChanged({ $window.ShowInTaskbar=($window.WindowState -ne 'Minimized') })
$window.FindName('btnLaunch').Add_Click({
  try { Start-CheckedApp $gridApps.SelectedItem.Row }
  catch { [void][Windows.MessageBox]::Show($_.Exception.Message,'启动暂停') }
})
$window.FindName('btnHealth').Add_Click({ Set-ActiveTab 'health' })
$window.FindName('btnHistory').Add_Click({
  $events=@(Get-PanelHistory | Select-Object -Last 200)
  if(!$events.Count){$events=@('暂无记录。出口变化从新版 Watch 启动后开始记录。')}
  Show-GuardPanel '出口时间线 · 节点变化与熔断恢复 · 最近 200 条' $events
})
$window.FindName('btnReport').Add_Click({
  $dlg=New-Object Microsoft.Win32.SaveFileDialog
  $dlg.Filter='JSON|*.json'; $dlg.FileName='Guard-health-'+(Get-Date -Format yyyyMMdd-HHmmss)+'.json'
  if($dlg.ShowDialog() -eq $true){
    try {
      [ordered]@{time=[DateTimeOffset]::Now.ToString('o');checks=(Get-PanelSnapshot)} | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $dlg.FileName -Encoding UTF8
      [void][Windows.MessageBox]::Show('已导出检查时间和状态，不含原始日志、地址或凭据。')
    } catch { [void][Windows.MessageBox]::Show($_.Exception.Message) }
  }
})
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(250)
$timer.Add_Tick({ Update-State })
$timer.Start()

Update-State -ForceRules
try { [void]$window.ShowDialog() } finally { $tray.Visible=$false; $tray.Dispose(); $timer.Stop(); $script:sampler.Dispose() }
