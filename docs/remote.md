# 远程访问（Tailscale + Sunshine + Moonlight / SSH + Mosh）

本文档记录出差场景下 **Windows 控制端** 远程连接 **NixOS 被控端（`ltb16p`，Niri Wayland + Intel/NVIDIA 双显卡）** 的完整配置与使用方案。

相关系统模块分布如下：

- [`system/services/tailscale.nix`](../system/services/tailscale.nix) — 按需启停的 Tailscale VPN 服务
- [`system/services/sunshine.nix`](../system/services/sunshine.nix) — 基于 KMS 抓屏与 Intel VA-API 硬编的 Sunshine 串流服务
- [`system/services/mihomo.nix`](../system/services/mihomo.nix) — TUN 模式下对 Tailscale 网段的路由与规则排除
- [`system/services/others.nix`](../system/services/others.nix) — 仅公钥登录的 OpenSSH 与 Mosh 服务端
- [`system/modules/opengl.nix`](../system/modules/opengl.nix) — Intel 核显视频编解码驱动（`intel-media-driver`、`vpl-gpu-rt`）
- [`system/tools/ractl.nix`](../system/tools/ractl.nix) — `ractl` 一键启停、无人值守（`ractl auto`）与状态检查工具

> 关于 NVIDIA 独显热直通与 Looking Glass 详情，见 [passthrough.md](./passthrough.md)。

## 架构与设计原则

```text
Windows 控制端 (Tailscale + Moonlight + Windows Terminal / WSL2)
         │
         │  Tailscale WireGuard 加密隧道（仅中继：阿里云 Peer Relay UDP 40000 + 自建 DERP 3443/3478）
         ▼
ltb16p 被控端 (NixOS + Niri + Intel 核显 + Mihomo)
   ├── 图形开发通道：Sunshine（KMS 抓屏 + Intel VA-API 硬编）
   │        └── 适用于 Rust GUI 调试、浏览器、桌面交互，支持 Noctalia 锁屏直接解锁
   └── 终端/救命通道：OpenSSH（端口 22 / 2200）+ Mosh
            └── 适用于弱网编码、Cargo 构建、端口转发、以及图形异常时远程排查
```

| 组件            | 角色                       | 设计说明                                                                                  |
| --------------- | -------------------------- | ----------------------------------------------------------------------------------------- |
| **Tailscale**   | 组网与加密隧道             | `disableDirect = true`（`TS_DEBUG_NEVER_DIRECT_UDP=true`，关闭入站 UDP `41641`），信任 `tailscale0`；`--accept-dns=false` 避免 DNS 冲突 |
| **Sunshine**    | 远程桌面推流服务端         | `capSysAdmin = true`（KMS 抓屏，无 Wayland 授权弹窗），`openFirewall = false` 禁止局域网暴露 |
| **Moonlight**   | Windows 控制端串流客户端   | 硬件解码，支持客户端自适应分辨率与全屏快捷键捕获                                          |
| **OpenSSH/Mosh**| 命令行开发与兜底恢复通道   | `Mosh` 不开放公网/局域网防火墙，仅经由 `tailscale0` 可达，抗弱网切换不断线                |

### 核心不变量

1. **平时零后台占用（按需启停）**：`tailscaled.service` 与用户级 `sunshine.service` 均配置为 `autoStart = false`，开机或登录桌面不会自启，平时对内存、CPU、网络路由无任何影响；需要时通过 `ractl on/off` 临时启停，长期出差需要抗重启时再通过 `ractl auto on/off` 动态切换无人值守持久化。
2. **不占用 NVIDIA 独显**：Sunshine 绑定 Intel 核显渲染节点（`/dev/dri/by-path/pci-0000:00:02.0-render`）走 VA-API 硬编，不触碰 NVIDIA 显卡，避免与 `libvirt` VFIO GPU 热直通的 `fuser -k -9 /dev/nvidia*` 冲突。
3. **与 Mihomo TUN 模式共存**：`mihomo.nix` 在 `tun.route-exclude-address` 与分流 `rules` 中排除了 `100.64.0.0/10` 与 `fd7a:115c:a1e0::/48`，且 Tailscale 禁用 DNS 接管；同时由于 `tailscaled` 会给自身流量打 `fwmark 0x80000`（`ip rule` 优先级 `5210`，高于 Mihomo TUN 的 `9002`）从而绕过透明代理，`tailscale.nix` 在启用 `mo.system.mihomo` 时会自动为 `tailscaled` 注入 `HTTP_PROXY`/`HTTPS_PROXY=http://127.0.0.1:7890`（控制面 HTTPS 走 Mihomo 代理），同时通过 `noProxySecrets = [ "VPS_ALIYUN_IP" ]` 将自建中继服务器 IP 写入 `NO_PROXY`（自建 `derper` 与 WireGuard/Peer Relay UDP 均直出物理网卡，不被机场代理波动影响）。
4. **安全边界**：`services.sunshine.openFirewall = false` 且 `programs.mosh.openFirewall = false`，仅信任 `tailscale0` 接口，不在局域网或公网暴露串流与 Mosh 端口；开启 `disableDirect = true` 时同时关闭 `tailscale` 入站 UDP `41641`。

---

## 实现原理

这套远程方案按 **「组网选路 → 代理路由隔离 → 抓屏硬编 → 合成器单屏适配 → 按需零占用」** 五层协同工作：

### 1. 组网与择路原理（禁用直连 + 自建 Peer Relay + 自建 DERP）

```text
控制面：tailscaled ──(HTTPS/Noise, 经 Mihomo 7890, 仅交换密钥/NetMap)──▶ controlplane.tailscale.com
信令面：ltpt14p ◄── 阿里云自建 derper (TCP 3443 / STUN UDP 3478, ACL OmitDefaultRegions=true 禁官方 DERP) ──▶ ltb16p
数据面：ltpt14p ◄── [TS_DEBUG_NEVER_DIRECT_UDP 禁用直连] ──▶ 阿里云 Peer Relay (UDP 40000, 纯 UDP-over-UDP) ◄── ltb16p
                    └─ UDP 受限时兜底 ─▶ 阿里云自建 derper (TCP 3443)
```

- **控制面与数据面分离**：`controlplane.tailscale.com` 只负责下发公钥、节点列表（NetMap）与 ACL 策略，实际桌面图像、音频与 SSH 流量全部端到端加密（WireGuard），不经官方服务器。
- **为什么既禁直连又禁用官方 DERP**：
  - 实测中部分国内运营商间的 P2P UDP 直连或海外官方 DERP 在持续大码率 Moonlight 串流下抖动/丢包严重；
  - `ltb16p` 启用 `mo.system.tailscale.disableDirect = true`（底层向 `tailscaled` 注入 `TS_DEBUG_NEVER_DIRECT_UDP=true` 并收口入站 UDP `41641`）后，客户端单端即可抑制直连 `disco.Ping`，把所有对端流量锁定到中继；
  - Tailscale 的 **Peer Relay（UDP `40000`）** 在建连前仍需经由 DERP 交换 `AllocateUDPRelayEndpoint` / `CallMeMaybeVia` 握手信令，因此若要在 ACL 中通过 `"OmitDefaultRegions": true` 彻底禁用官方 DERP，必须在同一台阿里云轻量云上部署**自建 `derper`**（Region `900`）承接信令与 TCP 兜底。
- **两级纯自建数据/信令通路**：
  1. **国内轻量云 Peer Relay（UDP `40000`，主数据通道）**：纯 UDP-over-UDP 转发，延迟稳定在几十毫秒，避免传统 DERP（TLS/TCP）的队头阻塞；
  2. **同机自建 `derper`（TCP `3443` + STUN UDP `3478`，信令 + 兜底）**：使用自签名 IP 证书（`sha256-raw` 指纹校验）+ `--verify-clients` 鉴权，**无需域名与 ICP 备案**，彻底隔离 Tailscale 官方公开 DERP。

### 2. 与 Mihomo TUN 共存的策略路由原理

Linux 下 `tailscaled` 与 `mihomo`（TUN 模式）都依赖策略路由（`ip rule`），优先级链如下：

| `ip rule` 优先级 | 匹配条件                          | 目标路由表 / 网卡        | 流量归属                                                 |
| ---------------- | --------------------------------- | ------------------------ | -------------------------------------------------------- |
| `5210`           | `fwmark 0x80000/0xff0000`         | `main`（物理网卡）       | `tailscaled` 自身 WireGuard UDP（Peer Relay `40000` / STUN `3478`）与 `NO_PROXY` 直连信令 |
| `5270`           | 所有目标为 Tailnet 网段的包       | `table 52`（`tailscale0`）| 节点间业务流量（Moonlight / SSH / Mosh）                 |
| `9002`           | `not iif lo`（未被 TUN 排除的包） | `table 2022`（`Meta`）   | 普通应用上网流量，进入 Mihomo 代理分流                   |

三类流量互不干扰的关键设计：

1. **Tailnet 业务流量不进 Mihomo**：[`mihomo.nix`](../system/services/mihomo.nix) 在 `tun.route-exclude-address` 与 `rules` 中排除了 `100.64.0.0/10` 与 `fd7a:115c:a1e0::/48`，Moonlight/SSH 包直接进 `tailscale0`。
2. **WireGuard UDP 隧道包不套娃**：`tailscaled` 给底层 UDP socket 打上 `fwmark 0x80000`，命中 `5210` 后直接从物理网卡发出，不会再绕进 `Meta`（`9002`）。
3. **控制面走代理、国内自建 `derper` 直出**：正因为 `5210` 优先于 `9002`，`tailscaled` 访问海外 `controlplane.tailscale.com` 需要经由 [`tailscale.nix`](../system/services/tailscale.nix) 注入的 `HTTP_PROXY`/`HTTPS_PROXY=http://127.0.0.1:7890` 出站；而通过 `noProxySecrets = [ "VPS_ALIYUN_IP" ]` 生成的 `EnvironmentFile` 会将阿里云公网 IP 写入 `NO_PROXY`，使连接自建 `derper`（TCP `3443`）的信令直出物理网卡（命中 `5210`），不经过海外机场代理，同时以 `--accept-dns=false` 避免与 Mihomo `dns-hijack` 冲突。

### 3. KMS 抓屏、Intel VA-API 硬编与 VFIO 显卡直通解耦原理

```text
Niri (Intel 核显渲染) ──▶ DRM/CRTC 帧缓冲
                              │ (KMS 直接读取, CAP_SYS_ADMIN)
                              ▼
Sunshine ──▶ /dev/dri/by-path/pci-0000:00:02.0-render (iHD_drv_video.so) ──▶ H.264/HEVC 流
  ├── 音频：PipeWire 虚拟输出 (sink-sunshine-stereo) ──▶ Opus
  └── 输入：/dev/uinput 虚拟键鼠注入 ──▶ Niri / Noctalia 锁屏
```

- **绕过 Wayland Portal 与锁屏限制**：`services.sunshine.capSysAdmin = true` 通过 NixOS `security.wrappers` 给 `/run/wrappers/bin/sunshine` 赋予 `cap_sys_admin+p` 并提升到 Ambient 能力集，使其在内核 DRM/KMS 层直接抓帧，无需 `xdg-desktop-portal` 弹窗授权，且在 `noctalia lock` 锁屏界面下依然可见并可输入密码解锁。（若从 Web UI 内触发进程自重启会跳过 wrapper 从而丢失该能力，因此重启必须走 `systemctl --user restart sunshine.service`。）
- **与 NVIDIA VFIO 热直通完全隔离**：[`opengl.nix`](../system/modules/opengl.nix) 为 Intel 核显提供 `intel-media-driver`（`iHD_drv_video.so`）与 `vpl-gpu-rt`，Sunshine 的 `adapter_name` 锁定在 `pci-0000:00:02.0-render`，与 Niri 同卡渲染零跨卡拷贝，且全程不打开 `/dev/nvidia*`，因此启动直通虚拟机执行 `fuser -k -9 /dev/nvidia*` 时不会中断远程串流。

### 4. Niri 单屏集中与分辨率自适应钩子原理（`sunshine-niri-prep`）

- Sunshine 的 `prep-cmd` 会在建立串流抓帧前同步执行 `do`，断开会话时执行 `undo`。因为从 systemd 用户服务启动的环境变量不一定包含 `NIRI_SOCKET`，`sunshine-niri-prep` 会主动扫描 `$XDG_RUNTIME_DIR/niri.*.sock` 或读取 `systemctl --user show-environment`。
- **`single-start` / `single-stop`**：调用 `niri msg output <副屏> off` 关闭 `eDP-1` 之外的活跃屏，Niri 会把副屏上所有工作区与窗口无损迁移到 `eDP-1`；被关闭的屏幕列表仅在状态文件不存在时写入 `$XDG_RUNTIME_DIR/sunshine-niri-disabled-outputs.json`（避免异常重连覆盖原始双屏状态），断开时按列表逐一 `on` 恢复。
- **`adapt-start` / `adapt-stop`**：读取 Moonlight 传入的 `SUNSHINE_CLIENT_WIDTH` / `HEIGHT` / `FPS`，仅在 `eDP-1` 的硬件 `modes` 列表中存在精确匹配模式时才记录原状态到 `$XDG_RUNTIME_DIR/sunshine-niri-state.json` 并切换分辨率与 `scale`；若无匹配模式则直接跳过，保持原输出不变。

### 5. 按需零占用与安全边界

- `tailscaled.service` 与用户级 `sunshine.service` 均清空/禁用 `wantedBy`（`autoStart = false`），`mosh-server` 无常驻守护进程，平时关闭状态下零后台进程、零路由修改、零监听端口。
- Sunshine 与 Mosh 均设置 `openFirewall = false`，仅信任 `tailscale0` 接口，所有应用层端口只暴露给通过 WireGuard 与 Tailnet ACL 认证的设备。

---

## 被控端（Host：`ltb16p` NixOS）

### 1. Host 开关配置

在 [`hosts/ltb16p/default.nix`](../hosts/ltb16p/default.nix) 的 `mo.system` 下已开启：

```nix
mo.system = {
  mosh = true;
  tailscale = {
    enable = true;
    disableDirect = true;
    noProxySecrets = [ "VPS_ALIYUN_IP" ];
  };
  sunshine = {
    enable = true;
    adapterName = "/dev/dri/by-path/pci-0000:00:02.0-render";
    primaryOutput = "eDP-1";
  };
  remote.unattended.enable = true;
};
```

可用选项定义见 [`hosts/options.nix`](../hosts/options.nix)：

- `mo.system.tailscale.autoStart` / `mo.system.sunshine.autoStart`：默认为 `false`；若需长期固定开机自动就绪，可设为 `true`。
- `mo.system.tailscale.disableDirect`：默认为 `false`；设为 `true` 时注入 `TS_DEBUG_NEVER_DIRECT_UDP=true` 并关闭防火墙入站 UDP `41641`，彻底禁用 P2P 直连并强制走中继。
- `mo.system.tailscale.noProxyHosts` / `mo.system.tailscale.noProxySecrets`：在开启 `mo.system.mihomo` 时向 `tailscaled` 的 `NO_PROXY` 追加纯文本地址或 `secrets/vps.yaml` 中的 SOPS 密钥（通过 `EnvironmentFile` 渲染注入），让自建 `derper` 直连而不绕行 Mihomo。
- `mo.system.sunshine.primaryOutput`：指定单屏集中模式下保留的主显示输出（`ltb16p` 为 `"eDP-1"`），连入时自动关闭其他副屏，断开后自动恢复。
- `mo.system.sunshine.settings`：可覆盖或补充 `services.sunshine.settings`（例如双屏模式下通过 `output_name` 指定默认抓取哪块屏）。
- `mo.system.remote.unattended.enable`：是否编译并启用 `ractl auto` 无人值守运行时切换能力（本身默认未激活，不影响日常开关机）。
- `mo.system.remote.unattended.lockOnAutoLogin`：默认为 `true`，无人值守 SDDM 自动登录到图形会话后立即调用 Noctalia 锁屏（保持默认背光状态，不主动关闭显示器）。

### 2. 首次初始化步骤

1. **应用 NixOS 配置**：

   ```bash
   sudo nixos-rebuild switch --flake .#ltb16p
   ```

2. **启动远程服务并登录 Tailscale**：

   ```bash
   ractl on
   # 首次使用若提示未登录，按提示执行认证（保持 --accept-dns=false）：
   sudo tailscale up --accept-dns=false
   ractl status
   ```

   记录输出中的 `Tailscale IPv4`（例如 `100.x.y.z`）。

3. **初始化 Sunshine 管理员账号**：

   - 在被控端本机浏览器访问 `https://localhost:47990`，设置 Sunshine Web UI 用户名与密码。
   - **注意**：由于 Sunshine 配置与 `apps.json` 已由 Nix 声明式生成，Web UI 中部分配置项为只读；Web UI 主要用于初始化凭据与输入 Moonlight 配对 PIN 码。

### 3. 日常启停管理

以普通用户运行（不要带 `sudo` 包装，`tailscaled` 权限会在内部按需提权）：

```bash
ractl on             # 启动 tailscaled（自动设置 --accept-dns=false）与 sunshine.service
ractl status         # 查看 tailscaled / sunshine 状态、无人值守模式、Tailscale IPv4、SSH 与 Mosh 状态
ractl off            # 停止 sunshine.service 与 tailscaled.service（不修改无人值守开机持久化）
ractl auto on        # 开启完整无人值守模式（抗重启：Tailscale + SDDM 自动登录 + 锁屏 + Sunshine）
ractl auto on --ssh  # 开启轻量无人值守模式（仅开机自启 Tailscale，不配置桌面自动登录）
ractl auto off       # 取消无人值守开机持久化（保留当前正在运行的远程服务不断线）
```

### 4. 无人值守模式（重启自动恢复）

当需要出差长期无人值守（防止期间更新重建或意外断电重启后停在 SDDM 界面无法远程）时，可通过 `ractl auto` 在不改动 Nix 配置、不重新 `nixos-rebuild` 的情况下动态切换开机持久化：

- **`ractl auto on`（`full` 模式，默认）**：
  1. 写入持久化标记 `/var/lib/ractl/unattended` 与 `/var/lib/ractl/unattended-desktop`，并动态生成 SDDM drop-in `/etc/sddm.conf.d/90-ractl-unattended.conf`（`User=marcus`、`Session=niri.desktop`、`Relogin=false`），同时立即拉起当前 `tailscaled` 与 `sunshine.service`（不锁当前桌面）。
  2. 重启后，系统单元 `ractl-unattended.service`（通过 `ConditionPathExists` 触发）在联网后自启 `tailscaled` 并确保 `--accept-dns=false`。
  3. SDDM 自动进入 `niri` 会话，用户单元 `ractl-unattended-session.service` 轮询等待 Noctalia IPC 就绪后立即执行 `noctalia msg session lock` 锁屏（屏幕背光与正常锁屏保持一致），随后启动 `sunshine.service`。
  4. 控制端可随时通过 SSH/Mosh 或 Moonlight 连入，在 Noctalia 锁屏界面输入密码即可进入桌面。
- **`ractl auto on --ssh`（`ssh` 模式，轻量）**：
  仅写入 `/var/lib/ractl/unattended` 并清理 SDDM 自动登录 drop-in；重启后仅自动拉起 `tailscaled` 供 SSH/Mosh 维护，停留在普通 SDDM 密码登录界面。
- **`ractl auto off`**：
  仅删除 `/var/lib/ractl/unattended*` 与 `/etc/sddm.conf.d/90-ractl-unattended.conf` 持久化配置，**不会停止当前正在运行的 `tailscaled` 与 `sunshine`**（因此在 SSH/Moonlight 远程会话中也能安全取消，不会把自己踢下线）；若需同时停掉当前服务，再执行 `ractl off`。

> **无人值守使用前提**：
> 1. 若未插网线而是使用 Wi-Fi，需在 NetworkManager 中将该 Wi-Fi 连接勾选「**所有用户可连接**」（配置保存在系统级 `/etc/NetworkManager/system-connections/`），否则开机登录前无法自动连网。
> 2. SDDM 自动登录不经过密码认证，登录时 GNOME Keyring 处于锁定状态；在 Moonlight 连接后于 Noctalia 锁屏页输入用户密码（或首次弹出解锁框）即可解锁。
> 3. [`system/modules/desktop/wayland.nix`](../system/modules/desktop/wayland.nix) 已设置 `HandleLidSwitchExternalPower = "ignore"`，插电合盖不会休眠；出差保持插电即可（如需断电来电自启，可在主板 BIOS 开启 Restore on AC Power Loss）。

### 5. Sunshine 暴露的应用项说明

[`system/services/sunshine.nix`](../system/services/sunshine.nix) 通过 `sunshine-niri-prep` 提供了三个 Moonlight 入口：

| 应用名称                      | 适用场景                                     | 行为说明                                                                                                                                      |
| ----------------------------- | -------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| **Desktop**                   | 默认推荐，单屏集中（保留 `eDP-1`）           | 连入时执行 `single-start`：保留 `eDP-1` 并临时关闭其他副屏（如 `DP-1`），Niri 自动把副屏窗口全部汇总到 `eDP-1`；断开时执行 `single-stop` 自动恢复双屏。 |
| **Desktop (Auto Resolution)** | 单屏集中 + 希望主屏分辨率匹配客户端比例时     | 先切为单屏（保留 `eDP-1`），再记录当前 `mode` 与 `scale` 到 `$XDG_RUNTIME_DIR/sunshine-niri-state.json`；若硬件模式支持客户端分辨率则切换，断开时恢复分辨率并恢复双屏。 |
| **Desktop (Keep Dual Monitor)** | 希望保持双屏同时亮起不关闭副屏时             | 连入前仅执行 `wake`（`niri msg action power-on-monitors`），不关闭任何显示器；若部分窗口在另一块屏上，可用 Niri `Mod+Ctrl+H/L` 或 `Mod+Shift+Ctrl+H/L` 切换/搬移。 |

> 若笔记本内置屏（`eDP-1`）EDID 仅提供 `3200x2000`，而客户端为 `1920x1080`（16:9），`Auto Resolution` 找不到完全匹配的硬件模式时会安全跳过切换，不会破坏现有布局。

### 6. 出差离家前检查清单

1. **电源与网络**：插好电源适配器；家里条件允许优先插**有线网线**，避免无线网卡节能休眠（若用 Wi-Fi 请确认已勾选系统级「所有用户可连接」）。
2. **屏幕与盖子状态**：保持半合盖或开盖，**不要拔显示器**；**不要使用 `Mod+Shift+P`（`power-off-monitors`）**——KMS 抓屏需要活跃显示输出，直接把屏幕物理亮度调至最低（`0%`）即可达到护屏省电效果。
3. **启动服务并锁屏**：

   ```bash
   # 仅本次会话开启远程：
   ractl on
   # 或需要抗重启无人值守（含开机 SDDM 自动登录 + 立即锁屏 + Sunshine）：
   ractl auto on
   ractl status
   ```

   确认 `tailscaled.service` 与 `sunshine.service` 均为 `active` 后，按 `Mod+Alt+L`（或执行 `noctalia msg session lock`）正常锁屏即可。
4. **外网实测（强烈建议）**：出发前用手机开热点给 Windows 笔记本连上，完整验证一次 `SSH 登录 → Moonlight 连接 → 解锁 Noctalia → 运行 GUI 程序`。

---

## 控制端（Client：Windows 笔记本）

### 1. 软件安装

1. **Tailscale for Windows**：安装并登录与 `ltb16p` 相同的 Tailscale 账号。
2. **Moonlight PC Client**：安装 Windows 版 Moonlight（用于图形界面与 Rust GUI 开发调试）。
3. **Windows Terminal / WSL2（可选 `ltpt14p`）**：用于 SSH 与 Mosh 终端连接。

### 2. 首次 Moonlight 配对

1. 在 Windows 确认 Tailscale 已连接，能够看见 `ltb16p` 的 Tailscale IPv4（如 `100.x.y.z`）。
2. 打开 Moonlight → 点击右上角 **Add PC** → 输入 `ltb16p` 的 Tailscale IPv4。
3. 点击已添加的卡片会弹出 4 位 **PIN 码**。
4. 在 `ltb16p` 本机浏览器打开 `https://localhost:47990` 进入 **PIN** 页面输入配对码并提交。
   - 若人已在外地通过 SSH 远程配对，可在 Windows 端做本地端口转发后用浏览器打开 `https://localhost:47990`：

     ```bash
     ssh -p 2200 -L 47990:127.0.0.1:47990 marcus@<ltb16p-Tailscale-IP>
     ```

### 3. Moonlight 推荐设置（面向编码与 Rust GUI 开发）

与游戏不同，代码编辑器和 GUI 界面更看重**文字锐利度**而非超高帧率：

- **分辨率**：选 Windows 本原生分辨率（例如 `1920x1080` 或 `2560x1600`）。
- **帧率**：`60 FPS`（同码率下 60 FPS 比 120 FPS 画面更清晰，且显著省电）。
- **码率**：
  - 光纤直连 / 酒店好网络：`20 ~ 35 Mbps`
  - 4G/5G 热点或弱网：`8 ~ 15 Mbps`
- **视频编码 / 解码**：`HEVC (H.265)` 或 `AV1` + 开启客户端硬件解码。
- **输入与快捷键设置**：
  - 勾选 **Capture system keyboard shortcuts**，建议选择 **Only in fullscreen**（仅全屏时捕获系统快捷键），这样全屏串流时 `Win` 键可直接透传为 Niri 的 `Mod` 键。

### 4. 常用控制端快捷键

| 操作                        | 快捷键                               |
| --------------------------- | ------------------------------------ |
| 切换 Moonlight 按键/鼠标捕获 | `Ctrl + Alt + Shift + Z`             |
| 退出当前串流会话（不关桌面）| `Ctrl + Alt + Shift + Q`             |
| 切换全屏 / 窗口模式         | `Ctrl + Alt + Shift + F`             |
| 打开性能延迟统计浮窗        | `Ctrl + Alt + Shift + S`             |
| 使用完毕锁定远程桌面        | `Mod + Alt + L`（`noctalia lock`）   |

### 5. SSH / Mosh 终端与端口转发

对于日常编译、`cargo check`、跑测试、操作终端或服务恢复，直接走 SSH/Mosh 比串流更省流量、延迟更低。

`ltb16p` 禁用密码登录（`PasswordAuthentication no`），由 [`home/ssh.nix`](../home/ssh.nix) 在执行 Home Manager 激活时自动将 `/run/secrets/ID_SSH_PUB` 部署为 `~/.ssh/id_ssh.pub`，并幂等写入 `~/.ssh/authorized_keys`（同时保留手动追加的其他公钥）；**`id_ssh` 私钥不落盘**，仅保存在 `/run/secrets/ID_SSH`（`root:root 0400`），发起连接前需先执行 `sshctl unlock` 将其载入内存 `ssh-agent`：

- **WSL2（`ltpt14p`）控制端**：Home Manager 部署 `~/.ssh/id_ssh.pub` 与 `~/.ssh/config`，连接前先运行 `sshctl unlock`（默认 `-c -t 1h` 配合 Windows 弹窗确认，用完可执行 `sshctl lock` 立即清空）；
- **Windows 原生 PowerShell**：将同款 `id_ssh` 私钥放到 `%USERPROFILE%\.ssh\id_ssh`，或把 Windows 本机 `~/.ssh/id_ed25519.pub` 追加到 `ltb16p` 的 `~/.ssh/authorized_keys`。

可在 Windows（或 WSL2 `ltpt14p`）的 `~/.ssh/config` 中增加一项（`ltb16p` OpenSSH 监听 `22` 与 `2200`，仅公钥认证；Linux/WSL2 控制端使用 `~/.ssh/id_ssh.pub` + `IdentitiesOnly yes` 匹配内存中的 `ssh-agent` 密钥）：

```sshconfig
Host ltb16p-remote
    HostName <ltb16p-Tailscale-IP>
    Port 2200
    User marcus
    IdentityFile ~/.ssh/id_ssh.pub
    IdentitiesOnly yes
    ServerAliveInterval 30
    ServerAliveCountMax 3
```

常用连接方式：

```bash
# 0. 解锁内存 SSH 密钥（Linux/WSL2 控制端首次连接前执行）
sshctl unlock

# 1. 标准 SSH 连接
ssh ltb16p-remote

# 2. 弱网 / 高铁 / 切 Wi-Fi 不断线（在 WSL2 或 Linux 控制端使用 Mosh）
mosh --ssh="ssh -p 2200 -i ~/.ssh/id_ssh.pub -o IdentitiesOnly=yes" marcus@<ltb16p-Tailscale-IP>

# 3. 本地端口转发（例如在 Windows 浏览器调试被控端运行的本地 Web/API 服务）
ssh -N -L 8080:127.0.0.1:8080 ltb16p-remote
```

### 6. 剪贴板与文件传输

Moonlight 本身不原生同步主机与客户端剪贴板，推荐结合 Tailscale 使用以下方式：

- **传输文件**：直接使用 `scp` / `rsync`：

  ```bash
  scp -P 2200 ./local-file marcus@<ltb16p-Tailscale-IP>:~/downloads/
  ```

- **单向/快速传文本**：通过 SSH 管道读写 Wayland 剪贴板：

  ```bash
  # 把控制端文本写入被控端剪贴板
  echo "some text" | ssh ltb16p-remote "WAYLAND_DISPLAY=wayland-1 wl-copy"
  ```

- **图形双向剪贴板与文件（可选）**：`ltb16p` 已启用 `programs.kdeconnect.enable = true`；Windows 端安装 **KDE Connect** 后手动按 Tailscale IP 添加设备即可自动同步剪贴板。

---

## 常见问题（排查指南）

### 0. `sudo tailscale up` 卡住不返回（`controlplane.tailscale.com` 超时）

原因：`tailscaled` 使用 `fwmark 0x80000`（`ip rule 5210`）绕过 Mihomo TUN（`ip rule 9002`），国内直连 `controlplane.tailscale.com` 超时。`tailscale.nix` 已在启用 `mihomo` 时为 `tailscaled` 配置 `HTTP_PROXY`/`HTTPS_PROXY=http://127.0.0.1:7890`：

- 确认 `mihomo.service` 处于 `active` 状态且 `7890` 端口可用；
- 确认配置生效后重启 `tailscaled` 再登录：

  ```bash
  sudo systemctl restart tailscaled.service
  sudo tailscale up --accept-dns=false
  ```

### 1. 连接卡顿、RTSP 握手超时、误走官方 DERP 或 `direct`

在控制端或被控端运行 `tailscale status`、`tailscale netcheck` 或 `tailscale ping <对端>`：

- 本方案预期路径为 **`via peer-relay(<轻量云公网IP>:40000:...)`**（UDP 数据转发）；若显示 `direct`，请检查 `ractl status` 是否显示 `Tailscale path : relay-only (direct UDP disabled)`，并确认 `ltb16p` 已 `nixos-rebuild switch` 且重启过 `tailscaled.service`（或执行 `systemctl show tailscaled.service -p Environment -p EnvironmentFiles` 确认 `TS_DEBUG_NEVER_DIRECT_UDP=true` 生效）。
- 若出现 `via DERP(...)` 且显示的是海外节点而非自建 `900` 区域，检查 Tailscale ACL 是否已设置 `"OmitDefaultRegions": true`；若仅短暂回退到 Region `900` 自建 `derper` 且随后长时间卡顿或出现 Moonlight **RTSP handshake（TCP 48010 / UDP 48000 / UDP 48010）** / `Initial Ping Timeout`：
  - **排查阿里云 UDP `40000`**：确认云安全组已放行 UDP `40000`，且在被控端运行 `sudo tailscale debug peer-relay-servers` 能看到阿里云节点。
  - **排查控制端代理排除**：若 Windows 控制端开启了 Mihomo/Clash，需排除自建中继与 Tailscale 网段（注意：`DOMAIN-SUFFIX,tailscale.com,DIRECT` 不要照搬到 `ltb16p` Linux 端，否则控制面会超时）：
    - `tun.route-exclude-address` 排除 `100.64.0.0/10`、`fd7a:115c:a1e0::/48`
    - 规则补充 `PROCESS-NAME,tailscaled.exe,DIRECT`、`PROCESS-NAME,tailscale-ipn.exe,DIRECT`、`IP-CIDR,100.64.0.0/10,DIRECT,no-resolve`、`IP-CIDR,<轻量云公网IP>/32,DIRECT,no-resolve`
  - **弱网临时缓解**：降低 Moonlight 码率至 `8 ~ 12 Mbps`、切为 `60 FPS`，纯写代码改用 SSH / Mosh；长期参考下方 [中继后端（国内轻量云 Peer Relay + 自建 DERP 协同）](#中继后端国内轻量云-peer-relay--自建-derp-协同)。

### 2. Sunshine 提示 `Failed to gain CAP_SYS_ADMIN` / `Unable to find display or encoder`

原因：在 NixOS 上，`CAP_SYS_ADMIN` 权限挂在 `/run/wrappers/bin/sunshine` 上。若在 Sunshine Web UI 中触发进程内重启（如首次保存配置或点重启按钮），进程会直接 `exec` 无权限的底层二进制从而丢失 `CAP_SYS_ADMIN`，导致 KMS 抓屏与所有编码器探测失败、Moonlight 显示设备离线。

解决：通过 systemd 重新拉起即可恢复 wrapper 权限，**以后不要在 Web UI 内直接点重启**：

```bash
systemctl --user restart sunshine.service
```

### 3. Moonlight 连上后黑屏，但 SSH 正常

通常是因为离家前误触了 `Mod+Shift+P`（DPMS 断开了显示器输出）或 Sunshine 用户服务异常：

```bash
# 通过 SSH 登录 ltb16p 唤醒显示器并检查 Sunshine
sock="$(ls -1 /run/user/$(id -u)/niri.*.sock | head -n1)"
NIRI_SOCKET="$sock" niri msg action power-on-monitors
systemctl --user restart sunshine.service
```

### 4. 双屏环境下 Sunshine 默认抓到了不想看的屏幕

`ltb16p` 当前同时连接内置屏（`eDP-1`）与外接 4K 屏（`DP-1`）时，可查看 Sunshine 识别到的 KMS 输出编号：

```bash
journalctl --user -u sunshine.service -n 100 --no-pager | grep -iE 'output|display|crtc'
```

然后在 `hosts/ltb16p/default.nix` 的 `mo.system.sunshine.settings` 中固定目标屏幕索引（例如 `output_name = 0;` 或 `1;`），重新 `nixos-rebuild switch` 即可。

### 5. 串流时 CPU 占用飙高（疑似回退软编）

确认 Sunshine 使用了 Intel 核显 VA-API：

```bash
# 检查日志中是否选择了 vaapi 编码器
journalctl --user -u sunshine.service -n 100 --no-pager | grep -iE 'vaapi|encoder|pci-0000:00:02.0'
```

也可检查渲染节点权限与驱动包是否生效（需确认当前用户属于 `video` / `render` 组，且 `/run/opengl-driver/lib/dri/iHD_drv_video.so` 存在）。

### 6. `keyd` 键位双重映射

`ltb16p` 配置了 `keyd`（默认不自启，见 [`system/services/keyd.nix`](../system/services/keyd.nix)）。如果远程前在主机手动启动了 `keyd`，且 Windows 控制端自身也做过 `CapsLock ↔ Esc` 映射，可能出现连续两次改键。远程期间建议只在一端保留映射（通常临时关闭一端即可）。

### 7. 异常断线后分辨率或副屏状态未恢复

若客户端非正常断线导致未触发 `single-stop` / `adapt-stop`，可在桌面执行 `Mod+P` 打开 `niri-display-settings` 调整，或通过 SSH 删除残余状态并手动恢复外接屏与分辨率：

```bash
rm -f "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sunshine-niri-state.json" \
      "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sunshine-niri-disabled-outputs.json"
niri msg output DP-1 on
niri msg output eDP-1 mode 3200x2000@165.001
niri msg output eDP-1 scale 1.5
```

### 8. Moonlight 画面正常但经常性会话中断（每 1~2 分钟断连）

常见原因与系统侧优化如下：

- **被控端 Wi-Fi 省电丢信标断线**：Intel 无线网卡（`iwlwifi` / `iwlmvm`）在持续高码率 UDP 推流下易出现 `missed_beacons` 触发 AP 重连。[`system/default.nix`](../system/default.nix) 已关闭物理机 `NetworkManager` Wi-Fi 省电并设置 `options iwlmvm power_scheme=1`（需重建后重启或重载 `iwlmvm` 生效）；长期出差仍强烈建议为 `ltb16p` **插有线网线**。
- **Tailscale 中继重探 / 弱网抖动触发 10s 超时**：[`system/services/sunshine.nix`](../system/services/sunshine.nix) 已将 `ping_timeout` 调整为 `30000`（30 秒），避免短暂路径重探测直接断开会话。
- **码率超出移动热点稳态带宽**：使用手机热点 + Peer Relay 时，建议在 Moonlight 将码率控制在 **10~15 Mbps**（高于 20 Mbps 容易在热点缓冲满后引发连续丢包与掉线）。

可用以下命令确认无线网卡是否仍在丢信标断连：

```bash
journalctl -k --since "10 minutes ago" --no-pager | grep -E 'missed_beacons|Connection to AP'
```

---

## 中继后端（国内轻量云 Peer Relay + 自建 DERP 协同）

为彻底禁用延迟不稳定的 P2P 直连和海外官方 DERP，本方案在**同一台国内低延迟轻量云服务器**（如阿里云轻量应用服务器，大陆地域）上同时运行 **Peer Relay（主数据 UDP 转发）** 与 **自建 `derper`（信令与 TCP 兜底）**。不要使用海外 VPS（如 `rackvps`）充当主力中继，否则国内往返延迟通常超过 400ms。

### 为什么需要「Peer Relay + 自建 `derper`」协同

- **Peer Relay（UDP `40000`）负责主数据流**：走纯 UDP-over-UDP 转发，避免传统 DERP（TLS/TCP）在丢包时引发 TCP-over-TCP 队头阻塞与延迟抖动，最适合 Moonlight 串流；
- **为什么不能只配 `OmitDefaultRegions: true` 而不装 `derper`**：Tailscale 在通过 Peer Relay 建连前，节点之间交换 `AllocateUDPRelayEndpoint` 与 `CallMeMaybeVia` 发现信令（`disco`）**必须经过 DERP**；如果在 ACL 中启用 `OmitDefaultRegions: true` 清空官方 DERP 却没有配置可用的自定义 DERP 节点，Peer Relay 自身也无法完成握手，导致整个 Tailnet 失联；
- **同机自建 `derper` 免域名免备案**：通过 `OpenSSL` 生成 10 年自签名 IP 证书，并在 ACL `derpMap` 使用 `CertName: "sha256-raw:<SHA256>"` 指纹校验，**无需域名、HTTPS 证书签发机构与 ICP 备案**；配合 `--verify-clients` 联动本机 `tailscaled.sock`，仅放行当前 Tailnet 节点。

### 1. 国内轻量云服务器部署（Ubuntu / Debian）

1. **放行安全组 / 防火墙**：在云厂商控制台防火墙放行以下入站端口：
   - **UDP `40000`**：Peer Relay 主数据端口；
   - **UDP `41641`**：云主机自身 WireGuard 端口；
   - **TCP `3443`**：自建 `derper` TLS 端口（使用非常规高端口避免 `443` 冲突或国内域名阻断检查）；
   - **UDP `3478`**：自建 `derper` STUN 端口（如服务器本机还开启了 `ufw` 等防火墙，也需同步放行以上 4 个端口）。

2. **安装 Tailscale（若服务器无法直连 `tailscale.com`）**：

   从 `ltb16p` 通过 SSH 反向转发本地 Mihomo 代理（`127.0.0.1:7890`）完成安装：

   ```bash
   # 在 ltb16p 上带反向代理登录轻量云
   ssh -R 7890:127.0.0.1:7890 root@<轻量云公网IP>

   # 在轻量云终端临时走代理安装后清理 apt 代理配置
   printf 'Acquire::http::Proxy "http://127.0.0.1:7890";\nAcquire::https::Proxy "http://127.0.0.1:7890";\n' | sudo tee /etc/apt/apt.conf.d/99temp-proxy
   http_proxy=http://127.0.0.1:7890 https_proxy=http://127.0.0.1:7890 curl -fsSL https://tailscale.com/install.sh | sudo -E sh
   sudo rm -f /etc/apt/apt.conf.d/99temp-proxy
   ```

3. **登录并绑定公网 Peer Relay 入口**（国内云服务器网卡通常只有私网 IP，务必指定 `--relay-server-static-endpoints`）：

   ```bash
   sudo tailscale up --advertise-tags=tag:peer-relay --accept-dns=false --netfilter-mode=nodivert
   sudo tailscale set --relay-server-port=40000 --relay-server-static-endpoints="<轻量云公网IP>:40000"
   ```

   > `--accept-dns=false --netfilter-mode=nodivert` 可避免 Tailscale 改写服务器 DNS 并将 `ts-*` 规则链挂载到系统 `INPUT`/`FORWARD` 主链（防止拦截云厂商 `100.64.0.0/10` 内的内网服务）。因此出现的 `Warning: netfilter=nodivert; add iptables calls to ts-* chains manually.` 属于正常提示，不影响用户态监听 UDP `40000` 的 Peer Relay 与 `derper` 功能（外层已有云防火墙兜底）。

4. **同机编译安装 `derper` 并生成自签名 IP 证书**：

   确认服务器已安装 `golang` 与 `openssl`（若 Go 版本过旧可通过官方 tarball 安装较新 Go），在轻量云执行：

   ```bash
   # 1) 编译安装 derper（使用国内 Go 代理，无需经过 7890）
   GOPROXY=https://goproxy.cn,direct go install tailscale.com/cmd/derper@latest
   sudo install -m 0755 "$(go env GOPATH)/bin/derper" /usr/local/bin/derper

   # 2) 生成 10 年自签名 IP 证书并计算 sha256-raw 指纹
   export DERP_IP="<轻量云公网IP>"
   sudo mkdir -p /etc/derper
   sudo openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes \
     -keyout "/etc/derper/${DERP_IP}.key" \
     -out "/etc/derper/${DERP_IP}.crt" \
     -subj "/CN=${DERP_IP}" \
     -addext "subjectAltName=IP:${DERP_IP}"
   sudo chmod 600 "/etc/derper/${DERP_IP}.key"

   # 记录输出字符串中的 64 位小写 hex（稍后填入 ACL CertName: "sha256-raw:<HEX>"）
   openssl x509 -in "/etc/derper/${DERP_IP}.crt" -outform DER | sha256sum
   ```

5. **配置 `derper` systemd 常驻服务**：

   启用 `--verify-clients` 后，`derper` 会通过本地 `/var/run/tailscale/tailscaled.sock` 校验客户端身份，防止公网陌生人白嫖中继：

   ```bash
   # 确保当前终端已设置 DERP_IP（若重开 SSH 会话请先重新 export DERP_IP="<轻量云公网IP>"）
   : "${DERP_IP:?请先执行 export DERP_IP=<轻量云公网IP>}"

   sudo tee /etc/systemd/system/derper.service >/dev/null <<EOF
   [Unit]
   Description=Tailscale Custom DERP Server (IP self-signed)
   After=network-online.target tailscaled.service
   Wants=network-online.target
   Requires=tailscaled.service

   [Service]
   ExecStart=/usr/local/bin/derper -hostname=${DERP_IP} -certmode=manual -certdir=/etc/derper -a=:3443 -http-port=-1 -stun-port=3478 -verify-clients
   Restart=always
   RestartSec=5

   [Install]
   WantedBy=multi-user.target
   EOF

   sudo systemctl daemon-reload
   sudo systemctl enable --now derper.service
   sudo systemctl status derper.service
   ```

6. **按两步灰度切换 Tailscale 控制台 ACL（零断联风险）**：

   浏览器打开 Tailscale 官方管理后台 [Access Controls（https://login.tailscale.com/admin/acls）](https://login.tailscale.com/admin/acls) → **JSON editor**。在保留原有设备互通规则的基础上，合并 `tagOwners`、`derpMap` 与 `grants`：

   ```json
   {
     "tagOwners": {
       "tag:peer-relay": ["autogroup:admin"]
     },
     "derpMap": {
       "OmitDefaultRegions": false,
       "Regions": {
         "900": {
           "RegionID": 900,
           "RegionCode": "ali-sh",
           "RegionName": "Aliyun Custom DERP",
           "Nodes": [
             {
               "Name": "900a",
               "RegionID": 900,
               "HostName": "<轻量云公网IP>",
               "IPv4": "<轻量云公网IP>",
               "DERPPort": 3443,
               "STUNPort": 3478,
               "CertName": "sha256-raw:<64位小写SHA256>"
             }
           ]
         }
       }
     },
     "grants": [
       {
         "src": ["*"],
         "dst": ["*"],
         "ip": ["*"]
       },
       {
         "src": ["*"],
         "dst": ["tag:peer-relay"],
         "app": {
           "tailscale.com/cap/relay": []
         }
       }
     ]
   }
   ```

   - **第一步（灰度验证）**：先保持 `"OmitDefaultRegions": false` 保存 ACL，然后在 `ltb16p`、Windows `ltpt14p` **以及阿里云轻量云本机** 验证 Region `900`（TCP `3443`）连通性（两台客户端运行 `tailscale netcheck` 确认输出包含 `ali-sh` 且延迟为几十毫秒；轻量云本机执行 `curl -skI https://<轻量云公网IP>:3443/` 与 `tailscale netcheck`），同时查看 `journalctl -u derper.service` 确认无报错。因为阿里云自己的 `tailscaled`（Peer Relay）也必须能连上 `derper` 接收 `AllocateUDPRelayEndpointRequest` 信令，若轻量云 VPC 不支持访问自身公网 IP（hairpin 失败），切换 `OmitDefaultRegions: true` 后会导致 Peer Relay 静默失效：

     ```bash
     # 仅当阿里云本机 curl -skI https://<轻量云公网IP>:3443/ 超时（VPC 不支持公网 IP 回环）时添加；
     # 仅匹配本机出站 TCP 3443，不影响外部客户端与 UDP 3478/40000（如需持久化可并入下方 aliyun-internal-route.service）
     sudo iptables -t nat -A OUTPUT -d <轻量云公网IP>/32 -p tcp --dport 3443 -j REDIRECT --to-ports 3443
     ```

   - **第二步（彻底禁用官方 DERP）**：确认两端与阿里云本机都能连通 Region `900` 后，将 `"OmitDefaultRegions"` 改为 **`true`** 并保存，即彻底切断所有 Tailscale 官方中继。

   > **应急恢复说明**：启用 `"OmitDefaultRegions": true` 后，阿里云成为唯一的信令与中继单点。如果阿里云因宕机、续费过期或安全组异常导致全网失联，直接用手机或电脑打开 [Access Controls](https://login.tailscale.com/admin/acls) 将 `"OmitDefaultRegions"` 改回 `false` 即可秒级恢复官方 DERP 兜底。

### 2. 验证纯自建中继生效

在 `ltb16p` 或 Windows `ltpt14p` 上执行：

```bash
ractl status
tailscale debug derp-map | jq '{omit: .OmitDefaultRegions, regions: (.Regions | keys)}'
tailscale netcheck
tailscale ping <对端-Tailscale-IP>
tailscale status
```

预期结果：
- `ractl status` 显示 `Tailscale path : relay-only (direct UDP disabled)`；
- `tailscale debug derp-map` 仅包含自定义 Region `900` 且 `omit: true`；
- `tailscale netcheck` 仅检测 `Aliyun Custom DERP (ali-sh)` 并报告 UDP/IPv4 延迟；
- `tailscale ping` 与 `tailscale status` 显示路径为 `via peer-relay(<轻量云公网IP>:40000:...)`，既不出现 `direct`，也不出现官方海外 `via DERP(...)`。

### 3. 阿里云内网网段冲突修复（`apt update` 无法解析域名）

阿里云内网 DNS（`100.100.2.136` / `100.100.2.138`）与内网软件源 `mirrors.cloud.aliyuncs.com` 位于 `100.100.0.0/16`，而 Tailscale 默认接管整个 `100.64.0.0/10`，会造成**出站路由 + 入站防火墙双层冲突**：

- **出站路由层**：Tailscale 策略路由（优先级 `5270`）会把发往 `100.100.0.0/16` 的流量吸进 `tailscale0`；
- **入站防火墙层**：Tailscale 的 `ts-input` 链包含 `-A ts-input -s 100.64.0.0/10 ! -i tailscale0 -j DROP` 防欺骗规则，会把从 `eth0` 返回的阿里云内网 DNS/镜像源回包直接 `DROP`。

1. **添加更高优先级（`5200`）的内网路由规则**：

   若上方部署步骤 3 已传入 `--accept-dns=false --netfilter-mode=nodivert`，直接添加策略路由即可；若此前未加过这两个参数，可一并执行 `tailscale set` 补上：

   ```bash
   # 若步骤 3 未传入过这两个参数，先补上（已传入过可跳过此行）
   sudo tailscale set --accept-dns=false --netfilter-mode=nodivert

   sudo ip rule add to 100.100.0.0/16 lookup main priority 5200
   sudo apt update
   ```

2. **创建 systemd 服务开机持久化 `ip rule`（防止云主机重启后策略路由失效）**：

   `--accept-dns=false` 与 `--netfilter-mode=nodivert` 会由 `tailscaled` 自身持久化保存，systemd 服务只需持久化 `ip rule`：

   ```bash
   sudo tee /etc/systemd/system/aliyun-internal-route.service >/dev/null <<'EOF'
   [Unit]
   Description=Route Aliyun internal 100.100.0.0/16 via main table ahead of Tailscale
   After=network-online.target tailscaled.service
   Wants=network-online.target

   [Service]
   Type=oneshot
   RemainAfterExit=yes
   ExecStart=/bin/sh -c 'ip rule show | grep -q "to 100.100.0.0/16 lookup main" || ip rule add to 100.100.0.0/16 lookup main priority 5200'

   [Install]
   WantedBy=multi-user.target
   EOF

   sudo systemctl daemon-reload
   sudo systemctl enable --now aliyun-internal-route.service
   ```

> - 若执行 `apt update` 时仅 `pkgs.tailscale.com` 因国内直连海外源超时/失败，可将 `/etc/apt/sources.list.d/tailscale.list` 重命名为 `.bak` 暂存（日后升级 Tailscale 时再改回并临时走 `ssh -R` 代理）。
> - 若希望保留 `--netfilter-mode=on` 且不出现 `nodivert` 警告，可在 `INPUT` 链最前面（位于 `ts-input` 之前，避免插入 `ts-input` 内部后被 `tailscaled` 周期刷新覆盖）放行整个内网网段，并同样写入上述 systemd 服务的 `ExecStart` 中持久化：
>   ```bash
>   sudo iptables -I INPUT 1 -s 100.100.0.0/16 ! -i tailscale0 -j ACCEPT
>   ```

---

## 调试命令速查

```bash
# 远程服务总控与状态
ractl status
ractl on
ractl off
ractl auto on
ractl auto on --ssh
ractl auto off

# 无人值守开机与登录自锁屏日志
journalctl -u ractl-unattended.service -b
journalctl --user -u ractl-unattended-session.service -b

# Tailscale 节点、DERP 地图与中继路径检查
tailscale status
tailscale netcheck
tailscale ping <Windows-Tailscale-IP>
sudo tailscale debug peer-relay-servers
systemctl show tailscaled.service -p Environment -p EnvironmentFiles

# 轻量云自建 derper 服务日志（在阿里云端执行）
journalctl -u derper.service -f

# Sunshine 服务状态与日志
systemctl --user status sunshine.service
journalctl --user -u sunshine.service -f

# Niri 显示器输出检查与唤醒
niri msg outputs
niri msg action power-on-monitors

# 检查 Intel / NVIDIA DRM 节点与直通状态
ls -l /dev/dri/by-path/
```
