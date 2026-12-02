{ ... }:
{
  utils = import ./utils.nix;

  mkPkgs =
    {
      nixpkgs,
      system,
      self,
      withOverlays ? true,
    }:
    let
      nc =
        (import ../nix/nixpkgs.nix {
          inherit (nixpkgs) lib;
          inherit self;
        }).nixpkgs;
    in
    import nixpkgs (
      {
        inherit system;
        inherit (nc) config;
      }
      // (if withOverlays then { inherit (nc) overlays; } else { })
    );
}
