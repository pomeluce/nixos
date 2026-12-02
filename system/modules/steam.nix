{
  config,
  lib,
  pkgs,
  ...
}:
let
  gs = pkgs.writeShellApplication {
    name = "steam-gamescope-run";
    runtimeInputs = [ pkgs.gamescope ];
    # `steam` is provided at runtime by programs.steam in the system profile.
    excludeShellChecks = [ "SC2154" ];
    text = ''
      set -x

      gamescopeArgs=(
        --adaptive-sync # VRR support
        --hdr-enabled
        --mangoapp # performance overlay
        --rt
        --steam
      )
      steamArgs=(
        -pipewire-dmabuf
        -tenfoot
      )
      mangoConfig=(
        cpu_temp
        gpu_temp
        ram
        vram
      )
      MANGOHUD=1
      MANGOHUD_CONFIG="$(
        IFS=,
        echo "''${mangoConfig[*]}"
      )"
      export MANGOHUD MANGOHUD_CONFIG
      exec gamescope "''${gamescopeArgs[@]}" -- steam "''${steamArgs[@]}"
    '';
  };
in
{
  config = lib.mkIf config.mo.programs.steam.enable {
    programs = {
      gamescope = {
        enable = true;
        capSysNice = true;
      };
      steam = {
        enable = true;
        remotePlay.openFirewall = true; # Open ports in the firewall for Steam Remote Play
        dedicatedServer.openFirewall = true; # Open ports in the firewall for Source Dedicated Server
        localNetworkGameTransfers.openFirewall = true; # Open ports in the firewall for Steam Local Network Game Transfers
        gamescopeSession.enable = true;
        extest.enable = true;
        extraCompatPackages = with pkgs; [ proton-ge-bin ];
        extraPackages = with pkgs; [ gamescope ];
      };
    };
    hardware.xone.enable = true; # support for the xbox controller USB dongle
    hardware.xpadneo.enable = true;

    services = {
      # enable scx for game, needs kernel version >= 6.12, see https://github.com/sched-ext/scx/blob/main/scheds/rust/scx_lavd/README.md
      scx-loader = {
        enable = true;
        config.default_sched = "scx_lavd";
      };
    };
    environment.systemPackages = with pkgs; [
      mangohud
      gamemode
      gs
    ];
  };
}
