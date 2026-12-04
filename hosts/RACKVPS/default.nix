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
      tailscale = {
        enable = true;
        autoStart = true;
        relayServerPort = 40000;
      };
      docker = true;
      postgres = true;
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
          "mux.akiron.dev" = {
            forceSSL = true;
            locations."/" = {
              proxyPass = "http://127.0.0.1:17322";
              proxyWebsockets = true;
              extraConfig = ''
                proxy_read_timeout 3600s;
              '';
            };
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
