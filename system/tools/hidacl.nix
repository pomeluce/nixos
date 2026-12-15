{
  config,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf config.mo.profiles.physical.enable {
    environment.systemPackages = [
      (pkgs.mkShellTool {
        name = "hidacl";
        runtimeInputs = [
          pkgs.acl
          pkgs.coreutils
        ];
        text = ''
          export LC_ALL=C

          usage() {
            cat <<'EOF'
          Usage:
            hidacl --list
            hidacl VID:PID
            hidacl --revoke VID:PID

          Options:
            --list      List connected USB HID nodes
            --revoke    Remove the current user's named ACL entry
            -h, --help  Show this help

          Run without sudo; ACL changes request sudo authentication internally.
          All connected devices with the same VID:PID are matched.
          Access lasts until the device node is recreated, its ACL changes, or --revoke.
          Revoking does not restore an earlier ACL or close already-open connections.
          EOF
          }

          # Search the USB ancestors, rather than assuming a fixed sysfs depth.
          find_usb_id() {
            local path vendor product

            path="$(readlink -e "$1/device")" || return 1

            while [[ "$path" != "/" ]]; do
              if [[ -r "$path/idVendor" && -r "$path/idProduct" ]]; then
                read -r vendor <"$path/idVendor" || return 1
                read -r product <"$path/idProduct" || return 1
                printf '%s:%s\n' "''${vendor,,}" "''${product,,}"
                return 0
              fi

              path="''${path%/*}"
              [[ -n "$path" ]] || path="/"
            done

            return 1
          }

          action="grant"

          case "''${1:-}" in
          --list | -h | --help)
            if [[ $# -ne 1 ]]; then
              usage >&2
              exit 2
            fi
            if [[ "$1" != "--list" ]]; then
              usage
              exit 0
            fi
            printf '%-12s %s\n' "VID:PID" "DEVICE"
            for entry in /sys/class/hidraw/hidraw*; do
              [[ -c "/dev/''${entry##*/}" ]] || continue
              if usb_id="$(find_usb_id "$entry")"; then
                printf '%-12s /dev/%s\n' "$usb_id" "''${entry##*/}"
              fi
            done
            exit 0
            ;;
          --revoke)
            action="revoke"
            shift
            ;;
          esac

          if [[ $# -ne 1 ]]; then
            usage >&2
            exit 2
          fi

          if [[ ! "$1" =~ ^([[:xdigit:]]{4}):([[:xdigit:]]{4})$ ]]; then
            echo "Invalid VID:PID, expected XXXX:XXXX" >&2
            exit 2
          fi

          target="''${BASH_REMATCH[1],,}:''${BASH_REMATCH[2],,}"

          if [[ "$EUID" -eq 0 ]]; then
            echo "Run hidacl without sudo." >&2
            exit 1
          fi

          nodes=()
          for entry in /sys/class/hidraw/hidraw*; do
            [[ -c "/dev/''${entry##*/}" ]] || continue
            if usb_id="$(find_usb_id "$entry")" && [[ "$usb_id" == "$target" ]]; then
              nodes+=("/dev/''${entry##*/}")
            fi
          done

          if ((''${#nodes[@]} == 0)); then
            echo "No connected HID device found for $target" >&2
            exit 1
          fi

          uid="$(id -u)"
          setfacl_bin="$(command -v setfacl)"

          printf 'Matched %s:\n' "$target"
          printf '  %s\n' "''${nodes[@]}"

          # Authenticate before rechecking nodes: a password prompt can take a while.
          /run/wrappers/bin/sudo -v
          for node in "''${nodes[@]}"; do
            if [[ ! -c "$node" ]] ||
              ! usb_id="$(find_usb_id "/sys/class/hidraw/''${node##*/}")" ||
              [[ "$usb_id" != "$target" ]]; then
              echo "Device changed or disconnected: $node; run hidacl again." >&2
              exit 1
            fi
          done

          # NixOS needs its setuid sudo wrapper, not the unwrapped nixpkgs binary.
          if [[ "$action" == "grant" ]]; then
            /run/wrappers/bin/sudo -n -- "$setfacl_bin" -m "u:$uid:rw" -- "''${nodes[@]}"
            echo "Read/write access granted to UID $uid."
          else
            /run/wrappers/bin/sudo -n -- "$setfacl_bin" --no-mask -x "u:$uid" -- "''${nodes[@]}"
            echo "Named ACL entry removed for UID $uid; existing connections remain open."
          fi
        '';
        bashCompletion = ''
          _hidacl_devices() {
            local id
            declare -A seen=()
            while read -r id _; do
              [[ -n "$id" && "$id" != "VID:PID" ]] || continue
              if [[ -z "''${seen[$id]+x}" ]]; then
                seen[$id]=1
                printf '%s\n' "$id"
              fi
            done < <(hidacl --list 2>/dev/null || true)
          }

          _hidacl() {
            local cur="" prev="" words=() cword=0
            if declare -F _init_completion >/dev/null 2>&1; then
              _init_completion -n : || return
            else
              words=("''${COMP_WORDS[@]}")
              cword=$COMP_CWORD
              cur="''${COMP_WORDS[COMP_CWORD]}"
              prev="''${COMP_WORDS[COMP_CWORD-1]:-}"
            fi

            COMPREPLY=()

            if ((cword == 1)); then
              if [[ "$cur" == -* ]]; then
                mapfile -t COMPREPLY < <(compgen -W "--list --revoke -h --help" -- "$cur")
              else
                local devices
                devices="$(_hidacl_devices)"
                if [[ -z "$cur" ]]; then
                  mapfile -t COMPREPLY < <(compgen -W "--list --revoke -h --help $devices" -- "$cur")
                else
                  mapfile -t COMPREPLY < <(compgen -W "$devices" -- "$cur")
                fi
                if declare -F __ltrim_colon_completions >/dev/null 2>&1; then
                  __ltrim_colon_completions "$cur"
                fi
              fi
              return 0
            fi

            if ((cword == 2)) && [[ "$prev" == "--revoke" && "''${words[1]}" == "--revoke" ]]; then
              local devices
              devices="$(_hidacl_devices)"
              mapfile -t COMPREPLY < <(compgen -W "$devices" -- "$cur")
              if declare -F __ltrim_colon_completions >/dev/null 2>&1; then
                __ltrim_colon_completions "$cur"
              fi
            fi
          }

          complete -F _hidacl hidacl
        '';
        zshCompletion = ''
          #compdef hidacl

          _hidacl_devices() {
            local id dev
            local -A devs
            local -a entries=()

            while read -r id dev; do
              [[ -n "$id" && "$id" != "VID:PID" ]] || continue
              if [[ -n "''${devs[$id]-}" ]]; then
                devs[$id]+=", $dev"
              else
                devs[$id]="$dev"
              fi
            done < <(hidacl --list 2>/dev/null)

            for id in "''${(@ko)devs}"; do
              entries+=("''${id//:/\\:}:''${devs[$id]}")
            done

            _describe -t hid-devices 'USB HID device (VID:PID)' entries
          }

          _hidacl() {
            _arguments -A "-*" \
              '(- *)'{-h,--help}'[Show help message]' \
              '(- *)--list[List connected USB HID nodes]' \
              '(--list -h --help)--revoke[Remove current user named ACL entry]' \
              '1:USB HID device (VID\:PID):_hidacl_devices'
          }

          _hidacl "$@"
        '';
      })
    ];
  };
}
