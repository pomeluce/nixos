{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  tsEnabled = mo.system.tailscale.enable;
  sunshineEnabled = mo.desktop.enable && mo.system.sunshine.enable;
  sshPorts = lib.concatStringsSep ", " (map toString mo.programs.ssh.ports);
in
{
  config = lib.mkIf (tsEnabled || sunshineEnabled) {
    environment.systemPackages = [
      (pkgs.mkShellTool {
        name = "ractl";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.systemd
        ]
        ++ lib.optionals tsEnabled [
          pkgs.jq
          pkgs.tailscale
        ];
        text = ''
          export LC_ALL=C

          TS_ENABLED=${lib.boolToString tsEnabled}
          SUNSHINE_ENABLED=${lib.boolToString sunshineEnabled}
          MOSH_ENABLED=${lib.boolToString mo.system.mosh}
          MIHOMO_ENABLED=${lib.boolToString mo.system.mihomo}
          SSH_PORTS="${sshPorts}"

          usage() {
            cat <<'EOF'
          Usage:
            ractl on
            ractl off
            ractl status
            ractl -h | --help

          Manage on-demand remote access services (Tailscale + Sunshine).
          Run as your normal user; tailscaled changes request sudo authentication internally.
          EOF
          }

          print_status() {
            if [[ "$TS_ENABLED" == "true" ]]; then
              local ts_service ts_ip ts_state
              ts_service="$(systemctl is-active tailscaled.service 2>/dev/null || true)"
              echo "tailscaled.service : $ts_service"
              if [[ "$ts_service" == "active" ]]; then
                ts_state="$(tailscale status --json --peers=false 2>/dev/null | jq -r '.BackendState // "unknown"' || echo "unknown")"
                ts_ip="$(tailscale ip -4 2>/dev/null | head -n1 || true)"
                echo "Tailscale state    : $ts_state"
                echo "Tailscale IPv4     : ''${ts_ip:-<unassigned>}"
              fi
            fi

            if [[ "$SUNSHINE_ENABLED" == "true" ]]; then
              local ss_service
              ss_service="$(systemctl --user is-active sunshine.service 2>/dev/null || true)"
              echo "sunshine.service   : $ss_service"
            fi

            echo "OpenSSH ports      : ''${SSH_PORTS:-<none>}"
            echo "Mosh enabled       : $MOSH_ENABLED"
          }

          ensure_non_root() {
            if [[ "$EUID" -eq 0 ]]; then
              echo "Run ractl without sudo." >&2
              exit 1
            fi
          }

          cmd_on() {
            ensure_non_root

            if [[ "$TS_ENABLED" == "true" ]]; then
              /run/wrappers/bin/sudo -v
              /run/wrappers/bin/sudo -n systemctl start tailscaled.service

              local state="" i
              for ((i = 0; i < 30; i++)); do
                if state="$(tailscale status --json --peers=false 2>/dev/null | jq -r '.BackendState // empty' || true)" && [[ -n "$state" ]]; then
                  break
                fi
                sleep 0.1
              done

              case "$state" in
              Running)
                if [[ "$MIHOMO_ENABLED" == "true" ]]; then
                  /run/wrappers/bin/sudo -n tailscale set --accept-dns=false
                fi
                ;;
              NeedsLogin | NeedsMachineAuth | Stopped)
                echo "Tailscale requires login/authorization. Run:"
                if [[ "$MIHOMO_ENABLED" == "true" ]]; then
                  echo "  sudo tailscale up --accept-dns=false"
                else
                  echo "  sudo tailscale up"
                fi
                ;;
              "")
                echo "Warning: tailscaled started, but status socket is not ready yet." >&2
                ;;
              *)
                echo "Tailscale state: $state"
                ;;
              esac
            fi

            if [[ "$SUNSHINE_ENABLED" == "true" ]]; then
              systemctl --user start sunshine.service
            fi

            print_status
          }

          cmd_off() {
            ensure_non_root

            if [[ "$SUNSHINE_ENABLED" == "true" ]]; then
              systemctl --user stop sunshine.service || true
            fi

            if [[ "$TS_ENABLED" == "true" ]]; then
              /run/wrappers/bin/sudo -v
              /run/wrappers/bin/sudo -n systemctl stop tailscaled.service
            fi

            echo "Remote access services stopped."
            print_status
          }

          if [[ $# -ne 1 ]]; then
            usage >&2
            exit 2
          fi

          case "$1" in
          on) cmd_on ;;
          off) cmd_off ;;
          status) print_status ;;
          -h | --help) usage ;;
          *)
            usage >&2
            exit 2
            ;;
          esac
        '';
        bashCompletion = ''
          _ractl() {
            local cur="''${COMP_WORDS[COMP_CWORD]}"
            COMPREPLY=()

            if ((COMP_CWORD == 1)); then
              if [[ "$cur" == -* ]]; then
                mapfile -t COMPREPLY < <(compgen -W "-h --help" -- "$cur")
              else
                mapfile -t COMPREPLY < <(compgen -W "on off status" -- "$cur")
              fi
            fi
          }

          complete -F _ractl ractl
        '';
        zshCompletion = ''
          #compdef ractl

          _ractl() {
            _arguments -A "-*" \
              '(- *)'{-h,--help}'[Show help message]' \
              '1:command:((on\:"Start remote access services" off\:"Stop remote access services" status\:"Show remote access service status"))'
          }

          _ractl "$@"
        '';
      })
    ];
  };
}
