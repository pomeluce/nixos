{ ... }:
{
  imports = [ ../common.nix ];

  mo = {
    profiles = {
      dev.enable = false;
      physical.enable = false;
    };

    agentic.enable = false;

    system = {
      wsl = false;
      bluetooth = false;
      mihomo = false;
      docker = true;
      postgres = true;
      vaultwarden.enable = true;
      nginx = {
        enable = true;
        virtualHosts = {
          "akiron.dev" = {
            forceSSL = true;
            locations."/".return = "301 https://www.akiron.dev$request_uri";
          };
          "www.akiron.dev" = {
            forceSSL = true;
            root = "/srv/sites/akiron.dev";
          };
        };
      };

      boot.mode = "bios";
      boot.device = "/dev/vda";

      # intel, amd, nvidia, intel-nvidia, amd-nvidia
      gpu.kind = [ ];
    };

    desktop.enable = false;

    programs = {
      zsh.promptStyle = "compact";

      ssh.enableHost = false;
      ssh.enableKey = false;
    };
  };
}
