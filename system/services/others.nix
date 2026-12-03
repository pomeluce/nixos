{ config, lib, ... }:
let
  mo = config.mo;
in
{
  # Dbus
  services.dbus.enable = true;
  # Enable touchpad support (enabled default in most desktopManager).
  services.libinput.enable = mo.desktop.enable;
  # Enable the OpenSSH daemon with hardened defaults.
  services.openssh = {
    enable = true;
    ports = mo.programs.ssh.ports;
    settings = {
      PasswordAuthentication = lib.mkDefault false;
      KbdInteractiveAuthentication = lib.mkDefault false;
      PermitRootLogin = lib.mkDefault "no";
      X11Forwarding = lib.mkDefault false;
    };
  };
  programs.mosh = lib.mkIf mo.system.mosh {
    enable = true;
    # Only accessible over trusted interfaces (e.g. tailscale0), not LAN/WAN.
    openFirewall = false;
  };
  # rtkit
  security.rtkit.enable = mo.desktop.enable;
  # usbmuxd
  services.usbmuxd.enable = mo.profiles.physical.enable;
  # fwupd
  services.fwupd.enable = mo.profiles.physical.enable;
}
