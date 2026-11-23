# 常见故障排查与操作守则

## 常见现象速查

| 现象 | 最可能原因 | 处理方式 |
|---|---|---|
| 关掉 TUN、只开系统代理后，部分 AI 客户端/CLI 直接断网 | Go / Rust 等 CLI 客户端默认不读 Windows 系统代理，试图从物理网卡直连被 `AEG nic-lock` 0ms 拦住 | 推荐保持 **TUN + 规则模式**；若不想开 TUN，请用 [launch-with-proxy.cmd](../examples/launch-with-proxy.cmd) 给目标进程树注入 `HTTP(S)_PROXY` |
| 某软件或游戏突然全都没网 / 登录超时 | 全局打开了系统代理或用户级 `HTTP_PROXY`/`HTTPS_PROXY`，把所有软件都塞进了代理端口 | 关闭系统代理并清理用户级 `HTTP_PROXY`/`HTTPS_PROXY`；只对需要的 AI 软件开 TUN 分流或使用单程序启动器 |
| 提示地区不支持 / 400 / 无法加载设置 | 代理出口落在港澳台或高风控节点 | 运行 `.\ClashForce.ps1 -Action Status` 检查当前出口，确认地区过滤为美国/日本且排除港澳台 |
| Clash 报 YAML 语法错误或规则不生效 | 手工修改配置时缩进或 flow 风格不匹配，或 Clash 处于 `Global` 模式 | 使用 `.aegbak` 备份还原，再用 `ClashForce.ps1 -Action Apply` 自动按目标文件风格重写并 `mihomo -t` 校验 |
| 防火墙规则已应用但物理网卡拦截未生效 | 当前所连网络的 Windows 防火墙配置（如 `Private` / `Public`）被关闭 | 检查界面顶部安全横幅或运行 `.\guard-cli.ps1 -Action Status`，在 Windows 安全中心开启当前活跃网络的防火墙 |
| 商店（MSIX）应用升级后规则失效 | `WindowsApps` 路径含版本号，升级后目录变化 | 启动一次目标应用，后台监视会自动检测新路径并补锁；或点击 `扫描已安装` 后重新应用规则 |
| 检测站显示 DNS 出口为本地运营商 | Clash DNS 配置使用了国内 DoH | 在 Clash DNS 中开启 `respect-rules: true`，并将 `nameserver` 设为境外 DoH |

---

## 快速自检命令

```powershell
# 查看防火墙规则、网卡锁定、Clash 状态与实时连接
.\guard-cli.ps1 -Action Status

# 审计是否存在不带 -Program 或不在清单内的越界规则
.\guard-cli.ps1 -Action Audit

# 对比直连出口 IP 与代理出口 IP
.\guard-cli.ps1 -Action Check

# 查看 Clash 规则、模式与各专属组当前节点
.\ClashForce.ps1 -Action Status
```

---

## 操作守则

**Do**
1. 修改 Clash 配置遵循：**备份（不覆盖已有 `.aegbak`）→ 写入 → `mihomo -t` 校验 → 失败回滚 → `PUT /configs` 热重载**。
2. 测量直连真实 IP 时使用 `curl --noproxy '*'`，避免被 shell 中的代理变量误导。
3. 每个厂商使用独立的 `fallback` 组（不启用 `url-test`），避免为追求延迟频繁切换出口 IP。

**Don't**
1. 不要为了管控单个 AI 软件而开启全局系统代理或全局用户级 `HTTP_PROXY`。
2. 不要把 `node.exe`、`python.exe` 等通用解释器进程名加入受管清单（会误伤所有本地开发工具）。
3. 不要在带代理环境变量的终端里启动游戏或普通桌面软件（部分客户端遇到重复大小写 `NO_PROXY`/`no_proxy` 会直接闪退）。
