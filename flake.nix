{
  description = "Marcus's NixOS Configuration";

  # https://nixos.org/manual/nix/unstable/command-ref/new-cli/nix3-flake.html#flake-inputs
  inputs = {
    # --- core source: unified use of nixpkgs (unstable) ---
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nixpkgs-unsmall.url = "github:nixos/nixpkgs/nixos-unstable-small";
    nixpkgs-stable.url = "github:nixos/nixpkgs/nixos-26.05";
    flake-parts.url = "github:hercules-ci/flake-parts";

    # --- tools and modules ---
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # --- external packages/overlay ---
    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
    akpkgs = {
      url = "github:pomeluce/nixpkgs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
    akzsh = {
      url = "github:pomeluce/akiron-zsh";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
    akvim = {
      url = "github:pomeluce/nvim";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.akpkgs.follows = "akpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    akmux = {
      url = "github:pomeluce/akiron-mux";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
    noctalia = {
      url = "github:noctalia-dev/noctalia";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    mark-shot = {
      url = "github:jswysnemc/mark-shot";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    silent-sddm = {
      url = "github:uiriansan/SilentSDDM";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    elegant-grub2 = {
      url = "github:vinceliuice/elegant-grub2-themes";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # --- shared agent skills ---
    mattpocock-skills = {
      url = "github:mattpocock/skills";
      flake = false;
    };
    ppt-master = {
      url = "github:hugohe3/ppt-master";
      flake = false;
    };
    humanizer = {
      url = "github:blader/humanizer";
      flake = false;
    };
    humanizer-zh = {
      url = "github:op7418/Humanizer-zh";
      flake = false;
    };
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" ];
      imports = [
        ./hosts
        { _module.args = { inherit inputs self nixpkgs; }; }
      ];
      flake = {
        templates = import ./templates;
        overlays = import ./overlays { inherit inputs self; };
      };

      perSystem =
        { pkgs, lib, ... }:
        {
          packages = import "${inputs.akpkgs}/pkgs" {
            pkgs = (import ./lib).mkPkgs {
              inherit nixpkgs self;
              inherit (pkgs.stdenv.hostPlatform) system;
              withOverlays = false;
            };
          };
          checks = {
            chromium-profile =
              pkgs.runCommand "chromium-profile-check" { nativeBuildInputs = [ pkgs.python3 ]; }
                ''
                  export PYTHONDONTWRITEBYTECODE=1
                  python -m unittest discover -s ${./system/modules/chromium} -p 'test_*.py' -v
                  touch "$out"
                '';
            niri-layout-init =
              pkgs.runCommand "niri-layout-init-check" { nativeBuildInputs = [ pkgs.python3 ]; }
                ''
                  export PYTHONDONTWRITEBYTECODE=1
                  python -m unittest discover -s ${./home/niri} -p 'test_*.py' -v
                  touch "$out"
                '';
            secrun = pkgs.runCommand "secrun-check" { nativeBuildInputs = [ pkgs.python3 ]; } ''
              export PYTHONDONTWRITEBYTECODE=1
              python -m unittest discover -s ${./system/tools} -p 'test_*.py' -v
              touch "$out"
            '';
            wsl-pinentry = pkgs.runCommand "wsl-pinentry-check" { nativeBuildInputs = [ pkgs.python3 ]; } ''
              export PYTHONDONTWRITEBYTECODE=1
              python -m unittest discover -s ${./home} -p 'test_wsl_pinentry.py' -v
              touch "$out"
            '';
            antigravity-server-patcher =
              pkgs.runCommand "antigravity-server-patcher-check"
                {
                  nativeBuildInputs = [
                    pkgs.patchelf
                    pkgs.python3
                  ];
                }
                ''
                  export PYTHONDONTWRITEBYTECODE=1
                  python -m unittest discover -s ${./system/services/antigravity-server} -p 'test_*.py' -v
                  touch "$out"
                '';
            mk-mimeapps = import ./lib/test-mk-mimeapps.nix {
              inherit lib pkgs;
              mkMimeapps = (import ./lib).mkMimeapps { inherit lib pkgs; };
            };
            deadnix = pkgs.runCommand "deadnix-check" { } ''
              ${pkgs.deadnix}/bin/deadnix --fail ${./.}
              touch $out
            '';
            statix = pkgs.runCommand "statix-check" { } ''
              ${pkgs.statix}/bin/statix check -c ${./statix.toml} ${./.}
              touch $out
            '';
            nixfmt = pkgs.runCommand "nixfmt-check" { } ''
              ${pkgs.findutils}/bin/find ${./.} -name '*.nix' -exec ${pkgs.nixfmt}/bin/nixfmt --check {} +
              touch "$out"
            '';
            home-eval = pkgs.writeText "home-configurations-eval" (
              lib.concatStringsSep "\n" (
                lib.mapAttrsToList (
                  name: cfg: "${name}: ${builtins.unsafeDiscardStringContext cfg.activationPackage.drvPath}"
                ) self.homeConfigurations
              )
            );
            nixos-eval = pkgs.writeText "nixos-configurations-eval" (
              lib.concatStringsSep "\n" (
                lib.mapAttrsToList (
                  name: cfg:
                  "${name}: ${builtins.unsafeDiscardStringContext cfg.config.system.build.toplevel.drvPath}"
                ) self.nixosConfigurations
              )
            );
          };
          formatter = pkgs.nixfmt-tree;
        };
    };
}
