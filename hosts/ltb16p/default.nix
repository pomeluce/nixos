{ pkgs, ... }:
{
  imports = [ ../common.nix ];

  mo = {
    profiles = {
      dev.enable = true;
      physical.enable = true;
    };

    system = {
      wsl = false;
      bluetooth = true;
      mihomo = true;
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
      docker = true;
      postgres = true;

      # proxy
      proxy.enable = false;
      proxy.http = "";
      proxy.https = "";

      virt.enable = true;
      virt.kvm-cpu-type = "intel";
      virt.kvm-gpu-ids = [
        "10de:28e0" # Graphics
        "10de:22be" # Audio
      ];

      # intel, amd, nvidia, intel-nvidia, amd-nvidia
      gpu.kind = [ "intel-nvidia" ];
      gpu.intel-bus-id = "PCI:0:2:0";
      gpu.amd-bus-id = "";
      gpu.nvidia-bus-id = "PCI:1:0:0";

      # user env
      session-variables = {
        GSK_RENDERER = "ngl";
      };
    };

    desktop = {
      enable = true;
      scaling = {
        gtk = 1;
        qt = 1;
        xwayland = 1.5;
        sddm = 1.5;
      };

      wm.niri = true;
      wm.hyprland = false;
      dm.defaultSession = "niri";
      dm.sddm = true;

      wallpaper.enable = false;
    };

    programs = {
      wezterm.font-size = 20;

      firefox.enable = true;
      steam.enable = true;
      hyprland.monitors = [ "eDP-1,3200x2000@165,0x0,1" ];
      keyd.enable = true;
      keyd.settings = {
        main = {
          # Maps capslock to escape when pressed and meta when held.
          capslock = "overload(meta, esc)";

          # Remaps the escape key to capslock
          esc = "capslock";
        };
      };

      niri.opacity.active = "0.8";
      niri.opacity.inactive = "0.85";

      # GPU 直通场景: 让 niri 忽略 NVIDIA DRM 设备, 只用 Intel 核显,
      # 这样 VM 启动时可以无缝把 NVIDIA 切换给 vfio-pci (热切换).
      niri.debug = ''
        debug {
          ignore-drm-device "/dev/dri/by-path/pci-0000:01:00.0-card"
          ignore-drm-device "/dev/dri/by-path/pci-0000:01:00.0-render"
        }
      '';

      swaylock.font-size = 42;

      bitwarden.enable = true;

      ssh.enableHost = true;
      ssh.hosts = {
        aliyuncs = {
          HostNameSecret = "VPS_ALIYUN_IP";
          PortSecret = "VPS_ALIYUN_PORT";
          IdentityFile = "~/.ssh/id_ssh.pub";
        };
        gcpcs = {
          HostNameSecret = "VPS_GCPCS_IP";
          PortSecret = "VPS_GCPCS_PORT";
          IdentityFile = "~/.ssh/id_ssh.pub";
        };
        rackvps = {
          HostNameSecret = "VPS_RACK_IP";
          PortSecret = "VPS_RACK_PORT";
          IdentityFile = "~/.ssh/id_ssh.pub";
        };
        "github.com" = {
          HostName = "ssh.github.com";
          Port = 443;
          IdentityFile = "~/.ssh/id_github.pub";
        };
      };
    };

    userPackages = with pkgs; [
      akmux
      telegram-desktop
      spotify
      reqable
      qbittorrent-enhanced
      qq
      wechat
      (wpsoffice.override {
        withCloudService = false;
        appComponentMode = "prome_independ";
      })
    ];
  };
}
