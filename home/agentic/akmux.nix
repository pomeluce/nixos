{
  config,
  lib,
  pkgs,
  ...
}:
let
  agentic = config.mo.agentic;
  akmuxCfg = agentic.akmux;
  daemonCfg = akmuxCfg.daemon;

  # When desktop is enabled, pkgs.akmux already ships akmux, akmuxd, akmux-cef-host, and akmux-relay.
  # Reuse it for the daemon service as well so home.packages never collides with pkgs.akmuxd.
  daemonPkg = if akmuxCfg.desktop.enable then pkgs.akmux else pkgs.akmuxd;

  # Keep ambient credentials and Windows interop out of the daemon environment by default.
  blockedEnvVars = [
    "SSH_AUTH_SOCK"
    "SOPS_AGE_KEY_FILE"
    "WSL_INTEROP"
    "GITHUB_TOKEN"
    "GH_TOKEN"
    "AWS_SECRET_ACCESS_KEY"
    "AWS_SESSION_TOKEN"
  ];

  daemonPath = config.home.sessionPath ++ [
    "/run/wrappers/bin"
    "${config.home.profileDirectory}/bin"
    "/etc/profiles/per-user/${config.home.username}/bin"
    "/nix/var/nix/profiles/default/bin"
    "/run/current-system/sw/bin"
  ];

  escapeSystemdValue =
    value: lib.replaceStrings [ "\\" "\"" "%" ] [ "\\\\" "\\\"" "%%" ] (toString value);

  escapeSystemdEnv = name: value: "\"${name}=${escapeSystemdValue value}\"";

  escapeSystemdArg = value: "\"${escapeSystemdValue value}\"";

  daemonSessionEnv = lib.mapAttrsToList escapeSystemdEnv (
    lib.filterAttrs (
      name: value:
      !(builtins.elem name (blockedEnvVars ++ [ "PATH" ])) && !(lib.hasInfix "$" (toString value))
    ) config.home.sessionVariables
  );

  daemonArgs = [
    "serve"
    "--no-tray"
  ]
  ++ lib.optionals (daemonCfg.listenE2ee != null) [
    "--listen-e2ee"
    daemonCfg.listenE2ee
  ]
  ++ lib.optionals (daemonCfg.relayUrl != null) [
    "--relay-url"
    daemonCfg.relayUrl
  ]
  ++ lib.optionals (daemonCfg.pushBridgeUrl != null) [
    "--push-bridge-url"
    daemonCfg.pushBridgeUrl
  ]
  ++ lib.concatMap (ep: [
    "--advertise-endpoint"
    ep
  ]) daemonCfg.advertiseEndpoints;
in
lib.mkIf (agentic.enable && akmuxCfg.enable) {
  home.packages =
    lib.optional akmuxCfg.desktop.enable pkgs.akmux
    ++ lib.optional (!akmuxCfg.desktop.enable && daemonCfg.enable) pkgs.akmuxd;

  systemd.user.services.akmuxd = lib.mkIf daemonCfg.enable {
    Unit = {
      Description = "AkironMux v3 Host Daemon (akmuxd)";
      After = [ "network-online.target" ];
    };

    Service = {
      Type = "simple";
      ExecStart = "${daemonPkg}/bin/akmuxd ${lib.concatMapStringsSep " " escapeSystemdArg daemonArgs}";
      WorkingDirectory = "%h";
      Restart = "on-failure";
      RestartSec = 3;
      UnsetEnvironment = blockedEnvVars;
      Environment = [
        (escapeSystemdEnv "PATH" (lib.concatStringsSep ":" daemonPath))
      ]
      ++ daemonSessionEnv;
    };

    Install = lib.mkIf daemonCfg.autoStart {
      WantedBy = [ "default.target" ];
    };
  };
}
