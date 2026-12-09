# AgentEgressGuard 接手交接文档（给后续 Agent 必读）

> 项目路径：`C:\Users\Administrator.DESKTOP-1URK52R\Documents\deepseek-harness\default-workspace\AgentEgressGuard`
> 更新时间：2026-11-28

---

## 一、项目定位与核心红线（必读，违反会导致整机断网）

1. **影响面铁律（绝对禁止整机/连带断网）**
   - 防火墙规则（`AEG nic-lock`、`AEG child-block`、`AEG TRIP`）**必须且只能带 `-Program <exe完整路径>`**，且只允许作用于 `Test-ShouldEnforceApp` 为 `$true` 的受管 AI/代理软件。
   - 任何设为 `CN 直连` / `DIRECT` 的软件以及未纳管软件（浏览器、抖音、豆包、微信、QQ、系统服务）**绝不能下发任何防火墙阻断规则**。
   - 触发直连 IP / DNS 泄露或 Clash 意外关闭时，**断网的只能是指定走代理/家宽的受管 AI 软件**；若检测到系统代理仍指向已断开的本地端口，守护会自动关闭 `ProxyEnable=0` 以免牵连浏览器。

2. **严禁触碰的 4 个整机断网雷区（2026-11-28 事故教训）**
   - ❌ **严禁**下发不带 `-Program` 的全局防火墙规则（如全局封禁 UDP/TCP 53、5353、5355 或全局 `TRIP block all outbound`）。
   - ❌ **严禁**对物理网卡执行 `Disable-NetAdapterBinding -ComponentID ms_tcpip6` 或禁用网卡设备（会把有线网卡打入 `CM_PROB_DISABLED` 导致掉网卡）。
   - ❌ **严禁**在 Clash `dns_config.yaml` 的 `default-nameserver` 中填境外 IP（如 `1.1.1.1` / `8.8.8.8`）。`default-nameserver` 走物理网卡直连用于解析 DoH 域名，填境外地址会导致 `direct-nameserver`（如 `dns.alidns.com` / `doh.pub`）无法自举解析，进而导致所有 `DIRECT` / `CN 直连` 报 `dns resolve failed: couldn't find ip`。
   - ❌ **严禁**绕过 `ClashForce.ps1` 手动往订阅 profile 或 `clash-verge.yaml` 的 `# AEG-*` 标记外硬塞规则或分组（会导致 `Test-ClashProtectedRules` 审计失败以及 `-Action Remove` 无法清理）。

3. **先沙盒后实机铁律**
   - 任何代码或 Clash 配置改动，必须先跑通 `Test-Isolated.ps1`（8 组隔离测试）并在 `$env:TEMP` 沙盒目录用 `verge-mihomo.exe -t` 校验通过，才能应用到实机。

---

## 二、当前架构与核心文件说明

| 文件 | 作用 |
|---|---|
| `Guard.Core.ps1` | 核心引擎：`KillSwitch` / `Guard` / `Lock` 三模式、`Test-ShouldEnforceApp` 豁免 `DIRECT` 与 `CN 直连`、子进程 `Get-GuardChildCoverage`、本地代理断开自动关 `ProxyEnable`、`Clear-Rules` 清理 `AgentEgressGuard*` 全部组并重置 `state.json`。 |
| `ClashForce.ps1` | Clash 规则与代理组注入器：维护 `Gemini 专用出口`、`OpenAI 专用出口`、`Anthropic 固定出口`、`AEG 专用出口`、`CN 直连` 五个组及 `# AEG-BEGIN` / `# AEG-ANTHROPIC-BEGIN` / `# AEG-DOMESTIC-BEGIN` 规则块，自适应缩进与 flow 风格，写前 `mihomo -t` 校验 + 失败自动回滚。 |
| `AgentEgressGuard.Gui.ps1` | WPF 图形界面：左侧全机软件实时 IP 监测栏，支持点击 `TUN虚拟IP` 徽章或底部 `⚡ 一键 CN 直连` 将国内软件直接设为 `CN 直连`；右侧受管应用清单与状态、一键解除防火墙规则与移除 Clash 强规则。 |
| `Test-Isolated.ps1` | 8 组离线隔离回归测试脚本。 |
| `AgentEgressGuard.vbs` / `.cmd` | `wscript.exe` 无黑窗提权启动器。 |
| `guard-cli.ps1` | 命令行等价入口（`Status` / `Apply` / `Clear` / `Watch` / `Check` / `Audit`）。 |

---

## 三、当前已验证的生产基线状态（2026-11-28）

- **Clash 模式**：`mode: rule` + `TUN 开启 (Mihomo, stack: mixed, dns-hijack: any:53)`
- **DNS 配置**（`%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\dns_config.yaml`）：
  - `enhanced-mode: fake-ip`，`respect-rules: true`
  - `fake-ip-filter` 包含 `'geosite:private'`、`'geosite:cn'`
  - `default-nameserver`: `223.5.5.5`, `119.29.29.29`
  - `proxy-server-nameserver` & `direct-nameserver`: `https://223.5.5.5/dns-query`, `https://doh.pub/dns-query`（`direct-nameserver-follow-policy: true`）
  - `nameserver`: `https://dns.google/dns-query`, `https://cloudflare-dns.com/dns-query`（AI 与海外流量走代理通道加密解析，零 DNS 泄露）
- **AI 软件出口**：Antigravity / `language_server.exe` / ChatGPT / Codex / Claude / ego → `US-CDN-Backup (168.158.135.87 美国家宽)`
- **国内软件出口**：抖音、微信、豆包、QQ 等 → `CN 直连` (`DIRECT`)

---

## 四、接手 Agent 标准自检与验证命令

```powershell
$dir = 'C:\Users\Administrator.DESKTOP-1URK52R\Documents\deepseek-harness\default-workspace\AgentEgressGuard'

# 1. 语法解析检查（修改任何 .ps1 后必跑）
foreach ($f in @('AgentEgressGuard.Gui.ps1','ClashForce.ps1','Guard.Core.ps1','guard-cli.ps1')) {
  $err = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $dir $f), [ref]$null, [ref]$err)
  if ($err -and $err.Count -gt 0) { throw "$f`: $($err[0].Message)" }
}

# 2. 8 组离线隔离回归测试
powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'Test-Isolated.ps1')

# 3. Clash 规则与出口组在线状态
& (Join-Path $dir 'ClashForce.ps1') -Action Status

# 4. 沙盒校验示例（改动 Clash 配置前先在临时目录跑 mihomo -t）
# verge-mihomo.exe -t -d <sandboxDir> -f <sandboxDir\clash-verge.yaml>
```


## 五、DeepSeek Harness 沙盒启动与登录验证（2026-11-29）

- 沙盒位于 `Documents/Codex/2026-11-27/ka/work/cnroute/harness-lab`。`Start-Lab.ps1` 使用独立的 `profile` 和 `dsh-home` 保留登录状态。临时出站阻断仅通过 `-Program` 绑定沙盒副本 `AegCnIsolatedHarness.exe` 的完整路径，退出时清理。正式版继续走 CN 直连。通用 Node 和 Python 不纳管。
- 旧启动事故中，沙盒代理拒绝 `CONNECT 127.0.0.1:12797` 并返回 403。历史监听 PID 未记录。`TraceProxy.py` 现会记录匹配到的回环监听端口和 PID。启动器将 localhost、127.0.0.1 和 ::1 排除出进程代理。修订后沙盒已通过启动及重启验证。
- 授权页白屏时，Edge 的 HTML 返回 200，主脚本返回 404。Ego 打开授权页时连接被关闭。有效做法是用独立 Edge 访客实例的 `--proxy-server=http://127.0.0.1:<当前沙盒代理端口>` 打开 Harness 新生成的授权链接。该实例正常显示扫码页，用户扫码完成授权。端口取启动器输出的 `allowedPort`，每次启动可能变化。
- `Test-Isolated.ps1` 八组测试通过，临时目录中的 `verge-mihomo.exe -t` 通过。扫码后首次新会话收到模型回复。使用同一沙盒配置重启后无需再次登录，再用 DeepSeek-V4.1-Flash 新开会话发送「你好」，约 1 秒收到「你好！有什么可以帮你的吗？」。验证期间未调整全机网络设置。
- 原版复验（2026-11-29 00:11，UTC+8）：D:\deepsk\DeepSeek Harness.exe 在新会话发送「你好」，用时 1 秒收到「你好！我是 Little Code Sauce，很高兴见到你。」Clash 服务日志 00:11:04–00:11:05 记录该进程连接 api.deepseek.com:443，匹配 ProcessName(DeepSeek Harness.exe)，使用 CN 直连 [DIRECT]。沙盒已关闭，复验未修改全机网络。


## 六、熔断恢复界面隔离验收（2026-11-29）

使用实际 AgentEgressGuard WPF XAML，在独立 PowerShell 进程打开预览。以隔离测试的 Clash 和防火墙替身驱动实际守护恢复分支及界面状态绑定，每步校对可见文字和测试日志。

- rule 基线：无阻塞，熔断提示隐藏。
- 切到 global：界面显示 Clash 实际模式 global，阻塞检查为「Clash 未运行在规则模式 (global)」。
- global 下切换节点：阻塞原因与熔断状态保持。
- 切回合规 rule：第一次健康检查显示「健康检查 1/2，等待下一次检查」，熔断规则保留。
- 第二次连续健康：显示「健康检查 2/2 · 已自动解除熔断」及时间。仅清除守护规则组的 AEG TRIP，保留网卡规则、子进程规则和其他组的规则。

9 组隔离测试通过。WPF 预览退出，未重启实机守护或改动网络配置。


## 七、完整路径识别、抓包与定向解封（2026-11-30）

- **完整路径识别通过。** Antigravity 副本主程序和副本内的 `language_server.exe` 均按各自的可执行文件完整路径命中临时规则，正常阶段经 `US-CDN-Backup` 建立 TCP 连接，并观察到副本发起 UDP/443 请求。
- **IPv4 TCP 和 UDP/443 抓包。** 仅切断副本出口后，Clash 拒绝了 45 次 TCP 和 7 次 UDP 请求，期间无 `DIRECT` 命中。TUN 抓包中有 47 个对应源端口，物理网卡抓包中未发现这些源端口的匹配包。本轮未观察到副本绕过 Clash 直连，结论限于本轮捕获的请求。
- **定向解封通过真实防火墙测试。** 临时熔断只为副本主程序和语言服务各加一条规则。恢复后第一次健康检查保留两条规则，第二次连续健康检查仅移除这两条规则。实机守护原有规则的 ID 保持原值。
- **DNS 未验证。** 物理网卡捕获 15 个发往 53 端口的包，无法归属到副本。第三节的历史 DNS 配置记录不能作为本次 DNS 防泄露的验收证据。**IPv6 未测试。**
- **原 Clash 配置已恢复，尚未部署。** 上轮已核对文件哈希，已停止抓包，并清理副本进程、临时防火墙规则和临时 Clash 配置。实机守护未重启，虚拟机未操作。

待审查的隔离版压缩包位于 `C:\Users\Administrator.DESKTOP-1URK52R\Documents\Codex\2026-11-28\new-chat\outputs\AgentEgressGuard-path-isolated.zip`。部署前先离线核对差异和回滚步骤，保留 DNS 与 IPv6 的验证缺口。


## 八、完整路径与解封计数修复（2026-11-30）

- 以第七节候选 ZIP 为基准，在 Codex 工作目录的隔离副本修改 ClashForce.ps1、Guard.Core.ps1、Test-Isolated.ps1。Clash 规则生成、规则健康审计和出口查询对 Antigravity 与语言服务按完整路径匹配。同一路径在每轮出口检查最多计一次。路由缺失会清掉该路径的连续健康计数。连续两轮健康后，仅移除匹配规则组、显示名及 Program 路径的目标出口熔断规则。
- 修前离线回归退出码为 1，复现同名第二路径丢失、出口查询未按路径区分、重复配置首轮提前解封。修后 6 个脚本语法检查、13 项离线回归、2 项 WPF 按钮测试均通过。补测覆盖两个同名路径、路径大小写不同的重复配置、路由缺失导致计数重置，以及另一受管路径和无关规则保留。防火墙及 Clash API 测试使用替身。
- 修订版增量包为 C:\Users\Administrator.DESKTOP-1URK52R\Documents\Codex\2026-11-30\agentegrguard-predeployment\outputs\AgentEgressGuard-path-isolated-revised.zip 。SHA-256 为 9D15DA2BFB6FB2FE9395ABA2B9104625DFB857BFAB70FB248C1EFC495CB166F5 。核对压缩包仍含原有 6 个脚本，解压后逐件与测试副本对比哈希一致。
- DNS 仍未验证，IPv6 仍未测试。本轮未运行 Mihomo 配置校验或实机流量验收。第七节记录的原 Clash 配置已恢复，修订版尚未部署。本轮未启动或重启实机守护，未操作 Clash、防火墙、网络或虚拟机。


## 九、隔离生成与 Mihomo 配置校验（2026-11-30）

- 基线为本机 Clash Verge 的 %APPDATA% 数据目录下 clash-verge.yaml，以及 %LOCALAPPDATA%\AgentEgressGuard\apps.json 的只读副本。保留基线中已启用的 Antigravity 完整路径，另在隔离目录构造一个同名 Antigravity.exe 测试路径。只在副本中明确指定第一条走「Gemini 专用出口」，第二条走「OpenAI 专用出口」。出口组成员取自基线 YAML 中已定义的节点，未查询实时节点状态。
- 从第八节修订版 ZIP 提取实际 Patch-File 渲染逻辑生成配置，未运行脚本入口、实时 Clash IPC 或重载。核对两条 PROCESS-PATH 规则各出现一次，各自指向上述预期组，且不存在 Antigravity 的 PROCESS-NAME 回退规则。
- 用已安装的 verge-mihomo.exe 副本和复制的本地 Geo 数据运行 -t，使用独立 -d 数据目录及 -f 指定生成的 YAML。退出码为 0，日志确认配置测试成功。该结果覆盖配置加载及两条规则的静态归属，未测试节点在线、代理连接或实际路由。
- DNS 未验证，IPv6 未测试。原 Clash 配置已在第七节所述测试后恢复。修订版尚未部署。本轮未启动服务或操作实机守护、Clash 配置、防火墙、网络或虚拟机。交接不附带原始 YAML 或日志。


## 十、增量覆盖、文件回滚与现场验收判据（2026-11-30）

- **离线覆盖与回滚通过。** 从源项目复制 48 个顶层文件作为隔离基线。核对第八节 ZIP 的 SHA-256 及 6 个归档条目后，在副本中覆盖 5 个文件、新增 1 个文件。逐项核对覆盖后的文件与归档内容哈希相同，其他基线文件保持原哈希。回滚时恢复 5 个文件并移除本次新增文件。回滚后的 48 个文件名和 SHA-256 全部匹配基线。演练范围为脚本包文件，配置重载和防火墙规则还原留待现场验收。
- **独立证据复核。** 从 ZIP 解压的修订版再次通过 13 项离线回归及 2 项 WPF 按钮测试，并复核第九节独立目录的 Mihomo 校验成功日志。防火墙和 Clash API 回归使用替身。第七节的实测流量和防火墙记录来自当时的 Antigravity 副本，不能替代修订版现场验收。

### 实机验收步骤和通过判据（待授权）

1. **建立基线。** 备份当前脚本、apps.json、Clash 实际生效配置及对应订阅文件并记录哈希。记录防火墙规则 ID、分组、Program、方向、协议和动作。选定两个同名不同路径的受管测试进程、一个未纳管对照以及明确可识别的出口。记录当前出口选择和运行模式。
2. **正常、故障、恢复。** 正常阶段逐个核对进程路径、命中规则和实际出口。只令一个受管测试出口故障，并用同一进程触发新 TCP 与 UDP/443 请求。通过条件是故障请求按策略拒绝或被阻断，物理网卡上没有该批请求绕过预期出口的直接连接，另一受管路径及未纳管对照仍正常。恢复后第一轮健康保持熔断，第二轮连续健康才解除目标路径的出口熔断。按规则 ID 和 Program 确认其它路径与基线规则未被删除。用进程事件、Clash 日志和两侧抓包关联到实际请求。
3. **DNS 归属。** 让目标进程和对照分别查询不同的专用测试域名，每轮使用未缓存的唯一查询标签。用 Windows DNS 客户端事件、应用或解析器日志、TUN 与物理网卡抓包对齐查询名和时间。由系统服务代发时仍需通过查询名关联到原请求。正常阶段须观察到目标查询走预期解析通道。故障阶段须观察到目标查询被阻断或仍走允许的解析通道，物理网卡上没有可归属的明文或未经批准的直连 DNS，包含应用自带 DoH 或 DoT。无查询样本、抓包不全或无法归属，记录为未验证。
4. **IPv6。** 先用对照确认存在可用 IPv6 路由、可达的 IPv6 测试端点及可观测的物理网卡抓包。再用受管进程触发可确认的 IPv6 TCP 与 UDP 请求，排除 IPv4 回退造成的假通过。正常阶段确认预期路由或按策略阻断。故障阶段确认受管请求不经物理网卡直连，同时对照继续可达。没有 IPv6 路由、没有实际 IPv6 请求或无法关联抓包，记录为未测试。
5. **回滚。** 若验收失败，先关闭受管测试进程并停止候选守护。按基线清单恢复脚本与对应配置，核对文件哈希并确认 Clash 实际加载原配置。按规则 ID 与 Program 清理本次新增规则、恢复本次替换的规则。核对旧守护、未纳管对照和出口状态后再恢复应用。GUI 清理按钮会跨多个规则组删除，不能用于精确回滚。

**部署结论。** 当前增量包通过离线交付、文件回滚演练及独立 Mihomo 配置校验，可以进入获授权的现场验收。现场验收完成前暂缓正式部署。DNS 未验证，IPv6 未测试。原 Clash 配置已在第七节的测试后恢复，修订版尚未部署。本轮未操作实机守护、Clash、防火墙、网络或虚拟机。


## 十一、纯 IPv4 验收结论（2026-12-01）

- **IPv6 UDP 不适用。** 用户确认按纯 IPv4 环境验收。只读核对确认 Clash 运行时为 rule、ipv6=false、TUN=true。有线网卡 IPv6 绑定关闭，系统无公网 IPv6 地址和 IPv6 默认路由。WLAN 未连接且仍启用 IPv6 绑定。未来接入 WLAN 或恢复 IPv6 时重新核对，若恢复 IPv6 出站则重新纳入 IPv6 UDP 验收。
- **IPv4 正常阶段通过，故障阶段整体验收未通过。** 双端抓包时，隔离 Antigravity 主程序和语言服务经 US-VPS-Direct 建立 9 条命中完整路径规则的连接，无节点超时。另一轮 3 条可关联 TCP 流均出现在来宾 TUN，来宾网卡未见同源端口出站。第七节记录过旧副本的 IPv4 TCP 和 UDP/443 拒绝及抓包结果。修订版仍缺同一次真实 Antigravity 故障与恢复中的 IPv4 TCP、UDP/443、对照进程及宿主物理网卡绕行证据。
- **DNS 已定位到宿主 TUN，纯 IPv4 最终验收待补。** 来宾网卡观察到 Antigravity 同名明文 DNS 到 Hyper-V 网关，双端抓包未见同名明文从宿主物理网卡出站。随后用 4 个唯一标签查证 SharedAccess 经 Dnscache 将请求交给宿主 Mihomo TUN DNS，4 个请求均成功，未见带标签的宿主物理网卡包。该次成功响应使用的是关闭 IPv6 前的本地 IPv6 TUN DNS 地址，并返回 Fake-IP。切到纯 IPv4 后，须重新核对实际 Antigravity DNS 的正常和故障阶段、Mihomo 所用上游及物理网卡绕行。已有证据不能证明最终上游全程加密。
- **熔断恢复分项通过，真实应用联动待补。** 对独立 Mihomo 的真实出口制造故障时，候选逻辑自动检测并为 Antigravity 主程序和语言服务路径创建真实防火墙规则。连续第一轮健康保留两条规则，第二轮健康解除，临时规则已清理。该轮未启动 Antigravity。另一次同名 curl 副本对照证实了实际阻断与恢复。仍须在同一轮运行真实 Antigravity，观察故障、规则创建、实际阻断、连续两轮解封、连接恢复和对照路径保持可用。
- **正式部署暂缓。** IPv6 UDP 已移出当前验收范围。部署仍取决于纯 IPv4 模式下的 DNS 和真实应用故障联动证据。只读核对及本次交接更新未改运行配置、未启动现有守护、未部署。


## 十二、纯 IPv4 联动验收进行中（2026-12-01）

宿主已确认没有 IPv6 默认路由。通过 PowerShell Direct 向隔离来宾下发同轮真实节点故障、Antigravity 副本、对照和双端抓包脚本。宿主抓包达到等待上限后已停止，来宾会话仍未返回结果，因此本轮未形成验收通过证据。已排队核对来宾临时规则，并打开第二个来宾认证窗口用于排查和清理。来宾当前保持运行，清理状态待核对。生产配置未改，现有守护未启动，未部署。


## 十三、纯 IPv4 联动补测与清理（2026-12-01）

补测使用来宾独立 Mihomo、真实 Antigravity 副本、实际节点和宿主及来宾同步捕获。宿主窗口内未收到来宾结构化结果。恢复会话复查发现仅留下正常阶段的应用配置资料；本轮 Mihomo 日志无副本完整路径命中，未获得故障、TCP/UDP 443 阻断、对照路径或两轮解封的同轮证据。来宾 DNS 日志有一条 Google DoH 响应，但未关联到 Antigravity 进程，不能作为当前纯 IPv4 的应用 DNS 或物理网卡绕行验收结论。后续的独立来宾节点探测命令被执行策略拦截，未执行。已确认来宾测试规则、测试进程均为零，来宾及宿主抓包均结束，实验机已关机，宿主无本轮临时规则。正式部署暂缓。生产配置未改，现有守护未启动，未部署。


## 十四、Antigravity 正常联网复现与联动重试（2026-12-01）

成功轮与失败轮均有独立 TUN 启动和 8 条完整路径相关规则，两个进程各有一条到 US-VPS-Direct 的出口规则。早先联动脚本只观察应用启动约 4.5 秒。延长纯 IPv4 来宾基线观察后，语言服务和主程序分别在启动后 8.47 秒及 9.49 秒首次成功命中该出口。共观察到 8 条路径命中，5 条连接成功、3 条节点连接超时。该基线结束后，测试进程归零。联动脚本已延长观察，并要求两个进程各有成功连接才注入故障。双端重试的宿主抓包已停止并完成转换，来宾未在同步窗口内返回整轮结果。已排队核对来宾阶段与临时规则并打开恢复认证窗口。联动结论、重试的来宾清理状态仍待确认，暂缓正式部署。生产配置未改，现有守护未启动，未部署。


## 十五、纯 IPv4 同轮熔断分段结果（2026-12-01）

独立来宾会话先核实前轮临时规则、进程均为零，抓包已停止。将阶段结果单独持久化后，来宾可正常返回状态。首个分段轮停在对照 HTTPS 基线，curl 返回 35，未注入故障。原长命令无返回的根因仍未确定，不能将其全部归因于对照失败。

改用非受管来宾进程对节点端口的 TCP 握手作对照，目标和对照基线均通过，Antigravity 主程序与语言服务均先走 US-VPS-Direct。只针对来宾测试 Mihomo 的实际节点端口制造故障后，候选版检测到故障并创建两条匹配副本完整路径的规则。故障和恢复阶段的对照 TCP 都失败。撤销故障后，两轮检查未获得目标路径健康计数达标和自动解除的证据，两条临时规则由清理步骤移除，来宾核对为零。对照与节点恢复均列为未通过。

宿主和来宾同时抓包，宿主已完成转换。来宾应用流量关联分析在等待窗口内未返回，因此 TCP/UDP 443 的阻断抓包、物理网卡绕行和应用实际 DNS 上游仍未验证。IPv6 UDP 仍不适用。双端测试停止，实验机已关机，生产配置未改，现有守护未启动，未部署。正式部署暂缓。


## 十六、对照路径根因与离线抓包复核（2026-12-01）

在实验机保持关机的情况下只读挂载来宾 VHDX，提取第十五节同轮的 ETL、阶段状态、进程 ID 与日志，随后卸载。对照探测与故障注入共用 US-VPS-Direct 的 IPv4 地址和 TCP 2053。故障及恢复探测的 SYN 序列号 2576157455 与 3631291038 从来宾以太网发出，在宿主虚拟交换路径和 Mihomo TUN 组件 253 均可追踪到，宿主物理网卡组件 144 未见这两个序列。证据表明对照依赖宿主 TUN 和同一节点，不能当独立通路。已发出的 SYN 也不支持误套用来宾目标程序规则是该失败的直接原因。上游未回应的更细原因未定位。

同轮日志新增核对结果：正常阶段有 5 条 TCP/443 连接走预期节点，另有同一 UDP/443 流的 5 次 REJECT。故障时间窗内有 12 条归属到副本的 TCP/443 拨号错误。仍缺熔断规则生效后 UDP/443 请求实际尝试并被阻断的独立证据。DNS 有 118 次副本查询事件、8 个不同查询名，其中 6 个在来宾网卡出现明文，也有 6 个查询名匹配来宾 Mihomo 的 Cloudflare 或 Google DoH 应答日志。宿主物理网卡未见匹配名称的明文 DNS。以上仅覆盖该次样本，不能判定所有应用流量均无绕行。

隔离测试脚本现在拒绝与被测节点共用 IPv4 地址的对照，要求预先验证独立 TCP 端点，并最多进行六次健康检查，只在两个真实连续健康轮次成立时确认自动解除。修订版归档哈希一致，6 个归档脚本和 3 个测试脚本语法通过，13 项离线回归和 2 项 WPF 按钮测试通过。当前没有有效的来宾认证会话，且 Windows Sandbox 功能未启用。本轮未执行改法后的实机验收，也未启用宿主功能。实验机保持关机，VHDX 已卸载，宿主抓包已停止，持久与生效规则库均无本实验临时规则。IPv6 UDP 仍不适用。正式部署暂缓。生产配置未改，现有守护未启动，未部署。

脱敏证据：AgentEgressGuard-ipv4-control-root-cause.json。


## 十七、独立端点与 WFP 纯 IPv4 联动重测（2026-12-01）

来宾预先确认 223.6.6.6:443 可达，对照使用非受管进程，地址与故障节点不同。第一轮对照在三个阶段均成功，确认了真实节点故障检测和两个副本路径的定向规则，并记录 22 条 WFP TCP/443 阻断。随后发现测试脚本读到了健康状态字典的字段数，错误结束了恢复检查。已修正为读取每条路径实际的 count，再重跑。

修正后基线节点、主程序和语言服务均通过，故障检测和两条定向规则通过。WFP 5157 记录 22 条 TCP/443 阻断，没有 UDP/443 阻断样本。第五轮首次健康时两个计数为 1、两条规则仍在。第六轮健康失败，计数归零并保留两条规则。未出现两个连续健康轮次，未观察到自动解封。对照在基线成功，在故障与恢复阶段失败。抓包显示三个对照 SYN 序列，宿主 TUN 组件 253 匹配六条记录，物理网卡组件 144 无匹配。不同目的地仍共用宿主 TUN，不足以证明独立上联。

两侧抓包均已停止，宿主捕获 116349 条包记录。由于 WFP 阻断项没有可用于关联的公网目的地址且未捕获故障期 UDP 样本，不能据零匹配判定物理网卡无绕行。后续部署验收仍需可持续的独立对照、实际故障期 UDP/443 阻断样本、连续两轮健康自动解封及完整的物理网卡关联证据。IPv6 UDP 仍不适用。宿主和来宾测试规则均为零，来宾无测试进程，WFP 审计恢复原值 0，实验机关机，VHDX 已卸载。正式部署暂缓。生产配置未改，现有守护未启动，未部署。

脱敏证据：AgentEgressGuard-ipv4-independent-control-retest.json。


## 十八、来宾独立回环对照与自动解封实测（2026-12-01）

未改宿主网络。宿主 Default Switch 网关上的短时 TCP 对照监听无法从来宾建立连接，已关闭且未放宽防火墙。改用来宾 127.0.0.1 本机监听和非受管 TCP 进程。该对照不经过宿主 TUN，在正常、故障及恢复阶段均通过。它只验证来宾本地非目标流量未被规则阻断，公网独立对照仍待验收。

US-VPS-Direct 在一轮中通过三次连续 HTTPS 与 DoH 基线。Antigravity 主程序和语言服务均命中预期出口。真实节点故障触发两条定向规则，WFP 5157 记录 18 条目标 TCP/443 阻断。撤销故障后，第一轮健康计数为 1/1，两个原规则保留。第二轮计数为 2/2，两条规则自动解除，之后记录到 7 条应用连接经预期节点恢复。此轮自动解封通过。

成功轮未出现故障期 UDP/443 阻断事件。之后准备让隔离 Antigravity 测试扩展发出标记 UDP 探针，但两轮 US-VPS-Direct 健康预检分别为 2/3、1/5，US-CDN-Backup 为 0/5，均未达到三次连续健康。补测未注入故障，也未启动 UDP 探针。已抓取宿主和来宾数据，宿主有 193883 条包记录，WFP 阻断没有可关联的公网目的地址，无法据零匹配判定物理网卡无绕行。公网独立对照、故障期 UDP/443 与物理绕行仍待验收，IPv6 UDP 不适用。

宿主和来宾抓包均已停止，测试规则及来宾测试进程归零，WFP 审计恢复原值，宿主对照监听关闭，实验机关机且 VHDX 已卸载。生产配置未改，现有守护未启动，未部署。正式部署暂缓。

脱敏证据：AgentEgressGuard-ipv4-loopback-recovery.json。


## 十九、纯 IPv4 单批次在公网对照预检停止（2026-12-01）

来宾认证成功。用于发起带唯一标记的公网对照请求并同步抓取来宾网卡与宿主物理网卡的命令，在执行前被执行策略拦截。公网对照未运行，无法确认该通路满足物理网卡关联的前提。按单批次停止标准，未继续做两个节点的健康预检，也未注入故障。既有 IPv4 联网、定向 TCP 熔断与两轮自动解封分项结论仍有效。故障期 UDP/443 阻断和宿主物理直出仍缺证据，IPv6 UDP 不适用。暂不可部署。

来宾临时规则、测试进程均为零，双端抓包均未运行，宿主持久和生效规则库无本实验临时规则，实验机关机。未改生产配置、启动现有守护或部署。脱敏证据文件为 AgentEgressGuard-ipv4-batch-preflight-blocked.json，SHA-256 为 1F487EEF72BF8F3548D16594A8A4880D70A678E29C483A3E8DEDF915CFFC4A91 。


## 二十、VPS 对照公网源地址预检（2026-12-01）

VPS 的只读系统查询确认公网地址 142.11.223.79，28443/tcp 无监听，UFW 启用且默认拒绝入站。尝试放行前，从隔离来宾对现有 TCP/22 做单次无认证握手并同步抓包。来宾握手成功，源端口 49685、SYN 序列 3649011217 可在宿主虚拟交换路径和宿主 Mihomo TUN 组件 253 对应。在宿主物理网卡组件 144 上没有该序列，也未看到与 142.11.223.79:22 往返的包。该样本没有证明物理直出的公网源 IPv4，未给 VPS 增加 /32 放行，未启动 28443/tcp 监听，未改云安全组。TCP/22 结果只说明本次连接经宿主 TUN，不外推到所有端口。

已复查来宾无测试规则或进程、抓包停止，实验机已关机，宿主无本批临时规则且抓包已停止。故障期 UDP/443 与物理网卡无绕行仍未验证，暂不可部署。脱敏证据：AgentEgressGuard-vps-source-preflight.json。生产配置未改，现有守护未启动，未部署。


## 二十一、宿主临时 /32 物理出站预检与回滚（2026-12-01）

按授权，仅临时在 ActiveStore 为 142.11.223.79/32 指向以太网网关 192.168.1.1，设置 70 秒有效期，预检结束即移除。来宾对 VPS 的 TCP/22 测试中，宿主物理网卡看到了同一序列的三个出站 SYN，未捕获来自 VPS 的 SYN-ACK 或 RST，来宾未建立 TCP 连接。物理出站已证实，公网源 IPv4 未能通过 VPS 记录核实。未开启 28443/tcp，未改 VPS 防火墙、云安全组或 Clash 配置。不能根据该样本确定回包缺失原因。

已核对 ActiveStore 和 PersistentStore 均无该 /32，Windows 到 VPS 恢复选择 Mihomo 128.0.0.0/1。来宾无测试进程或临时规则，双端抓包停止，实验机已关机。故障期 UDP/443 和物理绕行仍未验收，暂不可部署。未启动现有守护，未部署。脱敏证据 AgentEgressGuard-vps-direct-route-preflight.json，SHA-256 为 E2AACF6D0E49590984FF690CFC32534820ECD6A644F689638F56489EF0D1D1DA 。


## 二十二、VPS 公网源 /32 同步核实（2026-12-01）

VPS 在 02:41:13 UTC 附近的 SSH 服务旧日志无条目。随后使用限定接口的同步抓包。来宾单次 TCP/22 探测、宿主物理网卡和 VPS eth0 都记录到 SYN 序列号 1963415341。VPS 看到的源 IPv4 为 120.229.133.62，源端口为 14327。该验证轮 TCP 握手成功，宿主临时 /32 已撤销。证据 AgentEgressGuard-vps-verified-source.json。

已为此前授权的 120.229.133.62/32 到 142.11.223.79 的 28443/tcp 准备限时监听和退出清理。认证完成前尚未放行或启动监听。云安全组、Clash、生产配置未改，现有守护未启动，未部署。故障期 UDP/443 和物理网卡绕行仍待验收。


## 二十三、VPS 28443 对照回显未通过（2026-12-01）

VPS 按授权添加单条 UFW 规则，仅允许 120.229.133.62/32 到 142.11.223.79:28443/tcp，在该 IPv4 上启动最多 260 秒的监听。临时宿主 /32 生效时，宿主物理网卡和 VPS 都看到同一标记，VPS 接收记录源地址与放行范围一致。来宾等待回显超时，未通过双向对照，未注入节点故障，也未判定 UDP/443 或绕行结果。仅撤销本轮宿主 /32，停止宿主及来宾抓包，确认来宾无测试进程和规则并关机。

VPS SSH 在返回 UFW 删除确认之前断开。监听设有超时和退出清理，但 VPS 残留须另行核实。恢复认证窗口只检查监听和本轮带 AEG-IPv4-acceptance 标记的精确规则，若该规则仍在则清除。证据 AgentEgressGuard-vps-28443-control.json。云安全组、Clash 和其他生产配置未改，现有守护未启动，未部署。


## 二十四、VPS 28443 清理复查通过（2026-12-01）

认证后的 VPS 清理核对退出码为 0。UFW 中本次带 AEG-IPv4-acceptance 标记的 28443/tcp 规则已不存在，ss 确认 28443/tcp 无监听。此次复查无残留需要删除。宿主 ActiveStore 无 142.11.223.79/32 临时路由，实验机保持关机。本轮未重跑验收，未改 Clash、云安全组或其他生产配置，未启动守护，未部署。故障期 UDP/443 和物理网卡绕行仍待验收。脱敏证据 AgentEgressGuard-vps-28443-control.json，SHA-256 为 8832D8B2C8D4D0EAC17AD056F732EEDFB7E7BCE2F3BEE1D6FA467B4DBA3FD4F5 。


## 二十五、纯 IPv4 单批次验收与自动清理（2026-12-01）

VPS 按此前授权仅允许 120.229.133.62/32 到 142.11.223.79:28443/tcp，限时监听就绪。隔离来宾的公网对照未建立有效回显。US-VPS-Direct 的五次真实 HTTPS 与 DoH 联合探测结果依次为通过、通过、失败、通过、通过，未达到连续三次健康。按门槛停止，未注入故障。故障期 UDP/443 拦截和目标流量的物理网卡绕行仍未验证。继续沿用其他已通过分项，IPv6 UDP 不适用，暂不可部署。

停止标记由 VPS 从授权的 /32 收到。VPS 日志确认删除临时 UFW 规则，监听命令退出码为 0。宿主 ActiveStore 和 PersistentStore 均无临时 /32，双端抓包已停止。来宾审计设置恢复、测试规则和进程均为零，实验机已关机。云安全组、Clash 和其他生产配置未改，现有守护未启动，未部署。脱敏证据 AgentEgressGuard-ipv4-final-batch-blocked.json，SHA-256 为 6A4E2EB23A449B057B917F4F876BD3A8C1AD0116F48BA9371F846588009A8998 。


## 二十六、回显与第三次健康探测离线排查（2026-12-01）

按要求未重跑实机。此前回显失败一轮中，宿主物理网卡记录了 TCP 握手和请求载荷，VPS 日志记录了同一标记，但宿主物理网卡上没有该连接的 VPS 回显载荷。旧 VPS 应用日志只记录接收，无法区分服务器发送失败和回包途中丢失。另一轮控制样本未建立到生成标记的阶段，应与该回显超时区分。

只读提取来宾阶段报告，确认第三次为 US-VPS-Direct 的 DoH 阶段失败，前面的 HTTPS 阶段已通过。旧适配器未保留 HTTP 状态、响应错误或传输错误细节，无法进一步判定。隔离测试脚本已补充 HTTP 错误体和网络异常分类，以及 TCP 对照的连接、发送、读取分段记录。另准备了可记录 VPS 发送成功或 socket 错误的监听脚本。回环验证通过，生产候选包未修改。

实验机仍关机，VHDX 已卸载，无宿主临时 /32。未重启 VPS 监听或放行，未改宿主网络、Clash、云安全组及生产配置，未启动守护或部署。下一次外部诊断仍需用户先确认临时宿主路由。本轮未验证故障期 UDP/443 或绕行。脱敏证据 AgentEgressGuard-vps-doh-offline-diagnosis.json。


## 二十七、VPS 28443 直连分段抓包与回滚（2026-12-01）

仅在授权范围内临时添加宿主 ActiveStore 142.11.223.79/32，并仅允许 120.229.133.62/32 访问 VPS 28443/tcp。宿主物理网卡与 VPS eth0 抓包对上 SYN 序列 22723052 和 VPS SYN-ACK 序列 1942909809。宿主物理网卡随后看到客户端 ACK 和 20 字节带标记载荷，多次重传。VPS 留存抓包只有该连接的 SYN 与 SYN-ACK，无对应数据。来宾读取回显超时，VPS SSH 抓包输出提前中断。证据符合物理网卡之后的传输丢失，不能唯一归因于具体运营商或设备。

本轮 US-VPS-Direct 连续三次 HTTPS 和 DoH 检查通过，共六个 HTTP 200。上次第三次 DoH 失败未重现，不能补判历史错误的底层原因。公网对照未通过，未注入故障，故障期 UDP/443 和物理绕行仍未验证，暂缓部署。

宿主 /32 已撤销，双端抓包已停止，实验机关机，来宾测试规则和进程均为零。按用户授权使用本机凭据完成独立 VPS 复查，确认 28443 无监听、本次 UFW 规则和 VPS 测试抓包进程均不存在。未改 3X-UI、sub-server、Clash、云安全组或其他生产配置，未启动现有守护，未部署。证据 AgentEgressGuard-vps-28443-segment-diagnosis.json，SHA-256 为 23FBCECCF17BFA5B6DE3E79922AE8592DF9F36E945520741812ABBFA02D6AEEC 。

## 二十八、独立公网对照复核与停止决定（2026-12-01）

沿用完整路径识别、13 项离线回归、TCP 定向熔断、两次连续健康后自动解封和文件回滚的通过结果。回环取证记录到 18 条 TCP/443 阻断，第 1 次健康检查保留 2 条规则，第 2 次移除全部规则。当前纯 IPv4 环境不适用 IPv6 UDP。

复核现有三个对照。来宾回环不经过宿主物理网卡。223.6.6.6 的既有同样本 SYN 只在宿主 TUN 上匹配。142.11.223.79:28443 的上次回显超时，VPS 留存抓包缺失对应载荷且采集提前结束。宿主当前对两个公网地址均选用 Mihomo 的 128.0.0.0/1 路由。现有材料没有已证实可双向验证、可抓包且独立于节点故障的公网对照，因此停在单批次预检，未复跑 28443，未注入故障。上次三轮 HTTPS 与 DoH 均通过。故障期真实目标 UDP/443 的 WFP 阻断与同样本宿主物理网卡直出仍未验证，暂缓部署。

本次只读核对实验机关机、宿主 pktmon 未运行、VPS 临时 /32 在宿主 ActiveStore 与 PersistentStore 均无残留。VPS 监听、UFW 测试规则及抓包进程的清理沿用第 27 节独立复查记录。未改宿主路由或生产配置，未启动现有守护。证据位于 2026-11-30 隔离工作区 outputs 的 AgentEgressGuard-vps-28443-segment-diagnosis.json 和 AgentEgressGuard-ipv4-loopback-recovery.json。

## 二十九、独立 UDP 公网对照通过，应用样本缺失（2026-12-01）

经授权在腾讯云 124.222.121.238 临时用 UFW 放行 120.229.133.62/32 到 UDP/443。隔离来宾在正常、故障、恢复三阶段均收到公网回显。云端 eth0 共抓到三组去回包。宿主抓包含对照标记，故障期对照可匹配物理以太网去回路径。宿主路由未改。

真实应用正常联网后注入隔离故障。完整路径定向规则与连续两次健康后自动解封通过。故障期 WFP 记录 20 条 TCP/443 阻断、0 条 UDP/443 阻断。隔离扩展未留下 UDP 请求日志，宿主抓包无应用标记，无法确认扩展是否执行发送。真实应用 UDP/443 阻断与对应流量的物理网卡直出均未验收，暂缓部署。下一步先在正常状态验证隔离扩展确实发包，并能取到进程完整路径、PID 和唯一标记。

临时 UFW 规则、UDP 监听、抓包均已清理，来宾规则与测试进程均为零，实验机关机，Nginx 仍运行。腾讯云控制台规则待用户撤回。未改生产配置，未部署。脱敏证据位于 ipv4-followup 工作区 outputs/AgentEgressGuard-final-udp-evidence.json。

## 三十、正常态真实应用 UDP/443 发包验证（2026-12-01）

故障轮扩展目录和清单已生成，但未见扩展加载、扩展宿主日志或发送记录。隔离副本为 Electron 应用，打包入口 dist/main.js，包内未找到 extensionDevelopmentPath。正常态验证改用只绑定来宾回环的 Electron 调试入口，从真实 Antigravity.exe 主进程主动发送带标记 UDP。隔离应用完整路径 C:\AEG-Lab\Antigravity\Antigravity.exe，PID 760，系统 UDP socket 归属同一 PID，本地端口 60025。来宾网卡抓到去往 124.222.121.238:443 的包，PCAPNG 复核命中 AEG-NORMAL-UDP-277c658e。证据为 ipv4-followup 工作区 outputs/Antigravity-normal-udp-process.json 和 outputs/Antigravity-normal-udp.pcapng。

本轮未注入故障，未改宿主路由、云防火墙或生产配置，未部署。应用进程、调试监听和来宾抓包已停止，实验机关机、磁盘只读取证后已卸载。

## 三十一、同批次真实应用 UDP 阻断与物理网卡验证（2026-12-01）

正常态 Antigravity PID 5324 从源端口 57650 向 124.222.121.238:443 发送 AEG-NORMAL-590ca1，宿主物理以太网见出站，云端抓到去回包，应用收到回显。故障态同完整路径 C:\AEG-Lab\Antigravity\Antigravity.exe 的 PID 6408 从 61341 发起 AEG-FAULT-590ca1。12:35:38.1384263 +08:00 的 WFP 5157 记录匹配应用设备路径、PID、UDP、源端口和公网目的地址，事件筛选为目的端口 443。宿主和云端均未出现故障标记。独立对照在正常、故障、恢复三阶段均通过。故障样本的 UDP/443 阻断与未见物理直出通过。

本轮自动解封未通过。第 1 次节点探测健康，后续 5 次 HTTPS 或 DoH 探测 HTTP 504 超时，连续健康门槛未满足，2 条规则保持到测试清理。沿用此前自动解封通过记录，同时保留本轮复验未通过的结论，暂缓部署。

临时 UFW 规则、UDP 监听、抓包已清理。来宾规则、进程、调试监听均为零，审计恢复并关机。Nginx 仍运行，未改宿主路由或生产配置，未部署。云控制台规则待撤回。证据位于 ipv4-followup 的 outputs/Antigravity-final-udp-evidence.json 与 outputs/Antigravity-final-udp-host.pcapng。

## 三十二、自动解封专项复验通过（2026-12-01）

上一轮第一组 HTTPS 和 DoH 分别耗时 3679 和 3190 ms，随后五次 504 都由来宾 Mihomo 控制器在 5000–5006 ms 返回，对应配置的 5000 ms 节点探测时限。其中四次超时为 HTTPS，一次为 HTTPS 通过后的 DoH。记录未区分代理连接、TLS 和探测上游响应等底层阶段。失败探测重置两个应用的连续健康计数，因而保留规则。

本轮只在同一隔离来宾复验恢复状态机，保留原 5 秒探测期限。并未复现 504，未启用较长探测窗口，未修改 Guard.Core.ps1。第 1 次健康检查后两条规则保留，计数 1/1。第 2 次健康检查后规则自动归零，计数 2/2。两轮 HTTPS 和 DoH 约 3.2–3.3 秒。来宾审计已恢复，规则、进程和抓包均清理，实验机关机。未重测 UDP，未改宿主路由、腾讯云规则或生产配置，未部署。证据见 ipv4-followup 的 outputs/AgentEgressGuard-auto-recovery-retest.json。

## 三十三、生产切换、AliDNS 加密启动与最终交接（2026-12-02）

### 当前生产状态

- 修订版脚本已保留。生产设置为 `clashGuard=true`。Clash Mihomo PID 为 `15076`，AliDNS 切换通过热重载完成，未重启该进程。两份生产 DNS 文件 SHA-256 仍与验收后的候选一致。
- 2026-12-02 00:47:50 +08:00 收尾只读核对时，Windows ActiveStore 有 9 条 AgentEgressGuard 规则，熔断规则为 0。未查到运行中的 Guard Watch 进程，`watch.pid` 指向已不存在的旧进程，`state.json` 最新写入为 2026-12-01 13:24:04（台北时间）。因此当前仅能确认设置和已有规则仍在，持续健康检查及自动解封目前没有运行证据。本次收尾未启动 Watch、修改配置或撤销规则。
- 生产 DNS 切换前曾验证 Watch 对 `language_server.exe` 的定向熔断规则：第 1 次健康保留，第 2 次连续健康自动移除。该验收是历史结果。UDP/443 的真实应用 WFP 阻断和同样本物理网卡未见直出已在隔离环境确认，最终 DNS 切换未重复这两项测试。

### 生产 DNS 变更及验收

持久化文件 `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\dns_config.yaml` 第 26、27 行，以及实际生效的 `clash-verge.yaml` 第 35、36 行，仅替换 `default-nameserver` 下两条启动解析器。

- `223.5.5.5` 改为 `https://223.5.5.5/dns-query`。
- `119.29.29.29` 改为 `https://223.6.6.6/dns-query`。

生产首轮与 232 秒缓存到期后的 Antigravity 标记分别为 `aeg-33cd974b30f14a28.example.com`（PID 22908）和 `aeg-6da04ccc76eb4fa9.example.com`（PID 25252）。两轮均由 Windows DNS 事件匹配完整路径和 PID，Mihomo 从 `223.6.6.6` 收到启动解析 DoH 响应，两个标记均由 Cloudflare DoH 实际响应。物理网卡采集 64,636 帧，没有观察到 TCP/UDP 53 端口报文，抓包工具未报告丢包。临时实例、监听和采集均已退出。生产这轮观察到的启动响应来自 `223.6.6.6`，没有独立验证生产双地址故障切换。

证据文件：

- `C:\Users\Administrator.DESKTOP-1URK52R\Documents\Codex\2026-12-01\agentegrguard-ipv4-followup\outputs\Mihomo-production-AliDNS-cutover.json`，最终生产 DNS 首轮和缓存到期复验。
- `C:\Users\Administrator.DESKTOP-1URK52R\Documents\Codex\2026-12-01\agentegrguard-ipv4-followup\outputs\Mihomo-AliDNS-backup-only-DoH.json`，来宾仅使用备用启动解析器的复验。
- `C:\Users\Administrator.DESKTOP-1URK52R\Documents\Codex\2026-12-01\agentegrguard-ipv4-followup\outputs\AgentEgressGuard-production-validation-rollback.json`，此前生产自动解封两轮证据及当次回滚。
- `C:\Users\Administrator.DESKTOP-1URK52R\Documents\Codex\2026-12-01\agentegrguard-ipv4-followup\outputs\Antigravity-final-udp-evidence.json`，隔离真实应用 UDP/443 阻断及物理网卡证据。

### 回滚

仅撤回本次 DNS 改动时，从 `C:\Users\Administrator.DESKTOP-1URK52R\Documents\Codex\2026-12-01\agentegrguard-ipv4-followup\work\production-alidns-cutover` 恢复 `baseline-dns_config.yaml` 和 `baseline-clash-verge.yaml` 到生产原路径。用同目录 `manifest.json` 的 `before` 哈希逐件核对。按当前 Clash 入口重载原 `clash-verge.yaml`，确认两条原启动解析器已实际生效，检查 Clash 模式、TUN、运行规则、应用联网和防火墙基线。回滚前若文件有后续合法改动，先比对差异，避免覆盖后续变更。

若要撤回整套 Guard 修订版，按已批准的完整方案处理。初始备份及规则清单位于 `C:\Users\Administrator.DESKTOP-1URK52R\Documents\Codex\2026-12-01\agentegrguard-ipv4-followup\work\site-preflight-20261201-125356`。先确认现场 Watch 状态，再恢复原脚本、Guard 设置和对应的 Clash 生效配置及订阅，核对哈希并重载。按规则 ID、组名、显示名和 Program 精确恢复本次涉及的规则。完整回滚与仅 DNS 回滚使用各自的基线。

### 腾讯云临时对照规则

腾讯云主机 `124.222.121.238` 上来源为 `120.229.133.62/32` 的入站 `UDP/443` 云防火墙规则按用户要求保留，本次未登录控制台复核。它只在未来重新跑隔离 UDP/443 公网回显时有用，当前生产 DNS 和 Guard 运行不依赖它。云主机此前临时 UFW 规则和 UDP 监听已清理，若日后重测，应重新核实源 IP，按当次授权开启限时监听和对应 UFW 放行。


## 2026-12-02 晚间收尾：Watch、CDN 联网与自动解封

以下时间均为台北时间（UTC+8）。

- Watch 通过 `guard-cli.ps1 -Action Watch` 手动启动。22:23:34 的状态记录显示 PID 为 `15984`，状态持续更新。启动验收确认仅有一个 Watch。收尾时 Windows 防火墙实际生效的出口熔断规则为 0 条。GUI 的识别函数已支持命令行启动入口。
- 三款应用正常联网时，Mihomo 按进程完整路径归属采样。Antigravity 有 2 条双向连接，语言服务有 18 条，Ego 有 7 条，出口均为 `US-CDN-Backup`。Antigravity 和语言服务的 Clash 规则按完整路径匹配，Ego 按进程名匹配。
- 同次实测在活动的物理以太网上被动采集 42 秒，共 41,700 帧。未观察到 TCP/UDP 53 端口流量或 IPv6 帧，抓包工具报告丢包为 0。该窗口内 Watch 尚未运行，仅验证了正常联网表现。
- 本次启动 Watch 后，Google DoH 超时曾触发 6 条出口熔断规则。后续状态显示「健康检查 2/2 · 已自动解除出口熔断」，并通过防火墙实际规则核对归零。解封后，22:22:18 正常启动 Antigravity 捕捉到新连接，以 `ProcessPath` 命中规则，经 `US-CDN-Backup` 上传 2,340 字节、下载 8,618 字节。
- 审计日志位于 `%LOCALAPPDATA%\AgentEgressGuard\egress.jsonl`，也可在 GUI 的「审计日志」查看。实时状态文件为同目录的 `state.json`。本次启动的 Watch 已加载双 HTTPS 超时诊断。当 Google 和 Cloudflare 两处 HTTPS 探测都超时时，日志事件 `outlet-dual-timeout` 会记录两次探测各自的耗时、错误和探测前的出口状态。DoH 仍独立检查，单独的 DoH 超时不会生成该事件。

## Watch 登录自启与异常退出恢复

台北时间 2026-12-04 01:47:41 +08:00 收尾。Windows 计划任务「AgentEgressGuard Watch」已注册，登录触发器已启用。任务在当前用户的交互会话运行，异常退出后每 1 分钟重试，最多 999 次，并忽略重复启动。启动入口等待 Clash、受管分流及防火墙就绪，CLI、GUI 和计划任务共用单实例锁。

实际监控进程为 PID 61820，状态持续更新，熔断规则为 0 条。任务注册后另有 PID 62924 按调度模式等待接管。未通过主动停止 Watch 或重新登录测试恢复。

GUI 在「启动监视」旁提供「登录自启」开关，仅切换现有计划任务的登录触发器，保留异常退出重试设置。任务不存在或被禁用时，开关不可用。已离线核对开关和 XAML，收尾时未在生产环境切换。

---

## 三十四、2026-12-09 稳定版本基线（第 1–4 批完成与重启验收）

### 1. Git 基线与归档治理

- **仓库位置**：`C:\Users\Administrator.DESKTOP-1URK52R\Documents\deepseek-harness\default-workspace\AgentEgressGuard`（本地 `master` 分支，未配置远程仓库）。
- **基线提交**：
  - `47e53fb`：`chore: archive legacy scripts and initialize clean baseline`
  - `cb18eae`：`test: add Get-ScrollViewer stub to Test-Isolated.ps1`
  - `acb8b60`：`test: check selected DataGrid contrast and archive Test-RemovalButtons`
- **忽略边界（`.gitignore`）**：排除订阅与运行配置（`*.yaml`、`*.yml`、`profiles/`）、凭据与本地状态（`*.env`、`*.key`、`*.pem`、`*.pfx`、`*secret*`、`*token*`、`*credential*`、`apps.json`、`state.json`）、运行日志与锁（`*.log`、`*.jsonl`、`*.pid`、`*.tmp`、`.aeg-apply.lock`）、备份（`*.bak`、`*.bak-*`、`*.backup`、`*.ui-backup-*`、`*.tmp.backup`、`archive/backups/`）及 `.stitch/`。
- **归档目录**：`archive/legacy/`（`35` 个无调用旧脚本，含 `Test-RemovalButtons.ps1`；其中 `EgressHardening.ps1`、`EgressDaemon.ps1` 首行已加 `AEG-ARCHIVED-ABORT` 禁跑拦截）与 `archive/backups/`（`11` 个历史备份）。

### 2. 第 1–4 批核心改动摘要

- **第 1 批**：Store/MSIX 空路径与过期路径解析（`Resolve-CheckedAppPath`）、共享子进程状态细分（`覆盖待确认` / `异常`）、GUI 选中行前景色可读性、Hyper-V 同名网卡换 GUID 自动检测与重建。
- **第 2 批**：`Enable-KillSwitchTrip` 日志去重与 `-SkipPipeClose`、`Invoke-Pipe` 异步读写超时与 UTF-8 分块拼接、`Test-ClashOutlet` 双 DoH 探测（双失败才熔断，连续 2 次健康恢复）。
- **第 3 批**：助手升级四阶段迁移（`child-block` → Clash 与 `sUUDHodyOelH.js` 单源同步校验 → `child-nic` → 确认旧路径脱离运行 `/rules` 与 `aegRules` 后回收旧防火墙规则）、保留同名应用手工 `DIRECT` 首条匹配、区分直接节点（如 `Claude -> US-CDN-Backup`）与 AEG 代理组、提交前复核扩展脚本路径/哈希/归属。
- **第 4 批**：归档旧脚本与备份、初始化 Git、`Test-Batch1.ps1` 改为校验选中文字与背景 WCAG 对比度（`>= 4.5`）。

### 3. 重启后只读验收（2026-12-09 16:08 UTC+8）

- **Watch 自启**：计划任务 `AgentEgressGuard Watch` 状态 `Running`（`16:02:42` 启动，`PID 17756`），开机后自动完成 `nic-update` 网卡硬锁同步；最新心跳 `08:07:57Z`，`tripped=False`、`tripRules=0`、`childScanOk=True`、`childBlocked=8`、`childBlockFailed=0`、`childUncoveredExt=0`、`fwOk=True`。
- **防火墙覆盖**：`ActiveStore` 共 `15` 条规则（`7` 条主程序 `AEG nic-lock` + `8` 条在用 `AEG child-*`），`7` 个受管主程序全部通过 `Resolve-CheckedAppPath` 与 `Test-CheckedAppFirewallRule`。
- **Clash 与直连**：`Get-ClashHealth` `safe=True`、`mode=rule`、`tunActive=True`、`leakConns=0`；`PROXY` 保持 `US-VPS-Direct`，4 个 AI 专用组均为 `US-CDN-Backup`，`claude.exe` 直指 `US-CDN-Backup`；`WeChat.exe`、`Weixin.exe`、`douyin.exe`、`douyin_tray.exe` 首条匹配均为 `DIRECT`。
- **离线回归**：隔离副本 6 套回归（`Test-Isolated.ps1`、`Test-PackageUpgrade.ps1`、`Test-Upgrades.ps1`、`Test-Batch1.ps1`、`Test-Batch2.ps1`、`Test-Batch3.ps1`）全部通过。

### 4. 备份与回滚方法

- **备份目录（含 `manifest.json` SHA-256 清单）**：
  - 第 1 批前：`C:\Users\Administrator.DESKTOP-1URK52R\.gemini\antigravity\scratch\AgentEgressGuard-prod-backup-20261209-013825`
  - 第 2 批前：`C:\Users\Administrator.DESKTOP-1URK52R\.gemini\antigravity\scratch\AgentEgressGuard-prod-backup-batch2-20261209-023543`
  - 第 3 批前：`C:\Users\Administrator.DESKTOP-1URK52R\.gemini\antigravity\scratch\AgentEgressGuard-prod-backup-pre-batch3-20261209-024440`
  - 第 3 批部署前（全量脚本 + Clash 配置与脚本 + `apps.json`）：`C:\Users\Administrator.DESKTOP-1URK52R\.gemini\antigravity\scratch\AgentEgressGuard-prod-backup-batch3-20261209-053500`
- **回滚步骤**：
  1. **代码回滚**：使用 `git checkout <commit>` 或按对应备份目录的 `manifest.json` 核对 SHA-256 后恢复脚本。
  2. **Clash 与订阅脚本回滚**：从 `AgentEgressGuard-prod-backup-batch3-20261209-053500` 恢复 `profiles.yaml`、`clash-verge.yaml`、`R0c1XNGTqHbQ.yaml`、`sUUDHodyOelH.js`、`apps.json` 并校验 SHA-256；运行 `verge-mihomo.exe -t` 通过后，经命名管道 `PUT /configs?force=true` 热重载。
  3. **Watch 接管与核对**：停止 `watch.pid` 对应进程，执行 `Start-ScheduledTask -TaskName 'AgentEgressGuard Watch'` 拉起守护，确认 `state.json` 心跳正常、`tripped=False` 且 `ActiveStore` 规则覆盖完整。
