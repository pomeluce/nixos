{
  config,
  lib,
  ...
}:
let
  cfg = config.mo.system.vaultwarden;
  upstream = "http://127.0.0.1:${toString cfg.port}";
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.mo.system.nginx.enable;
        message = "mo.system.vaultwarden requires mo.system.nginx.enable = true.";
      }
    ];

    services.vaultwarden = {
      enable = true;
      dbBackend = "sqlite_system";
      configureNginx = false;
      inherit (cfg) backupDir environmentFile;
      config = {
        DOMAIN = "https://${cfg.domain}";
        ROCKET_ADDRESS = "127.0.0.1";
        ROCKET_PORT = cfg.port;
        ROCKET_LOG = "warn";
        SIGNUPS_ALLOWED = cfg.signupsAllowed;
        INVITATIONS_ALLOWED = false;
        SHOW_PASSWORD_HINT = false;
        IP_HEADER = cfg.ipHeader;
        EXTENDED_LOGGING = true;
      };
    };

    mo.system.nginx.virtualHosts.${cfg.domain} = {
      forceSSL = true;
      extraConfig = ''
        client_max_body_size 128M;
        add_header X-Robots-Tag "noindex, nofollow" always;
      '';
      locations = {
        "/" = {
          proxyPass = upstream;
          proxyWebsockets = true;
        };
        "= /notifications/hub" = {
          proxyPass = upstream;
          proxyWebsockets = true;
          extraConfig = "proxy_read_timeout 3600s;";
        };
        "= /notifications/anonymous-hub" = {
          proxyPass = upstream;
          proxyWebsockets = true;
          extraConfig = "proxy_read_timeout 3600s;";
        };
      };
    };
  };
}
