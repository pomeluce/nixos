{
  config,
  lib,
  ...
}:
let
  ts = config.mo.system.tailscale;
in
{
  config = lib.mkIf ts.enable {
    services.tailscale = {
      enable = true;
      # Open UDP 41641 (and relayServerPort when configured) for NAT traversal / Peer Relay.
      openFirewall = true;
      inherit (ts) relayServerPort;
    };

    networking.firewall.trustedInterfaces = [
      config.services.tailscale.interfaceName
    ];

    # Do not auto-start on boot unless explicitly enabled; invoke via remote-access on/off.
    systemd.services.tailscaled = {
      wantedBy = lib.mkIf (!ts.autoStart) (lib.mkForce [ ]);
      after = lib.optionals config.mo.system.mihomo [ "mihomo.service" ];
      # tailscaled marks outbound sockets with fwmark 0x80000 (ip rule 5210), bypassing Mihomo TUN (9002).
      # Route control-plane HTTPS/DERP via Mihomo's local mixed port while keeping WireGuard UDP direct.
      environment = lib.mkIf config.mo.system.mihomo {
        HTTP_PROXY = "http://127.0.0.1:7890";
        HTTPS_PROXY = "http://127.0.0.1:7890";
        NO_PROXY = "localhost,127.0.0.1,::1,100.64.0.0/10,fd7a:115c:a1e0::/48";
      };
    };
  };
}
