{
  inputs,
  nixpkgs,
  self,
  ...
}:
let
  mkHost =
    {
      host,
      extraOSModules ? [ ],
      extraOSArgs ? { },
      extraHomeModules ? [ ],
      extraHomeArgs ? { },
      ...
    }:
    let
      hdc = ./${host}/hardware-configuration.nix;
    in
    {
      nixosConfigurations.${host} = nixpkgs.lib.nixosSystem {
        specialArgs = {
          inherit
            inputs
            nixpkgs
            self
            host
            ;
        }
        // extraOSArgs;

        modules =
          nixpkgs.lib.optional (builtins.pathExists hdc) hdc
          ++ extraOSModules
          ++ [
            ./options.nix
            ../nix
            ./${host}
            ../system
            inputs.sops-nix.nixosModules.sops
            inputs.elegant-grub2.nixosModules.default
            # inputs.home-manager.nixosModules.home-manager
          ];
      };

      homeConfigurations."${host}" = inputs.home-manager.lib.homeManagerConfiguration {
        pkgs = (import ../lib).mkPkgs {
          inherit nixpkgs self;
          system = "x86_64-linux";
        };
        extraSpecialArgs = {
          inherit inputs self host;
        }
        // extraHomeArgs;
        modules = extraHomeModules ++ [
          ./options.nix
          ./${host}
          ../home
          inputs.sops-nix.homeManagerModules.sops
          inputs.noctalia.homeModules.default
          inputs.akzsh.homeManagerModules.default
          inputs.akvim.homeManagerModules.default
          inputs.akmux.homeManagerModules.akmuxd
        ];
      };
    };
in
{
  flake =
    import ./hosts.nix |> map mkHost |> builtins.foldl' (x: y: nixpkgs.lib.recursiveUpdate x y) { };
}
