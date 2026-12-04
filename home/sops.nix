{ config, lib, ... }:
let
  mo = config.mo;
  ccswitchEnabled = mo.agentic.enable && mo.agentic.ccswitch;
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

    secrets.DEEPSEEK_API_KEY = lib.mkIf ccswitchEnabled { sopsFile = ../secrets/ai.yaml; };
    secrets.NFTS_API_KEY = lib.mkIf ccswitchEnabled { sopsFile = ../secrets/ai.yaml; };
    secrets.OPENROUTER_API_KEY = lib.mkIf ccswitchEnabled { sopsFile = ../secrets/ai.yaml; };
    secrets.ZAI_API_KEY = lib.mkIf ccswitchEnabled { sopsFile = ../secrets/ai.yaml; };

    secrets.VPS_ALIYUN_IP = lib.mkIf mo.programs.ssh.enableHost { sopsFile = ../secrets/vps.yaml; };
    secrets.VPS_ALIYUN_PORT = lib.mkIf mo.programs.ssh.enableHost { sopsFile = ../secrets/vps.yaml; };
    secrets.VPS_RACK_IP = lib.mkIf mo.programs.ssh.enableHost { sopsFile = ../secrets/vps.yaml; };
    secrets.VPS_RACK_PORT = lib.mkIf mo.programs.ssh.enableHost { sopsFile = ../secrets/vps.yaml; };
  };
}
