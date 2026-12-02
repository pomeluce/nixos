{ config, lib, ... }:
{
  config = lib.mkIf config.mo.profiles.dev.enable {
    programs.uv = {
      enable = true;
      settings = { };
    };
  };
}
