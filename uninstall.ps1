#Requires -Version 5.1
<#
  uninstall.ps1 — 零残留卸载 AgentEgressGuard
  用法:
    .\uninstall.ps1
    .\uninstall.ps1 -RemoveClashRules
#>
param(
  [switch]$RemoveClashRules
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Guard.Core.ps1')

if (-not (Test-IsAdmin)) {
  Write-Error '卸载需要以管理员身份运行 PowerShell（用于清理系统防火墙规则）。'
  exit 1
}

# 1. 停止后台监视进程
$pidFile = Get-WatchPidFile
if (Test-Path $pidFile) {
  $wpid = 0
  [void][int]::TryParse((Get-Content $pidFile -Raw).Trim(), [ref]$wpid)
  if ($wpid -gt 0) {
    $wp = Get-Process -Id $wpid -ErrorAction SilentlyContinue
    if ($wp -and $wp.ProcessName -match 'powershell') {
      Stop-Process -Id $wpid -Force -ErrorAction SilentlyContinue
      Write-Host "已停止后台监视进程 (PID $wpid)"
    }
  }
  Remove-Item $pidFile -ErrorAction SilentlyContinue
}

# 2. 清空本工具创建的防火墙规则组
Clear-Rules
Write-Host '已清除防火墙组 AgentEgressGuard 下的全部规则。'

# 3. 可选：移除 Clash Verge 中的 AEG 规则
if ($RemoveClashRules -and (Test-ClashVergeInstalled)) {
  try {
    $cf = Join-Path $here 'ClashForce.ps1'
    if (Test-Path $cf) {
      & $cf -Action Remove | Out-Null
      Write-Host '已移除 Clash Verge 中的 AEG 规则与分组。'
    }
  } catch {
    Write-Warning ('移除 Clash 规则时出错: ' + $_.Exception.Message)
  }
}

# 4. 删除桌面快捷方式
$lnkPath = Join-Path ([Environment]::GetFolderPath('Desktop')) 'AgentEgressGuard.lnk'
if (Test-Path $lnkPath) {
  Remove-Item $lnkPath -Force -ErrorAction SilentlyContinue
  Write-Host "已删除桌面快捷方式: $lnkPath"
}

Write-Host '卸载完成，系统无残留规则。'
