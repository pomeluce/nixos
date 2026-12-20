{ lib, pkgs }:
entries:
let
  normalize =
    entry:
    if lib.isDerivation entry then
      {
        package = entry;
        desktop = "";
      }
    else
      let
        rawDesktop = entry.desktop or null;
      in
      assert lib.assertMsg (
        rawDesktop == null || (lib.isString rawDesktop && rawDesktop != "")
      ) "mkMimeapps: `desktop` must be null or a non-empty string";
      {
        inherit (entry) package;
        desktop = if rawDesktop == null then "" else rawDesktop;
      };

  normalized = map normalize entries;

  addAppCalls = lib.concatMapStringsSep "\n" (
    entry:
    let
      pkgOut = lib.getOutput "out" entry.package;
    in
    "add_app ${lib.escapeShellArg "${pkgOut}"} ${lib.escapeShellArg entry.desktop}"
  ) normalized;
in
pkgs.runCommand "mimeapps.list" { } ''
  set -euo pipefail

  extract_mimes() {
    awk '
      { sub(/\r$/, "") }
      /^\[/ {
        in_entry = ($0 == "[Desktop Entry]")
        next
      }
      in_entry && /^MimeType[[:space:]]*=/ {
        val = $0
        sub(/^MimeType[[:space:]]*=[[:space:]]*/, "", val)
        n = split(val, types, ";")
        for (i = 1; i <= n; i++) {
          mime = types[i]
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", mime)
          if (mime != "") print mime
        }
      }
    ' "$1"
  }

  tmp_pairs=$(mktemp)
  trap 'rm -f "$tmp_pairs"' EXIT

  add_app() {
    local pkg_dir="$1"
    local desktop="$2"
    local app_dir="$pkg_dir/share/applications"
    local chosen=""

    if [ ! -d "$app_dir" ]; then
      echo "error: applications directory not found: $app_dir" >&2
      exit 1
    fi

    if [ -n "$desktop" ]; then
      case "$desktop" in
        /* | .. | ../* | */.. | */../* | */)
          echo "error: invalid desktop path (must be relative without '..'): $desktop" >&2
          exit 1
          ;;
        *.desktop) ;;
        *)
          echo "error: desktop file name must end with .desktop: $desktop" >&2
          exit 1
          ;;
      esac
      chosen="$app_dir/$desktop"
      if [ ! -f "$chosen" ]; then
        echo "error: desktop file not found: $chosen" >&2
        exit 1
      fi
      if [ -z "$(extract_mimes "$chosen")" ]; then
        echo "error: no MimeType entries found in $chosen" >&2
        exit 1
      fi
    else
      local matches=()
      local f
      while IFS= read -r f; do
        if [ -f "$f" ] && [ -n "$(extract_mimes "$f")" ]; then
          matches+=("$f")
        fi
      done < <(find "$app_dir" \( -type f -o -type l \) -name '*.desktop' | LC_ALL=C sort)

      if [ "''${#matches[@]}" -eq 0 ]; then
        echo "error: no .desktop file with MimeType= found in $app_dir" >&2
        exit 1
      elif [ "''${#matches[@]}" -gt 1 ]; then
        echo "error: multiple .desktop files with MimeType= found in $app_dir: ''${matches[*]}; specify desktop explicitly" >&2
        exit 1
      fi
      chosen="''${matches[0]}"
    fi

    local rel_path="''${chosen#"$app_dir"/}"
    local desktop_id="''${rel_path//\//-}"
    local mime
    while IFS= read -r mime; do
      printf '%s\t%s\n' "$mime" "$desktop_id" >> "$tmp_pairs"
    done < <(extract_mimes "$chosen")
  }

  ${addAppCalls}

  {
    echo "[Default Applications]"
    awk -F '\t' '
      {
        mime = $1
        desktop = $2
        key = mime SUBSEP desktop
        if (!(key in seen)) {
          seen[key] = 1
          apps[mime] = (mime in apps ? apps[mime] ";" : "") desktop
        }
      }
      END {
        for (mime in apps) {
          print mime "=" apps[mime]
        }
      }
    ' "$tmp_pairs" | LC_ALL=C sort
  } > "$out"
''
