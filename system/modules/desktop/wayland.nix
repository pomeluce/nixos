{
  config,
  lib,
  pkgs,
  ...
}:
let
  isWayland = config.mo.desktop.wm.hyprland || config.mo.desktop.wm.niri;
in
{
  config = lib.mkIf (config.mo.desktop.enable && isWayland) {
    programs.kdeconnect.enable = true;

    mo.desktop.defaultApps = lib.mkDefault (
      with pkgs;
      [
        loupe
      ]
    );

    environment.systemPackages = with pkgs; [
      nautilus
      nautilus-python
      nautilus-open-any-terminal
      celluloid
      gnome-calendar
      gnome-calculator
      gsettings-desktop-schemas
      wl-clipboard
      xrdb
      fprintd
      mark-shot
    ];

    environment.pathsToLink = [
      "/share/nautilus-python/extensions"
    ];

    environment.sessionVariables = {
      FILE_MANAGER = "nautilus";
      NAUTILUS_4_EXTENSION_DIR = lib.mkDefault "${pkgs.nautilus-python}/lib/nautilus/extensions-4";
    };

    services.logind.settings.Login = {
      HandlePowerKey = "ignore";
      HandleLidSwitch = "suspend";
      HandleLidSwitchExternalPower = "ignore";
    };

    security = {
      polkit.enable = true;
      pam.services.swaylock = { };
    };

    services = {
      gvfs.enable = true;
      devmon.enable = true;
      udisks2.enable = true;
      power-profiles-daemon.enable = true;
      accounts-daemon.enable = true;
      gnome = {
        evolution-data-server.enable = true;
        glib-networking.enable = true;
        gnome-keyring.enable = true;
        gcr-ssh-agent.enable = false;
        gnome-online-accounts.enable = true;
        localsearch.enable = true;
        tinysparql.enable = true;
      };
    };
    security.pam.services.sddm.enableGnomeKeyring = true;

    # Electron 应用启用 Wayland 原生特性, 走 text-input-v3 协议对接 fcitx5 输入法
    # (QQ/微信等 Electron 应用此前以 XWayland 运行, Chromium 在 X11 模式下无法可靠加载 fcitx im module)
    environment.variables.NIXOS_OZONE_WL = "1";
  };
}
