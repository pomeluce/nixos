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
      antigravityServer.enable = true;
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
      bitwarden.enable = true;

      ssh.hosts = {
        aliyuncs = {
          HostNameSecret = "VPS_ALIYUN_IP";
          PortSecret = "VPS_ALIYUN_PORT";
          IdentityFile = "~/.ssh/id_ssh.pub";
        };
        gcpcs = {
          HostNameSecret = "VPS_GCPCS_IP";
          PortSecret = "VPS_GCPCS_PORT";
          IdentityFile = "~/.ssh/id_ssh.pub";
        };
        rackvps = {
          HostNameSecret = "VPS_RACK_IP";
          PortSecret = "VPS_RACK_PORT";
          IdentityFile = "~/.ssh/id_ssh.pub";
        };
        "github.com" = {
          HostName = "ssh.github.com";
          Port = 443;
          IdentityFile = "~/.ssh/id_github.pub";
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
          IdentityFile = "~/.ssh/id_ssh.pub";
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
