{ config, lib, ... }:
let
  mo = config.mo;
in
{
  config = lib.mkIf mo.programs.ssh.enableHost {
    home.sessionVariables = {
      SOPS_AGE_KEY_FILE = "${config.home.homeDirectory}/.config/sops/age/user-keys.txt";
    };

    sops = {
      defaultSopsFile = ../secrets/home.yaml;
      age = {
        generateKey = false;
        keyFile = "${config.home.homeDirectory}/.config/sops/age/user-keys.txt";
      };

      secrets.VPS_ALIYUN_IP = {
        sopsFile = ../secrets/vps.yaml;
      };
      secrets.VPS_ALIYUN_PORT = {
        sopsFile = ../secrets/vps.yaml;
      };
      secrets.VPS_GCPCS_IP = {
        sopsFile = ../secrets/vps.yaml;
      };
      secrets.VPS_GCPCS_PORT = {
        sopsFile = ../secrets/vps.yaml;
      };
      secrets.VPS_RACK_IP = {
        sopsFile = ../secrets/vps.yaml;
      };
      secrets.VPS_RACK_PORT = {
        sopsFile = ../secrets/vps.yaml;
      };
    };
  };
}
