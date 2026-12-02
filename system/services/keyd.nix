{ config, lib, ... }:
let
  mo = config.mo;
in
{
  config = lib.mkIf mo.desktop.enable {
    services.keyd = {
      enable = mo.programs.keyd.enable;
      keyboards = {
        defaults = {
          ids = [ "*" ];
          settings = mo.programs.keyd.settings;
        };
      };
    };
    # Do not auto-start keyd on boot unless explicitly enabled; invoke manually when needed.
    systemd.services.keyd.wantedBy = lib.mkIf (!mo.programs.keyd.autoStart) (lib.mkForce [ ]);
  };
}
