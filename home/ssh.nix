{
  config,
  lib,
  pkgs,
  ...
}:
let
  publicHosts = config.mo.programs.ssh.hosts;
  sshDir = "${config.home.homeDirectory}/.ssh";
  installBin = "${pkgs.coreutils}/bin/install";

  deployKeyPair =
    {
      name,
      privSecret,
      pubSecret,
    }:
    ''
      KEY_PATH="${config.sops.secrets.${privSecret}.path}"
      PUB_PATH="${config.sops.secrets.${pubSecret}.path}"
      if [ -f "$KEY_PATH" ]; then
        ${installBin} -m 600 "$KEY_PATH" "${sshDir}/${name}"
        echo "ensureSSH: deployed ${name}"
      else
        echo "ensureSSH: SKIP ${name} — secret file not found at $KEY_PATH" >&2
      fi
      if [ -f "$PUB_PATH" ]; then
        ${installBin} -m 644 "$PUB_PATH" "${sshDir}/${name}.pub"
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
    '';
  publicPart = lib.concatStringsSep "\n" (lib.mapAttrsToList hostBlock publicHosts);
in
lib.mkMerge [
  (lib.mkIf config.mo.programs.ssh.enableKey {
    home.activation.ensureSSH = lib.hm.dag.entryAfter [ "sops-nix" ] ''
      set -euo pipefail
      mkdir -p "${sshDir}"
      chmod 700 "${sshDir}"

      ${lib.concatMapStringsSep "\n" deployKeyPair [
        {
          name = "id_github";
          privSecret = "ID_GITHUB";
          pubSecret = "ID_GITHUB_PUB";
        }
        {
          name = "id_sops";
          privSecret = "ID_SOPS";
          pubSecret = "ID_SOPS_PUB";
        }
        {
          name = "id_ssh";
          privSecret = "ID_SSH";
          pubSecret = "ID_SSH_PUB";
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
      if [ -f "${sshDir}/id_github" ]; then
        if ! ${pkgs.openssh}/bin/ssh-keygen -F ssh.github.com -f "${sshDir}/known_hosts" >/dev/null 2>&1; then
          ${pkgs.openssh}/bin/ssh-keyscan -p 443 ssh.github.com >> "${sshDir}/known_hosts" 2>/dev/null || true
        fi
      fi
    '';
  })

  (lib.mkIf config.mo.programs.ssh.enableHost {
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
    '';

    home.activation.writeSshConfig = lib.hm.dag.entryAfter [ "sops-nix" ] ''
      mkdir -p "${sshDir}"
      chmod 700 "${sshDir}"

      ${installBin} -m 600 "${config.sops.templates."ssh-config.conf".path}" "${sshDir}/config"
    '';
  })
]
