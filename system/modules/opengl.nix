{ config, lib, ... }:
{
  # OpenGL
  config = lib.mkIf config.mo.desktop.enable {
    hardware.graphics = {
      enable = true;
      enable32Bit = true;
    };
  };
}
