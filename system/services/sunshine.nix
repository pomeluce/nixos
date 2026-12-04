{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  sunshine = mo.system.sunshine;

  niriPrep = pkgs.writeShellApplication {
    name = "sunshine-niri-prep";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.niri
      pkgs.systemd
    ];
    text = ''
      export LC_ALL=C

      PRIMARY_OUTPUT=${lib.escapeShellArg sunshine.primaryOutput}
      runtime_dir="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
      state_file="$runtime_dir/sunshine-niri-state.json"
      disabled_file="$runtime_dir/sunshine-niri-disabled-outputs.json"

      ensure_niri_socket() {
        if [[ -n "''${NIRI_SOCKET:-}" && -S "$NIRI_SOCKET" ]]; then
          return 0
        fi

        local sock=""
        for candidate in "$runtime_dir"/niri.*.sock; do
          if [[ -S "$candidate" ]]; then
            sock="$candidate"
            break
          fi
        done

        if [[ -z "$sock" ]]; then
          local line
          while IFS= read -r line; do
            if [[ "$line" == NIRI_SOCKET=* ]]; then
              sock="''${line#NIRI_SOCKET=}"
              break
            fi
          done < <(systemctl --user show-environment 2>/dev/null || true)
        fi

        if [[ -n "$sock" && -S "$sock" ]]; then
          export NIRI_SOCKET="$sock"
          return 0
        fi
        return 1
      }

      format_mode() {
        local w="$1" h="$2" rr="$3"
        printf '%dx%d@%d.%03d' "$w" "$h" "$((rr / 1000))" "$((rr % 1000))"
      }

      wake_monitors() {
        ensure_niri_socket || return 0
        niri msg action power-on-monitors >/dev/null 2>&1 || true
      }

      select_target_output() {
        local outputs_json="$1"

        if [[ -n "$PRIMARY_OUTPUT" ]] && jq -e --arg target "$PRIMARY_OUTPUT" 'has($target)' >/dev/null 2>&1 <<<"$outputs_json"; then
          printf '%s\n' "$PRIMARY_OUTPUT"
          return 0
        fi

        local focused=""
        focused="$(niri msg -j focused-output 2>/dev/null | jq -r '.name // empty' || true)"
        if [[ -n "$focused" ]]; then
          printf '%s\n' "$focused"
          return 0
        fi

        jq -r '[to_entries[] | select(.value.logical != null)][0].key // empty' <<<"$outputs_json"
      }

      single_start() {
        ensure_niri_socket || return 0
        niri msg action power-on-monitors >/dev/null 2>&1 || true

        local outputs_json=""
        outputs_json="$(niri msg -j outputs 2>/dev/null || true)"
        if [[ -z "$outputs_json" ]]; then
          return 0
        fi

        local target_output=""
        target_output="$(select_target_output "$outputs_json")"
        if [[ -z "$target_output" ]]; then
          return 0
        fi

        if jq -e --arg target "$target_output" '.[$target].logical == null' >/dev/null 2>&1 <<<"$outputs_json"; then
          niri msg output "$target_output" on >/dev/null 2>&1 || true
        fi

        local -a other_outputs=()
        mapfile -t other_outputs < <(
          jq -r --arg target "$target_output" '
            to_entries[]
            | select(.key != $target and .value.logical != null)
            | .key
          ' <<<"$outputs_json"
        )

        if ((''${#other_outputs[@]} > 0)); then
          if [[ ! -f "$disabled_file" ]]; then
            mkdir -p "$runtime_dir"
            printf '%s\n' "''${other_outputs[@]}" | jq -R . | jq -s . >"$disabled_file"
          fi

          local out
          for out in "''${other_outputs[@]}"; do
            niri msg output "$out" off >/dev/null 2>&1 || true
          done

          # Give Niri/DRM a brief moment to commit CRTC state before KMS capture initializes.
          sleep 0.5
        fi
      }

      single_stop() {
        if [[ ! -f "$disabled_file" ]]; then
          return 0
        fi

        local -a restore_outputs=()
        mapfile -t restore_outputs < <(jq -r '.[]' "$disabled_file" 2>/dev/null || true)
        rm -f "$disabled_file"

        ensure_niri_socket || return 0

        local out
        for out in "''${restore_outputs[@]}"; do
          if [[ -n "$out" ]]; then
            niri msg output "$out" on >/dev/null 2>&1 || true
          fi
        done
      }

      adapt_start() {
        if [[ -n "$PRIMARY_OUTPUT" ]]; then
          single_start
        else
          ensure_niri_socket || exit 0
          niri msg action power-on-monitors >/dev/null 2>&1 || true
        fi

        ensure_niri_socket || exit 0

        local req_w="''${SUNSHINE_CLIENT_WIDTH:-}"
        local req_h="''${SUNSHINE_CLIENT_HEIGHT:-}"
        local req_fps="''${SUNSHINE_CLIENT_FPS:-60}"
        if [[ ! "$req_w" =~ ^[0-9]+$ || ! "$req_h" =~ ^[0-9]+$ ]]; then
          exit 0
        fi
        if [[ ! "$req_fps" =~ ^[0-9]+$ ]]; then
          req_fps=60
        fi

        local output_json=""
        if [[ -n "$PRIMARY_OUTPUT" ]]; then
          output_json="$(niri msg -j outputs 2>/dev/null | jq -c --arg target "$PRIMARY_OUTPUT" '.[$target] | select(. != null and .logical != null and .current_mode != null) // empty' || true)"
        fi
        if [[ -z "$output_json" ]]; then
          output_json="$(niri msg -j focused-output 2>/dev/null || true)"
        fi
        if [[ -z "$output_json" ]] || ! jq -e '.logical != null and .current_mode != null' >/dev/null 2>&1 <<<"$output_json"; then
          output_json="$(niri msg -j outputs 2>/dev/null | jq -c '[.[] | select(.logical != null and .current_mode != null)][0] // empty' || true)"
        fi
        if [[ -z "$output_json" ]]; then
          exit 0
        fi

        local name cur_w cur_h cur_rr cur_scale
        read -r name cur_w cur_h cur_rr cur_scale < <(
          jq -r '
            .modes[.current_mode] as $m |
            [.name, $m.width, $m.height, $m.refresh_rate, .logical.scale] | @tsv
          ' <<<"$output_json"
        )
        if [[ -z "$name" || "$name" == "null" ]]; then
          exit 0
        fi

        local match_w match_h match_rr
        read -r match_w match_h match_rr < <(
          jq -r --argjson w "$req_w" --argjson h "$req_h" --argjson fps "$req_fps" '
            [
              .modes[]
              | select(.width == $w and .height == $h)
            ]
            | sort_by(
                ((.refresh_rate - ($fps * 1000)) | if . < 0 then -. else . end),
                -.refresh_rate
              )
            | .[0] // empty
            | [.width, .height, .refresh_rate] | @tsv
          ' <<<"$output_json"
        )

        if [[ -z "''${match_w:-}" ]]; then
          exit 0
        fi

        if [[ ! -f "$state_file" ]]; then
          mkdir -p "$runtime_dir"
          jq -n \
            --arg name "$name" \
            --argjson width "$cur_w" \
            --argjson height "$cur_h" \
            --argjson refresh_rate "$cur_rr" \
            --arg scale "$cur_scale" \
            '{name: $name, width: $width, height: $height, refresh_rate: $refresh_rate, scale: $scale}' \
            >"$state_file"
        fi

        local target_scale="1.5"
        if ((match_w <= 2000)); then
          target_scale="1.0"
        elif ((match_w <= 2600)); then
          target_scale="1.25"
        fi

        local mode_str
        mode_str="$(format_mode "$match_w" "$match_h" "$match_rr")"
        niri msg output "$name" mode "$mode_str" >/dev/null 2>&1 || true
        niri msg output "$name" scale "$target_scale" >/dev/null 2>&1 || true
      }

      adapt_stop() {
        if [[ -f "$state_file" ]]; then
          local state_json
          state_json="$(<"$state_file")"
          rm -f "$state_file"

          if ensure_niri_socket; then
            local name cur_w cur_h cur_rr cur_scale
            read -r name cur_w cur_h cur_rr cur_scale < <(
              jq -r '[.name, .width, .height, .refresh_rate, .scale] | @tsv' <<<"$state_json"
            )
            if [[ -n "$name" && "$name" != "null" ]]; then
              local mode_str
              mode_str="$(format_mode "$cur_w" "$cur_h" "$cur_rr")"
              niri msg output "$name" mode "$mode_str" >/dev/null 2>&1 || true
              niri msg output "$name" scale "$cur_scale" >/dev/null 2>&1 || true
            fi
          fi
        fi

        single_stop
      }

      case "''${1:-}" in
      wake) wake_monitors ;;
      single-start) single_start ;;
      single-stop) single_stop ;;
      adapt-start) adapt_start ;;
      adapt-stop) adapt_stop ;;
      *)
        echo "Usage: sunshine-niri-prep {wake|single-start|single-stop|adapt-start|adapt-stop}" >&2
        exit 2
        ;;
      esac
    '';
  };

  niriPrepExe = lib.getExe niriPrep;
in
{
  config = lib.mkIf (mo.desktop.enable && sunshine.enable) {
    services.sunshine = {
      enable = true;
      autoStart = sunshine.autoStart;
      # KMS capture works directly with Niri and lock screens without xdg-desktop-portal prompts.
      capSysAdmin = true;
      # Expose Sunshine only via trusted interfaces (e.g. tailscale0), never on LAN/WAN.
      openFirewall = false;

      settings = {
        capture = "kms";
        encoder = "vaapi";
        # Tolerate brief Wi-Fi / Tailscale relay re-probes before tearing down the session.
        ping_timeout = 30000;
      }
      // lib.optionalAttrs (sunshine.adapterName != "") {
        adapter_name = sunshine.adapterName;
      }
      // sunshine.settings;

      applications = {
        env = { };
        apps =
          if mo.desktop.wm.niri then
            [
              {
                name = "Desktop";
                prep-cmd = [
                  (
                    if sunshine.primaryOutput != "" then
                      {
                        do = "${niriPrepExe} single-start";
                        undo = "${niriPrepExe} single-stop";
                      }
                    else
                      {
                        do = "${niriPrepExe} wake";
                        undo = "";
                      }
                  )
                ];
              }
              {
                name = "Desktop (Auto Resolution)";
                prep-cmd = [
                  {
                    do = "${niriPrepExe} adapt-start";
                    undo = "${niriPrepExe} adapt-stop";
                  }
                ];
              }
            ]
            ++ lib.optionals (sunshine.primaryOutput != "") [
              {
                name = "Desktop (Keep Dual Monitor)";
                prep-cmd = [
                  {
                    do = "${niriPrepExe} wake";
                    undo = "";
                  }
                ];
              }
            ]
          else
            [
              {
                name = "Desktop";
              }
            ];
      };
    };
  };
}
