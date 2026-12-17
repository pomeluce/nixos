{
  config,
  lib,
  ...
}:
let
  username = config.mo.username;
  devspace = config.mo.devspace;
in
{
  mo = {
    username = lib.mkDefault "marcus";
    devspace = lib.mkDefault "/home/${username}/devspace";

    agentic.enable = lib.mkDefault config.mo.profiles.dev.enable;

    system = {
      # virtualisation defaults
      virt.enable = lib.mkDefault false;
      virt.kvm-cpu-type = lib.mkDefault "intel"; # "intel" or "amd"

      # boot loader defaults
      boot.mode = lib.mkDefault "efi";
      boot.device = lib.mkDefault "nodev";

      # user env
      session-variables = lib.mkDefault { };
      session-path = lib.mkDefault [ ];
    };

    desktop = {
      cursor.size = lib.mkDefault 24;
      cursor.theme = lib.mkDefault "Bibata-Modern-Ice";
      icon.theme = lib.mkDefault "MoreWaita";

      wallpaper.dir = lib.mkDefault "${devspace}/repos/wallpapers/";
      wallpaper.interval = lib.mkDefault 300;
    };

    programs = {
      # ghostty, wezterm
      terminal = lib.mkDefault "ghostty";
      # ice, vientiane
      fcitx5.rime = lib.mkDefault "vientiane";

      git.name = lib.mkDefault username;
      git.email = lib.mkDefault "62343478+pomeluce@users.noreply.github.com";
      git.branch = lib.mkDefault "main";

      docker.data-root = lib.mkDefault "${devspace}/var/docker/";
      docker.exec-opts = lib.mkDefault [ "native.cgroupdriver=systemd" ];
      docker.insecure-registries = lib.mkDefault [ ];
      docker.registry-mirrors = lib.mkDefault [ ];

      vscode.enable = lib.mkDefault false;
      swaylock.enable = lib.mkDefault false;

      nvim.settings = lib.mapAttrsRecursive (_: lib.mkDefault) {
        session = {
          projects = [
            "$DEVSPACE/code/projects/*"
            "$DEVSPACE/code/experiments/*"
            "$DEVSPACE/code/archived/*"
            "$DEVSPACE/images/*"
            "$DEVSPACE/infra/*"
            "$DEVSPACE/repos/*"
            "$DEVSPACE/work"
          ];
          ignore_dir = [ "$XDG_DOWNLOAD_DIR" ];
        };
        lsp.jdtls = {
          maven = {
            userSettings = "";
            globalSettings = "~/.m2/settings.xml";
          };
          runtimes = [
            {
              name = "JavaSE-1.8";
              path = "/etc/jdk/zulu8";
              default = false;
            }
            {
              name = "JavaSE-21";
              path = "/etc/jdk/zulu21";
              default = true;
            }
            {
              name = "JavaSE-25";
              path = "/etc/jdk/zulu25";
              default = false;
            }
          ];
        };
        database.query_location = "${devspace}/database/sql/queries";
      };

      ssh.ports = [
        22
        2200
      ];
    };

    userPackages = lib.mkDefault [ ];
  };
}
