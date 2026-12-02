{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
in
{
  config = lib.mkIf mo.desktop.wallpaper.enable {
    environment.systemPackages = [
      (pkgs.writeShellApplication {
        name = "wallpaper-daemon";
        runtimeInputs = [
          pkgs.awww
          pkgs.coreutils
          pkgs.findutils
          pkgs.procps
        ];
        text = ''
          IMG_DIR="${mo.desktop.wallpaper.dir}"
          STATE_FILE="$HOME/.cache/wallpaper"
          INTERVAL=${toString mo.desktop.wallpaper.interval}

          if [ ! -d "$IMG_DIR" ]; then
            echo "Error: IMG_DIR '$IMG_DIR' not found." >&2
            exit 1
          fi

          mapfile -t IMAGES < <(find "$IMG_DIR" -type f \( -iname '*.jpg' -o -iname '*.png' -o -iname '*.jpeg' \) | sort)

          if [ ''${#IMAGES[@]} -eq 0 ]; then
            echo "Error: no images found in '$IMG_DIR'." >&2
            exit 1
          fi

          mkdir -p "$(dirname "$STATE_FILE")"

          if ! pgrep -x awww-daemon >/dev/null; then
            awww-daemon &
            sleep 1
          fi

          if [ -f "$STATE_FILE" ]; then
            last="$(<"$STATE_FILE")"
            idx=-1
            for i in "''${!IMAGES[@]}"; do
              if [ "''${IMAGES[i]##*/}" = "$last" ]; then
                idx=$i
                break
              fi
            done
            idx=$((idx + 1))
            if [ "$idx" -ge ''${#IMAGES[@]} ]; then
              idx=0
            fi
          else
            idx=0
          fi

          while true; do
            img="''${IMAGES[idx]}"
            name="''${img##*/}"

            awww img --transition-type grow --transition-fps ${toString mo.desktop.wallpaper.fps} "$img"
            echo "$name" >"$STATE_FILE"

            idx=$(((idx + 1) % ''${#IMAGES[@]}))
            sleep "$INTERVAL"
          done
        '';
      })
      pkgs.awww
    ];
  };
}
