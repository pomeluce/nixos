{
  config,
  lib,
  pkgs,
  ...
}:
let
  agentic = config.mo.agentic;
  isWSL = config.mo.system.wsl;

  aiSandbox = pkgs.writeShellApplication {
    name = "ai-sandbox";
    runtimeInputs = [
      pkgs.bubblewrap
      pkgs.coreutils
    ];
    text = ''
      if [[ "$#" -eq 0 ]]; then
        echo "Usage: ai-sandbox <command> [args...]" >&2
        exit 1
      fi

      args=(
        --ro-bind /nix /nix
        --ro-bind /etc /etc
        --ro-bind /sys /sys
        --dev /dev
        --proc /proc
        --bind /tmp /tmp
        --tmpfs /run
        --bind "$HOME" "$HOME"
      )

      for dir in /usr /bin /lib /lib64; do
        if [[ -d "$dir" ]]; then
          args+=(--ro-bind "$dir" "$dir")
        fi
      done

      for run_dir in /run/current-system /run/opengl-driver /run/systemd/resolve; do
        if [[ -d "$run_dir" ]]; then
          args+=(--ro-bind "$run_dir" "$run_dir")
        fi
      done

      resolv_target="$(readlink -f /etc/resolv.conf 2>/dev/null || true)"
      if [[ -f "$resolv_target" && "$resolv_target" != /etc/* && "$resolv_target" != /nix/* && "$resolv_target" != /run/systemd/resolve/* ]]; then
        args+=(--ro-bind "$resolv_target" "$resolv_target")
      fi

      ${lib.optionalString (!isWSL) ''
        if [[ -n "''${XDG_RUNTIME_DIR:-}" && -n "''${WAYLAND_DISPLAY:-}" ]]; then
          wayland_sock="$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
          if [[ -S "$wayland_sock" ]]; then
            args+=(--dir "$XDG_RUNTIME_DIR" --bind "$wayland_sock" "$wayland_sock")
          fi
        fi
      ''}

      if [[ "$PWD" != "$HOME" && "$PWD" != "$HOME/"* && "$PWD" != "/tmp" && "$PWD" != "/tmp/"* ]]; then
        args+=(--bind "$PWD" "$PWD")
      fi

      for secret_dir in /etc/ssh "$HOME/.ssh" "$HOME/.config/sops" "$HOME/.gnupg"; do
        if [[ -d "$secret_dir" ]]; then
          args+=(--tmpfs "$secret_dir")
        fi
      done

      args+=(
        --unsetenv SSH_AUTH_SOCK
        --unsetenv SOPS_AGE_KEY_FILE
        --unsetenv GITHUB_TOKEN
        --unsetenv GH_TOKEN
        --unsetenv AWS_SECRET_ACCESS_KEY
        --unsetenv AWS_SESSION_TOKEN
        --unsetenv WSL_INTEROP
        --unshare-pid
        --die-with-parent
        --new-session
        --chdir "$PWD"
      )

      exec ${lib.getExe pkgs.bubblewrap} "''${args[@]}" -- "$@"
    '';
  };

  mkSafeWrapper =
    name: bin:
    pkgs.writeShellApplication {
      inherit name;
      text = ''
        exec ${lib.getExe aiSandbox} ${bin} "$@"
      '';
    };
in
{
  config = lib.mkIf agentic.enable {
    home.packages = [
      aiSandbox
    ]
    ++ lib.optional agentic.claude (mkSafeWrapper "claude-safe" "claude")
    ++ lib.optional agentic.codex (mkSafeWrapper "codex-safe" "codex")
    ++ lib.optional agentic.antigravity (mkSafeWrapper "agy-safe" "agy")
    ++ lib.optional agentic.pi (mkSafeWrapper "pi-safe" "pi");
  };
}
