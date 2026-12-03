# 远程访问（Tailscale + Sunshine + Moonlight / SSH + Mosh）

本文档记录出差场景下 **Windows 控制端** 远程连接 **NixOS 被控端（`LTB16P`，Niri Wayland + Intel/NVIDIA 双显卡）** 的完整配置与使用方案。

相关系统模块分布如下：

- [`system/services/tailscale.nix`](../system/services/tailscale.nix) — 按需启停的 Tailscale VPN 服务
- [`system/services/sunshine.nix`](../system/services/sunshine.nix) — 基于 KMS 抓屏与 Intel VA-API 硬编的 Sunshine 串流服务
- [`system/services/mihomo.nix`](../system/services/mihomo.nix) — TUN 模式下对 Tailscale 网段的路由与规则排除
- [`system/services/others.nix`](../system/services/others.nix) — 仅公钥登录的 OpenSSH 与 Mosh 服务端
- [`system/modules/opengl.nix`](../system/modules/opengl.nix) — Intel 核显视频编解码驱动（`intel-media-driver`、`vpl-gpu-rt`）
- [`system/tools/remote-access.nix`](../system/tools/remote-access.nix) — `remote-access` 一键启停与状态检查工具

> 关于 NVIDIA 独显热直通与 Looking Glass 详情，见 [passthrough.md](./passthrough.md)。

## 架构与设计原则

```text
Windows 控制端 (Tailscale + Moonlight + Windows Terminal / WSL2)
         │
         │  Tailscale WireGuard P2P 加密隧道（仅经由 tailscale0）
         ▼
LTB16P 被控端 (NixOS + Niri + Intel 核显 + Mihomo)
   ├── 图形开发通道：Sunshine（KMS 抓屏 + Intel VA-API 硬编）
   │        └── 适用于 Rust GUI 调试、浏览器、桌面交互，支持 Noctalia 锁屏直接解锁
   └── 终端/救命通道：OpenSSH（端口 22 / 2200）+ Mosh
            └── 适用于弱网编码、Cargo 构建、端口转发、以及图形异常时远程排查
```

| 组件            | 角色                       | 设计说明                                                                                  |
| --------------- | -------------------------- | ----------------------------------------------------------------------------------------- |
| **Tailscale**   | 组网与加密隧道             | 仅开启 UDP `41641` 用于 NAT 打洞，信任 `tailscale0`；通过 `--accept-dns=false` 避免 DNS 冲突 |
| **Sunshine**    | 远程桌面推流服务端         | `capSysAdmin = true`（KMS 抓屏，无 Wayland 授权弹窗），`openFirewall = false` 禁止局域网暴露 |
| **Moonlight**   | Windows 控制端串流客户端   | 硬件解码，支持客户端自适应分辨率与全屏快捷键捕获                                          |
| **OpenSSH/Mosh**| 命令行开发与兜底恢复通道   | `Mosh` 不开放公网/局域网防火墙，仅经由 `tailscale0` 可达，抗弱网切换不断线                |

### 核心不变量

1. **平时零后台占用（按需启停）**：`tailscaled.service` 与用户级 `sunshine.service` 均配置为 `autoStart = false`，开机或登录桌面不会自启，平时对内存、CPU、网络路由无任何影响；需要时通过 `remote-access on/off` 控制。
2. **不占用 NVIDIA 独显**：Sunshine 绑定 Intel 核显渲染节点（`/dev/dri/by-path/pci-0000:00:02.0-render`）走 VA-API 硬编，不触碰 NVIDIA 显卡，避免与 `libvirt` VFIO GPU 热直通的 `fuser -k -9 /dev/nvidia*` 冲突。
3. **与 Mihomo TUN 模式共存**：`mihomo.nix` 在 `tun.route-exclude-address` 与分流 `rules` 中排除了 `100.64.0.0/10` 与 `fd7a:115c:a1e0::/48`，且 Tailscale 禁用 DNS 接管；同时由于 `tailscaled` 会给自身流量打 `fwmark 0x80000`（`ip rule` 优先级 `5210`，高于 Mihomo TUN 的 `9002`）从而绕过透明代理，`tailscale.nix` 在启用 `mo.system.mihomo` 时会自动为 `tailscaled` 注入 `HTTP_PROXY`/`HTTPS_PROXY=http://127.0.0.1:7890`（控制面 HTTPS 走 Mihomo 代理，WireGuard P2P UDP 仍直出物理网卡）。
4. **安全边界**：`services.sunshine.openFirewall = false` 且 `programs.mosh.openFirewall = false`，仅信任 `tailscale0` 接口，不在局域网或公网暴露串流与 Mosh 端口。

---

## 被控端（Host：`LTB16P` NixOS）

### 1. Host 开关配置

在 [`hosts/LTB16P/default.nix`](../hosts/LTB16P/default.nix) 的 `mo.system` 下已开启：

```nix
mo.system = {
  mosh = true;
  tailscale.enable = true;
  sunshine = {
    enable = true;
    adapterName = "/dev/dri/by-path/pci-0000:00:02.0-render";
    primaryOutput = "eDP-1";
  };
};
```

可用选项定义见 [`hosts/options.nix`](../hosts/options.nix)：

- `mo.system.tailscale.autoStart` / `mo.system.sunshine.autoStart`：默认为 `false`；若需长期固定开机自动就绪，可设为 `true`。
- `mo.system.sunshine.primaryOutput`：指定单屏集中模式下保留的主显示输出（`LTB16P` 为 `"eDP-1"`），连入时自动关闭其他副屏，断开后自动恢复。
- `mo.system.sunshine.settings`：可覆盖或补充 `services.sunshine.settings`（例如双屏模式下通过 `output_name` 指定默认抓取哪块屏）。

### 2. 首次初始化步骤

1. **应用 NixOS 配置**：

   ```bash
   sudo nixos-rebuild switch --flake .#LTB16P
   ```

2. **启动远程服务并登录 Tailscale**：

   ```bash
   remote-access on
   # 首次使用若提示未登录，按提示执行认证（保持 --accept-dns=false）：
   sudo tailscale up --accept-dns=false
   remote-access status
   ```

   记录输出中的 `Tailscale IPv4`（例如 `100.x.y.z`）。

3. **初始化 Sunshine 管理员账号**：

   - 在被控端本机浏览器访问 `https://localhost:47990`，设置 Sunshine Web UI 用户名与密码。
   - **注意**：由于 Sunshine 配置与 `apps.json` 已由 Nix 声明式生成，Web UI 中部分配置项为只读；Web UI 主要用于初始化凭据与输入 Moonlight 配对 PIN 码。

### 3. 日常启停管理

以普通用户运行（不要带 `sudo` 包装，`tailscaled` 权限会在内部按需提权）：

```bash
remote-access on      # 启动 tailscaled（自动设置 --accept-dns=false）与 sunshine.service
remote-access status  # 查看 tailscaled / sunshine 状态、Tailscale IPv4、SSH 端口与 Mosh 状态
remote-access off     # 停止 sunshine.service 与 tailscaled.service
```

### 4. Sunshine 暴露的应用项说明

[`system/services/sunshine.nix`](../system/services/sunshine.nix) 通过 `sunshine-niri-prep` 提供了三个 Moonlight 入口：

| 应用名称                      | 适用场景                                     | 行为说明                                                                                                                                      |
| ----------------------------- | -------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| **Desktop**                   | 默认推荐，单屏集中（保留 `eDP-1`）           | 连入时执行 `single-start`：保留 `eDP-1` 并临时关闭其他副屏（如 `DP-1`），Niri 自动把副屏窗口全部汇总到 `eDP-1`；断开时执行 `single-stop` 自动恢复双屏。 |
| **Desktop (Auto Resolution)** | 单屏集中 + 希望主屏分辨率匹配客户端比例时     | 先切为单屏（保留 `eDP-1`），再记录当前 `mode` 与 `scale` 到 `$XDG_RUNTIME_DIR/sunshine-niri-state.json`；若硬件模式支持客户端分辨率则切换，断开时恢复分辨率并恢复双屏。 |
| **Desktop (Keep Dual Monitor)** | 希望保持双屏同时亮起不关闭副屏时             | 连入前仅执行 `wake`（`niri msg action power-on-monitors`），不关闭任何显示器；若部分窗口在另一块屏上，可用 Niri `Mod+Ctrl+H/L` 或 `Mod+Shift+Ctrl+H/L` 切换/搬移。 |

> 若笔记本内置屏（`eDP-1`）EDID 仅提供 `3200x2000`，而客户端为 `1920x1080`（16:9），`Auto Resolution` 找不到完全匹配的硬件模式时会安全跳过切换，不会破坏现有布局。

### 5. 出差离家前检查清单

1. **电源与网络**：插好电源适配器；家里条件允许优先插**有线网线**，避免无线网卡节能休眠。
2. **屏幕与盖子状态**：保持半合盖或开盖，**不要拔显示器**；**不要使用 `Mod+Shift+P`（`power-off-monitors`）**——KMS 抓屏需要活跃显示输出，直接把屏幕物理亮度调至最低（`0%`）即可达到护屏省电效果。
3. **启动服务并锁屏**：

   ```bash
   remote-access on
   remote-access status
   ```

   确认 `tailscaled.service` 与 `sunshine.service` 均为 `active` 后，按 `Mod+Alt+L`（或执行 `noctalia msg session lock`）正常锁屏即可。
4. **外网实测（强烈建议）**：出发前用手机开热点给 Windows 笔记本连上，完整验证一次 `SSH 登录 → Moonlight 连接 → 解锁 Noctalia → 运行 GUI 程序`。

---

## 控制端（Client：Windows 笔记本）

### 1. 软件安装

1. **Tailscale for Windows**：安装并登录与 `LTB16P` 相同的 Tailscale 账号。
2. **Moonlight PC Client**：安装 Windows 版 Moonlight（用于图形界面与 Rust GUI 开发调试）。
3. **Windows Terminal / WSL2（可选 `LTPT14P`）**：用于 SSH 与 Mosh 终端连接。

### 2. 首次 Moonlight 配对

1. 在 Windows 确认 Tailscale 已连接，能够看见 `LTB16P` 的 Tailscale IPv4（如 `100.x.y.z`）。
2. 打开 Moonlight → 点击右上角 **Add PC** → 输入 `LTB16P` 的 Tailscale IPv4。
3. 点击已添加的卡片会弹出 4 位 **PIN 码**。
4. 在 `LTB16P` 本机浏览器打开 `https://localhost:47990` 进入 **PIN** 页面输入配对码并提交。
   - 若人已在外地通过 SSH 远程配对，可在 Windows 端做本地端口转发后用浏览器打开 `https://localhost:47990`：

     ```bash
     ssh -p 2200 -L 47990:127.0.0.1:47990 marcus@<LTB16P-Tailscale-IP>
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

可在 Windows（或 WSL2 `LTPT14P`）的 `~/.ssh/config` 中增加一项（`LTB16P` OpenSSH 监听 `22` 与 `2200`，仅公钥认证）：

```sshconfig
Host ltb16p-remote
    HostName <LTB16P-Tailscale-IP>
    Port 2200
    User marcus
    IdentityFile ~/.ssh/id_ssh
    ServerAliveInterval 30
    ServerAliveCountMax 3
```

常用连接方式：

```bash
# 1. 标准 SSH 连接
ssh ltb16p-remote

# 2. 弱网 / 高铁 / 切 Wi-Fi 不断线（在 WSL2 或 Linux 控制端使用 Mosh）
mosh --ssh="ssh -p 2200 -i ~/.ssh/id_ssh" marcus@<LTB16P-Tailscale-IP>

# 3. 本地端口转发（例如在 Windows 浏览器调试被控端运行的本地 Web/API 服务）
ssh -N -L 8080:127.0.0.1:8080 ltb16p-remote
```

### 6. 剪贴板与文件传输

Moonlight 本身不原生同步主机与客户端剪贴板，推荐结合 Tailscale 使用以下方式：

- **传输文件**：直接使用 `scp` / `rsync`：

  ```bash
  scp -P 2200 ./local-file marcus@<LTB16P-Tailscale-IP>:~/downloads/
  ```

- **单向/快速传文本**：通过 SSH 管道读写 Wayland 剪贴板：

  ```bash
  # 把控制端文本写入被控端剪贴板
  echo "some text" | ssh ltb16p-remote "WAYLAND_DISPLAY=wayland-1 wl-copy"
  ```

- **图形双向剪贴板与文件（可选）**：`LTB16P` 已启用 `programs.kdeconnect.enable = true`；Windows 端安装 **KDE Connect** 后手动按 Tailscale IP 添加设备即可自动同步剪贴板。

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

### 1. 连接卡顿、RTSP 握手超时或延迟高（走了海外 DERP 中继）

在控制端或被控端运行 `tailscale status` 或 `tailscale ping <对端>`：

- 若显示 `direct <IP>:<PORT>`，说明已 P2P UDP 打洞直连。
- 若持续显示 `via DERP(...)` 且延迟高（如 >500ms）或伴随丢包，Moonlight 常在启动串流时报错 **RTSP handshake（TCP 48010 / UDP 48000 / UDP 48010）**，同时 Sunshine 日志会出现 `Initial Ping Timeout`：
  - **被控端路由器（治本）**：在家里路由器开启 **IPv6**（使 `LTB16P` 获取全局 IPv6 地址，与手机热点/公网 IPv6 直连）或开启 **UPnP / UDP `41641` 端口转发** 给 `LTB16P`，这样即使控制端处于手机热点等对称 NAT（`MappingVariesByDestIP: true`）也能直连。
  - **Windows 控制端代理排除**：若 Windows 端开启了 Mihomo/Clash，需配置进程直连与 Tailscale 网段排除（注意：`DOMAIN-SUFFIX,tailscale.com,DIRECT` 不要照搬到 `LTB16P` Linux 端，否则控制面连接会重新超时）：
    - `tun.route-exclude-address` 排除 `100.64.0.0/10`、`fd7a:115c:a1e0::/48`
    - 规则补充 `PROCESS-NAME,tailscaled.exe,DIRECT`、`PROCESS-NAME,tailscale-ipn.exe,DIRECT`、`IP-CIDR,100.64.0.0/10,DIRECT,no-resolve`
  - **弱网临时缓解 / 兜底**：降低 Moonlight 码率至 `8 ~ 12 Mbps`、切为 `60 FPS`，纯写代码改用 SSH / Mosh；长期需要可自建低延迟私有 DERP。

### 2. Sunshine 提示 `Failed to gain CAP_SYS_ADMIN` / `Unable to find display or encoder`

原因：在 NixOS 上，`CAP_SYS_ADMIN` 权限挂在 `/run/wrappers/bin/sunshine` 上。若在 Sunshine Web UI 中触发进程内重启（如首次保存配置或点重启按钮），进程会直接 `exec` 无权限的底层二进制从而丢失 `CAP_SYS_ADMIN`，导致 KMS 抓屏与所有编码器探测失败、Moonlight 显示设备离线。

解决：通过 systemd 重新拉起即可恢复 wrapper 权限，**以后不要在 Web UI 内直接点重启**：

```bash
systemctl --user restart sunshine.service
```

### 3. Moonlight 连上后黑屏，但 SSH 正常

通常是因为离家前误触了 `Mod+Shift+P`（DPMS 断开了显示器输出）或 Sunshine 用户服务异常：

```bash
# 通过 SSH 登录 LTB16P 唤醒显示器并检查 Sunshine
sock="$(ls -1 /run/user/$(id -u)/niri.*.sock | head -n1)"
NIRI_SOCKET="$sock" niri msg action power-on-monitors
systemctl --user restart sunshine.service
```

### 4. 双屏环境下 Sunshine 默认抓到了不想看的屏幕

`LTB16P` 当前同时连接内置屏（`eDP-1`）与外接 4K 屏（`DP-1`）时，可查看 Sunshine 识别到的 KMS 输出编号：

```bash
journalctl --user -u sunshine.service -n 100 --no-pager | grep -iE 'output|display|crtc'
```

然后在 `hosts/LTB16P/default.nix` 的 `mo.system.sunshine.settings` 中固定目标屏幕索引（例如 `output_name = 0;` 或 `1;`），重新 `nixos-rebuild switch` 即可。

### 5. 串流时 CPU 占用飙高（疑似回退软编）

确认 Sunshine 使用了 Intel 核显 VA-API：

```bash
# 检查日志中是否选择了 vaapi 编码器
journalctl --user -u sunshine.service -n 100 --no-pager | grep -iE 'vaapi|encoder|pci-0000:00:02.0'
```

也可检查渲染节点权限与驱动包是否生效（需确认当前用户属于 `video` / `render` 组，且 `/run/opengl-driver/lib/dri/iHD_drv_video.so` 存在）。

### 6. `keyd` 键位双重映射

`LTB16P` 配置了 `keyd`（默认不自启，见 [`system/services/keyd.nix`](../system/services/keyd.nix)）。如果远程前在主机手动启动了 `keyd`，且 Windows 控制端自身也做过 `CapsLock ↔ Esc` 映射，可能出现连续两次改键。远程期间建议只在一端保留映射（通常临时关闭一端即可）。

### 7. 异常断线后分辨率或副屏状态未恢复

若客户端非正常断线导致未触发 `single-stop` / `adapt-stop`，可在桌面执行 `Mod+P` 打开 `niri-display-settings` 调整，或通过 SSH 删除残余状态并手动恢复外接屏与分辨率：

```bash
rm -f "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sunshine-niri-state.json" \
      "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sunshine-niri-disabled-outputs.json"
niri msg output DP-1 on
niri msg output eDP-1 mode 3200x2000@165.001
niri msg output eDP-1 scale 1.5
```

---

## 调试命令速查

```bash
# 远程服务总控与状态
remote-access status
remote-access on
remote-access off

# Tailscale 节点与打洞路径检查
tailscale status
tailscale ping <Windows-Tailscale-IP>

# Sunshine 服务状态与日志
systemctl --user status sunshine.service
journalctl --user -u sunshine.service -f

# Niri 显示器输出检查与唤醒
niri msg outputs
niri msg action power-on-monitors

# 检查 Intel / NVIDIA DRM 节点与直通状态
ls -l /dev/dri/by-path/
```
