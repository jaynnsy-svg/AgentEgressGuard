param([switch]$Watch)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Guard.Core.ps1')

if ($Watch) {
  if (-not (Test-IsAdmin)) {
    Write-GuardLog 'error' 'Watch 后台进程未以管理员身份运行，已退出。'
    exit 1
  }
  Invoke-WatchLoop (Load-Config)
  exit
}

# ---- 需要管理员 ----
if (-not (Test-IsAdmin)) {
  try {
    $vbs = Join-Path $here 'AgentEgressGuard.vbs'
    if (Test-Path $vbs) {
      Start-Process -FilePath 'wscript.exe' -ArgumentList ('"' + $vbs + '"') -Verb RunAs | Out-Null
    } else {
      $arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '"'
      Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -Verb RunAs | Out-Null
    }
  } catch { }
  exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$cfg = Load-Config
$script:cnRanges = $null
try { if (Test-Path $CnList) { $script:cnRanges = Load-CnRanges } } catch { }

# ---- 现代深色主题色板 ----
$C_BG      = [System.Drawing.Color]::FromArgb(15, 23, 42)     # Slate 900
$C_CARD    = [System.Drawing.Color]::FromArgb(30, 41, 59)     # Slate 800
$C_PANEL   = [System.Drawing.Color]::FromArgb(17, 24, 39)     # Gray 900
$C_BORDER  = [System.Drawing.Color]::FromArgb(51, 65, 85)     # Slate 700
$C_TEXT    = [System.Drawing.Color]::FromArgb(248, 250, 252)  # Slate 50
$C_MUTED   = [System.Drawing.Color]::FromArgb(148, 163, 184)  # Slate 400
$C_BLUE    = [System.Drawing.Color]::FromArgb(37, 99, 235)    # Blue 600
$C_GREEN   = [System.Drawing.Color]::FromArgb(5, 150, 105)    # Emerald 600
$C_RED     = [System.Drawing.Color]::FromArgb(220, 38, 38)    # Red 600
$C_BTN     = [System.Drawing.Color]::FromArgb(51, 65, 85)     # Slate 700
$C_OK      = [System.Drawing.Color]::FromArgb(52, 211, 153)   # Emerald 400
$C_WARN    = [System.Drawing.Color]::FromArgb(251, 191, 36)   # Amber 400
$C_DIRECT  = [System.Drawing.Color]::FromArgb(251, 146, 60)   # Orange 400
$C_DANGER  = [System.Drawing.Color]::FromArgb(248, 113, 113)  # Red 400
$C_INFO    = [System.Drawing.Color]::FromArgb(56, 189, 248)   # Sky 400

$script:FontStatusBold = New-Object System.Drawing.Font('Microsoft YaHei UI', 8.5, [System.Drawing.FontStyle]::Bold)

function New-DarkButton([string]$text, [int]$x, [int]$y, [int]$w, [int]$h, $bg) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text
  $b.Location = New-Object System.Drawing.Point($x, $y)
  $b.Size = New-Object System.Drawing.Size($w, $h)
  $b.FlatStyle = 'Flat'
  $b.FlatAppearance.BorderSize = 0
  $b.BackColor = $bg
  $b.ForeColor = $C_TEXT
  $b.Cursor = [System.Windows.Forms.Cursors]::Hand
  return $b
}

function New-KpiCard([int]$x, [int]$y, [int]$w, [int]$h, [string]$title) {
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = New-Object System.Drawing.Point($x, $y)
  $p.Size = New-Object System.Drawing.Size($w, $h)
  $p.BackColor = $C_CARD
  $p.BorderStyle = 'FixedSingle'
  $lt = New-Object System.Windows.Forms.Label
  $lt.Text = $title
  $lt.Location = New-Object System.Drawing.Point(12, 8)
  $lt.AutoSize = $true
  $lt.ForeColor = $C_MUTED
  $lt.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8)
  $p.Controls.Add($lt)
  $lv = New-Object System.Windows.Forms.Label
  $lv.Text = '--'
  $lv.Location = New-Object System.Drawing.Point(12, 27)
  $lv.Size = New-Object System.Drawing.Size(($w - 20), 26)
  $lv.ForeColor = $C_TEXT
  $lv.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10.5, [System.Drawing.FontStyle]::Bold)
  $p.Controls.Add($lv)
  return @{ panel = $p; value = $lv }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'AgentEgressGuard  ·  AI Agent 出口守门器'
$form.Size = New-Object System.Drawing.Size(1120, 790)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$form.MinimumSize = New-Object System.Drawing.Size(980, 660)
$form.BackColor = $C_BG
$form.ForeColor = $C_TEXT

# ---------------- 顶部 KPI 概览卡 ----------------
$k1 = New-KpiCard 14 12 262 62 '守门与监视状态'
$k2 = New-KpiCard 288 12 262 62 '代理端口与防火墙规则'
$k3 = New-KpiCard 562 12 292 62 '实时出口安全总览'
$k4 = New-KpiCard 866 12 224 62 'Clash 地区与 TUN'
$k4.panel.Anchor = 'Top,Left,Right'
$form.Controls.AddRange(@($k1.panel, $k2.panel, $k3.panel, $k4.panel))

# ---------------- 策略控制区 ----------------
$grp = New-Object System.Windows.Forms.Panel
$grp.Location = New-Object System.Drawing.Point(14, 84)
$grp.Size = New-Object System.Drawing.Size(1076, 84)
$grp.Anchor = 'Top,Left,Right'
$grp.BackColor = $C_CARD
$grp.BorderStyle = 'FixedSingle'
$form.Controls.Add($grp)

$lblMode = New-Object System.Windows.Forms.Label
$lblMode.Text = '模式'
$lblMode.Location = New-Object System.Drawing.Point(14, 15)
$lblMode.AutoSize = $true
$lblMode.ForeColor = $C_MUTED
$grp.Controls.Add($lblMode)

$cboMode = New-Object System.Windows.Forms.ComboBox
$cboMode.DropDownStyle = 'DropDownList'
$cboMode.FlatStyle = 'Flat'
$cboMode.BackColor = $C_PANEL
$cboMode.ForeColor = $C_TEXT
$cboMode.Location = New-Object System.Drawing.Point(50, 11)
$cboMode.Size = New-Object System.Drawing.Size(280, 24)
[void]$cboMode.Items.Add('KillSwitch (推荐: 封物理网卡+故障断网，兼容TUN)')
[void]$cboMode.Items.Add('Lock (纯代理硬锁: 仅本地回环，禁TUN)')
[void]$cboMode.Items.Add('Guard (仅监测: 不拦直连，仅拦CN)')
$cboMode.SelectedIndex = switch ($cfg.mode) { 'Lock' { 1 } 'Guard' { 2 } default { 0 } }
$grp.Controls.Add($cboMode)

$lblPort = New-Object System.Windows.Forms.Label
$lblPort.Text = '端口'
$lblPort.Location = New-Object System.Drawing.Point(340, 15)
$lblPort.AutoSize = $true
$lblPort.ForeColor = $C_MUTED
$grp.Controls.Add($lblPort)

$nudPort = New-Object System.Windows.Forms.NumericUpDown
$nudPort.Minimum = 1; $nudPort.Maximum = 65535
$nudPort.Value = [int]$cfg.proxyPort
$nudPort.BackColor = $C_PANEL
$nudPort.ForeColor = $C_TEXT
$nudPort.Location = New-Object System.Drawing.Point(378, 12)
$nudPort.Size = New-Object System.Drawing.Size(68, 24)
$grp.Controls.Add($nudPort)

$lblIv = New-Object System.Windows.Forms.Label
$lblIv.Text = '采样(ms)'
$lblIv.Location = New-Object System.Drawing.Point(456, 15)
$lblIv.AutoSize = $true
$lblIv.ForeColor = $C_MUTED
$grp.Controls.Add($lblIv)

$nudIv = New-Object System.Windows.Forms.NumericUpDown
$nudIv.Minimum = 100; $nudIv.Maximum = 10000; $nudIv.Increment = 100
$nudIv.Value = [int]$cfg.intervalMs
$nudIv.BackColor = $C_PANEL
$nudIv.ForeColor = $C_TEXT
$nudIv.Location = New-Object System.Drawing.Point(518, 12)
$nudIv.Size = New-Object System.Drawing.Size(68, 24)
$grp.Controls.Add($nudIv)

$chkClashGuard = New-Object System.Windows.Forms.CheckBox
$chkClashGuard.Text = 'Clash 闭环守护与故障熔断'
$chkClashGuard.Location = New-Object System.Drawing.Point(600, 14)
$chkClashGuard.AutoSize = $true
$chkClashGuard.ForeColor = $C_TEXT
$chkClashGuard.Checked = if ($cfg.PSObject.Properties['clashGuard']) { [bool]$cfg.clashGuard } else { $true }
$grp.Controls.Add($chkClashGuard)

$chkKill = New-Object System.Windows.Forms.CheckBox
$chkKill.Text = '极端兜底: 熔断时顺带杀进程'
$chkKill.Location = New-Object System.Drawing.Point(804, 14)
$chkKill.AutoSize = $true
$chkKill.ForeColor = $C_MUTED
$chkKill.Checked = [bool]$cfg.kill
$grp.Controls.Add($chkKill)

$btnApply  = New-DarkButton '应用防火墙规则' 14 46 132 28 $C_BLUE
$btnClear  = New-DarkButton '解除全部规则' 154 46 116 28 $C_BTN
$btnWatch  = New-DarkButton '启动监视' 278 46 96 28 $C_GREEN
$btnStop   = New-DarkButton '停止监视' 382 46 96 28 $C_RED
$btnUntrip = New-DarkButton '解除熔断' 486 46 96 28 $C_BTN
$grp.Controls.AddRange(@($btnApply, $btnClear, $btnWatch, $btnStop, $btnUntrip))

$lblRegion = New-Object System.Windows.Forms.Label
$lblRegion.Text = '出口地区'
$lblRegion.Location = New-Object System.Drawing.Point(630, 51)
$lblRegion.AutoSize = $true
$lblRegion.ForeColor = $C_MUTED
$grp.Controls.Add($lblRegion)

$cboRegion = New-Object System.Windows.Forms.ComboBox
$cboRegion.DropDownStyle = 'DropDownList'
$cboRegion.FlatStyle = 'Flat'
$cboRegion.BackColor = $C_PANEL
$cboRegion.ForeColor = $C_TEXT
$cboRegion.Location = New-Object System.Drawing.Point(692, 47)
$cboRegion.Size = New-Object System.Drawing.Size(140, 24)
[void]$cboRegion.Items.Add('美国')       # us
[void]$cboRegion.Items.Add('日本')       # jp
[void]$cboRegion.Items.Add('新加坡')     # sg
[void]$cboRegion.Items.Add('美国+日本')  # us_jp
[void]$cboRegion.Items.Add('不过滤')     # all
$cboRegion.SelectedIndex = switch ($cfg.region) { 'jp' { 1 } 'sg' { 2 } 'us_jp' { 3 } 'all' { 4 } default { 0 } }
$grp.Controls.Add($cboRegion)

$btnRegionApply = New-DarkButton '套用候选' 842 46 96 28 $C_BTN
$grp.Controls.Add($btnRegionApply)

$lblTun = New-Object System.Windows.Forms.Label
$lblTun.Text = ''
$lblTun.Location = New-Object System.Drawing.Point(16, 174)
$lblTun.Size = New-Object System.Drawing.Size(1070, 18)
$lblTun.ForeColor = $C_WARN
$form.Controls.Add($lblTun)

# ---------------- 应用列表与实时出口状态 ----------------
$lblList = New-Object System.Windows.Forms.Label
$lblList.Text = '受管应用与实时出口监测（双击可编辑；出口分组支持 Auto / Gemini / OpenAI / Anthropic / General）'
$lblList.Location = New-Object System.Drawing.Point(16, 196)
$lblList.AutoSize = $true
$lblList.ForeColor = $C_MUTED
$form.Controls.Add($lblList)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Object System.Drawing.Point(14, 218)
$grid.Size = New-Object System.Drawing.Size(1076, 256)
$grid.Anchor = 'Top,Left,Right'
$grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false
$grid.RowHeadersVisible = $false
$grid.AutoSizeColumnsMode = 'Fill'
$grid.EditMode = 'EditOnEnter'
$grid.BackgroundColor = $C_PANEL
$grid.BorderStyle = 'None'
$grid.CellBorderStyle = 'SingleHorizontal'
$grid.GridColor = $C_BORDER
$grid.EnableHeadersVisualStyles = $false
$grid.SelectionMode = 'FullRowSelect'
$grid.RowTemplate.Height = 28
$grid.ColumnHeadersHeight = 32
$grid.ColumnHeadersBorderStyle = 'None'
$grid.ColumnHeadersDefaultCellStyle.BackColor = $C_CARD
$grid.ColumnHeadersDefaultCellStyle.ForeColor = $C_TEXT
$grid.ColumnHeadersDefaultCellStyle.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9, [System.Drawing.FontStyle]::Bold)
$grid.DefaultCellStyle.BackColor = $C_PANEL
$grid.DefaultCellStyle.ForeColor = $C_TEXT
$grid.DefaultCellStyle.SelectionBackColor = [System.Drawing.Color]::FromArgb(30, 58, 138)
$grid.DefaultCellStyle.SelectionForeColor = $C_TEXT
$grid.AlternatingRowsDefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(20, 29, 46)
try { [void]$grid.GetType().GetProperty('DoubleBuffered','Instance,NonPublic').SetValue($grid, $true, $null) } catch { }
$form.Controls.Add($grid)

$table = New-Object System.Data.DataTable
[void]$table.Columns.Add('启用', [bool])
[void]$table.Columns.Add('名称', [string])
[void]$table.Columns.Add('进程名', [string])
[void]$table.Columns.Add('出口分组', [string])
[void]$table.Columns.Add('实时状态', [string])
[void]$table.Columns.Add('出口详情', [string])
[void]$table.Columns.Add('程序路径', [string])
[void]$table.Columns.Add('备注', [string])
foreach ($a in $cfg.apps) {
  $grpVal = if ($a.PSObject.Properties['group'] -and $a.group) { [string]$a.group } else { 'Auto' }
  [void]$table.Rows.Add([bool]$a.enabled, [string]$a.name, [string]$a.process, $grpVal, '○ 检测中', '-', [string]$a.path, [string]$a.note)
}
$grid.DataSource = $table
$grid.Columns['启用'].FillWeight = 34
$grid.Columns['名称'].FillWeight = 80
$grid.Columns['进程名'].FillWeight = 90
$grid.Columns['出口分组'].FillWeight = 66
$grid.Columns['实时状态'].FillWeight = 112
$grid.Columns['实时状态'].ReadOnly = $true
$grid.Columns['出口详情'].FillWeight = 128
$grid.Columns['出口详情'].ReadOnly = $true
$grid.Columns['程序路径'].FillWeight = 165
$grid.Columns['备注'].FillWeight = 85

# ---------------- 工具栏 ----------------
$btnSave    = New-DarkButton '保存清单' 14 482 100 28 $C_BLUE
$btnAdd     = New-DarkButton '添加应用' 122 482 100 28 $C_BTN
$btnDel     = New-DarkButton '删除选中' 230 482 100 28 $C_BTN
$btnScan    = New-DarkButton '扫描已安装' 338 482 110 28 $C_BTN
$btnPick    = New-DarkButton '浏览 exe...' 456 482 100 28 $C_BTN
$btnOpenLog = New-DarkButton '打开日志' 564 482 100 28 $C_BTN

$btnCheck    = New-DarkButton '网络自检' 14 516 100 28 $C_BTN
$btnAudit    = New-DarkButton '越界审计' 122 516 100 28 $C_BTN
$btnClashOn  = New-DarkButton '写入Clash强规则' 230 516 132 28 $C_BLUE
$btnClashOff = New-DarkButton '移除Clash强规则' 370 516 132 28 $C_BTN

$form.Controls.AddRange(@($btnSave, $btnAdd, $btnDel, $btnScan, $btnPick, $btnOpenLog, $btnCheck, $btnAudit, $btnClashOn, $btnClashOff))

# ---------------- 日志 ----------------
$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Multiline = $true
$txtLog.ReadOnly = $true
$txtLog.BorderStyle = 'FixedSingle'
$txtLog.ScrollBars = 'Vertical'
$txtLog.Location = New-Object System.Drawing.Point(14, 552)
$txtLog.Size = New-Object System.Drawing.Size(1076, 174)
$txtLog.Anchor = 'Top,Bottom,Left,Right'
$txtLog.Font = New-Object System.Drawing.Font('Consolas', 8.5)
$txtLog.BackColor = $C_PANEL
$txtLog.ForeColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
$form.Controls.Add($txtLog)

# ---------------- 状态栏 ----------------
$status = New-Object System.Windows.Forms.StatusStrip
$status.BackColor = $C_CARD
$status.ForeColor = $C_MUTED
$lblStatus = New-Object System.Windows.Forms.ToolStripStatusLabel
$lblStatus.ForeColor = $C_MUTED
[void]$status.Items.Add($lblStatus)
$form.Controls.Add($status)

# ---------------- 行为逻辑 ----------------
function Get-RegionCode {
  switch ($cboRegion.SelectedIndex) {
    0 { return 'us' }
    1 { return 'jp' }
    2 { return 'sg' }
    3 { return 'us_jp' }
    default { return 'all' }
  }
}

function Get-ModeCode {
  switch ($cboMode.SelectedIndex) {
    1 { return 'Lock' }
    2 { return 'Guard' }
    default { return 'KillSwitch' }
  }
}

function Sync-Config {
  $cfg.mode = Get-ModeCode
  $cfg.proxyPort = [int]$nudPort.Value
  $cfg.intervalMs = [int]$nudIv.Value
  if ($cfg.PSObject.Properties['clashGuard']) { $cfg.clashGuard = [bool]$chkClashGuard.Checked }
  else { $cfg | Add-Member -NotePropertyName clashGuard -NotePropertyValue ([bool]$chkClashGuard.Checked) -Force }
  $cfg.kill = [bool]$chkKill.Checked
  if ($cfg.PSObject.Properties['region']) { $cfg.region = Get-RegionCode }
  else { $cfg | Add-Member -NotePropertyName region -NotePropertyValue (Get-RegionCode) -Force }
  $apps = @()
  foreach ($r in $table.Rows) {
    if ($r.RowState -eq 'Deleted') { continue }
    $grpVal = ([string]$r['出口分组']).Trim()
    if (-not $grpVal) { $grpVal = 'Auto' }
    $enVal = ($r['启用'] -is [bool]) -and $r['启用']
    $apps += [pscustomobject]@{
      enabled = $enVal
      name    = [string]$r['名称']
      process = [string]$r['进程名']
      group   = $grpVal
      path    = [string]$r['程序路径']
      note    = [string]$r['备注']
    }
  }
  $cfg.apps = $apps
  Save-Config $cfg
}

function Get-WatchProcess {
  $pidFile = Get-WatchPidFile
  if (-not (Test-Path $pidFile)) { return $null }
  $wpid = 0
  [void][int]::TryParse((Get-Content $pidFile -Raw).Trim(), [ref]$wpid)
  if ($wpid -le 0) { return $null }
  return (Get-Process -Id $wpid -ErrorAction SilentlyContinue)
}

$script:lastLogText = ''
function Update-Log {
  if (Test-Path $LogPath) {
    $lines = @(Get-Content $LogPath -Tail 80 -ErrorAction SilentlyContinue)
    $fmt = foreach ($ln in $lines) {
      if (-not $ln) { continue }
      try {
        $j = $ln | ConvertFrom-Json
        $ts = try { ([DateTime]::Parse($j.time)).ToLocalTime().ToString('HH:mm:ss') } catch { [string]$j.time }
        "{0} [{1}] {2}" -f $ts, $j.level, $j.msg
      } catch { $ln }
    }
    $text = ($fmt -join [Environment]::NewLine)
    if ($text -ne $script:lastLogText) {
      $script:lastLogText = $text
      $txtLog.Text = $text
      $txtLog.SelectionStart = $txtLog.Text.Length
      $txtLog.ScrollToCaret()
    }
  }
}

$script:lastRuleCount  = 0
$script:lastRuleCheck  = [DateTime]::MinValue
$script:lastProxyCheck = [DateTime]::MinValue
$script:lastProxyAlive = $false
$script:lastFwCheck    = [DateTime]::MinValue
$script:lastFwHealth   = $null
$script:clashInstalled = Test-ClashVergeInstalled

function Update-State([switch]$ForceRules) {
  $w = Get-WatchProcess
  $now = Get-Date
  if ($ForceRules -or (($now - $script:lastRuleCheck).TotalSeconds -ge 10)) {
    $script:lastRuleCount = Get-RuleCount
    $script:lastRuleCheck = $now
  }
  if ($ForceRules -or (($now - $script:lastProxyCheck).TotalSeconds -ge 4)) {
    $script:lastProxyAlive = Test-ProxyAlive ([int]$nudPort.Value) 250
    $script:lastProxyCheck = $now
  }
  if ($ForceRules -or ($null -eq $script:lastFwHealth) -or (($now - $script:lastFwCheck).TotalSeconds -ge 10)) {
    $script:lastFwHealth = Get-FirewallHealth
    $script:lastFwCheck = $now
  }

  $rc = $script:lastRuleCount
  $modeName = Get-ModeCode
  $guardState = Load-GuardState

  $allProcs = @(Get-Process -ErrorAction SilentlyContinue)
  $allConns = @(Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue | Where-Object { $_.RemoteAddress -and $_.RemoteAddress -ne '0.0.0.0' -and $_.RemoteAddress -ne '::' })

  $cntSafe = 0; $cntDirect = 0; $cntTun = 0; $cntLeak = 0; $tun = (Test-TunActive)
  for ($i = 0; $i -lt $grid.Rows.Count; $i++) {
    $row = $grid.Rows[$i]
    if ($row.IsNewRow) { continue }
    $enRaw = $row.Cells['启用'].Value
    $enabled = ($enRaw -is [bool]) -and $enRaw
    $procRaw = [string]$row.Cells['进程名'].Value
    $baseName = ($procRaw -replace '\.exe$', '').Trim()

    $stText = '○ 未运行'; $stColor = $C_MUTED; $detail = '-'
    if (-not $enabled) {
      $stText = '○ 已停用'; $stColor = $C_MUTED; $detail = '-'
    } elseif ($baseName) {
      $pids = @($allProcs | Where-Object { $_.Name -ieq $baseName } | Select-Object -ExpandProperty Id)
      if ($pids.Count -gt 0) {
        $conns = @($allConns | Where-Object { $pids -contains $_.OwningProcess })
        if ($conns.Count -eq 0) {
          $stText = '● 运行中 · 无外连'; $stColor = $C_INFO; $detail = "PID $($pids[0])"
        } else {
          $hitCn = @(); $hitFake = @(); $hitDir = @(); $hitPx = @()
          foreach ($c in $conns) {
            $ip = [string]$c.RemoteAddress
            $ep = "${ip}:$($c.RemotePort)"
            if (Test-Loopback $ip) { $hitPx += $ep }
            elseif (Test-FakeIp $ip) { $hitFake += $ep; $tun = $true }
            elseif ($script:cnRanges -and (Test-CnIp $ip $script:cnRanges)) { $hitCn += $ep }
            else { $hitDir += $ep }
          }
          if ($hitCn.Count -gt 0) {
            $cntLeak++
            $stText = "✖ 直连CN! ($($hitCn.Count))"
            $stColor = $C_DANGER
            $detail = "直连CN $($hitCn[0])"
          } elseif ($hitFake.Count -gt 0) {
            $cntTun++
            $stText = "◐ TUN代理 ($($hitFake.Count))"
            $stColor = if ($modeName -eq 'KillSwitch') { $C_OK } else { $C_WARN }
            $detail = "fake-ip $($hitFake[0])"
          } elseif ($hitDir.Count -gt 0) {
            $cntDirect++
            $stText = "▲ 直连海外 ($($hitDir.Count))"
            $stColor = $C_DIRECT
            $detail = "直连 $($hitDir[0])"
          } else {
            $cntSafe++
            $stText = "● 安全 · 仅代理 ($($hitPx.Count))"
            $stColor = $C_OK
            $detail = "代理 $($hitPx[0])"
          }
        }
      }
    }

    if (-not ($grid.IsCurrentCellInEditMode -and $grid.CurrentRow -eq $row)) {
      if ([string]$row.Cells['实时状态'].Value -ne $stText) { $row.Cells['实时状态'].Value = $stText }
      if ([string]$row.Cells['出口详情'].Value -ne $detail) { $row.Cells['出口详情'].Value = $detail }
      $row.Cells['实时状态'].Style.ForeColor = $stColor
      $row.Cells['实时状态'].Style.Font = $script:FontStatusBold
      $row.Cells['出口详情'].Style.ForeColor = if ($detail -eq '-') { $C_MUTED } else { $C_TEXT }
    }
  }

  $fw = $script:lastFwHealth
  if ($fw -and (-not $fw.ok)) {
    $lblTun.ForeColor = $C_DANGER
    $lblTun.Text = "✖ 警告：$($fw.summary) — 当前物理网卡防火墙未开启，规则不会生效！"
  } elseif ($guardState -and $guardState.tripped) {
    $lblTun.ForeColor = $C_DANGER
    $lblTun.Text = "✖ 已触发故障熔断（受管软件已断网保护，其他软件不受影响）：$($guardState.tripReason)"
  } elseif ($modeName -eq 'KillSwitch' -and (-not $script:clashInstalled)) {
    $lblTun.ForeColor = $C_OK
    $lblTun.Text = '✓ KillSwitch 第 1 层物理网卡硬锁运行中（未检测到 Clash Verge，兼容任意代理/TUN）'
  } elseif ($modeName -eq 'KillSwitch' -and $tun) {
    $lblTun.ForeColor = $C_OK
    $lblTun.Text = '✓ KillSwitch + TUN 兼容运行中：物理网卡已静态硬锁，代理/TUN 失效即 0ms 断网'
  } elseif ($tun) {
    $lblTun.ForeColor = $C_WARN
    $lblTun.Text = "⚠ 检测到 TUN 虚拟网卡：当前 $modeName 模式下 TUN 会绕过本工具，建议切到 KillSwitch。"
  } else {
    $lblTun.Text = ''
  }

  if ($w) {
    $k1.value.Text = "$modeName · 监视中 (PID $($w.Id))"
    $k1.value.ForeColor = $C_OK
  } else {
    $k1.value.Text = "$modeName · 未监视"
    $k1.value.ForeColor = $C_WARN
  }

  $pxTag = if ($script:lastProxyAlive) { '在线' } else { '离线' }
  $k2.value.Text = "端口 $($nudPort.Value) $pxTag · 规则 $rc 条"
  $k2.value.ForeColor = if ($script:lastProxyAlive) { $C_TEXT } else { $C_WARN }

  if ($guardState -and $guardState.tripped) {
    $k3.value.Text = '已熔断断网 (保护中)'
    $k3.value.ForeColor = $C_DANGER
  } elseif ($cntLeak -gt 0) {
    $k3.value.Text = "直连CN:$cntLeak  安全:$cntSafe  直连:$cntDirect"
    $k3.value.ForeColor = $C_DANGER
  } elseif ($cntDirect -gt 0) {
    $k3.value.Text = "直连海外:$cntDirect  TUN:$cntTun  代理:$cntSafe"
    $k3.value.ForeColor = $C_DIRECT
  } elseif ($cntTun -gt 0) {
    $k3.value.Text = "TUN受管:$cntTun  代理:$cntSafe  无泄露"
    $k3.value.ForeColor = if ($modeName -eq 'KillSwitch') { $C_OK } else { $C_WARN }
  } else {
    $k3.value.Text = "安全仅代理:$cntSafe  无泄露"
    $k3.value.ForeColor = $C_OK
  }

  $regText = [string]$cboRegion.SelectedItem
  $tunText = if ($tun) { 'TUN开启' } else { '系统/端口代理' }
  $k4.value.Text = "$regText · $tunText"
  $k4.value.ForeColor = if ($tun -and $modeName -ne 'KillSwitch') { $C_WARN } else { $C_INFO }

  $fwTip = if ($fw) { $fw.summary } else { '未知' }
  $lblStatus.Text = "配置: $ConfigPath   |   防火墙: $fwTip   |   代理端口 $($nudPort.Value) ($pxTag)"
}

$btnSave.Add_Click({
  Sync-Config
  [System.Windows.Forms.MessageBox]::Show('清单已保存。改动会在监视进程下一轮采样生效（若改了分组请再点“写入Clash强规则”）。', 'AgentEgressGuard')
})

$btnApply.Add_Click({
  try {
    Sync-Config
    if ($cfg.mode -eq 'Lock' -and -not (Test-ProxyAlive ([int]$cfg.proxyPort))) {
      $ans = [System.Windows.Forms.MessageBox]::Show('代理端口 ' + $cfg.proxyPort + ' 没有监听。Lock 模式下这些程序会完全失去网络。仍然继续？', '确认', 'YesNo', 'Warning')
      if ($ans -ne 'Yes') { return }
    }
    $made = Install-Rules $cfg
    Update-State -ForceRules; Update-Log
    [System.Windows.Forms.MessageBox]::Show(('已应用 ' + $made.Count + ' 个程序，规则共 ' + (Get-RuleCount) + ' 条。' + [Environment]::NewLine + ($made -join [Environment]::NewLine)), 'AgentEgressGuard')
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnClear.Add_Click({
  try { Clear-Rules; Update-State -ForceRules; Update-Log; [System.Windows.Forms.MessageBox]::Show('已移除本工具创建的全部规则。', 'AgentEgressGuard') }
  catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnWatch.Add_Click({
  try {
    Sync-Config
    if (Get-WatchProcess) { [System.Windows.Forms.MessageBox]::Show('监视已在运行。', 'AgentEgressGuard'); return }
    $arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '" -Watch'
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -WindowStyle Hidden -PassThru
    $p.Id | Set-Content -Path (Get-WatchPidFile) -Encoding ASCII
    Start-Sleep -Milliseconds 600
    Update-State; Update-Log
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnStop.Add_Click({
  $w = Get-WatchProcess
  if ($w) { try { Stop-Process -Id $w.Id -Force } catch { } }
  Remove-Item (Get-WatchPidFile) -ErrorAction SilentlyContinue
  Update-State; Update-Log
})

$btnUntrip.Add_Click({
  try {
    Disable-KillSwitchTrip
    Update-State -ForceRules; Update-Log
    [System.Windows.Forms.MessageBox]::Show('已手动解除全接口熔断规则（物理网卡硬锁仍保留）。', 'AgentEgressGuard')
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnAdd.Add_Click({
  [void]$table.Rows.Add($true, 'NewAgent', 'NewAgent.exe', 'Auto', '○ 未运行', '-', '', '手动添加')
  $grid.CurrentCell = $grid.Rows[$table.Rows.Count - 1].Cells['名称']
  $grid.BeginEdit($true)
})

$btnDel.Add_Click({
  if ($grid.CurrentRow) { $grid.Rows.Remove($grid.CurrentRow) }
})

$btnScan.Add_Click({
  try {
    $cands = Get-InstalledCandidates
    $existing = @{}; foreach ($r in $table.Rows) { $existing[[string]$r['程序路径']] = $true; $existing[[string]$r['进程名']] = $true }
    $n = 0
    foreach ($c in $cands) {
      if ($existing.ContainsKey($c.path) -or $existing.ContainsKey($c.process)) { continue }
      [void]$table.Rows.Add($true, $c.name, $c.process, 'Auto', '○ 检测中', '-', $c.path, $c.note); $n++
    }
    [System.Windows.Forms.MessageBox]::Show('新增 ' + $n + ' 个候选，记得点“保存清单”并重新应用规则。', 'AgentEgressGuard')
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnPick.Add_Click({
  $dlg = New-Object System.Windows.Forms.OpenFileDialog
  $dlg.Filter = '可执行文件 (*.exe)|*.exe'
  if ($dlg.ShowDialog() -eq 'OK') {
    $exeName = [IO.Path]::GetFileName($dlg.FileName)
    $appName = [IO.Path]::GetFileNameWithoutExtension($dlg.FileName)
    if ($grid.CurrentRow -and (-not $grid.CurrentRow.IsNewRow)) {
      $grid.CurrentRow.Cells['程序路径'].Value = $dlg.FileName
      $grid.CurrentRow.Cells['进程名'].Value = $exeName
      if (-not $grid.CurrentRow.Cells['名称'].Value) { $grid.CurrentRow.Cells['名称'].Value = $appName }
    } else {
      [void]$table.Rows.Add($true, $appName, $exeName, 'Auto', '○ 检测中', '-', $dlg.FileName, '手动浏览')
    }
  }
})

$btnCheck.Add_Click({
  $btnCheck.Enabled = $false
  $btnCheck.Text = '自检中...'
  $port = [int]$nudPort.Value
  $corePath = Join-Path $here 'Guard.Core.ps1'
  $ps = [PowerShell]::Create()
  [void]$ps.AddScript({
    param($core, $p)
    . $core
    Get-EgressInfo $p
  }).AddArgument($corePath).AddArgument($port)
  $iar = $ps.BeginInvoke()

  $poll = New-Object System.Windows.Forms.Timer
  $poll.Interval = 200
  $poll.Tag = @{ ps = $ps; iar = $iar }
  $poll.Add_Tick({
    param($sender, $e)
    $st = $sender.Tag
    if (-not $st.iar.IsCompleted) { return }
    $sender.Stop()
    $sender.Dispose()
    try {
      $res = $st.ps.EndInvoke($st.iar)
      $info = $res | Select-Object -First 1
      $msg = '直连出口: ' + $info.direct + [Environment]::NewLine +
             '代理出口: ' + $info.proxy + [Environment]::NewLine + [Environment]::NewLine
      if ($info.directCn -eq $true) { $msg += '直连出口在 CN：KillSwitch/Lock 模式必须依赖可用代理，否则会断网。' + [Environment]::NewLine }
      if ($info.proxyCn -eq $true) { $msg += '代理出口仍在 CN：这个节点不解决问题，换节点再试。' + [Environment]::NewLine }
      if ($info.proxy -like 'port *') { $msg += '代理端口不通：先启动代理软件，或把“端口”改成实际监听端口。' }
      [System.Windows.Forms.MessageBox]::Show($msg, '网络自检')
    } catch {
      [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误')
    } finally {
      $st.ps.Dispose()
      $btnCheck.Text = '网络自检'
      $btnCheck.Enabled = $true
    }
  })
  $poll.Start()
})

$btnAudit.Add_Click({
  try {
    $bad = Invoke-Audit -Fix
    [System.Windows.Forms.MessageBox]::Show("越界规则 " + @($bad).Count + " 条已清除；当前规则 " + (Get-RuleCount) + " 条。", "越界审计")
    Update-State -ForceRules; Update-Log
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "错误") }
})

$btnClashOn.Add_Click({
  try {
    Sync-Config
    $r = & (Join-Path $here "ClashForce.ps1") -Action Apply -Anthropic -UdpGuard Process -Region (Get-RegionCode) 2>&1
    [System.Windows.Forms.MessageBox]::Show(($r -join [Environment]::NewLine) + [Environment]::NewLine + [Environment]::NewLine + "提醒：Clash 必须处于【规则】模式，Global 模式下 rules 不生效。", "写入 Clash 强规则")
    Update-State; Update-Log
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "错误") }
})

$btnClashOff.Add_Click({
  try {
    $r = & (Join-Path $here "ClashForce.ps1") -Action Remove 2>&1
    [System.Windows.Forms.MessageBox]::Show(($r -join [Environment]::NewLine), "移除 Clash 强规则")
    Update-State; Update-Log
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "错误") }
})

$btnRegionApply.Add_Click({
  try {
    Sync-Config
    $r = & (Join-Path $here "ClashForce.ps1") -Action Apply -Anthropic -UdpGuard Process -Region (Get-RegionCode) 2>&1
    [System.Windows.Forms.MessageBox]::Show(($r -join [Environment]::NewLine) + [Environment]::NewLine + [Environment]::NewLine + "只重写了候选列表，不会改你在 Clash 里选的节点。", "套用出口候选")
    Update-State; Update-Log
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "错误") }
})

$btnOpenLog.Add_Click({
  if (Test-Path $LogPath) { Start-Process notepad.exe $LogPath }
})

$cboMode.Add_SelectedIndexChanged({ Update-State })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1500
$timer.Add_Tick({ Update-Log; Update-State })
$timer.Start()

$form.Add_FormClosed({
  try { $timer.Stop(); $timer.Dispose() } catch { }
  try { $script:FontStatusBold.Dispose() } catch { }
})

Update-State -ForceRules
Update-Log
[void]$form.ShowDialog()
