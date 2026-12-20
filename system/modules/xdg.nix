{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  defaultApps = mo.desktop.defaultApps;
  defaultAppPackages = map (entry: entry.package) defaultApps;
in
{
  config = lib.mkIf mo.desktop.enable {
    assertions = [
      {
        assertion =
          defaultApps == [ ]
          || (
            config.xdg.mime.defaultApplications == { }
            && config.xdg.mime.addedAssociations == { }
            && config.xdg.mime.removedAssociations == { }
          );
        message = "mo.desktop.defaultApps manages /etc/xdg/mimeapps.list directly and cannot be combined with xdg.mime.{defaultApplications,addedAssociations,removedAssociations}.";
      }
    ];

    xdg.portal = {
      enable = true;
      extraPortals =
        with pkgs;
        [ xdg-desktop-portal-gtk ]
        ++ lib.optionals mo.desktop.wm.niri [ xdg-desktop-portal-gnome ]
        ++ lib.optionals mo.desktop.wm.hyprland [ xdg-desktop-portal-hyprland ];
    };

    environment.systemPackages = defaultAppPackages;

    environment.etc."xdg/mimeapps.list" = lib.mkIf (defaultApps != [ ]) {
      source = pkgs.mkMimeapps defaultApps;
    };
  };
}
