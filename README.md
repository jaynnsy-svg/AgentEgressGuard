# AgentEgressGuard

**Windows 平台零依赖的 AI 客户端出口守门器（Kill-Switch）** —— 纯 PowerShell + WinForms 实现，专为防 Claude / OpenAI / Gemini 等客户端因真实 IP 泄露或节点乱跳触发风控封号而设计。

- **0ms 物理网卡硬锁**：代理或 TUN 一旦关闭、崩溃或被绕过，清单内软件瞬间无法触碰本机真实宽带 IP。
- **默认只断网、不杀进程**：触发保护时仅阻断网络，保留你正在编辑的对话与代码草稿；代理恢复后自动恢复联网。
- **完美兼容 TUN 模式**：不再与虚拟网卡互斥，兼容 Clash Verge (Rev) / Mihomo / sing-box / v2rayN / FlClash 等各类 TUN 或端口代理客户端。
- **零误伤其他软件**：所有防火墙规则强制绑定 `-Program <exe>`，绝不下发全局规则，不影响微信、游戏、浏览器与下载器。

---

## 为什么需要它？（方案对比）

| 方案 | 防真实 IP 泄露 | 兼容 TUN | 未保存内容安全 | 误伤其他软件 |
|---|---|---|---|---|
| 仅靠 Clash Rules 分流 | 弱（关掉代理/TUN 或软件绕过即直连） | 是 | 好 | 无 |
| 传统全封 Lock 模式 | 强 | **否**（开 TUN 直接断网） | 好 | 无 |
| 轮询检测 + 杀进程 | 差（毫秒~秒级窗口首包已发出） | 是 | **差**（直接强杀丢草稿） | 无 |
| **AgentEgressGuard (`KillSwitch`)** | **极强（内核级 0ms 拦在发包前）** | **是** | **极好（只断网不杀进程）** | **无** |

---

## 三层 Fail-Closed 闭环架构

1. **第 1 层：Windows 防火墙物理网卡静态硬锁（通用，不依赖特定代理软件）**
   - 自动识别并排除 TUN 虚拟网卡（`Mihomo` / `WinTUN` / `sing-tun` / `FlClash` 等），对受管程序下发绑定所有物理/非 TUN 网卡的 `-Protocol Any` 出站 Block 规则。
   - 开 TUN 时走虚拟网卡正常放行；不开 TUN 时走 `127.0.0.1:<端口>` 本地回环正常放行；一旦代理关闭或程序试图直连物理网卡，**内核级 0ms 丢包**。
2. **第 2 层：Clash Verge 闭环守护（检测到 Clash Verge Rev 时自动启用）**
   - 将受管进程置顶写入 `rules:` 并隔离到独立 `fallback` 出口组（如 `Gemini 专用出口` / `OpenAI 专用出口` / `Anthropic 固定出口`），自动排除港澳台并拦截 CN 域名/CN IP/UDP，**绝不含 `DIRECT`**。
   - 实时巡检 Clash 模式、出口组最终叶子节点及 `/connections` 链路；发现规则丢失自动重写修复，发现直连或港澳台连接立即按连接 ID 精准掐断。
3. **第 3 层：故障全接口熔断（`AEG TRIP`）**
   - 当检测到 Clash 切到 `Direct`、节点全挂或 TUN 异常时，自动追加全接口断网规则并掐断受管进程连接——**默认不杀进程**，等待恢复健康后自动解除熔断。

---

## 快速开始

### 1. 克隆或下载
```powershell
git clone https://github.com/jaynnsy-svg/AgentEgressGuard.git
cd AgentEgressGuard
```

### 2. 创建桌面快捷方式（可选）
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

### 3. 启动与配置
1. 双击桌面 `AgentEgressGuard`（或直接运行 `AgentEgressGuard.vbs`），允许 UAC 管理员提权。
2. 点击 **「扫描已安装」** 或 **「浏览 exe...」** 将需要保护的客户端加入清单（如 `Antigravity.exe`、`language_server.exe`、`claude.exe`、`ChatGPT.exe`、`Codex.exe`、`Cursor.exe` 等）。
3. 依次点击 **「保存清单」→「应用防火墙规则」→「启动监视」**。
4. 如果你使用 **Clash Verge (Rev)**，建议保持 **「TUN + 规则模式（Rule）」** 并点击 **「写入Clash强规则」**。

> 窗口设置完成后可以直接关闭，第 1 层防火墙硬锁常驻系统，后台监视进程会在隐藏状态继续运行。

---

## 命令行（CLI）用法

```powershell
# 查看当前模式、防火墙健康状态、锁定网卡与实时连接
.\guard-cli.ps1 -Action Status

# 部署防火墙规则 / 审计越界规则 / 清除全部规则
.\guard-cli.ps1 -Action Apply
.\guard-cli.ps1 -Action Audit
.\guard-cli.ps1 -Action Clear

# 手动解除全接口熔断
.\guard-cli.ps1 -Action Untrip

# 对比直连出口 IP 与代理出口 IP
.\guard-cli.ps1 -Action Check

# 单独管理 Clash Verge 强规则
.\ClashForce.ps1 -Action Apply -Anthropic -Region us
.\ClashForce.ps1 -Action Status
.\ClashForce.ps1 -Action Remove
```

---

## 作用域与安全承诺

- **严格按程序隔离**：组 `AgentEgressGuard` 内每一条防火墙规则都必须携带 `-Program <exe 完整路径>`，可通过 `.\guard-cli.ps1 -Action Audit` 随时审计。
- **不改系统全局设置**：不自动打开全局系统代理，不强行修改 Windows 防火墙开关（仅做只读检测并在活跃网络防火墙关闭时告警）。
- **零残留卸载**：运行管理员权限 PowerShell 执行：
  ```powershell
  .\uninstall.ps1 -RemoveClashRules
  ```
  即可一键停止后台监视、清空全部防火墙规则、还原 Clash 配置并移除桌面快捷方式。

---

## 排错与更多文档

- 常见问题与操作守则：[docs/troubleshooting.md](docs/troubleshooting.md)
- 示例配置与通用单程序代理启动器：[examples/apps.example.json](examples/apps.example.json) / [examples/launch-with-proxy.cmd](examples/launch-with-proxy.cmd)

## License

[MIT](LICENSE)
