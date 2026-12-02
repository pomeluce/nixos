{ config, lib, ... }:
{
  config = lib.mkIf config.mo.profiles.physical.enable {
    services.upower = {
      enable = true;
      ignoreLid = true;
    };
  };
}
