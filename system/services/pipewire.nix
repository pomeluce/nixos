{ config, lib, ... }:
{
  # Pipewire
  config = lib.mkIf config.mo.desktop.enable {
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
      wireplumber.enable = true;
    };
  };
}
