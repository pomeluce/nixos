{
  config,
  lib,
  pkgs,
  ...
}:
let
  isIntel = lib.any (type: lib.hasInfix "intel" type) config.mo.system.gpu.kind;
in
{
  # OpenGL
  config = lib.mkIf config.mo.desktop.enable {
    hardware.graphics = {
      enable = true;
      enable32Bit = true;
      extraPackages = lib.optionals isIntel (
        with pkgs;
        [
          intel-media-driver
          vpl-gpu-rt
        ]
      );
    };
  };
}
