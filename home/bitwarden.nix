{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mo.programs.bitwarden;
  isWSL = config.mo.system.wsl;
  isDesktop = config.mo.desktop.enable && !isWSL;

  desktopPinentry = pkgs.writeShellApplication {
    name = "desktop-pinentry";
    runtimeInputs = [
      pkgs.pinentry-qt
      pkgs.systemd
    ];
    text = ''
      sq="'"
      dq='"'
      while IFS='=' read -r key val; do
        case "$key" in
          DISPLAY|WAYLAND_DISPLAY|XAUTHORITY|XDG_RUNTIME_DIR|DBUS_SESSION_BUS_ADDRESS|XDG_CURRENT_DESKTOP|QT_QPA_PLATFORM|QT_QPA_PLATFORMTHEME|QT_WAYLAND_DISABLE_WINDOWDECORATION|QT_AUTO_SCREEN_SCALE_FACTOR|QT_ENABLE_HIGHDPI_SCALING|QT_SCREEN_SCALE_FACTORS|QT_IM_MODULE|XMODIFIERS)
            if [[ "$val" == \$"$sq"*"$sq" ]]; then
              val="''${val:2:''${#val}-3}"
              printf -v val '%b' "$val"
            elif [[ "$val" == "$sq"*"$sq" || "$val" == "$dq"*"$dq" ]]; then
              val="''${val:1:''${#val}-2}"
            fi
            export "$key=$val"
            ;;
        esac
      done < <(systemctl --user show-environment 2>/dev/null || true)

      exec ${lib.getExe pkgs.pinentry-qt} "$@"
    '';
  };

  wslPinentry = pkgs.writeShellApplication {
    name = "wsl-pinentry";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      exec ${lib.getExe pkgs.python3} ${./wsl-pinentry.py} "$@"
    '';
  };

  pinentryPkg =
    if isWSL then
      wslPinentry
    else if isDesktop then
      desktopPinentry
    else
      pkgs.pinentry-curses;
in
{
  config = lib.mkIf cfg.enable {
    home.packages = lib.optional cfg.desktop.enable pkgs.bitwarden-desktop;

    programs.rbw = {
      enable = true;
      settings =
        if cfg.email != null then
          {
            inherit (cfg) email;
            base_url = cfg.baseUrl;
            lock_timeout = cfg.lockTimeout;
            pinentry = pinentryPkg;
          }
        else
          null;
    };

    home.file = lib.mkIf (cfg.email != null) {
      "${config.xdg.configHome}/rbw/config.json".onChange = ''
        ${pkgs.rbw}/bin/rbw stop-agent >/dev/null 2>&1 || true
      '';
    };

    home.activation.ensureRbwConfig = lib.mkIf (cfg.email == null) (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        set -euo pipefail
        RBW_CFG_DIR="${config.xdg.configHome}/rbw"
        RBW_CFG_FILE="$RBW_CFG_DIR/config.json"
        TMP_FILE=""

        cleanup() {
          if [ -n "$TMP_FILE" ] && [ -e "$TMP_FILE" ]; then
            ${pkgs.coreutils}/bin/rm -f "$TMP_FILE"
          fi
        }
        trap cleanup EXIT

        ${pkgs.coreutils}/bin/mkdir -p -m 700 "$RBW_CFG_DIR"
        if [ -e "$RBW_CFG_FILE" ] || [ -L "$RBW_CFG_FILE" ]; then
          existing_json="$(${pkgs.coreutils}/bin/cat "$RBW_CFG_FILE" 2>/dev/null || printf '{}')"
        else
          existing_json="{}"
        fi

        if [ -L "$RBW_CFG_FILE" ]; then
          ${pkgs.coreutils}/bin/rm -f "$RBW_CFG_FILE"
        fi

        if ! printf '%s' "$existing_json" | ${pkgs.jq}/bin/jq -e 'type == "object"' >/dev/null 2>&1; then
          existing_json="{}"
        fi

        TMP_FILE="$(${pkgs.coreutils}/bin/mktemp "$RBW_CFG_DIR/.config.json.XXXXXX")"
        printf '%s' "$existing_json" | ${pkgs.jq}/bin/jq \
          --arg base_url ${lib.escapeShellArg cfg.baseUrl} \
          --argjson lock_timeout ${toString cfg.lockTimeout} \
          --arg pinentry ${lib.escapeShellArg (lib.getExe pinentryPkg)} \
          '. + { base_url: $base_url, lock_timeout: $lock_timeout, pinentry: $pinentry }' \
          > "$TMP_FILE"
        ${pkgs.coreutils}/bin/chmod 600 "$TMP_FILE"
        if [ -f "$RBW_CFG_FILE" ] && ${pkgs.diffutils}/bin/cmp -s "$TMP_FILE" "$RBW_CFG_FILE"; then
          ${pkgs.coreutils}/bin/rm -f "$TMP_FILE"
        else
          ${pkgs.coreutils}/bin/mv -f "$TMP_FILE" "$RBW_CFG_FILE"
          ${pkgs.rbw}/bin/rbw stop-agent >/dev/null 2>&1 || true
        fi
        TMP_FILE=""
      ''
    );
  };
}
