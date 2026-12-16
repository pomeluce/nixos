{
  config,
  lib,
  ...
}:
let
  ts = config.mo.system.tailscale;
  mihomoEnabled = config.mo.system.mihomo;
  baseNoProxy = [
    "localhost"
    "127.0.0.1"
    "::1"
    "100.64.0.0/10"
    "fd7a:115c:a1e0::/48"
  ]
  ++ ts.noProxyHosts;
  useSecretNoProxy = mihomoEnabled && ts.noProxySecrets != [ ];
in
{
  config = lib.mkIf ts.enable {
    services.tailscale = {
      enable = true;
      # Open UDP 41641 only when P2P direct connections are allowed.
      openFirewall = !ts.disableDirect;
    };

    networking.firewall.trustedInterfaces = [
      config.services.tailscale.interfaceName
    ];

    sops.secrets = lib.mkIf useSecretNoProxy (
      lib.genAttrs ts.noProxySecrets (_: {
        sopsFile = ../../secrets/vps.yaml;
        mode = "0400";
      })
    );

    sops.templates."tailscaled-proxy.env" = lib.mkIf useSecretNoProxy {
      mode = "0400";
      content = ''
        NO_PROXY=${
          lib.concatStringsSep "," (
            baseNoProxy ++ map (name: config.sops.placeholder.${name}) ts.noProxySecrets
          )
        }
      '';
    };

    # Do not auto-start on boot unless explicitly enabled; invoke via ractl on/off.
    systemd.services.tailscaled = {
      wantedBy = lib.mkIf (!ts.autoStart) (lib.mkForce [ ]);
      after = lib.optionals mihomoEnabled [ "mihomo.service" ];
      # tailscaled marks outbound sockets with fwmark 0x80000 (ip rule 5210), bypassing Mihomo TUN (9002).
      # Route control-plane HTTPS/external DERP via Mihomo's local mixed port while keeping WireGuard UDP direct
      # and excluding domestic self-hosted DERP hosts via NO_PROXY.
      environment =
        lib.optionalAttrs mihomoEnabled (
          {
            HTTP_PROXY = "http://127.0.0.1:7890";
            HTTPS_PROXY = "http://127.0.0.1:7890";
          }
          // lib.optionalAttrs (!useSecretNoProxy) {
            NO_PROXY = lib.concatStringsSep "," baseNoProxy;
          }
        )
        // lib.optionalAttrs ts.disableDirect {
          TS_DEBUG_NEVER_DIRECT_UDP = "true";
        };
      serviceConfig = lib.mkIf useSecretNoProxy {
        EnvironmentFile = [ config.sops.templates."tailscaled-proxy.env".path ];
      };
    };
  };
}
