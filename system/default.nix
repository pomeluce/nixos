# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{
  lib,
  config,
  host,
  inputs,
  ...
}:
let
  mo = config.mo;
in
{
  imports = [
    # 基础模块
    ./user.nix
    ./packages.nix
    ./env.nix
    ./locale.nix
    ./modules/boot.nix
    ./modules/opengl.nix
    ./modules/gc.nix
    ./modules/sops.nix

    # 功能模块
    ./modules/chromium
    ./modules/bluetooth.nix
    ./modules/nvidia.nix
    ./modules/steam.nix
    ./modules/docker.nix
    ./modules/virt.nix
    ./modules/wsl.nix
    ./modules/desktop
    ./modules/xdg.nix

    # 服务模块
    ./services/antigravity-server
    ./services/pipewire.nix
    ./services/upower.nix
    ./services/keyd.nix
    ./services/xserver.nix
    ./services/postgres.nix
    ./services/others.nix
    ./services/mihomo.nix
    ./services/wallpaper.nix
    ./services/firewall.nix
    ./services/nginx.nix
    ./services/tailscale.nix
    ./services/sunshine.nix
    ./services/vaultwarden.nix

    # 工具模块
    ./tools/hidacl.nix
    ./tools/ractl.nix
    ./tools/secrun.nix
    ./tools/sopsctl.nix
    ./tools/sshctl.nix

    # 外部模块
    "${inputs.nixos-wsl}/modules"
  ];

  networking.hostName = "${host}";
  networking.networkmanager = {
    enable = lib.mkDefault (!mo.system.wsl);
    wifi.powersave = lib.mkIf mo.profiles.physical.enable false;
  };

  boot.extraModprobeConfig = lib.mkIf (mo.profiles.physical.enable && !mo.system.wsl) ''
    # Keep Intel Wi-Fi (iwlmvm) active to avoid missed-beacon AP drops under sustained UDP streaming.
    options iwlmvm power_scheme=1
  '';

  programs.dconf.enable = mo.desktop.enable;
  programs.zsh.enable = true;

  systemd.services.nix-daemon.environment = lib.mkIf mo.system.proxy.enable {
    http_proxy = mo.system.proxy.http;
    https_proxy = mo.system.proxy.https;
  };

  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.11"; # Did you read the comment?

}
