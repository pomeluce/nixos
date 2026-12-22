# NixOS Configuration

Personal NixOS configuration managed as a flake, with NixOS system modules, Home Manager user modules, sops-nix secrets, overlays, and reusable project templates.

This repository is written as a semi-public configuration manual: it documents structure, workflows, and module responsibilities, while avoiding secret values, private tokens, and sensitive service details.

## Overview

Key characteristics:

- **Flake-based** — reproducible inputs are pinned in `flake.lock`.
- **flake-parts** — `flake.nix` delegates host generation, overlays, checks, and templates to focused modules.
- **Multi-host** — each host gets both `nixosConfigurations.<host>` and `homeConfigurations.<host>` outputs.
- **Home Manager** — user environment, shells, editors, desktop apps, and dotfiles are declared under `home/`.
- **sops-nix** — encrypted secrets are split by category under `secrets/` and wired into system/home modules.
- **Custom option namespace** — host-specific choices are centralized under `mo.*` in `hosts/options.nix`.
- **Templates** — reusable development templates are exposed through flake templates.

## Repository Layout

```text
.
├── flake.nix              # Flake entry point; wires inputs, hosts, overlays, templates and checks
├── flake.lock             # Locked flake inputs
├── hosts/                 # Host list, shared options, common defaults, host-specific configs
│   ├── hosts.nix          # Declarative host registry used to generate flake outputs
│   ├── default.nix        # Host factory for NixOS + Home Manager outputs
│   ├── options.nix        # Custom mo.* option schema
│   ├── common.nix         # Shared defaults for all hosts
│   ├── ltb16p/            # Laptop / desktop host
│   ├── ltpt14p/           # Workstation / WSL-oriented host
│   └── rackvps/           # Server / VPS host
├── home/                  # Home Manager modules
│   ├── default.nix        # Home Manager module entry point
│   ├── ssh.nix            # SSH config and SSH key activation
│   ├── sops.nix           # Home-scoped secrets
│   ├── devspace.nix       # Devspace directory bootstrap
│   ├── agentic/           # Agentic CLI tools, instructions, and shared skills
│   ├── terminal/          # Terminal emulator modules
│   ├── maven.nix          # Maven settings
│   ├── jetbrains/         # JetBrains settings and local support files
│   └── typora/            # Typora config and styles
├── system/                # NixOS modules and services
│   ├── default.nix        # NixOS module entry point
│   ├── modules/           # System feature modules
│   └── services/          # Service modules
├── nix/                   # Nix and nixpkgs configuration
├── overlays/              # Flake overlays
├── templates/             # Flake templates
│   ├── ppt-master/        # Python environment for the ppt-master agent skill
│   └── python/            # Python 3.12 + uv + ruff template
├── lib/                   # Local helper functions
├── secrets/               # Encrypted sops-nix YAML files
└── README.md              # This document
```

## Architecture

`flake.nix` uses `flake-parts` and imports `./hosts`. The host layer reads `hosts/hosts.nix` and generates one NixOS configuration and one Home Manager configuration per host.

For each host, `hosts/default.nix` creates:

- `nixosConfigurations.<host>` — system-level NixOS configuration.
- `homeConfigurations.<host>` — user-level Home Manager configuration.

The common pattern is:

1. `hosts/hosts.nix` declares which hosts exist and any extra system/home modules they need.
2. `hosts/default.nix` maps that list into flake outputs and automatically imports `hosts/<host>/hardware-configuration.nix` when present.
3. `hosts/options.nix` defines the custom `mo.*` option namespace.
4. `hosts/common.nix` provides shared defaults.
5. `hosts/<host>/default.nix` overrides per-host behavior.
6. `system/default.nix` imports system modules and services.
7. `home/default.nix` imports Home Manager modules.

The flake also exposes:

- `templates` from `templates/default.nix`.
- `overlays` from `overlays/default.nix`.
- `checks.chromium-profile` for Chromium profile preference wrapper tests.
- `checks.niri-layout-init` for Niri initial display-layout migration tests.
- `checks.mk-mimeapps` for `lib/mk-mimeapps.nix` desktop MIME extraction and merge tests.
- `checks.deadnix` for dead code detection.
- `checks.statix` for Nix lint checks (`statix.toml`).
- `checks.nixfmt` for Nix formatting verification.
- `checks.home-eval` for evaluating all `homeConfigurations` outputs.
- `checks.nixos-eval` for evaluating all `nixosConfigurations` toplevel derivations.
- `formatter = pkgs.nixfmt-tree`.

## Hosts

| Host      | Role                            | Notes                                               |
| --------- | ------------------------------- | --------------------------------------------------- |
| `ltb16p`  | Laptop / desktop host           | Full desktop-oriented configuration.                |
| `ltpt14p` | Workstation / WSL-oriented host | Lightweight workstation-style host entry.           |
| `rackvps` | Server / VPS host               | Server-focused configuration with desktop disabled. |

Host definitions live in `hosts/<host>/default.nix`. When `hosts/<host>/hardware-configuration.nix` exists, `hosts/default.nix` automatically imports it for NixOS.

## Common Commands

Format the repository:

```sh
nix fmt
```

Run flake checks:

```sh
nix flake check
```

Evaluate a Home Manager configuration:

```sh
nix eval .#homeConfigurations.<host>.activationPackage.drvPath
```

Dry-build a NixOS host:

```sh
nixos-rebuild dry-build --flake .#<host>
```

Switch a NixOS host:

```sh
sudo nixos-rebuild switch --flake .#<host>
```

Apply only Home Manager configuration when needed:

```sh
home-manager switch --flake .#<host>
```

Update flake inputs:

```sh
nix flake update
```

Inspect available flake outputs:

```sh
nix flake show
```

> Flakes only see files tracked by Git or added to the Git index. If a new host directory has not been added yet, commands such as `nix eval` or `nixos-rebuild dry-build` may fail with “Path ... is not tracked by Git”. Run `git add hosts/<HOST>` before evaluating a new host.

## Configuration Model: `mo.*`

Project-specific configuration is centralized under the `mo` option namespace in `hosts/options.nix`. Host files set `mo.*` values instead of scattering conditionals throughout modules.

Main groups:

- `mo.username`, `mo.uid`, `mo.gid`, `mo.devspace` — base user and workspace settings.
- `mo.profiles` — capability profile switches (`dev.enable`, `physical.enable`) separating workstation/dev hosts from headless servers and WSL.
- `mo.system` — system services, proxy settings, boot mode, GPU/virtualization options, and extra session variables/paths.
- `mo.desktop` — desktop enablement, window manager selection, display manager, scaling, cursor/icon themes, wallpaper settings, and NixOS-scoped default XDG MIME applications (`mo.desktop.defaultApps`).
- `mo.programs` — program-level settings for terminal, browsers (`chromium`, `firefox`), git, SSH, Docker, PostgreSQL, Niri, Neovim, and related tools.
- `mo.userPackages` — host-specific user package list.

SSH-related options include:

- `mo.programs.ssh.enableHost` — controls generation of `~/.ssh/config` from declared hosts.
- `mo.programs.ssh.enableKey` — controls SSH key activation into `~/.ssh`.
- `mo.programs.ssh.hosts` — declarative SSH host entries (`HostName`/`HostNameSecret`, `Port`/`PortSecret`, `User`, `IdentityFile`).
- `mo.programs.ssh.ports` — SSH ports used by firewall/service modules.

### Desktop selection

Niri and Hyprland may both be enabled through `mo.desktop.wm.*`, allowing selection at login. Each enabled WM gets its matching NixOS and Home Manager configuration. When `mo.desktop.enable` is false, neither WM configuration is generated. When the desktop is enabled and both WM switches are false, GNOME is the fallback.

`mo.desktop.dm.defaultSession` selects the default login session (`niri`, `hyprland`, or `gnome`). Set it to an enabled session; NixOS evaluation rejects an unavailable default, including `gnome` when a WM is selected. For a GNOME-only desktop, explicitly set the default session to `gnome`.

### Niri display layouts

Niri display layouts are managed interactively with **Niri Display Settings** (`niri-display-settings`, also bound to `Mod+P`). Changes are saved into the writable `~/.config/niri/output.kdl`, which `config.kdl` includes as an optional file so rebuilds preserve user-adjusted monitor layouts.

On initial Home Manager activation, `niri-initialize-layout --ensure` captures the active Niri output layout into `~/.config/niri/output.kdl` (or creates a placeholder comment if no Niri session is running) without overwriting an existing file. Run that initial activation from the running Niri session to migrate existing monitor resolution, refresh rate, scale, and positions automatically.

### Neovim overrides

`hosts/common.nix` owns shared Neovim preferences, and hosts override individual values through `mo.programs.nvim.settings`. This is a single free-form option; the repository does not duplicate the upstream settings schema. `home/nvim.nix` passes the merged settings to `programs.akvim.settings` for upstream validation, and selects `programs.akvim.profile = "full"` when `mo.profiles.dev.enable` is true and `"minimal"` otherwise. Shared defaults use `mkDefault` at each leaf, so a nested host override preserves sibling settings and a host-provided list replaces the corresponding default list.

### Devspace environment

`home/devspace.nix` owns directory creation, `DEVSPACE`, `GRADLE_USER_HOME`, `PNPM_HOME`, `CARGO_HOME`, `GOPATH`, `GOBIN`, and the user executable search paths. These values are part of the Home Manager configuration and can be updated independently of NixOS. Changing `mo.devspace` changes the declared paths; it does not migrate existing files. `EDITOR`, `VISUAL`, and `PYTHON` remain system settings. `SOPS_AGE_KEY_FILE` is no longer set system-wide: Home Manager sets it to `~/.config/sops/age/user-keys.txt` when host secrets are enabled, while root-scoped secret editing uses `sopsctl`.

## System Modules

`system/default.nix` is the system module entry point. It imports modules in several groups.

### In-memory SSH control (`sshctl`) & root SOPS (`sopsctl`)

`system/tools/sshctl.nix` and `system/tools/sopsctl.nix` decouple high-privilege secrets from normal user processes:

- `sshctl unlock [-t | --ttl <duration>]` — verifies the user's `ssh-agent.service` socket, process UID, `openssh` binary path, and non-dumpable `/proc/<pid>/{mem,environ}` ownership (`root:root`) under `sudo`, then loads `/run/secrets/ID_GITHUB` and `/run/secrets/ID_SSH` (`root:root 0400`) directly into `ssh-agent` memory with `-c` (per-use confirmation) and a short TTL (`2h` on desktop via Seahorse askpass, `1h` on WSL via Windows confirmation prompt).
- `sshctl lock` — clears all loaded keys from `ssh-agent` immediately (`ssh-add -D`).
- `sshctl status` — lists currently loaded fingerprints (`ssh-add -l`).
- `sopsctl <sops-args...>` — runs `sops` via `sudo` with `SOPS_AGE_KEY_FILE=/etc/ssh/age/keys.txt` and explicit system `nvim` as `EDITOR`/`VISUAL` to inspect or edit root-only secret files.

### On-demand remote access (`ractl`)

`system/tools/ractl.nix` packages a `ractl` wrapper when `mo.system.tailscale.enable` or `mo.system.sunshine.enable` is enabled:

```sh
ractl on             # Start tailscaled (keeping --accept-dns=false) and Sunshine
ractl off            # Stop Sunshine and tailscaled (keeps unattended boot state)
ractl status         # Show service state, unattended mode, Tailscale IPv4, OpenSSH ports, and Mosh status
ractl auto on        # Persist unattended boot mode (Tailscale + SDDM autologin + Noctalia lock + Sunshine)
ractl auto on --ssh  # Persist SSH-only unattended boot mode (Tailscale only, no desktop autologin)
ractl auto off       # Disable unattended boot persistence without stopping active remote services
```

Both `tailscaled.service` and `sunshine.service` default to `autoStart = false`, so they do not start on boot or login unless explicitly requested. When `mo.system.remote.unattended.enable` is true, `ractl auto` toggles boot persistence via `/var/lib/ractl/` and an SDDM autologin drop-in without requiring a rebuild.

For full host (`ltb16p`) and Windows client setup, Moonlight shortcuts, SSH/Mosh usage, and troubleshooting, see [docs/remote.md](docs/remote.md).

### Temporary USB HID access (`hidacl`)

`hidacl` grants the calling user read/write access to connected USB HID nodes for browser tools such as keyboard configurators. It is packaged with `writeShellApplication` in the self-contained `system/tools/hidacl.nix` module, imported by `system/default.nix`.

```sh
hidacl --list
hidacl 3434:0123
hidacl --revoke 3434:0123
```

Run as your normal user; the command requests sudo authentication only for ACL changes. IDs must have four hexadecimal digits on each side and are case insensitive. All matching hidraw interfaces are included, including multiple physical devices sharing the same VID:PID. Bluetooth devices are excluded.

The grant applies to the current device nodes, without installing udev rules. Unplugging/replugging or rebooting recreates the nodes; other permission managers may also change their ACLs. There is no timer. `--revoke` removes the user's named ACL entry, including one that existed before this command; it does not restore a prior ACL, override permissions from groups or other rules, or close already-open browser connections. Close the browser connection before revoking or unplug the device.

Granting uses the standard `setfacl` mask recalculation, which can also make previously masked permissions on other ACL entries effective. Revoking preserves the current mask. See the [setfacl manual](https://man7.org/linux/man-pages/man1/setfacl.1.html).

Use a browser with WebHID support, such as Chrome/Chromium, and select the device in the site's permission prompt. ACL access alone does not bypass browser restrictions on protected HID collections or sandbox restrictions. See [Chrome's WebHID documentation](https://developer.chrome.com/docs/capabilities/hid).

### Chromium

`system/modules/chromium/default.nix` installs Chromium on desktop hosts with Wayland
input method support and configures its machine policies and managed preferences. It is
imported by `system/default.nix`; apply the NixOS configuration for your host to
install the browser and policies together.

After all Chromium windows close normally, Chromium clears browsing/search and
download history, cache, saved form data, and site settings. Cookies, website
sessions, and hosted app data are retained. Downloaded files, bookmarks,
extensions, and saved passwords are retained. Background mode, remote search
suggestions, metrics reporting,
URL-keyed data collection (the **Make searches and browsing better** setting),
and address/payment autofill are disabled. Browser sign-in and sync are enabled
through the Google API and OAuth credentials managed by `secrets/google.yaml`.
Startup opens a new tab instead of restoring the previous session.

The Chromium launcher reads `GOOGLE_API_KEY`, `GOOGLE_DEFAULT_CLIENT_ID`, and
`GOOGLE_DEFAULT_CLIENT_SECRET` from the sops-nix runtime secret paths. These values
are never embedded in the Nix store or passed as command-line arguments. Chromium
upstream still applies its account-sign-in restrictions, so Google may require the
OAuth client and account to be eligible for Chromium sign-in.

Password saving and password autofill are disabled on all sites with
`PasswordManagerEnabled = false` and `PasswordManagerBlocklist = [ "*" ]`.
Existing passwords are retained; disabling saving alone would still allow them
to be filled. New profiles also default to disabling automatic sign-in.

Chromium 157's Linux-supported AI features are disabled individually: Google and
third-party AI Mode entry points, AI suggestions, page/context sharing, Gemini
auto browse/Spark, AI autofill/password changes, theme generation, DevTools AI,
writing assistance, AI history search, tab comparison, virtual try-on, and voice
typing. `GenAILocalFoundationalModelSettings = 1` prevents local model downloads
and removes an already downloaded model. The `GenAiDefaultSettings` umbrella
policy is cloud-only, so it is not used for these local policies. `GeminiSettings`
itself is still marked as future support on Linux in Chromium 157. These policies
control browser integrations; they do not block AI websites or remove AI answers
from search result pages.

Managed profiles use `mo.username` as their local profile name, with automatic
sign-in disabled, native vertical tabs initially collapsed and **Use system title
bar and borders** enabled. Default-browser checks and product promotions are
disabled by policy; the New Tab Page's promotional section is also disabled.
The **Saved tab groups** and **Tab search** buttons are hidden, and the **Home**,
**Downloads**, and **Delete browsing data** toolbar buttons are shown by default.
Before launching Chromium, the wrapper merges the declared preferences into the
selected profile and updates its cached display name in `Local State`, preserving
other keys. It honors `--user-data-dir`, `--profile-directory`, and otherwise uses
the last-used profile. Existing profiles receive the settings as well. Managed
values are reapplied each time the browser starts, so changes made interactively
to those values last only for that browser session. If a `SingletonLock` exists,
the wrapper leaves the running browser's files alone. After rebuilding, fully
exit Chromium and launch it again to apply the preferences. On Wayland, the
visible title bar also depends on the compositor's decoration support.

Check `chrome://policy` after rebuilding; `ClearBrowsingDataOnExitList` and the
other configured policies should appear without errors. Visit a page, perform a
search, and log into a test site, then close every Chromium window. Reopen it and
check `chrome://history`, the site's login state, and the startup tab.

This uses Chromium's [native exit cleanup policy](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/components/policy/resources/templates/policy_definitions/Miscellaneous/ClearBrowsingDataOnExitList.yaml).
Crashes, forced termination, and power loss do not guarantee cleanup. Disabling
session restoration does not guarantee deletion of every session file or all
extension-owned data. Local cleanup also does not delete search history already
stored by a search provider in an online account.

### Base modules

| Module                      | Purpose                                                 |
| --------------------------- | ------------------------------------------------------- |
| `system/user.nix`           | User and group setup.                                   |
| `system/packages.nix`       | System packages and package-related system files.       |
| `system/env.nix`            | System-wide environment variables.                      |
| `system/locale.nix`         | Locale configuration.                                   |
| `system/modules/boot.nix`   | Bootloader configuration, including EFI/BIOS selection. |
| `system/modules/opengl.nix` | Graphics/OpenGL configuration.                          |
| `system/modules/gc.nix`     | Nix garbage collection settings.                        |
| `system/modules/sops.nix`   | System-scoped sops-nix configuration.                   |

### Feature modules

| Module                         | Purpose                                            |
| ------------------------------ | -------------------------------------------------- |
| `system/modules/bluetooth.nix` | Bluetooth support.                                 |
| `system/modules/chromium/`     | Chromium installation, policies, and managed preferences. |
| `system/modules/nvidia.nix`    | NVIDIA/GPU-related configuration.                  |
| `system/modules/steam.nix`     | Steam support.                                     |
| `system/modules/docker.nix`    | Docker configuration.                              |
| `system/modules/virt.nix`      | Virtualization configuration.                      |
| `system/modules/wsl.nix`       | WSL integration.                                   |
| `system/modules/desktop/`      | Desktop and window-manager related system modules. |
| `system/modules/xdg.nix`       | XDG/system integration.                            |

### Service modules

| Module                          | Purpose                              |
| ------------------------------- | ------------------------------------ |
| `system/services/pipewire.nix`  | PipeWire audio stack.                |
| `system/services/upower.nix`    | Power-related service support.       |
| `system/services/keyd.nix`      | Keyboard remapping service.          |
| `system/services/xserver.nix`   | X server / display related settings. |
| `system/services/postgres.nix`  | PostgreSQL service configuration.    |
| `system/services/others.nix`    | Miscellaneous services.              |
| `system/services/mihomo.nix`    | Proxy service configuration.         |
| `system/services/wallpaper.nix` | Wallpaper service integration.       |
| `system/services/firewall.nix`  | Firewall settings.                   |
| `system/services/nginx.nix`     | Nginx reverse proxy and TLS vhosts.  |
| `system/services/tailscale.nix` | On-demand Tailscale VPN service.     |
| `system/services/sunshine.nix`  | On-demand Sunshine KMS/VA-API host.  |

## Home Modules

`home/default.nix` is the Home Manager entry point. It imports user-level modules for shells, development tools, desktop apps, and integrations.

### Shell and development tools

| Module            | Purpose                                          |
| ----------------- | ------------------------------------------------ |
| `home/zsh.nix`    | Zsh shell configuration.                         |
| `home/direnv.nix` | direnv integration.                              |
| `home/git.nix`    | Git user and behavior configuration.             |
| `home/node.nix`   | Node.js package manager settings.                |
| `home/uv.nix`     | uv / Python tooling support.                     |
| `home/maven.nix`  | Maven settings.                                  |
| `home/nvim.nix`   | Neovim configuration bridge through flake input. |

### Desktop and applications

| Module                | Purpose                                     |
| --------------------- | ------------------------------------------- |
| `home/firefox.nix`    | Firefox configuration.                      |
| `home/fcitx5/`        | Input method configuration.                 |
| `home/fonts.nix`      | User font configuration.                    |
| `home/hypr.nix`       | Hyprland user configuration.                |
| `home/niri/`          | Niri user and display-layout configuration. |
| `home/noctalia.nix`   | Noctalia desktop shell configuration.       |
| `home/terminal/`      | Terminal emulator configuration.            |
| `home/typora/`        | Typora settings and CSS.                    |
| `home/jetbrains/`     | JetBrains settings and local support files. |
| `home/theme.nix`      | Theme-related settings.                     |
| `home/xsettingsd.nix` | XSettings daemon configuration.             |

### Integrations

| Module                 | Purpose                                                               |
| ---------------------- | --------------------------------------------------------------------- |
| `home/agentic/`        | Agentic CLI tools, instructions, skills, and `ai-sandbox` (`bwrap`).  |
| `home/sops.nix`        | Home-scoped sops-nix secrets (low-privilege user key).                |
| `home/ssh.nix`         | SSH config generation, `.pub` deployment, and `ssh-agent` setup.      |
| `home/devspace.nix`    | Creates the devspace directory layout.                                |
| `home/fastfetch.nix`   | fastfetch configuration.                                              |
| `home/gtt.nix`         | gtt terminal translator configuration.                                |

When `mo.agentic.enable` is true, `system/packages.nix` installs `bubblewrap` system-wide (so tools such as Codex use the system `bwrap` without warnings), and `home/agentic/sandbox.nix` provides `ai-sandbox` plus `claude-safe`, `codex-safe`, `agy-safe`, and `pi-safe` wrappers that mask `~/.ssh`, `~/.config/sops`, `/etc/ssh`, `/run/secrets`, and `SSH_AUTH_SOCK` while keeping normal project and Home Manager tool state usable.

## Secrets

This repository uses [sops-nix](https://github.com/Mic92/sops-nix) with two-tier age recipients to isolate root/system secrets from normal user processes:

- **Root / system master key** (`/etc/ssh/age/keys.txt`, `root:root`, `0600`) — used by NixOS `system/modules/sops.nix` (`ID_GITHUB`, `ID_SSH`, `system.yaml`, `postgres.yaml`, `ssl.yaml`, `google.yaml`, `ai.yaml`). Private SSH keys are decrypted in memory only (`root:root 0400`) and injected into `ssh-agent` on demand by `sshctl unlock`, never written to `~/.ssh/`.
- **Home Manager user key** (`~/.config/sops/age/user-keys.txt`, `0600`) — used by `home/sops.nix` (`home.yaml`, `vps.yaml`) so standalone `home-manager switch` works without read access to `/etc/ssh/age/keys.txt`.

Secrets are split by category under `secrets/`:

| File                    | Purpose                              | Recipients                               |
| ----------------------- | ------------------------------------ | ---------------------------------------- |
| `secrets/home.yaml`     | Home Manager scoped secrets.         | `ltb16p_ma`, `ltpt14p_ma`, `*_ua`        |
| `secrets/vps.yaml`      | VPS connection values.               | `ltb16p_ma`, `ltpt14p_ma`, `*_ua`        |
| `secrets/ssh.yaml`      | SSH private/public key material.     | `ltb16p_ma`, `ltpt14p_ma`                |
| `secrets/ai.yaml`       | AI/API provider keys.                | `ltb16p_ma`, `ltpt14p_ma`                |
| `secrets/google.yaml`   | Google API / OAuth for Chromium.     | `ltb16p_ma`, `ltpt14p_ma`                |
| `secrets/ssl.yaml`      | Cloudflare Origin TLS cert and key.  | `ltb16p_ma`, `rackvps_ma`                |
| `secrets/system.yaml`   | System-level secrets.                | `ltb16p_ma`, `rackvps_ma`, `ltpt14p_ma`  |
| `secrets/postgres.yaml` | PostgreSQL secrets.                  | `ltb16p_ma`, `rackvps_ma`, `ltpt14p_ma`  |

`.sops.yaml` applies host-scoped creation rules under `secrets/`, isolating workstation-only credentials (`home`, `ssh`, `ai`, `google`, `vps`) from the public `rackvps` server and restricting high-privilege credentials from user-level age keys.

### Add a new machine or age recipient

1. On the new machine, generate the root age key (and optionally a user age key on workstations):

   ```sh
   sudo mkdir -p /etc/ssh/age
   sudo age-keygen -o /etc/ssh/age/keys.txt
   sudo chown root:root /etc/ssh/age/keys.txt
   sudo chmod 600 /etc/ssh/age/keys.txt

   # Workstation only (for Home Manager low-privilege secrets):
   mkdir -p ~/.config/sops/age && chmod 700 ~/.config/sops/age
   age-keygen -o ~/.config/sops/age/user-keys.txt
   chmod 600 ~/.config/sops/age/user-keys.txt
   ```

   > This mirrors `"/etc/ssh/age/keys.txt"` in `system/modules/sops.nix` and `"~/.config/sops/age/user-keys.txt"` in `home/sops.nix`.

2. Retrieve the public key and add it to `.sops.yaml` on the build machine:

   ```sh
   # On the new machine
   sudo age-keygen -y /etc/ssh/age/keys.txt
   age-keygen -y ~/.config/sops/age/user-keys.txt
   ```

   ```yaml
   # In .sops.yaml
   keys:
     - &NEW_HOST_ma age1...
     - &NEW_HOST_ua age1...
   ```

3. Add the new anchor to the appropriate `key_groups.age` lists:

   ```yaml
   creation_rules:
     - path_regex: ^secrets/.*\.yaml$
       key_groups:
         - age:
             - *EXISTING_RECIPIENT
             - *NEW_HOST_ma
   ```

4. Re-encrypt existing secret files so the new recipient can decrypt them:

   ```sh
   for f in secrets/*.yaml; do
     sopsctl updatekeys --yes "$f"
   done
   ```

### Create a new secrets YAML file

1. Create a new YAML file under `secrets/`:

   ```sh
   sops secrets/example.yaml
   ```

2. Add the secret keys in the editor:

   ```yaml
   EXAMPLE_TOKEN: 'replace-with-secret'
   ```

3. Save and close the editor. SOPS writes encrypted values and a `sops:` metadata block.

4. Reference the file from Nix with `sopsFile`:

   ```nix
   sops.secrets.EXAMPLE_TOKEN.sopsFile = ../secrets/example.yaml;
   ```

   From modules under `system/`, adjust the relative path accordingly:

   ```nix
   sops.secrets.EXAMPLE_TOKEN.sopsFile = ../../secrets/example.yaml;
   ```

### Use secrets in Nix modules

Each module may set one default SOPS file:

```nix
sops.defaultSopsFile = ../secrets/home.yaml;
```

Secrets in the default file can be declared directly:

```nix
sops.secrets.MY_SECRET = { };
```

Secrets from another YAML file should specify `sopsFile` explicitly:

```nix
sops.secrets.OPENROUTER_API_KEY.sopsFile = ../secrets/ai.yaml;
```

The decrypted secret is exposed by sops-nix as a file path, usually through:

```nix
config.sops.secrets.OPENROUTER_API_KEY.path
```

For system services, set ownership and mode when needed:

```nix
sops.secrets.PG_INITIAL = {
  sopsFile = ../../secrets/postgres.yaml;
  mode = "0400";
  owner = config.users.users.postgres.name;
};
```

### Edit or decrypt secrets

Edit low-privilege Home Manager secret files (`home.yaml`, `vps.yaml`) directly:

```sh
sops secrets/vps.yaml
```

Edit or inspect root-only secret files (`ssh.yaml`, `system.yaml`, `ai.yaml`, `google.yaml`, `ssl.yaml`, `postgres.yaml`) via `sopsctl`:

```sh
sopsctl secrets/ssh.yaml
sopsctl --decrypt secrets/ai.yaml
```

Check that all secret files are decryptable without printing their contents:

```sh
for f in secrets/*.yaml; do
  sopsctl --decrypt "$f" >/dev/null
done
```

After changing secret wiring, verify the flake:

```sh
nix flake check
```

## Templates

The flake exposes project templates through `templates/default.nix`.

Bootstrap a new Python project:

```sh
nix flake new -t github:pomeluce/nixos#python ./my-project
cd my-project
nix develop
```

| Template     | Description                                              |
| ------------ | -------------------------------------------------------- |
| `ppt-master` | Python environment for the `ppt-master` agent skill.     |
| `python`     | Python 3.12 development shell with uv and ruff.          |

## Adding a New Host

1. Create a host directory:

   ```sh
   mkdir -p hosts/<host>
   ```

2. Add `hosts/<host>/default.nix` with host-specific `mo.*` values.

3. Add `hosts/<host>/hardware-configuration.nix` if the host needs a hardware config (`hosts/default.nix` imports it automatically when present).

4. Register the host in `hosts/hosts.nix`:

   ```nix
   {
     host = "<host>";
   }
   ```

   For hosts without a hardware configuration file, provide the required platform module directly:

   ```nix
   {
     host = "<host>";
     extraOSModules = [ { nixpkgs.hostPlatform = "x86_64-linux"; } ];
   }
   ```

5. If the host must decrypt secrets, generate its age key and add the recipient to `.sops.yaml` (see [Add a new machine or age recipient](#add-a-new-machine-or-age-recipient) above), then rotate keys:

   ```sh
   for f in secrets/*.yaml; do
     sops updatekeys --yes "$f"
   done
   ```

6. Add the new files to Git before evaluating the flake:

   ```sh
   git add hosts/<host>
   ```

7. Verify the new host:

   ```sh
   nix eval .#homeConfigurations.<host>.activationPackage.drvPath
   nixos-rebuild dry-build --flake .#<host>
   ```

## Maintenance Workflow

Recommended local workflow before switching or committing:

1. Format files:

   ```sh
   nix fmt
   ```

2. Run flake checks:

   ```sh
   nix flake check
   ```

3. Evaluate Home Manager outputs for changed hosts:

   ```sh
   nix eval .#homeConfigurations.<host>.activationPackage.drvPath
   ```

4. Dry-build NixOS outputs for changed hosts:

   ```sh
   nixos-rebuild dry-build --flake .#<host>
   ```

5. Switch on the target machine:

   ```sh
   sudo nixos-rebuild switch --flake .#<host>
   ```

6. Review the diff and commit:

   ```sh
   git diff --stat
   git status
   git commit
   ```

When renaming a host, update all of these together:

- `hosts/hosts.nix`
- `hosts/<OLD_HOST>/` → `hosts/<NEW_HOST>/`
- `.sops.yaml` recipient names if the host recipient name changes
- Any documentation references

Remember to stage new or renamed host directories before running flake evaluation.
