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
  unattendedEnabled = mo.system.remote.unattended.enable;
  lockOnAutoLogin = mo.system.remote.unattended.lockOnAutoLogin;
  desktopAutoSupported =
    unattendedEnabled && mo.desktop.enable && mo.desktop.dm.sddm && sunshineEnabled;
  sddmSession = "${mo.desktop.dm.defaultSession}.desktop";
  stateDir = "/var/lib/ractl";
  stateFile = "${stateDir}/unattended";
  desktopStateFile = "${stateDir}/unattended-desktop";
  sddmDropIn = "/etc/sddm.conf.d/90-ractl-unattended.conf";
  sshPorts = lib.concatStringsSep ", " (map toString mo.programs.ssh.ports);

  unattendedBootScript = pkgs.writeShellApplication {
    name = "ractl-unattended-boot";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.systemd
      pkgs.tailscale
    ];
    text = ''
      export LC_ALL=C

      MIHOMO_ENABLED=${lib.boolToString mo.system.mihomo}

      if ! systemctl start tailscaled.service; then
        echo "Warning: failed to start tailscaled.service." >&2
        exit 0
      fi

      state=""
      for ((i = 0; i < 30; i++)); do
        state="$(tailscale status --json --peers=false 2>/dev/null | jq -r '.BackendState // empty' || true)"
        if [[ -n "$state" && "$state" != "Starting" && "$state" != "NoState" ]]; then
          break
        fi
        sleep 0.5
      done

      if [[ "$state" == "Running" && "$MIHOMO_ENABLED" == "true" ]]; then
        tailscale set --accept-dns=false || true
      fi
    '';
  };

  unattendedSessionScript = pkgs.writeShellApplication {
    name = "ractl-unattended-session";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      export LC_ALL=C

      TARGET_USER=${lib.escapeShellArg mo.username}
      LOCK_ON_AUTOLOGIN=${lib.boolToString lockOnAutoLogin}

      if [[ "$(id -un)" != "$TARGET_USER" ]]; then
        exit 0
      fi

      if [[ "$LOCK_ON_AUTOLOGIN" == "true" ]]; then
        noctalia_bin="$(command -v noctalia 2>/dev/null || true)"
        if [[ -z "$noctalia_bin" ]]; then
          for candidate in \
            "$HOME/.nix-profile/bin/noctalia" \
            "/etc/profiles/per-user/$TARGET_USER/bin/noctalia" \
            "/run/current-system/sw/bin/noctalia"; do
            if [[ -x "$candidate" ]]; then
              noctalia_bin="$candidate"
              break
            fi
          done
        fi

        locked=false
        if [[ -n "$noctalia_bin" ]]; then
          for ((i = 0; i < 75; i++)); do
            if "$noctalia_bin" msg status >/dev/null 2>&1 && "$noctalia_bin" msg session lock >/dev/null 2>&1; then
              locked=true
              break
            fi
            sleep 0.2
          done
        fi

        if [[ "$locked" != "true" ]]; then
          echo "Warning: failed to lock screen via noctalia within timeout." >&2
        fi
      fi

      if ! systemctl --user start sunshine.service; then
        echo "Warning: failed to start sunshine.service." >&2
      fi
    '';
  };
in
{
  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = !unattendedEnabled || tsEnabled;
          message = "mo.system.remote.unattended.enable requires mo.system.tailscale.enable.";
        }
      ];
    }

    (lib.mkIf (tsEnabled || sunshineEnabled) {
      systemd.services.ractl-unattended = lib.mkIf unattendedEnabled {
        description = "Start Tailscale on boot when ractl unattended mode is enabled";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ] ++ lib.optionals mo.system.mihomo [ "mihomo.service" ];
        wants = [ "network-online.target" ];
        restartIfChanged = false;
        unitConfig.ConditionPathExists = stateFile;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe unattendedBootScript;
        };
      };

      systemd.user.services.ractl-unattended-session = lib.mkIf desktopAutoSupported {
        description = "Lock screen and start Sunshine on unattended graphical login";
        wantedBy = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        restartIfChanged = false;
        unitConfig.ConditionPathExists = desktopStateFile;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe unattendedSessionScript;
        };
      };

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
            TS_DISABLE_DIRECT=${lib.boolToString mo.system.tailscale.disableDirect}
            SUNSHINE_ENABLED=${lib.boolToString sunshineEnabled}
            MOSH_ENABLED=${lib.boolToString mo.system.mosh}
            MIHOMO_ENABLED=${lib.boolToString mo.system.mihomo}
            UNATTENDED_ENABLED=${lib.boolToString unattendedEnabled}
            DESKTOP_AUTO_SUPPORTED=${lib.boolToString desktopAutoSupported}
            AUTOLOGIN_USER=${lib.escapeShellArg mo.username}
            SDDM_SESSION=${lib.escapeShellArg sddmSession}
            STATE_DIR=${lib.escapeShellArg stateDir}
            STATE_FILE=${lib.escapeShellArg stateFile}
            DESKTOP_STATE_FILE=${lib.escapeShellArg desktopStateFile}
            SDDM_DROPIN=${lib.escapeShellArg sddmDropIn}
            SSH_PORTS=${lib.escapeShellArg sshPorts}

            usage() {
              cat <<'EOF'
            Usage:
              ractl on
              ractl off
              ractl status
              ractl auto on [--ssh]
              ractl auto off
              ractl -h | --help

            Manage on-demand remote access services (Tailscale + Sunshine) and optional
            unattended boot persistence. Run as your normal user; tailscaled and boot
            persistence changes request sudo authentication internally.
            EOF
            }

            get_unattended_mode() {
              if [[ ! -f "$STATE_FILE" ]]; then
                printf 'off\n'
                return
              fi

              local mode=""
              IFS= read -r mode <"$STATE_FILE" || true
              mode="''${mode//[[:space:]]/}"
              case "$mode" in
              full | ssh) printf '%s\n' "$mode" ;;
              *)
                if [[ -f "$DESKTOP_STATE_FILE" ]]; then
                  printf 'full\n'
                else
                  printf 'ssh\n'
                fi
                ;;
              esac
            }

            print_status() {
              if [[ "$TS_ENABLED" == "true" ]]; then
                local ts_service ts_ip ts_state
                ts_service="$(systemctl is-active tailscaled.service 2>/dev/null || true)"
                echo "tailscaled.service : $ts_service"
                if [[ "$TS_DISABLE_DIRECT" == "true" ]]; then
                  echo "Tailscale path     : relay-only (direct UDP disabled)"
                else
                  echo "Tailscale path     : auto (direct UDP + relay)"
                fi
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

              if [[ "$UNATTENDED_ENABLED" == "true" ]]; then
                echo "Unattended mode    : $(get_unattended_mode)"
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

            start_tailscale() {
              if [[ "$TS_ENABLED" != "true" ]]; then
                return 0
              fi

              /run/wrappers/bin/sudo -n systemctl start tailscaled.service

              local state="" i
              for ((i = 0; i < 30; i++)); do
                state="$(tailscale status --json --peers=false 2>/dev/null | jq -r '.BackendState // empty' || true)"
                if [[ -n "$state" && "$state" != "Starting" && "$state" != "NoState" ]]; then
                  break
                fi
                sleep 0.2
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
            }

            cmd_on() {
              ensure_non_root

              if [[ "$TS_ENABLED" == "true" ]]; then
                /run/wrappers/bin/sudo -v
                start_tailscale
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
              if [[ "$UNATTENDED_ENABLED" == "true" && -f "$STATE_FILE" ]]; then
                echo "Note: unattended mode ($(get_unattended_mode)) is still enabled; services will start on next boot. Run 'ractl auto off' to disable."
              fi
              print_status
            }

            cmd_auto_on() {
              local mode="ssh"
              if [[ "$DESKTOP_AUTO_SUPPORTED" == "true" ]]; then
                mode="full"
              fi

              if [[ $# -eq 1 && "$1" == "--ssh" ]]; then
                mode="ssh"
              elif [[ $# -ne 0 ]]; then
                usage >&2
                exit 2
              fi

              ensure_non_root
              /run/wrappers/bin/sudo -v
              /run/wrappers/bin/sudo -n install -d -m 0755 "$STATE_DIR"
              printf '%s\n' "$mode" | /run/wrappers/bin/sudo -n tee "$STATE_FILE" >/dev/null
              /run/wrappers/bin/sudo -n chmod 0644 "$STATE_FILE"

              if [[ "$mode" == "full" ]]; then
                : | /run/wrappers/bin/sudo -n tee "$DESKTOP_STATE_FILE" >/dev/null
                /run/wrappers/bin/sudo -n chmod 0644 "$DESKTOP_STATE_FILE"
                /run/wrappers/bin/sudo -n install -d -m 0755 /etc/sddm.conf.d
                printf '%s\n' \
                  "[Autologin]" \
                  "User=$AUTOLOGIN_USER" \
                  "Session=$SDDM_SESSION" \
                  "Relogin=false" | /run/wrappers/bin/sudo -n tee "$SDDM_DROPIN" >/dev/null
                /run/wrappers/bin/sudo -n chmod 0644 "$SDDM_DROPIN"
              else
                /run/wrappers/bin/sudo -n rm -f "$DESKTOP_STATE_FILE" "$SDDM_DROPIN"
              fi

              start_tailscale
              if [[ "$mode" == "full" && "$SUNSHINE_ENABLED" == "true" ]]; then
                if ! systemctl --user start sunshine.service 2>/dev/null; then
                  echo "Warning: could not start sunshine.service in current environment; it will start on next graphical login." >&2
                fi
              fi

              echo "Unattended mode enabled ($mode)."
              print_status
            }

            cmd_auto_off() {
              if [[ $# -ne 0 ]]; then
                usage >&2
                exit 2
              fi

              ensure_non_root
              /run/wrappers/bin/sudo -v
              /run/wrappers/bin/sudo -n rm -f "$STATE_FILE" "$DESKTOP_STATE_FILE" "$SDDM_DROPIN"

              echo "Unattended mode disabled (running services left untouched; use 'ractl off' to stop them now)."
              print_status
            }

            cmd_auto() {
              if [[ "$UNATTENDED_ENABLED" != "true" ]]; then
                echo "Unattended mode is not enabled on this host (set mo.system.remote.unattended.enable = true)." >&2
                exit 1
              fi

              if [[ $# -lt 1 ]]; then
                usage >&2
                exit 2
              fi

              case "$1" in
              on)
                shift
                cmd_auto_on "$@"
                ;;
              off)
                shift
                cmd_auto_off "$@"
                ;;
              *)
                usage >&2
                exit 2
                ;;
              esac
            }

            if [[ $# -lt 1 ]]; then
              usage >&2
              exit 2
            fi

            case "$1" in
            on | off | status | -h | --help)
              if [[ $# -ne 1 ]]; then
                usage >&2
                exit 2
              fi
              case "$1" in
              on) cmd_on ;;
              off) cmd_off ;;
              status) print_status ;;
              -h | --help) usage ;;
              esac
              ;;
            auto)
              shift
              cmd_auto "$@"
              ;;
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
                  mapfile -t COMPREPLY < <(compgen -W "on off status auto" -- "$cur")
                fi
              elif [[ "''${COMP_WORDS[1]:-}" == "auto" ]]; then
                if ((COMP_CWORD == 2)); then
                  mapfile -t COMPREPLY < <(compgen -W "on off" -- "$cur")
                elif ((COMP_CWORD == 3)) && [[ "''${COMP_WORDS[2]:-}" == "on" ]]; then
                  mapfile -t COMPREPLY < <(compgen -W "--ssh" -- "$cur")
                fi
              fi
            }

            complete -F _ractl ractl
          '';
          zshCompletion = ''
            #compdef ractl

            _ractl() {
              local context state state_descr line
              typeset -A opt_args

              _arguments -C -A "-*" \
                '(- *)'{-h,--help}'[Show help message]' \
                '1:command:((on\:"Start remote access services" off\:"Stop remote access services" status\:"Show remote access service status" auto\:"Manage unattended boot persistence"))' \
                '*::arg:->args'

              if [[ "$state" == "args" && "$line[1]" == "auto" ]]; then
                state=""
                _arguments -C \
                  '1:action:((on\:"Enable unattended mode across reboots" off\:"Disable unattended mode across reboots"))' \
                  '*::auto_arg:->auto_args'
                if [[ "$state" == "auto_args" && "$line[1]" == "on" ]]; then
                  _arguments '--ssh[Enable SSH-only unattended mode without desktop autologin]'
                fi
              fi
            }

            _ractl "$@"
          '';
        })
      ];
    })
  ];
}
