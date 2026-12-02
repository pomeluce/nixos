{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  bootConfig = mo.system.boot;
in
{
  config = lib.mkIf (!mo.system.wsl) {
    assertions = [
      {
        assertion = bootConfig.mode != "bios" || bootConfig.device != "nodev";
        message = "BIOS boot mode requires mo.system.boot.device to be a real disk device, for example /dev/vda.";
      }
    ];

    boot.loader = lib.mkMerge [
      {
        grub = {
          enable = lib.mkDefault true;
          useOSProber = mo.profiles.physical.enable;
          device = bootConfig.device;
          # gfxmodeEfi = "1920x1080";
          # theme = "${pkgs.elegant-theme}/grub/themes/Elegant-mojave-blur-left-dark";
          font = lib.mkIf mo.desktop.enable "${pkgs.maple-mono.NormalNL-NF-unhinted}/share/fonts/truetype/MapleMonoNormalNL-NF-Bold.ttf";
        };
        elegant-grub2-theme = {
          enable = mo.desktop.enable;
          theme = "mojave";
          screen = "2k";
          type = "blur";
          color = "dark";
          side = "left";
          logo = "system";
        };
      }

      (lib.mkIf (bootConfig.mode == "efi") {
        efi = {
          canTouchEfiVariables = true;
          efiSysMountPoint = "/boot";
        };
        grub.efiSupport = true;
      })
    ];
  };
}
