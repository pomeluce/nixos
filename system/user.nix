{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  name = mo.username;
  avatarSrc = ../assets/avatar.png;
in
{
  # Define a user group
  users.groups = {
    "${name}" = {
      gid = mo.gid;
    };
  };
  # Define a user account. Don't forget to set a password with 'passwd'.
  users.users.${name} = {
    isNormalUser = true;
    uid = mo.uid;
    group = name;
    extraGroups = [
      "wheel"
    ] # Enable 'sudo' for the user.
    ++ lib.optionals (!mo.system.wsl) [ "networkmanager" ]
    ++ lib.optionals mo.desktop.enable [ "video" ]
    ++ lib.optionals mo.system.virt.enable [
      "libvirtd"
      "kvm"
    ];
    shell = pkgs.zsh;
  };

  system.activationScripts.userAvatar = lib.mkIf mo.desktop.enable ''
    install -Dm644 ${avatarSrc} /var/lib/AccountsService/icons/${name}
  '';
}
