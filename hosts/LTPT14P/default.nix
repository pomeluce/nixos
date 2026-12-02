{ ... }:
{
  imports = [ ../common.nix ];

  mo = {
    profiles = {
      dev.enable = true;
      physical.enable = false;
    };

    system = {
      wsl = true;
      bluetooth = false;
      mihomo = false;
      docker = true;
      postgres = true;

      # firewall
      firewall.trustedInterfaces = [ "loopback0" ]; # 在 WSL 2 的镜像网络模式下, 需放行 "loopback0", 否则主机 localhost 访问会被拦截

      # intel, amd, nvidia, intel-nvidia, amd-nvidia
      gpu.kind = [ ];
    };

    desktop.enable = false;

    programs = {
      ssh.hosts = {
        "github.com" = {
          HostName = "ssh.github.com";
          Port = 443;
          IdentityFile = "~/.ssh/id_github";
        };
        "192.100.30.115" = {
          HostName = "192.100.30.115";
          IdentityFile = "~/.ssh/id_gitlab";
        };
        "192.100.2.171" = {
          HostName = "192.100.2.171";
          IdentityFile = "~/.ssh/id_gitlab";
        };
        dev = {
          HostName = "192.100.2.171";
          IdentityFile = "~/.ssh/id_ssh";
        };
        algorithm = {
          HostName = "192.100.6.88";
          IdentityFile = "~/.ssh/id_ssh";
        };
        conevps = {
          HostNameSecret = "VPS_CONE_IP";
          PortSecret = "VPS_CONE_PORT";
          IdentityFile = "~/.ssh/id_ssh";
        };
        rackvps = {
          HostNameSecret = "VPS_RACK_IP";
          PortSecret = "VPS_RACK_PORT";
          IdentityFile = "~/.ssh/id_ssh";
        };
      };

      nvim.settings = {
        header.env = {
          USER = "kzuo";
        };
        lsp.jdtls = {
          maven.userSettings = "~/.m2/settings-siact.xml";
        };
      };
    };
  };
}
