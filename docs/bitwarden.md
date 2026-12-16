# Bitwarden / Vaultwarden 密码管理与密钥安全注入

本文档记录本仓库中**自托管密码管理器（Vaultwarden）**与**命令行按需密钥注入（`rbw` + `secrun`）**的整体架构、公网部署方式、多端客户端配置（手机 / 网页插件 / 桌面 / WSL2 CLI）以及 Chromium Google 凭据配置说明。

相关模块分布如下：

- [`hosts/options.nix`](../hosts/options.nix) — `mo.system.vaultwarden`、`mo.programs.bitwarden`、`mo.programs.chromium` 选项定义
- [`system/services/vaultwarden.nix`](../system/services/vaultwarden.nix) — `rackvps` 上的 Vaultwarden 服务、SQLite 自动备份与常驻 Nginx HTTPS 反向代理
- [`system/tools/secrun.nix`](../system/tools/secrun.nix) / [`system/tools/secrun.py`](../system/tools/secrun.py) — `secrun` 按需密钥注入器与 `libnodump.so`（`PR_SET_DUMPABLE=0`）
- [`home/bitwarden.nix`](../home/bitwarden.nix) / [`home/wsl-pinentry.py`](../home/wsl-pinentry.py) — Bitwarden Desktop、`rbw` 与桌面/WSL2 Pinentry 适配
- [`system/modules/chromium/default.nix`](../system/modules/chromium/default.nix) — Chromium Bitwarden 扩展与 `GOOGLE_*` 冷启动按需注入
- [`home/firefox.nix`](../home/firefox.nix) — Firefox Bitwarden 扩展声明与内置密码保存禁用策略
- [`home/niri/default.nix`](../home/niri/default.nix) — Niri 下 `pinentry-qt` 弹窗浮动规则

---

## 一、分层密钥边界设计

本仓库将全部密钥严格划分为两层，避免个人/开发密钥像系统密钥一样在同 UID 下裸奔：

| 层级 | 保管方案 | 适用密钥 | 保护边界 |
|---|---|---|---|
| **系统无人值守 / 高危根密钥** | `sops-nix`（`*_ma`） | `ID_GITHUB`、`ID_SSH`、`SSL_CF_*`、`PG_INITIAL`、`MIHOMO_PROVIDER` | 仅 `root` 或专属服务用户（`nginx`/`postgres`）`0400` 可读；SSH 由 `sshctl` 验签后注入内存 `ssh-agent`（`confirm=yes`） |
| **人类交互与日常软件密钥** | **Vaultwarden + `rbw` + `secrun`** | 账号密码、TOTP、开发/AI/云 API Keys、Chromium `GOOGLE_*` | 加密存储在自建 Vaultwarden；CLI 不使用持久环境变量，必须经 Pinentry 人工解锁、`secrun` 解析后立刻锁定再启动目标程序 |
| **低敏公开元数据** | `sops-nix`（`*_ua` / 零权限） | `VPS_*_IP`/`PORT`、公开仓库限流用 `ACCESS_TOKEN` | 仅主机连接信息或零写权限限流 Token |

---

## 二、公网服务端部署（`rackvps`）

### 1. 公网常驻 HTTPS 架构（无需手工或临时反代）

在 [`hosts/rackvps/default.nix`](../hosts/rackvps/default.nix) 中开启 `mo.system.vaultwarden.enable = true` 后，[`system/services/vaultwarden.nix`](../system/services/vaultwarden.nix) 会自动向 `mo.system.nginx.virtualHosts."vault.akiron.dev"` 注入完整虚拟主机配置，再由 [`system/services/nginx.nix`](../system/services/nginx.nix) 自动合并 Cloudflare Origin SSL 证书并开放 `80`/`443` 端口：

```text
手机 App / 浏览器插件 / Bitwarden Desktop / rbw CLI (公网任意位置)
                        │
                        │ HTTPS (443) + WebSocket (/notifications/hub)
                        ▼
               Cloudflare Proxy（橙色云朵）
                        │  SSL 模式: Full (strict)
                        │  真实访客 IP 头: CF-Connecting-IP
                        ▼
        rackvps Nginx (/run/secrets/SSL_CF_PEM & SSL_CF_KEY)
                        │  proxyPass + proxyWebsockets + proxy_read_timeout 3600s
                        ▼
      Vaultwarden (127.0.0.1:8222, SQLite + 每日 /var/backup/vaultwarden)
```

> 为什么不在 `hosts/rackvps/default.nix` 的 `nginx.virtualHosts` 里重复手写 `vault.akiron.dev`？  
> 因为 `vaultwarden.nix` 与 `hosts/rackvps/default.nix` 通过 NixOS 模块系统的 `mkMerge` 自动合并到同一份 `services.nginx.virtualHosts`，这样既避免端口/域名修改时多处不一致，也能确保证书、WebSocket、超时和防索引头统一生效。

已默认启用的服务特性：
- **实时推送（WebSocket）**：反代 `/notifications/hub` 与 `/notifications/anonymous-hub` 并设置 `proxy_read_timeout 3600s`，确保手机端、网页插件、桌面端数据变更实时同步。
- **反爬虫与真实 IP**：自动附加 `X-Robots-Tag: noindex, nofollow`，并通过 `IP_HEADER = "CF-Connecting-IP"` 记录真实客户端 IP。
- **数据持久化与每日备份**：数据目录位于 `/var/lib/vaultwarden`，每日 `23:00` 由 `backup-vaultwarden.timer` 自动使用 SQLite 在线备份到 `/var/backup/vaultwarden`（不锁库、不中断服务）。

### 2. Cloudflare DNS 与部署步骤

1. **Cloudflare 控制台设置**：
   - **DNS**：添加一条 `vault`（即 `vault.akiron.dev`）的 `A`（及可选 `AAAA`）记录指向 `rackvps`，**开启橙色云朵代理（Proxied）**。
   - **SSL/TLS**：加密模式设为 **Full (strict)**（与服务器使用的 Cloudflare Origin 证书匹配；若使用其他代理或直连，须确保客户端信任对应证书）。
   - **Network**：确认 **WebSockets** 为开启状态。
2. **构建并部署 `rackvps`**：
   - 首次注册账号时，临时在 `hosts/rackvps/default.nix` 打开允许注册：
     ```nix
     vaultwarden = {
       enable = true;
       domain = "vault.akiron.dev";
       signupsAllowed = true;
     };
     ```
   - 在 `rackvps` 重建系统后，使用浏览器访问 `https://vault.akiron.dev` 注册你的主账号并启用两步验证（2FA）。
   - **注册完成后立即移除 `signupsAllowed = true;`（恢复默认 `false`）并再次重建 `rackvps`**，防止公网任意访客注册占用实例。
   - 如后续需要开启 `/admin` 后台管理页面，可通过 `mo.system.vaultwarden.environmentFile` 传入含 `ADMIN_TOKEN=...`（建议使用 `vaultwarden hash` 生成的 Argon2id 哈希）的环境变量文件。

---

## 三、多端客户端与浏览器自动填充

### 1. 手机端（iOS / Android 官方 Bitwarden App）

因为 `vault.akiron.dev` 通过公网 HTTPS 常驻暴露，手机端在蜂窝网络和 Wi-Fi 下均可直接同步，无需额外 VPN：

1. 安装官方 **Bitwarden** 移动端 App。
2. 在登录页底部找到 **“Logging in on: bitwarden.com”**（正在登录到），切换为 **Self-hosted（自托管）**。
3. Server URL 填写 `https://vault.akiron.dev`，输入邮箱与主密码登录。
4. 在系统设置中将自动填充服务设为 **Bitwarden**。

### 2. 网页端（Chromium & Firefox 扩展自动填充）

两款浏览器均已通过 Nix 声明式自动安装官方 Bitwarden 扩展，并已禁用浏览器原生密码保存功能（避免冲突或明文落盘）：

- **Chromium**（[`system/modules/chromium/default.nix`](../system/modules/chromium/default.nix)）：已通过 `programs.chromium.extensions` 声明官方扩展 ID `nngceckbapebfimnlniiiahkandclblb`，并配合 `PasswordManagerEnabled = false` / `PasswordManagerBlocklist = [ "*" ]`。
- **Firefox**（[`home/firefox.nix`](../home/firefox.nix)）：当 `mo.programs.bitwarden.enable = true` 时，通过 `programs.firefox.policies` 安装 `{446900e4-71c2-419f-a6a7-df9c091e268b}` 并固定到工具栏，同时关闭浏览器内建 `OfferToSaveLogins` 与 `PasswordManagerEnabled`。

登录方式与手机端相同：点击工具栏上的 Bitwarden 图标 → 在服务器下拉菜单选 **Self-hosted / 自托管** → 输入 `https://vault.akiron.dev`。

### 3. 桌面端与 CLI（`ltb16p` / `ltpt14p`）

主机配置开启方式：

- **`ltb16p`（Niri Wayland 桌面）**：自动安装 `bitwarden-desktop`、`rbw`、`secrun` 与 `desktop-pinentry`（基于 `pinentry-qt` 并以浮动窗口弹出）。
- **`ltpt14p`（WSL2）**：自动安装 `rbw`、`secrun` 与 `wsl-pinentry`（通过 `WSL_INTEROP` 唤起 Windows 原生掩码密码弹窗）。

首次初始化 CLI（`rbw`）：

```bash
# 设置登录邮箱（base_url / lock_timeout / pinentry 已由 Home Manager 自动维护）
rbw config set email your-name@example.com

# 登录并首次拉取加密库
rbw login
rbw sync

# 验证条目列表
rbw ls
```

> 若希望连邮箱也一并声明化，可在对应主机配置中设置 `mo.programs.bitwarden.email = "your-name@example.com";`（此时 `~/.config/rbw/config.json` 将转为 Nix store 只读链接）。

---

## 四、`secrun` 命令行安全注入指南

### 为什么不用官方 `bw` CLI？

官方 `bw` 在 CLI 下强依赖 `export BW_SESSION=...`。在开发机场景中，同 UID 下的恶意包（`npm`/`pip`/`cargo` 生命周期脚本）或 AI Agent 只要从当前 shell 环境变量继承了 `BW_SESSION`，就能静默拖取整个密码库。

### `secrun` 的安全机制

1. **无持久 Session Token**：底层使用 `rbw` + `rbw-agent` 内存守护进程，解锁必须经过带外图形弹窗（`pinentry-qt` / Windows WinForms）人工输入主密码。
2. **最小窗口期（先锁定再执行）**：`secrun` 在调用 `os.execvpe` 启动目标程序**之前**（默认情况，以及出错 `finally` 中）立即执行 `rbw lock`，运行中的目标进程与子进程无法再读取密码库里的其他条目。
3. **`--no-dump` 防 `/proc/<pid>/environ` 偷看**：通过 `LD_PRELOAD` 注入 `libnodump.so` 调用 `prctl(PR_SET_DUMPABLE, 0)`，将子进程的 `/proc/<pid>/environ` 与 `/proc/<pid>/mem` 所有者变为 `root:root`，同 UID 其他进程与 `ptrace` 均无法读取注入进去的环境变量。

### CLI 用法与 URI 语法

```text
secrun [OPTIONS] [--] <command> [args...]
```

| 参数 | 说明 |
|---|---|
| `-e, --env KEY=VALUE` | 设置环境变量或 `rbw://` 引用（可多次指定） |
| `-f, --env-file PATH` | 从模板文件批量读取 `KEY=VALUE`（支持 `#` 注释、`export `、引号） |
| `--folder FOLDER` | 为未指定 `?folder=` 的 `rbw://` 引用提供默认文件夹 |
| `--no-dump` | 注入 `libnodump.so` 保护运行中普通 CLI/服务进程的环境变量与内存（不适用于使用 `CLONE_NEWUSER` 命名空间沙箱的 Chromium/Electron） |
| `--keep-unlocked` | 执行完保持 `rbw` 解锁（默认执行前自动 `rbw lock`） |
| `--sync` | 解析前先执行一次 `rbw sync` |

`rbw://` 引用语法：`rbw://<item>[/<field>][?folder=<folder>]`（含 `/`、空格等特殊字符时按 URL 编码，如 `%20`、`%2F`）。

- `rbw://openai` — 读取 `openai` 条目的密码（`password`）
- `rbw://chromium-google/GOOGLE_API_KEY` — 读取自定义字段或内建字段（如 `username`、`notes`）
- `rbw://github/totp?folder=work` — 读取 `work` 文件夹下 `github` 条目的 TOTP 验证码

### 常用示例

```bash
# 1. 启动 AI CLI 或云工具，用后即锁且隐藏 /proc/environ
secrun --no-dump -e OPENAI_API_KEY=rbw://openai -- opencode

# 2. 使用可提交到 Git 仓库的安全 .env 模板文件（无明文）
cat > .env.secrun <<'EOF'
# 仅保存条目路径引用，不含密钥明文
DATABASE_URL=rbw://dev-postgres/url?folder=dev
API_SECRET=rbw://my-service/api_secret?folder=dev
EOF

secrun --no-dump -f .env.secrun -- ./start.sh
```

---

## 五、Chromium Google 凭据配置

Chromium 的账号同步与 Google API 凭据依赖 Bitwarden：冷启动时由启动器通过 `secrun` 从 `rbw` 按需读取并注入环境，随后在启动 Chromium 前立即执行 `rbw lock`，不在磁盘或常驻环境变量中保留明文密钥。（启动 Chromium 时不启用 `--no-dump`，因为 Linux 下 `PR_SET_DUMPABLE=0` 会令 `/proc/self/{uid_map,gid_map,setgroups}` 归属 `root`，导致 Chromium/Electron 的非特权 `CLONE_NEWUSER` 沙箱启动失败。）

1. **在 Bitwarden 中录入条目**：
   - 新建一个 Login / Secure Note 条目，默认名称为 **`chromium-google`**（可通过 `mo.programs.chromium.googleCredentialsItem` 自定义，设为 `null` 则禁用注入）。
   - 添加 3 个自定义文本/隐藏字段（Custom Fields，字段名必须严格一致）：
     - `GOOGLE_API_KEY`
     - `GOOGLE_DEFAULT_CLIENT_ID`
     - `GOOGLE_DEFAULT_CLIENT_SECRET`
2. **同步并冷启动验证**：
   ```bash
   rbw sync
   chromium
   ```
   - 冷启动时会弹出 `pinentry-qt` 要求解锁，读取 3 个字段后 `rbw` 立即自动锁定并拉起 Chromium。
   - 已打开 Chromium 后，点击外部链接或新开窗口会检测 `SingletonLock` 对应进程存活，直接转发到现有实例，**不会重复弹密码窗**。
   - 如需临时跳过 Google 凭据注入直接启动，可执行：`CHROMIUM_SKIP_GOOGLE_SECRETS=1 chromium`。

---

## 六、常见问题排查

| 现象 | 原因与处理方式 |
|---|---|
| `secrun: Empty secret returned for rbw://...` | 目标条目的指定字段不存在或为空，检查 Bitwarden 字段名拼写是否完全一致，并执行 `rbw sync` 刷新本地缓存 |
| 修改 `home/bitwarden.nix` 后弹窗样式或 URL 没更新 | 查看 `~/.config/rbw/config.json` 是否已刷新；若 `rbw-agent` 仍在运行，可执行 `rbw stop-agent` 让其按新配置重启（`ensureRbwConfig` 在配置变更时会自动执行） |
| 手机/浏览器插件连不上 `https://vault.akiron.dev` | 确认 `rackvps` 已完成重建且 `systemctl status vaultwarden nginx` 正常；确认 Cloudflare DNS 代理已启用且 SSL 模式为 **Full (strict)** |
| `rbw sync` / `rbw login` 在 WSL2 未弹窗 | 检查 Windows 侧电源/会话及 `/run/WSL/*_interop` 是否正常；可执行 `printf 'GETPIN\nBYE\n' \| wsl-pinentry` 验证 Windows 弹窗桥接 |
