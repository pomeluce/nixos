{
  config,
  lib,
  pkgs,
  ...
}:
let
  agentic = config.mo.agentic;
  paseo = agentic.paseo;
  daemonCfg = paseo.daemon;
  paseoPkg = pkgs.llm-agents.paseo;
  paseoHome = "${config.home.homeDirectory}/.paseo";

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

  escapeSystemdEnv =
    name: value:
    let
      escaped = lib.replaceStrings [ "\\" "\"" "%" ] [ "\\\\" "\\\"" "%%" ] (toString value);
    in
    "\"${name}=${escaped}\"";

  daemonSessionEnv = lib.mapAttrsToList escapeSystemdEnv (
    lib.filterAttrs (
      name: value:
      !(builtins.elem name (
        blockedEnvVars
        ++ [
          "PASEO_HOME"
          "PATH"
        ]
      ))
      && !(lib.hasInfix "$" (toString value))
    ) config.home.sessionVariables
  );
in
lib.mkIf (agentic.enable && paseo.enable) {
  assertions = [
    {
      assertion = !daemonCfg.enable || daemonCfg.listen != "";
      message = "mo.agentic.paseo.daemon.listen must be non-empty when mo.agentic.paseo.daemon.enable is true.";
    }
    {
      assertion = !(paseo.desktop.enable && daemonCfg.enable && daemonCfg.autoStart);
      message = "mo.agentic.paseo.desktop.enable and mo.agentic.paseo.daemon.autoStart cannot both be enabled because both manage ~/.paseo.";
    }
  ];

  home.packages =
    lib.optional paseo.desktop.enable pkgs.llm-agents.paseo-desktop
    ++ lib.optional daemonCfg.enable paseoPkg;

  home.activation.ensurePaseoConfig = lib.mkIf daemonCfg.enable (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      (
        set -euo pipefail
        PASEO_DIR="${paseoHome}"
        PASEO_CFG_FILE="$PASEO_DIR/config.json"
        TMP_FILE=""

        if [[ -v DRY_RUN ]]; then
          echo "ensurePaseoConfig: dry run, would reconcile $PASEO_CFG_FILE"
          exit 0
        fi

        cleanup() {
          if [ -n "$TMP_FILE" ] && [ -e "$TMP_FILE" ]; then
            ${pkgs.coreutils}/bin/rm -f "$TMP_FILE"
          fi
        }
        trap cleanup EXIT

        ${pkgs.coreutils}/bin/mkdir -p "$PASEO_DIR"
        ${pkgs.coreutils}/bin/chmod 700 "$PASEO_DIR"

        if [ -L "$PASEO_CFG_FILE" ] && [ ! -e "$PASEO_CFG_FILE" ]; then
          ${pkgs.coreutils}/bin/rm -f "$PASEO_CFG_FILE"
          existing_json="{}"
        elif [ -s "$PASEO_CFG_FILE" ]; then
          existing_json="$(${pkgs.coreutils}/bin/cat "$PASEO_CFG_FILE")"
          if ! printf '%s' "$existing_json" | ${pkgs.jq}/bin/jq -e 'type == "object"' >/dev/null 2>&1; then
            echo "ensurePaseoConfig: $PASEO_CFG_FILE is not a valid JSON object; refusing to overwrite" >&2
            exit 1
          fi
        else
          existing_json="{}"
        fi

        if [ -L "$PASEO_CFG_FILE" ]; then
          ${pkgs.coreutils}/bin/rm -f "$PASEO_CFG_FILE"
        fi

        TMP_FILE="$(${pkgs.coreutils}/bin/mktemp "$PASEO_DIR/.config.json.XXXXXX")"
        printf '%s' "$existing_json" | ${pkgs.jq}/bin/jq \
          --arg schema "https://paseo.sh/schemas/paseo.config.v1.json" \
          --arg listen ${lib.escapeShellArg daemonCfg.listen} \
          --argjson hostnames ${lib.escapeShellArg (builtins.toJSON daemonCfg.hostnames)} \
          '.["$schema"] = $schema
           | .version = (.version // 1)
           | .daemon = ((.daemon | if type == "object" then . else {} end) + {
               listen: $listen,
               hostnames: $hostnames
             })' \
          > "$TMP_FILE"
        ${pkgs.coreutils}/bin/chmod 600 "$TMP_FILE"

        if [ -f "$PASEO_CFG_FILE" ] && ${pkgs.diffutils}/bin/cmp -s "$TMP_FILE" "$PASEO_CFG_FILE"; then
          ${pkgs.coreutils}/bin/chmod 600 "$PASEO_CFG_FILE"
          ${pkgs.coreutils}/bin/rm -f "$TMP_FILE"
        else
          ${pkgs.coreutils}/bin/mv -f "$TMP_FILE" "$PASEO_CFG_FILE"
          ${pkgs.systemd}/bin/systemctl --user try-restart paseo.service >/dev/null 2>&1 || true
        fi
        TMP_FILE=""
      )
    ''
  );

  systemd.user.services.paseo = lib.mkIf daemonCfg.enable {
    Unit = {
      Description = "Paseo AI coding agent daemon";
      After = [ "network.target" ];
    };

    Service = {
      Type = "simple";
      ExecStart = "${lib.getExe paseoPkg} daemon run";
      WorkingDirectory = "%h";
      Restart = "on-failure";
      RestartSec = 5;
      UnsetEnvironment = blockedEnvVars;
      Environment = [
        (escapeSystemdEnv "PASEO_HOME" paseoHome)
        (escapeSystemdEnv "PATH" (lib.concatStringsSep ":" daemonPath))
      ]
      ++ daemonSessionEnv;
    };

    Install = lib.mkIf daemonCfg.autoStart {
      WantedBy = [ "default.target" ];
    };
  };
}
