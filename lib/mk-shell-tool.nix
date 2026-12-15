{ lib, pkgs }:
{
  name,
  bashCompletion ? null,
  zshCompletion ? null,
  ...
}@args:
let
  appArgs = removeAttrs args [
    "bashCompletion"
    "zshCompletion"
  ];
  app = pkgs.writeShellApplication appArgs;
  shellcheckBin = lib.getExe pkgs.shellcheck-minimal;

  bashCompletionPkg = pkgs.writeTextFile {
    name = "${name}-bash-completion";
    destination = "/share/bash-completion/completions/${name}";
    text = bashCompletion;
    checkPhase = ''
      ${pkgs.stdenv.shellDryRun} "$target"
      ${lib.optionalString pkgs.shellcheck-minimal.compiler.bootstrapAvailable ''
        ${shellcheckBin} -s bash "$target"
      ''}
    '';
  };

  zshCompletionPkg = pkgs.writeTextFile {
    name = "${name}-zsh-completion";
    destination = "/share/zsh/site-functions/_${name}";
    text = zshCompletion;
    checkPhase = ''
      ${lib.getExe pkgs.zsh} -n "$target"
    '';
  };
in
if bashCompletion == null && zshCompletion == null then
  app
else
  pkgs.symlinkJoin {
    inherit name;
    paths = [
      app
    ]
    ++ lib.optional (bashCompletion != null) bashCompletionPkg
    ++ lib.optional (zshCompletion != null) zshCompletionPkg;
    inherit (app) meta;
    passthru = app.passthru or { };
  }
