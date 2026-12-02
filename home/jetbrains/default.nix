{
  lib,
  config,
  pkgs,
  ...
}:
{

  config = lib.mkIf config.mo.desktop.enable {
    home.packages = with pkgs; [
      jetbrains.datagrip
    ];

    home.file.".jetbrains/datagrip.vmoptions".source = pkgs.runCommand "datagrip.vmoptions" { } ''
      cat ${pkgs.jetbrains.datagrip}/datagrip/bin/datagrip64.vmoptions > "$out"
      printf '\n-javaagent:%s\n' ${./netfilter/ja-netfilter.jar} >> "$out"
    '';

    home.sessionVariables = {
      DATAGRIP_VM_OPTIONS = "${config.home.homeDirectory}/.jetbrains/datagrip.vmoptions";
    };

    home.file.".ideavimrc".source = ./ideavimrc;
  };
}
