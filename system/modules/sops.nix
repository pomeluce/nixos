{
  config,
  lib,
  ...
}:
let
  mo = config.mo;
  chromiumEnabled = mo.desktop.enable && mo.programs.chromium.enable;
  sshPrivSecret = {
    sopsFile = ../../secrets/ssh.yaml;
    mode = "0400";
    owner = "root";
    group = "root";
  };
  sshPubSecret = {
    sopsFile = ../../secrets/ssh.yaml;
    mode = "0444";
    owner = "root";
    group = "root";
  };
in
{
  sops = {
    defaultSopsFile = ../../secrets/system.yaml;
    age = {
      generateKey = true;
      keyFile = "/etc/ssh/age/keys.txt";
    };

    # 高危 SSH 私钥仅在内存 tmpfs 解密且仅 root 可读, 由 sshctl unlock 注入用户 ssh-agent
    secrets.ID_GITHUB = lib.mkIf mo.programs.ssh.enableKey sshPrivSecret;
    secrets.ID_SSH = lib.mkIf mo.programs.ssh.enableKey sshPrivSecret;
    secrets.ID_GITHUB_PUB = lib.mkIf mo.programs.ssh.enableKey sshPubSecret;
    secrets.ID_SSH_PUB = lib.mkIf mo.programs.ssh.enableKey sshPubSecret;

    secrets.ACCESS_TOKEN = {
      mode = "0400";
      owner = config.users.users."${mo.username}".name;
    };
    secrets.MIHOMO_PROVIDER = lib.mkIf mo.system.mihomo { };
    secrets.PG_INITIAL = lib.mkIf mo.system.postgres {
      sopsFile = ../../secrets/postgres.yaml;
      mode = "0400";
      owner = config.users.users.postgres.name;
    };

    secrets.SSL_CF_PEM = lib.mkIf mo.system.nginx.enable {
      sopsFile = ../../secrets/ssl.yaml;
      owner = config.users.users.nginx.name;
    };
    secrets.SSL_CF_KEY = lib.mkIf mo.system.nginx.enable {
      sopsFile = ../../secrets/ssl.yaml;
      owner = config.users.users.nginx.name;
    };

    secrets.GOOGLE_API_KEY = lib.mkIf chromiumEnabled {
      sopsFile = ../../secrets/google.yaml;
      mode = "0400";
      owner = config.users.users."${mo.username}".name;
    };
    secrets.GOOGLE_DEFAULT_CLIENT_ID = lib.mkIf chromiumEnabled {
      sopsFile = ../../secrets/google.yaml;
      mode = "0400";
      owner = config.users.users."${mo.username}".name;
    };
    secrets.GOOGLE_DEFAULT_CLIENT_SECRET = lib.mkIf chromiumEnabled {
      sopsFile = ../../secrets/google.yaml;
      mode = "0400";
      owner = config.users.users."${mo.username}".name;
    };
  };
}
