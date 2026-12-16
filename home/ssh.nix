{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  isWSL = mo.system.wsl;
  isDesktop = mo.desktop.enable && !isWSL;
  publicHosts = mo.programs.ssh.hosts;
  sshDir = "${config.home.homeDirectory}/.ssh";
  installBin = "${pkgs.coreutils}/bin/install";

  wslAskpass = pkgs.writeShellApplication {
    name = "wsl-ssh-askpass";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      # Only handle ssh-agent confirmation prompts (`ssh-add -c`).
      if [[ "''${SSH_ASKPASS_PROMPT:-}" != "confirm" ]]; then
        exit 1
      fi

      if [[ -z "''${WSL_INTEROP:-}" || ! -S "''${WSL_INTEROP:-}" ]]; then
        if [[ -S /run/WSL/1_interop ]]; then
          export WSL_INTEROP=/run/WSL/1_interop
        else
          latest_interop=""
          for sock in /run/WSL/*_interop; do
            if [[ -S "$sock" ]]; then
              latest_interop="$sock"
            fi
          done
          if [[ -n "$latest_interop" ]]; then
            export WSL_INTEROP="$latest_interop"
          else
            exit 1
          fi
        fi
      fi

      prompt_b64="$(printf '%s' "''${1:-Allow SSH key usage?}" | base64 -w0)"
      ps_exe="/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
      if [[ ! -x "$ps_exe" ]]; then
        exit 1
      fi

      "$ps_exe" -NoProfile -NonInteractive -STA -InputFormat None -Command "
        Add-Type -AssemblyName System.Windows.Forms
        \$msg = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$prompt_b64'))
        \$res = [System.Windows.Forms.MessageBox]::Show(
          \$msg,
          'SSH Agent Confirmation (WSL)',
          [System.Windows.Forms.MessageBoxButtons]::YesNo,
          [System.Windows.Forms.MessageBoxIcon]::Question,
          [System.Windows.Forms.MessageBoxDefaultButton]::Button2,
          [System.Windows.Forms.MessageBoxOptions]::DefaultDesktopOnly
        )
        if (\$res -eq [System.Windows.Forms.DialogResult]::Yes) { exit 0 } else { exit 1 }
      " </dev/null >/dev/null
    '';
  };

  desktopAskpass = pkgs.writeShellApplication {
    name = "desktop-ssh-askpass";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
      pkgs.zenity
    ];
    text = ''
      # Only handle ssh-agent confirmation prompts (`ssh-add -c`).
      if [[ "''${SSH_ASKPASS_PROMPT:-}" != "confirm" ]]; then
        exit 1
      fi

      sq="'"
      dq='"'
      while IFS='=' read -r key val; do
        case "$key" in
          DISPLAY|WAYLAND_DISPLAY|XAUTHORITY|XDG_RUNTIME_DIR|DBUS_SESSION_BUS_ADDRESS|XDG_CURRENT_DESKTOP|GSK_RENDERER|GDK_BACKEND)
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

      if [[ -z "''${WAYLAND_DISPLAY:-}" && -z "''${DISPLAY:-}" ]]; then
        exit 1
      fi

      exec zenity --question \
        --no-markup \
        --title="SSH Agent Confirmation" \
        --text="''${1:-Allow SSH key usage?}" \
        --ok-label="Allow" \
        --cancel-label="Deny" \
        --default-cancel \
        </dev/null >/dev/null
    '';
  };

  deployPublicKey =
    {
      name,
      secretName,
    }:
    ''
      PUB_PATH="/run/secrets/${secretName}"
      if [ -f "$PUB_PATH" ]; then
        ${installBin} -m 644 "$PUB_PATH" "${sshDir}/${name}.pub"
        echo "ensureSSH: deployed ${name}.pub"
      else
        echo "ensureSSH: SKIP ${name}.pub — secret file not found at $PUB_PATH" >&2
      fi
    '';

  hostBlock =
    name: cfg:
    let
      hostName =
        if cfg.HostNameSecret != null then config.sops.placeholder.${cfg.HostNameSecret} else cfg.HostName;
      port =
        if cfg.PortSecret != null then config.sops.placeholder.${cfg.PortSecret} else toString cfg.Port;
    in
    ''
      Host ${name}
          HostName ${hostName}
          Port ${port}${lib.optionalString (cfg.User != null) "\n    User ${cfg.User}"}
          IdentityFile ${cfg.IdentityFile}
          IdentitiesOnly yes
    '';
  publicPart = lib.concatStringsSep "\n" (lib.mapAttrsToList hostBlock publicHosts);
in
lib.mkMerge [
  (lib.mkIf mo.programs.ssh.enableKey {
    services.ssh-agent.enable = true;

    systemd.user.services.ssh-agent.Service.Environment =
      lib.optionals isDesktop [
        "SSH_ASKPASS=${lib.getExe desktopAskpass}"
        "SSH_ASKPASS_REQUIRE=force"
      ]
      ++ lib.optionals isWSL [
        "SSH_ASKPASS=${lib.getExe wslAskpass}"
        "SSH_ASKPASS_REQUIRE=force"
      ];

    home.activation.ensureSSH = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      set -euo pipefail
      mkdir -p "${sshDir}"
      chmod 700 "${sshDir}"

      ${lib.concatMapStringsSep "\n" deployPublicKey [
        {
          name = "id_github";
          secretName = "ID_GITHUB_PUB";
        }
        {
          name = "id_ssh";
          secretName = "ID_SSH_PUB";
        }
      ]}

      # 将 id_ssh.pub 幂等写入 authorized_keys(保留手动添加的其他公钥)
      if [ -f "${sshDir}/id_ssh.pub" ]; then
        ${pkgs.coreutils}/bin/touch "${sshDir}/authorized_keys"
        ${pkgs.coreutils}/bin/chmod 600 "${sshDir}/authorized_keys"
        PUB_KEY="$(${pkgs.coreutils}/bin/tr -d '\r\n' < "${sshDir}/id_ssh.pub")"
        if [ -n "$PUB_KEY" ] && ! ${pkgs.gnugrep}/bin/grep -Fqx "$PUB_KEY" "${sshDir}/authorized_keys"; then
          printf '%s\n' "$PUB_KEY" >> "${sshDir}/authorized_keys"
          echo "ensureSSH: added id_ssh.pub to authorized_keys"
        fi
      fi

      # 更新 known_hosts 添加 GitHub(静默处理网络异常)
      if [ -f "${sshDir}/id_github.pub" ]; then
        if ! ${pkgs.openssh}/bin/ssh-keygen -F ssh.github.com -f "${sshDir}/known_hosts" >/dev/null 2>&1; then
          ${pkgs.openssh}/bin/ssh-keyscan -p 443 ssh.github.com >> "${sshDir}/known_hosts" 2>/dev/null || true
        fi
      fi
    '';
  })

  (lib.mkIf mo.programs.ssh.enableHost {
    assertions = [
      {
        assertion = lib.all (cfg: cfg.HostName != null || cfg.HostNameSecret != null) (
          lib.attrValues publicHosts
        );
        message = "Each entry in mo.programs.ssh.hosts must set either HostName or HostNameSecret.";
      }
    ];

    sops.templates."ssh-config.conf".content = ''
      ${publicPart}

      Host *
          ForwardAgent no
          AddKeysToAgent no
    '';

    home.activation.writeSshConfig = lib.hm.dag.entryAfter [ "sops-nix" ] ''
      mkdir -p "${sshDir}"
      chmod 700 "${sshDir}"

      ${installBin} -m 600 "${config.sops.templates."ssh-config.conf".path}" "${sshDir}/config"
    '';
  })
]
