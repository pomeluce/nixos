{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  defaultTtl = if mo.system.wsl then "1h" else "2h";
  targetUser = mo.username;
  targetUid = toString mo.uid;
  githubKeyPath = config.sops.secrets.ID_GITHUB.path;
  sshKeyPath = config.sops.secrets.ID_SSH.path;
in
{
  config = lib.mkIf mo.programs.ssh.enableKey {
    environment.systemPackages = [
      (pkgs.writeShellApplication {
        name = "sshctl";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.iproute2
          pkgs.openssh
        ];
        text = ''
          export LC_ALL=C

          usage() {
            cat <<'EOF'
          Usage:
            sshctl unlock [-t | --ttl <duration>]
            sshctl lock
            sshctl status
            sshctl -h | --help

          Manage in-memory SSH keys loaded into ssh-agent.
          Default TTL: ${defaultTtl}.
          Run as your normal user; unlock requests sudo authentication internally.
          EOF
          }

          validate_ttl() {
            local val="$1"
            if [[ ! "$val" =~ ^[0-9]+[smhdwSMHDW]?$ ]]; then
              echo "sshctl: invalid TTL '$val' (expected e.g. 30m, 1h, 2h)" >&2
              exit 1
            fi
          }

          verify_and_load_root() {
            local ttl="$1"
            local sock="/run/user/${targetUid}/ssh-agent"
            local pid exe

            validate_ttl "$ttl"

            if [[ ! -S "$sock" || -L "$sock" ]]; then
              echo "sshctl: user ssh-agent socket not found at $sock" >&2
              exit 1
            fi
            if [[ "$(stat -c '%u' "$sock")" != "${targetUid}" ]]; then
              echo "sshctl: socket owner mismatch on $sock" >&2
              exit 1
            fi

            pid="$(ss -Hxlp | grep -F " $sock " | grep -oE 'pid=[0-9]+' | head -n1 | cut -d= -f2 || true)"
            if [[ -z "$pid" || ! -d "/proc/$pid" ]]; then
              echo "sshctl: unable to identify listening process for $sock" >&2
              exit 1
            fi

            if ! grep -Eq "^Uid:[[:space:]]+${targetUid}[[:space:]]+${targetUid}[[:space:]]+${targetUid}[[:space:]]+${targetUid}$" "/proc/$pid/status"; then
              echo "sshctl: agent process owner mismatch (pid=$pid)" >&2
              exit 1
            fi

            exe="$(readlink -f "/proc/$pid/exe" || true)"
            if [[ "$exe" != /nix/store/*-openssh-*/bin/ssh-agent ]]; then
              echo "sshctl: unexpected agent binary '$exe' (pid=$pid)" >&2
              exit 1
            fi

            # Non-dumpable processes (PR_SET_DUMPABLE=0) have root-owned /proc/$pid/{mem,environ}.
            if [[ "$(stat -c '%u' "/proc/$pid/mem")" != "0" || "$(stat -c '%u' "/proc/$pid/environ")" != "0" ]]; then
              echo "sshctl: agent process pid=$pid is dumpable; refusing to inject keys" >&2
              exit 1
            fi

            if [[ ! -r "${githubKeyPath}" || ! -r "${sshKeyPath}" ]]; then
              echo "sshctl: SSH secret files are missing under /run/secrets/" >&2
              exit 1
            fi

            SSH_AUTH_SOCK="$sock" ssh-add -c -t "$ttl" "${githubKeyPath}" "${sshKeyPath}"
            echo "sshctl: loaded ID_GITHUB and ID_SSH for ${targetUser} (confirm=yes, ttl=$ttl)"
          }

          cmd_unlock() {
            local ttl="${defaultTtl}"

            while [[ "$#" -gt 0 ]]; do
              case "$1" in
                -t|--ttl)
                  if [[ "$#" -lt 2 ]]; then
                    echo "sshctl: $1 requires a duration argument" >&2
                    exit 1
                  fi
                  ttl="$2"
                  shift 2
                  ;;
                -h|--help)
                  usage
                  exit 0
                  ;;
                *)
                  echo "sshctl unlock: unknown option: $1" >&2
                  usage >&2
                  exit 1
                  ;;
              esac
            done

            validate_ttl "$ttl"

            if [[ "$EUID" -eq 0 ]]; then
              verify_and_load_root "$ttl"
              exit 0
            fi

            local sock="/run/user/${targetUid}/ssh-agent"
            if [[ ! -S "$sock" ]]; then
              echo "sshctl: ssh-agent socket not found at $sock (try: systemctl --user start ssh-agent.service)" >&2
              exit 1
            fi

            exec /run/wrappers/bin/sudo "$0" --_root-load "$ttl"
          }

          case "''${1:-}" in
            --_root-load)
              if [[ "$EUID" -ne 0 ]]; then
                echo "sshctl: --_root-load requires root" >&2
                exit 1
              fi
              if [[ "$#" -ne 2 ]]; then
                echo "sshctl: --_root-load expects exactly one TTL argument" >&2
                exit 1
              fi
              verify_and_load_root "$2"
              ;;
            unlock)
              shift
              cmd_unlock "$@"
              ;;
            lock)
              if [[ "$#" -ne 1 ]]; then
                echo "sshctl lock: unexpected arguments" >&2
                exit 1
              fi
              export SSH_AUTH_SOCK="''${SSH_AUTH_SOCK:-/run/user/${targetUid}/ssh-agent}"
              exec ssh-add -D
              ;;
            status)
              if [[ "$#" -ne 1 ]]; then
                echo "sshctl status: unexpected arguments" >&2
                exit 1
              fi
              export SSH_AUTH_SOCK="''${SSH_AUTH_SOCK:-/run/user/${targetUid}/ssh-agent}"
              exec ssh-add -l
              ;;
            -h|--help|"")
              usage
              ;;
            *)
              echo "sshctl: unknown subcommand: $1" >&2
              usage >&2
              exit 1
              ;;
          esac
        '';
      })
    ];
  };
}
