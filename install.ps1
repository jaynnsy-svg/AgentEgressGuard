#Requires -Version 5.1
<#
  install.ps1 — 在桌面创建 AgentEgressGuard 快捷方式并检查运行环境
#>
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSVersion.Major -lt 5) {
  throw '需要 PowerShell 5.1 或更高版本（Windows 10/11 自带）。'
}

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$vbs  = Join-Path $here 'AgentEgressGuard.vbs'
if (-not (Test-Path $vbs)) { throw "找不到入口文件: $vbs" }

$desktop = [Environment]::GetFolderPath('Desktop')
$lnkPath = Join-Path $desktop 'AgentEgressGuard.lnk'

$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($lnkPath)
$sc.TargetPath = "$env:WINDIR\System32\wscript.exe"
$sc.Arguments  = "`"$vbs`""
$sc.WorkingDirectory = $here
$sc.Description = 'AgentEgressGuard - AI Agent 出口守门器'
$sc.Save()

Write-Host "已创建桌面快捷方式: $lnkPath"
Write-Host ""
Write-Host "下一步使用指引:"
Write-Host "  1. 双击桌面 AgentEgressGuard 快捷方式（会自动提权到管理员）"
Write-Host "  2. 点击 [扫描已安装] 或 [浏览 exe...] 添加需要保护的 AI 客户端"
Write-Host "  3. 点击 [保存清单] -> [应用防火墙规则] -> [启动监视]"
Write-Host "  4. 若使用 Clash Verge (Rev)，可点击 [写入Clash强规则] 启用第 2/3 层闭环"
