{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  bg = pkgs.fetchurl {
    # url = "https://www.desktophut.com/files/ymkspRzeH0-wallpaper.mp4";
    # hash = "sha256-WG8UI10NA4EAx63SU4Wb8x0r2TX7bOT5qLB1jKaSTKg=";
    # url = "https://www.desktophut.com/files/IGMGGy5nHoWdmM1_Sasuke%20Uchiha%20-%20Red%20&%20Black%20Live%20Wallpaper.mp4";
    # hash = "sha256-zoBifhQ+/U6ouG5/vESAALf5bC/4EnG8hdRMLbYt8kY=";
    url = "https://www.desktophut.com/files/1776854426.mp4";
    hash = "sha256-eNcr4CJrk56vBcaJAvhQ72bb75geC/oRqxiqybqN0Vg=";
  };
  silent = pkgs.silent.override {
    theme = "default";
    extraBackgrounds = [ bg ];
    theme-overrides = {
      "LoginScreen" = {
        background = "${bg.name}";
      };
      "LockScreen" = {
        background = "${bg.name}";
      };
    };
  };
in
{
  config = lib.mkIf mo.desktop.enable (
    lib.mkMerge [
      {
        # Enable the X11 windowing system.
        services.xserver = {
          enable = true;
          excludePackages = with pkgs; [ xterm ];
          desktopManager = {
            xterm.enable = false;
          };
          displayManager = {
            startx.enable = true;
          };
          # Configure keymap in X11
          xkb.layout = "us";
        };
      }

      (lib.mkIf mo.desktop.dm.sddm {
        services.displayManager.sddm = {
          enable = true;
          wayland.enable = true;
          enableHidpi = true;
          package = pkgs.kdePackages.sddm;
          theme = silent.pname;
          extraPackages = silent.propagatedBuildInputs;
          settings = {
            # required for styling the virtual keyboard
            General = {
              GreeterEnvironment = "QT_SCREEN_SCALE_FACTORS=${pkgs.lib.utils.floatToString mo.desktop.scaling.sddm},QML2_IMPORT_PATH=${silent}/share/sddm/themes/${silent.pname}/components/,QT_IM_MODULE=qtvirtualkeyboard";
              InputMethod = "qtvirtualkeyboard";
            };
          };
        };

        environment.systemPackages = [ silent ];
      })
    ]
  );
}
