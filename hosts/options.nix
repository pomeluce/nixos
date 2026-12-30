{
  lib,
  pkgs,
  config,
  ...
}:
with lib;
let
  mo = config.mo;
in
{
  options.mo = {
    # --- basic user info ---
    username = mkOption {
      type = types.str;
      default = "marcus";
    };
    uid = mkOption {
      type = types.int;
      default = 1024;
    };
    gid = mkOption {
      type = types.int;
      default = 1024;
    };
    devspace = mkOption {
      type = types.str;
      default = "/home/${mo.username}/devspace";
    };

    # --- host capability profiles ---
    profiles = {
      dev.enable = mkEnableOption "Development toolchains, runtimes, and devspace environment";
      physical.enable = mkEnableOption "Physical machine hardware services (upower, fwupd, usbmuxd, hidacl, os-prober)";
    };

    # --- agentic tools ---
    agentic = {
      enable = mkEnableOption "Agentic development tools";
      akmux = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Enable AkironMux multi-agent workspace when agentic tools are enabled";
        };
        desktop = {
          enable = mkOption {
            type = types.bool;
            default = mo.desktop.enable && !mo.system.wsl;
            description = "Install AkironMux Desktop GUI suite (includes akmux, akmuxd, akmux-cef-host, and akmux-relay)";
          };
        };
        daemon = {
          enable = mkOption {
            type = types.bool;
            default = !mo.desktop.enable || mo.system.wsl;
            description = "Configure the standalone akmuxd systemd user service (and install headless akmuxd when desktop is disabled)";
          };
          autoStart = mkOption {
            type = types.bool;
            default = true;
            description = "Automatically start the akmuxd systemd user service on login";
          };
          noTray = mkOption {
            type = types.bool;
            default = true;
            description = "Pass --no-tray to akmuxd serve to disable the daemon-hosted system tray";
          };
          socket = mkOption {
            type = types.nullOr types.nonEmptyStr;
            default = null;
            description = "Optional custom Unix domain socket path passed via --socket";
          };
          listenE2ee = mkOption {
            type = types.nullOr types.nonEmptyStr;
            default = null;
            description = "Optional TCP bind address for Direct E2EE WebSocket listener (e.g. 0.0.0.0:48291)";
          };
          advertiseEndpoints = mkOption {
            type = types.listOf types.nonEmptyStr;
            default = [ ];
            description = "Optional advertised Direct E2EE endpoints embedded in Pairing Offers";
          };
          relayUrl = mkOption {
            type = types.nullOr types.nonEmptyStr;
            default = null;
            description = "Optional zero-knowledge akmux-relay WebSocket URL";
          };
          pushBridgeUrl = mkOption {
            type = types.nullOr types.nonEmptyStr;
            default = null;
            description = "Optional stateless zero-plaintext HTTP Push Bridge endpoint";
          };
          extraArgs = mkOption {
            type = types.listOf types.str;
            default = [ ];
            description = "Extra command-line arguments appended to akmuxd serve";
          };
          environment = mkOption {
            type = types.attrsOf types.str;
            default = { };
            description = "Additional environment variables passed to the akmuxd systemd user service";
          };
        };
      };
      antigravity = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Antigravity CLI when agentic tools are enabled";
      };
      claude = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Claude Code when agentic tools are enabled";
      };
      codex = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Codex when agentic tools are enabled";
      };
      pi = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Pi coding agent when agentic tools are enabled";
      };
    };

    # --- system service switch ---
    system = {
      antigravityServer = {
        enable = mkEnableOption "Auto-patch Antigravity Desktop remote language_server ELF interpreter";
      };
      bluetooth = mkEnableOption "Bluetooth Support";
      docker = mkEnableOption "Docker Support";
      mihomo = mkEnableOption "Mihomo Service";
      mosh = mkEnableOption "Mosh mobile shell server";
      nginx = {
        enable = mkEnableOption "Nginx Service";
        virtualHosts = mkOption {
          type = types.attrsOf types.attrs;
          default = { };
          description = "Virtual hosts passed through to services.nginx.virtualHosts.";
        };
      };
      postgres = mkEnableOption "PostgreSQL Support";
      remote = {
        unattended = {
          enable = mkEnableOption "Unattended remote access mode toggled via ractl auto";
          lockOnAutoLogin = mkOption {
            type = types.bool;
            default = true;
            description = "Immediately lock the graphical session via Noctalia after unattended autologin";
          };
        };
      };
      sunshine = {
        enable = mkEnableOption "Sunshine desktop streaming host";
        autoStart = mkOption {
          type = types.bool;
          default = false;
          description = "Start Sunshine automatically on graphical session login";
        };
        adapterName = mkOption {
          type = types.str;
          default = "";
          description = "DRM render node path for VA-API encoding (e.g. /dev/dri/by-path/pci-0000:00:02.0-render)";
        };
        primaryOutput = mkOption {
          type = types.str;
          default = "";
          description = "Preferred Niri output name to keep active in Single Monitor mode (e.g. eDP-1)";
        };
        settings = mkOption {
          type = types.attrsOf types.anything;
          default = { };
          description = "Extra Sunshine settings merged into services.sunshine.settings";
        };
      };
      tailscale = {
        enable = mkEnableOption "Tailscale VPN";
        autoStart = mkOption {
          type = types.bool;
          default = false;
          description = "Start tailscaled automatically on boot";
        };
        disableDirect = mkOption {
          type = types.bool;
          default = false;
          description = "Disable direct UDP peer-to-peer connections (TS_DEBUG_NEVER_DIRECT_UDP=true) and close inbound UDP 41641, forcing peer traffic through relays";
        };
        noProxyHosts = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Extra plaintext hostnames, IPs, or CIDRs appended to tailscaled NO_PROXY when Mihomo proxy is enabled";
        };
        noProxySecrets = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "SOPS secret names in secrets/vps.yaml whose values are appended to tailscaled NO_PROXY via EnvironmentFile when Mihomo proxy is enabled";
        };
      };
      vaultwarden = {
        enable = mkEnableOption "Vaultwarden password manager server";
        domain = mkOption {
          type = types.str;
          default = "vault.akiron.dev";
          description = "Public domain name served via Nginx for Vaultwarden.";
        };
        port = mkOption {
          type = types.port;
          default = 8222;
          description = "Local HTTP port bound by Vaultwarden.";
        };
        signupsAllowed = mkOption {
          type = types.bool;
          default = false;
          description = "Whether new account registration is allowed (disable after initial setup).";
        };
        ipHeader = mkOption {
          type = types.str;
          default = "CF-Connecting-IP";
          description = "HTTP header containing the real client IP behind reverse proxy / Cloudflare.";
        };
        backupDir = mkOption {
          type = types.nullOr types.str;
          default = "/var/backup/vaultwarden";
          description = "Directory for automated daily Vaultwarden SQLite backups.";
        };
        environmentFile = mkOption {
          type = types.listOf types.path;
          default = [ ];
          description = "Optional extra environment files (e.g. for ADMIN_TOKEN or SMTP_PASSWORD).";
        };
      };
      wsl = mkEnableOption "WSL Mode";

      # boot loader
      boot = {
        mode = mkOption {
          type = types.enum [
            "efi"
            "bios"
          ];
          default = "efi";
        };
        device = mkOption {
          type = types.str;
          default = "nodev";
        };
      };

      # proxy setting
      proxy = {
        enable = mkEnableOption "System Proxy";
        http = mkOption {
          type = types.str;
          default = "";
        };
        https = mkOption {
          type = types.str;
          default = "";
        };
      };

      # firewall
      firewall = {
        trustedInterfaces = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Trusted network interfaces";
        };
        allowedTCPPorts = mkOption {
          type = types.listOf types.port;
          default = [ ];
          description = "Allowed TCP ports";
        };
        allowedUDPPorts = mkOption {
          type = types.listOf types.port;
          default = [ ];
          description = "Allowed UDP ports";
        };
        allowedTCPPortRanges = mkOption {
          type = types.listOf (
            types.submodule {
              options = {
                from = mkOption { type = types.port; };
                to = mkOption { type = types.port; };
              };
            }
          );
          default = [ ];
          description = "Allowed TCP port ranges";
        };
        allowedUDPPortRanges = mkOption {
          type = types.listOf (
            types.submodule {
              options = {
                from = mkOption { type = types.port; };
                to = mkOption { type = types.port; };
              };
            }
          );
          default = [ ];
          description = "Allowed UDP port ranges";
        };
      };

      # hardware gpu
      gpu = {
        kind = mkOption {
          type = types.listOf (
            types.enum [
              "intel"
              "amd"
              "nvidia"
              "intel-nvidia"
              "amd-nvidia"
            ]
          );
          default = [ "intel" ];
        };
        intel-bus-id = mkOption {
          type = types.str;
          default = "";
        };
        amd-bus-id = mkOption {
          type = types.str;
          default = "";
        };
        nvidia-bus-id = mkOption {
          type = types.str;
          default = "";
        };
      };

      # virtualization
      virt = {
        enable = mkEnableOption "Virtualization";
        kvm-cpu-type = mkOption {
          type = types.enum [
            "intel"
            "amd"
          ];
          default = "intel";
        };
        kvm-gpu-ids = mkOption {
          type = types.listOf types.str;
          default = [ ];
        };
      };

      # environment variables
      session-variables = mkOption {
        type = types.attrsOf types.str;
        default = { };
      };
      session-path = mkOption {
        type = types.listOf types.str;
        default = [ ];
      };
    };

    # --- desktop environment and display ---
    desktop = {
      enable = mkEnableOption "Desktop Environment";
      # scaling factor
      scaling = {
        gtk = mkOption {
          type = types.number;
          default = 1;
        };
        qt = mkOption {
          type = types.number;
          default = 1;
        };
        xwayland = mkOption {
          type = types.number;
          default = 1;
        };
        sddm = mkOption {
          type = types.number;
          default = 1;
        };
      };
      # window manager
      wm = {
        niri = mkEnableOption "Niri WM";
        hyprland = mkEnableOption "Hyprland WM";
      };
      dm = {
        defaultSession = mkOption {
          type = types.enum [
            "gnome"
            "hyprland"
            "niri"
          ];
          default = "niri";
          description = "Default desktop session presented by the display manager.";
        };
        sddm = mkEnableOption "SDDM";
      };
      # appearance
      cursor = {
        size = mkOption {
          type = types.int;
          default = 24;
        };
        theme = mkOption {
          type = types.str;
          default = "Bibata-Modern-Ice";
        };
      };
      icon.theme = mkOption {
        type = types.str;
        default = "MoreWaita";
      };
      wallpaper = {
        enable = mkEnableOption "Wallpaper Engine";
        dir = mkOption {
          type = types.str;
          default = "/home/${mo.username}/.config/wallpapers";
        };
        interval = mkOption {
          type = types.int;
          default = 300;
        };
        fps = mkOption {
          type = types.int;
          default = 165;
        };
      };
      defaultApps = mkOption {
        type = types.listOf (
          types.coercedTo types.package (package: { inherit package; }) (
            types.submodule {
              options = {
                package = mkOption {
                  type = types.package;
                  description = "Package providing the desktop entry.";
                };
                desktop = mkOption {
                  type = types.nullOr types.nonEmptyStr;
                  default = null;
                  description = "Optional relative desktop file path under share/applications/ when the package ships multiple MIME-capable desktop entries.";
                };
              };
            }
          )
        );
        default = [ ];
        description = "NixOS-scoped packages installed into environment.systemPackages and registered as default XDG MIME handlers in /etc/xdg/mimeapps.list (not consumed by Home Manager modules; use pkgs.mkMimeapps directly in home/ if needed).";
      };
    };

    # --- advanced configuration of specific programs ---
    programs = {
      terminal = mkOption {
        type = types.enum [
          "ghostty"
          "wezterm"
        ];
        default = "ghostty";
      };
      wezterm.font-size = mkOption {
        type = types.int;
        default = 12;
      };
      zsh.promptStyle = mkOption {
        type = types.enum [
          "compact"
          "segments"
        ];
        default = "segments";
      };
      fcitx5.rime = mkOption {
        type = types.enum [
          "ice"
          "vientiane"
        ];
        default = "vientiane";
        description = "Rime input method configuration used by fcitx5-rime.";
      };

      chromium = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Enable Chromium browser with managed policies";
        };
        googleCredentialsItem = mkOption {
          type = types.nullOr types.str;
          default = "chromium-sync";
          description = "Bitwarden/rbw item providing GOOGLE_API_KEY, GOOGLE_DEFAULT_CLIENT_ID, and GOOGLE_DEFAULT_CLIENT_SECRET (null disables injection).";
        };
      };
      bitwarden = {
        enable = mkEnableOption "Bitwarden / Vaultwarden client toolchain (rbw + secrun)";
        desktop = {
          enable = mkOption {
            type = types.bool;
            default = mo.desktop.enable && !mo.system.wsl;
            description = "Install Bitwarden Desktop GUI application";
          };
        };
        baseUrl = mkOption {
          type = types.str;
          default = "https://vault.akiron.dev";
          description = "Vaultwarden / Bitwarden server URL for rbw.";
        };
        email = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Optional Bitwarden account email; when null, preserve email in ~/.config/rbw/config.json.";
        };
        lockTimeout = mkOption {
          type = types.ints.unsigned;
          default = 300;
          description = "Seconds before rbw-agent locks automatically when left unlocked.";
        };
      };
      firefox.enable = mkEnableOption "Firefox";
      steam.enable = mkEnableOption "Steam";
      vscode.enable = mkEnableOption "VSCode Editor";
      keyd = {
        enable = mkEnableOption "Keyd";
        autoStart = mkOption {
          type = types.bool;
          default = false;
          description = "Start keyd automatically on boot";
        };
        settings = mkOption {
          type = types.attrs;
          default = { };
        };
      };
      hyprland.monitors = mkOption {
        type = types.listOf types.str;
        default = [ ",preferred,auto,auto" ];
        description = "Hyprland monitor rules";
      };

      git = {
        name = mkOption { type = types.str; };
        email = mkOption { type = types.str; };
        branch = mkOption {
          type = types.str;
          default = "main";
        };
      };

      ssh = {
        enableHost = mkOption {
          type = types.bool;
          default = true;
        };
        enableKey = mkOption {
          type = types.bool;
          default = true;
        };
        ports = mkOption {
          type = types.listOf types.port;
          default = [ ];
        };
        hosts = mkOption {
          type = types.attrsOf (
            types.submodule {
              options = {
                HostName = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                };
                HostNameSecret = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  description = "SOPS secret name whose placeholder provides HostName in Home Manager.";
                };
                Port = mkOption {
                  type = types.port;
                  default = 22;
                };
                PortSecret = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  description = "SOPS secret name whose placeholder provides Port in Home Manager.";
                };
                User = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                };
                IdentityFile = mkOption { type = types.str; };
              };
            }
          );
          default = { };
        };
      };

      docker = {
        data-root = mkOption { type = types.str; };
        exec-opts = mkOption {
          type = types.listOf types.str;
          default = [ ];
        };
        insecure-registries = mkOption {
          type = types.listOf types.str;
          default = [ ];
        };
        registry-mirrors = mkOption {
          type = types.listOf types.str;
          default = [ ];
        };
      };

      niri = {
        debug = mkOption {
          type = types.lines;
          default = "";
          description = "Extra niri debug block (KDL), e.g. render-drm-device to pin iGPU for GPU passthrough setups";
        };
        opacity = {
          active = mkOption {
            type = types.str;
            default = "1.0";
          };
          inactive = mkOption {
            type = types.str;
            default = "1.0";
          };
        };
      };

      postgres = {
        pkg = mkOption {
          type = types.package;
          default = pkgs.postgresql_18;
        };
        upgrade-pkg = mkOption {
          type = types.package;
          default = pkgs.postgresql_18;
        };
        port = mkOption {
          type = types.int;
          default = 5432;
        };
        jit = mkOption {
          type = types.str;
          default = "off";
        };
        listen_addresses = mkOption {
          type = types.str;
          default = "127.0.0.1";
        };
      };

      swaylock = {
        enable = mkEnableOption "Swaylock Lock Screen";
        font-size = mkOption {
          type = types.int;
          default = 14;
        };
      };

      nvim.settings = mkOption {
        type = types.attrsOf types.anything;
        default = { };
        description = "Shared and host-specific Neovim settings passed to the upstream Home Manager module.";
      };
    };

    # --- machine specific package list ---
    userPackages = mkOption {
      type = types.listOf types.package;
      default = [ ];
    };
  };
}
