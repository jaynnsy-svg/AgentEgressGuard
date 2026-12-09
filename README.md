# AgentEgressGuard

给本机 AI agent / 桌面客户端做**出口管控**的小工具。纯 PowerShell + WinForms，零依赖，Win10/11 自带 PowerShell 就能跑。

完整历史踩坑记录见 [踩坑清单与守则.md](踩坑清单与守则.md)；给其他 Agent 接手的交接规范见 [AGENT_HANDOFF.md](AGENT_HANDOFF.md)。本 README 已包含日常所需全部内容。

## 文件

| 文件 | 作用 |
|---|---|
| `AgentEgressGuard.cmd` / `.vbs` | 双击启动 GUI（wscript 无黑窗拉起并自动提权到管理员） |
| `AgentEgressGuard-Watch.vbs` | Watch 守护进程无黑窗启动器（调用 `guard-cli.ps1 -Action Watch -Scheduled`） |
| `AgentEgressGuard.Gui.ps1` | 图形界面（调用 `Guard.Panel.ps1`） |
| `Guard.Core.ps1` | 内核：配置、CN 网段匹配、防火墙规则、子进程接管与回收、监视循环、TUN/DoH 检测 |
| `Guard.Panel.ps1` | 面板状态检查与受保护启动校验 |
| `guard-cli.ps1` | 命令行等价入口 |
| `ClashForce.ps1` | 把**按进程的分流规则**注入 Clash Verge（支持与订阅增强 `.js` 脚本单源同步），写前 `mihomo -t` 校验、失败自动回滚 |
| `Test-*.ps1` | 离线隔离回归测试套件（`Test-Isolated.ps1`、`Test-Batch1..3.ps1` 等） |
| `README.md` / `踩坑清单与守则.md` / `AGENT_HANDOFF.md` | 使用说明、踩坑记录与版本交接文档（历史一次性脚本已归档至 `archive/legacy/`） |

## 快速部署（新机器从 GitHub 克隆后）

1. **前置条件**：Windows 10/11（PowerShell 5.1）、管理员权限、已安装并运行 **Clash Verge Rev**（可用订阅，建议开启 **TUN 模式** + `rule` 模式）。
2. **克隆与离线自检**（可选，零副作用）：
   ```powershell
   git clone https://github.com/jaynnsy-svg/AgentEgressGuard.git
   cd AgentEgressGuard
   powershell -NoProfile -ExecutionPolicy Bypass -File .\Test-Isolated.ps1
   ```
3. **生成本机受管清单**：双击 `AgentEgressGuard.vbs` 启动 GUI，点击「扫描已安装」勾选本机 AI 软件（或手动添加），在出口下拉框选择 `Auto` 或**当前订阅中实际可用的节点/组**，点击「保存清单」生成 `%LOCALAPPDATA%\AgentEgressGuard\apps.json`（仓库排除该本机文件）。
4. **注入 Clash 规则与增强脚本**：管理员 PowerShell 运行 `.\ClashForce.ps1 -Action Apply -Region us`。
   - **订阅增强脚本说明**：仅当 Clash Verge 当前订阅在 `profiles.yaml` 中绑定了空白、Clash Verge 默认透传模板（含 `// Define main function (script entry)` 与单/双参数 `main(config[, profileName])`）或带 `// AgentEgressGuard` 标记的 `option.script` 时，`ClashForce.ps1` 才会同步写入单源 `.js`（订阅刷新后自动补回规则）；若未绑定或已有用户自定义 `.js`，会安全跳过不覆盖。
5. **应用防火墙规则（启动 Watch 前必做）**：在 GUI「守门总览」点击 **「应用规则」**（或管理员 PowerShell 运行 `.\guard-cli.ps1 -Action Apply`），为已启用应用下发 `AEG nic-lock` 防火墙规则；未下发规则前直接启动 Watch 会一直等待就绪。
6. **启动 Watch 常驻**：运行 `AgentEgressGuard-Watch.vbs`（或按下方配置计划任务开机自启）。
   - **首次 `cn-cidr.txt`**：若本机无 `%LOCALAPPDATA%\AgentEgressGuard\cn-cidr.txt`，首次启动会尝试从 GitHub raw 下载；若直连拉取超时，可先走代理下载后手动放入该路径，或在 GUI「文件补给站」点击在线拉取。

配置与日志：`%LOCALAPPDATA%\AgentEgressGuard`
- `apps.json` 受管应用清单（GUI 里改的就是它）
- `cn-cidr.txt` CN 网段表（首次自动下载，约 7400 条）
- `egress.jsonl` 事件日志（cn-hit / violation / install / kill …）
- `watch.pid`

防火墙规则统一挂在组 `AgentEgressGuard` 下，**解除 = 删这个组**，不碰系统其它规则。

## 三种模式

**KillSwitch（默认，推荐：三层 Fail-Closed 闭环）**
1. **第 1 层（物理网卡静态硬锁）**：对受管程序的 `<exe>` 下发绑定所有非 TUN 网卡（`以太网`/`WLAN` 等）的 `-Protocol Any` 出站 Block 规则。开着 TUN 时流量走 `Mihomo` 虚拟网卡正常放行；不开 TUN 时走 `127.0.0.1:7897` 回环正常放行；**一旦代理/TUN 关闭或程序试图直连物理网卡，内核级 0ms 丢包，绝不泄露真实 IP**。
2. **第 2 层（Clash 闭环守护）**：通过 Mihomo Named Pipe 实时巡检模式（`rule`）、AEG 规则完整性（丢失自动重写）、出口组节点可用性、以及受管进程连接链路（发现 `DIRECT` 或港澳台立即掐断）。
3. **第 3 层（故障全接口熔断）**：当 Clash 切到 `direct`、规则丢失重注失败或节点全挂时，自动追加全接口 `AEG TRIP` 断网规则并断开受管进程现有连接——**默认只断网不杀进程（保住未保存内容）**，恢复后自动解锁；其它未加清单的软件完全不受影响。

**Guard（非破坏性监测）**
不拦直连流量，仅按 `采样间隔` 轮询受管进程的 Established 连接，远端 IP 命中 CN 网段时才建出站阻断。

**Lock（纯代理硬锁）**
用 `-Program <exe>` 的出站 Block 规则把这些程序的外部目标全部丢弃，只剩 loopback 可用（**TUN 开启时会被拒绝**，开 TUN 请用 `KillSwitch`）。

## Clash 侧分流（ClashForce.ps1）

写入内容全部置顶于 `rules:`，并带形状自适应（自动匹配目标文件的缩进与 flow 风格）：

```
AND ((ProcessName,Antigravity.exe)    && (GeoSite,cn))   -> REJECT
AND ((ProcessName,Antigravity.exe)    && (GeoIP,cn))     -> REJECT
AND ((ProcessName,Antigravity.exe)    && (Network,udp))  -> REJECT
ProcessName Antigravity.exe                               -> Gemini 专用出口
（language_server.exe 同理；ChatGPT.exe / Codex.exe / codex.exe -> OpenAI 专用出口）
```

- 三个组都是 `fallback`，**不用 url-test**（避免为延迟乱跳 IP）
- 候选节点**自动排除港澳台**（Google/OpenAI 把港台判为 CN 地区）
- 默认候选顺序：美国 → 日本 → 新加坡
- 参数：`-Region us|jp|sg|us_jp|all`、`-Anthropic`、`-Action Watch`

```powershell
.\ClashForce.ps1 -Action Apply -Anthropic -Region us     # 写入/刷新
.\ClashForce.ps1 -Action Status                          # 查在线状态
.\ClashForce.ps1 -Action Remove                          # 全撤（含备份还原）
.\ClashForce.ps1 -Action Watch -Anthropic -Region us     # 换订阅自动重写
```

## 添加新的 agent / 软件

1. `添加应用` 手填（进程名填 exe 文件名即可，路径可留空，运行时自动从进程取）
2. `浏览 exe...` 直接选文件，自动填进程名和名称
3. `扫描已安装` 自动探测 Antigravity / language_server / ChatGPT / Codex / Claude / Cursor / Windsurf / Qoder / Trae 以及商店应用（MSIX）
4. **一键 `CN 直连`**：在左侧「全机软件实时 IP 监测」栏直接点击软件右侧的 `TUN虚拟IP` 徽章或底部 `⚡ 一键 CN 直连`，即可将其设为 `CN 直连`（绕过 TUN 防卡顿，受保护 AI 软件禁止设为直连）。

改完点 `保存清单`，监视进程下一轮采样（约 1.5s）即生效，不用重启。

## 重要限制（务必知道）

- `Test-FakeIp` 识别 TUN 的 fake-ip 段 `198.18.0.0/15`。**TUN 开着时**，程序看到的是 fake-ip，真实 IP 在 TUN 层被替换，本工具既判不出 CN 也无法用 Lock 限制它；界面会亮橙色提示，且 Lock 会被 `Test-TunActive` 直接拒绝。
- 采样轮询有盲区：短于 `采样间隔` 的连接可能漏判；要绝对不漏就用 Lock（静态规则，零采样）。
- 系统 DNS 由 svchost 代解析，按进程禁 UDP/53 管不到它。彻底堵泄漏请把 Clash DNS 配成境外 DoH + `respect-rules: true`。
- 商店（MSIX）应用路径含版本号，**升级后会漂移**；失效时重新 `扫描已安装` 或让 Apply 重新解析。
- 规则只对**清单内进程**生效；子进程（node/python 等）不受管控，需要时单独添加，**不要加通用进程名**。

## 常见故障速查

| 现象 | 最可能原因 | 处理 |
|---|---|---|
| 某软件突然全都没网 | 系统代理被全局打开，而代理没在跑 | 查 `ProxyEnable` 并置 0；改用 per-app 启动器 |
| Antigravity 报 400 / Codex「无法加载工作空间设置」 | 出口落在港澳台，或节点已挂 | `ClashForce.ps1 -Action Status` 看出口，切到美国/日本 |
| Clash 报「YAML 语法错误，变更已撤销」「failed to read current profile」、TUN 开关关不掉 | 有人往 profile 写了非法 YAML（缩进/flow 不匹配） | 用 `profiles\<uid>.yaml.aegbak` 还原或重导订阅，再用 ClashForce 重写（风格自适应+校验） |
| 规则写了但「连接」里看不到该进程 | 进程没走代理（直连），或 Clash 处于**全局模式**（忽略 rules） | 确认模式=规则；确认 `ProcessName` 与真实进程名一致 |
| Antigravity 报 `dial tcp <google-ip>:443: connectex ... failed to respond` | **TUN 关了**：Go 写的 language_server 不读 Windows 系统代理，只会直连 | 打开 TUN（首页 → 虚拟网卡模式）；或给 LS 设 HTTPS_PROXY 环境变量后重启应用 |
| 游戏/客户端启动即退（exit 0） | 环境块里有重复大小写变量（NO_PROXY / no_proxy） | 用 explorer/cmd 启动，别从带代理变量的终端拉 GUI |
| 检测页 DNS 出口是中国 | Clash DNS 用了国内 DoH | `respect-rules: true` + nameserver 只留境外 DoH |
| `mihomo -t` 报 group not found / loop | 候选引用了不存在的节点，或组自引用 | 校验会拦下并回滚；检查节点名是否原样（含 emoji、·、×） |

## 排查清单（照顺序跑）

```powershell
cd "...\AgentEgressGuard"

.\ClashForce.ps1 -Action Status    # 规则/组是否在线，当前出口
.\guard-cli.ps1 -Action Status     # 防火墙规则数 + 实时连接（PROXY / DIRECT）
.\guard-cli.ps1 -Action Audit      # 是否有越界规则
.\guard-cli.ps1 -Action Check      # 直连出口 vs 代理出口

# YAML 合法性（两份都要过）
verge-mihomo.exe -t -d "$env:APPDATA\io.github.clash-verge-rev.clash-verge-rev" -f "$env:APPDATA\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml"
```

浏览器侧：ip.net.coffee 看 出口 IP / DNS 出口 / IP 属性(Hosting?) / WebRTC。

**健康标准**

| 项 | 期望 |
|---|---|
| profile / runtime | 两份 YAML 都能解析，规则数一致 |
| `mihomo -t` | `test is successful` |
| 受管进程 chain | `<专属组> <- <美国节点>`，无 `DIRECT` |
| DNS 出口 | 与出口同国，非 CN |
| 防火墙规则 | 每条都带 `-Program`，无全局规则 |
| 节点地区 | 无港澳台 |

## 操作守则

**Do**
1. 改 Clash 配置三步：备份 → 写 → `mihomo -t` 校验 → 失败回滚 → `PUT /configs` 重载（204）
2. 改 YAML 前先看目标文件风格（缩进 / 是否 flow），不要硬编码
3. 出口节点排除港澳台；每厂商独立 fallback，不用 url-test
4. 受管进程 = 一条 TCP 出口（CN 域名 / CN IP / UDP 全 REJECT + 指定组）
5. 测量出口一律加 `--noproxy '*'`，别被 shell 里的代理变量骗
6. 重启 Clash Verge 后复验规则仍在（写在 profile 里就不会丢）

**Don't**
1. 不要为「管某个软件」去开全局系统代理
2. 不要把 `node.exe` / `python.exe` 这类通用进程名加进管控
3. 不要在带代理变量的终端里启动游戏 / 客户端 / GUI 应用
4. 不要用 `-Force` 覆盖备份文件
5. 不要对节点名做任何「清洗」
6. 不要在 TUN 开启时启用 Lock 模式
7. 不要给浏览器做全局 UDP/DNS 的 IP 黑名单（拦不住 DoH，还会误伤）

## 作用域铁律

本工具只对清单里的程序建防火墙规则，规则一律带 `-Program <exe 完整路径>`。
- `Add-IpBlock` 必须传程序路径，解析不到就只记日志，绝不下规则
- Lock 模式只对清单程序建 block-all，不下任何 IP 规则
- `-Action Audit` 会扫出组内「不带程序或程序不在清单内」的规则并清除
- 回退：`-Action Clear` 只删本工具组 `AgentEgressGuard`，不碰系统其它规则

## 开机自启（可选）

```powershell
schtasks /Create /TN "AgentEgressGuard Watch" /SC ONLOGON /RL HIGHEST /F /TR "wscript.exe //B //Nologo \"C:\path\AgentEgressGuard\AgentEgressGuard-Watch.vbs\""
```

## 当前落地状态（2026-11-22）

```
Clash:   规则模式；TUN 可自由开关
Merge:   find-process-mode: always + profile.store-selected: true
Profile: 7 组 / 542 规则（AEG 20 条置顶）
DNS:     境外 DoH + respect-rules
出口:    Antigravity → Gemini 专用出口（USA 04 → 03）
         ChatGPT/Codex → OpenAI 专用出口（USA 06 → 05）
         Claude → Anthropic 固定出口（US 07 → 08）
受管:    Antigravity.exe / language_server.exe / ChatGPT.exe / Codex.exe / codex.exe
防火墙:  AgentEgressGuard 组，全部 -Program 限定
备份:    profiles\RH9eBaNGNXTK.yaml.aegbak（订阅原始副本，建议保留）
```

**未解决 / 待办**：住宅 IP（最大风险项）、系统时区与出口地区不一致、浏览器 WebRTC/QUIC 未收紧（可选）。
