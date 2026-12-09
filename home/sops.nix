{ config, lib, ... }:
let
  mo = config.mo;
in
{
  sops = {
    defaultSopsFile = ../secrets/home.yaml;
    age = {
      generateKey = true;
      keyFile = "/etc/ssh/age/keys.txt";
    };

    secrets.ID_GITHUB = lib.mkIf mo.programs.ssh.enableKey { sopsFile = ../secrets/ssh.yaml; };
    secrets.ID_GITHUB_PUB = lib.mkIf mo.programs.ssh.enableKey { sopsFile = ../secrets/ssh.yaml; };
    secrets.ID_SOPS = lib.mkIf mo.programs.ssh.enableKey { sopsFile = ../secrets/ssh.yaml; };
    secrets.ID_SOPS_PUB = lib.mkIf mo.programs.ssh.enableKey { sopsFile = ../secrets/ssh.yaml; };
    secrets.ID_SSH = lib.mkIf mo.programs.ssh.enableKey { sopsFile = ../secrets/ssh.yaml; };
    secrets.ID_SSH_PUB = lib.mkIf mo.programs.ssh.enableKey { sopsFile = ../secrets/ssh.yaml; };

    secrets.VPS_ALIYUN_IP = lib.mkIf mo.programs.ssh.enableHost { sopsFile = ../secrets/vps.yaml; };
    secrets.VPS_ALIYUN_PORT = lib.mkIf mo.programs.ssh.enableHost { sopsFile = ../secrets/vps.yaml; };
    secrets.VPS_RACK_IP = lib.mkIf mo.programs.ssh.enableHost { sopsFile = ../secrets/vps.yaml; };
    secrets.VPS_RACK_PORT = lib.mkIf mo.programs.ssh.enableHost { sopsFile = ../secrets/vps.yaml; };
  };
}
