{ inputs, self, ... }:
let
  nc = import ../nix/nixpkgs.nix {
    inherit (inputs.nixpkgs) lib;
    inherit self;
  };
  myLib = import ../lib;
in
{
  modifications =
    final: prev:
    let
      mapleMonoVersion = "8.0-beta.4";

      overrideMapleMono =
        package: pname: hash:
        package.overrideAttrs (_: {
          version = mapleMonoVersion;
          src = prev.fetchurl {
            url = "https://github.com/subframe7536/maple-font/releases/download/v${mapleMonoVersion}/${pname}.zip";
            inherit hash;
          };
        });
    in
    {
      maple-mono = prev.maple-mono // {
        NormalNL-TTF =
          overrideMapleMono prev.maple-mono.NormalNL-TTF "MapleMonoNormalNL-TTF"
            "sha256-oSvOZdpFgm0MK6pc8alYSwpDGtOft5uhv9rmVXI56vE=";
        NormalNL-NF-unhinted =
          overrideMapleMono prev.maple-mono.NormalNL-NF-unhinted "MapleMonoNormalNL-NF-unhinted"
            "sha256-luE1hvouQP1e2Xip/bMY6lhmPafwtF50RBT5Mcr27jo=";
        NormalNL-NF-CN-unhinted =
          overrideMapleMono prev.maple-mono.NormalNL-NF-CN-unhinted "MapleMonoNormalNL-NF-CN-unhinted"
            "sha256-FxoZWaFLwNPAp/rjvp/DeSDEXitxL6OhBjTiE0lJq14=";
      };
      stable = import inputs.nixpkgs-stable {
        system = final.stdenv.hostPlatform.system;
        config = nc.nixpkgs.config;
      };
      unsmall = import inputs.nixpkgs-unsmall {
        system = final.stdenv.hostPlatform.system;
        config = nc.nixpkgs.config;
      };
      silent = inputs.silent-sddm.packages.${final.stdenv.hostPlatform.system}.default;
      noctalia = inputs.noctalia.packages.${final.stdenv.hostPlatform.system}.default;
      mark-shot = inputs.mark-shot.packages.${final.stdenv.hostPlatform.system}.default;
      akmux = inputs.akmux.packages.${final.stdenv.hostPlatform.system}.akmux;
      akmuxd = inputs.akmux.packages.${final.stdenv.hostPlatform.system}.akmuxd;
      lib = prev.lib // {
        inherit (myLib) utils;
      };
      mkMimeapps = myLib.mkMimeapps {
        inherit (prev) lib;
        pkgs = final;
      };
      mkShellTool = myLib.mkShellTool {
        inherit (prev) lib;
        pkgs = final;
      };
    }
    // (inputs.akpkgs.overlays.default final prev);

  nur = inputs.nur.overlays.default;

  llm-agents = inputs.llm-agents.overlays.shared-nixpkgs;
}
