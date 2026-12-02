{
  config,
  lib,
  ...
}:
let
  mo = config.mo;
in
{
  config = lib.mkIf (mo.desktop.enable && mo.desktop.wm.hyprland) {
    programs.hyprland = {
      enable = true;
      withUWSM = true;
      xwayland.enable = true;
    };
  };
}
