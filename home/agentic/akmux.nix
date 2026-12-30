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

  escapeSystemdPercent = value: lib.replaceStrings [ "%" ] [ "%%" ] (toString value);

  effectiveBlockedEnvVars = builtins.filter (
    name: !(builtins.hasAttr name daemonCfg.environment)
  ) blockedEnvVars;

  daemonSessionEnv = lib.mapAttrs (_: escapeSystemdPercent) (
    lib.filterAttrs (
      name: value:
      !(builtins.elem name (blockedEnvVars ++ [ "PATH" ])) && !(lib.hasInfix "$" (toString value))
    ) config.home.sessionVariables
  );

  daemonEnv = {
    PATH = escapeSystemdPercent (lib.concatStringsSep ":" daemonPath);
  }
  // daemonSessionEnv
  // daemonCfg.environment;
in
lib.mkIf (agentic.enable && akmuxCfg.enable) {
  home.packages =
    lib.optional akmuxCfg.desktop.enable pkgs.akmux
    ++ lib.optional (!akmuxCfg.desktop.enable && daemonCfg.enable) pkgs.akmuxd;

  services.akmuxd = lib.mkIf daemonCfg.enable {
    enable = true;
    package = daemonPkg;
    inherit (daemonCfg)
      noTray
      socket
      listenE2ee
      advertiseEndpoints
      relayUrl
      pushBridgeUrl
      extraArgs
      ;
    environment = daemonEnv;
  };

  systemd.user.services.akmuxd = lib.mkIf daemonCfg.enable {
    Service = {
      WorkingDirectory = "%h";
      UnsetEnvironment = effectiveBlockedEnvVars;
    };
    Install = lib.mkIf (!daemonCfg.autoStart) {
      WantedBy = lib.mkForce [ ];
    };
  };
}
