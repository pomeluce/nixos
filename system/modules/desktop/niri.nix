{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
in
{
  config = lib.mkIf (mo.desktop.enable && mo.desktop.wm.niri) {
    environment.systemPackages = with pkgs; [
      # morewaita-icon-theme
      # adwaita-icon-theme
      # whitesur-gtk-theme
      # bibata-cursors
      loupe
      nautilus
      nautilus-python
      nautilus-open-any-terminal
      celluloid
      # gnome-control-center
      gnome-calendar
      gnome-calculator
      gsettings-desktop-schemas
      wl-clipboard
      xwayland-satellite
      xrdb
      fprintd
      screenshot
    ];
    environment.pathsToLink = [
      "/share/nautilus-python/extensions"
    ];
    environment.sessionVariables = {
      FILE_MANAGER = "nautilus";
      NAUTILUS_4_EXTENSION_DIR = lib.mkDefault "${pkgs.nautilus-python}/lib/nautilus/extensions-4";
    };
  };
}
