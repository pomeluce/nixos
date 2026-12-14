{
  lib,
  pkgs,
  ...
}:
let
  nvimBin = lib.getExe pkgs.neovim;
in
{
  config.environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "sopsctl";
      runtimeInputs = [
        pkgs.neovim
        pkgs.sops
      ];
      text = ''
        exec /run/wrappers/bin/sudo \
          SOPS_AGE_KEY_FILE=/etc/ssh/age/keys.txt \
          EDITOR=${nvimBin} \
          VISUAL=${nvimBin} \
          ${lib.getExe pkgs.sops} "$@"
      '';
    })
  ];
}
