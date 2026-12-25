{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  cfg = mo.system.antigravityServer;
  username = mo.username;
  userHome = config.users.users.${username}.home;
  dynamicLinker = pkgs.stdenv.cc.bintools.dynamicLinker;
  patcher = pkgs.writeShellApplication {
    name = "antigravity-server-patcher";
    runtimeInputs = [
      pkgs.patchelf
      pkgs.python3
    ];
    text = ''
      exec python3 ${./patcher.py} \
        --home ${lib.escapeShellArg userHome} \
        --interpreter ${lib.escapeShellArg dynamicLinker} \
        --patchelf ${lib.escapeShellArg (lib.getExe pkgs.patchelf)} \
        "$@"
    '';
  };
in
{
  config = lib.mkIf cfg.enable {
    systemd.services.antigravity-server-patcher = {
      description = "Auto-patch Antigravity Desktop remote language_server interpreter";
      after = [ "local-fs.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "simple";
        User = username;
        Group = username;
        ExecStart = lib.getExe patcher;
        Restart = "on-failure";
        RestartSec = 2;
        UMask = "0077";
        NoNewPrivileges = true;
        PrivateTmp = true;
        PrivateNetwork = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ userHome ];
        InaccessiblePaths = [
          "-/etc/ssh"
          "-${userHome}/.ssh"
          "-${userHome}/.gnupg"
          "-${userHome}/.config/sops"
          "-${userHome}/.config/rbw"
          "-${userHome}/.local/share/rbw"
        ];
        CapabilityBoundingSet = "";
      };
    };
  };
}
