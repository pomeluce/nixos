{
  config,
  lib,
  pkgs,
  ...
}:
let
  agentic = config.mo.agentic;
  codexVersion = lib.getVersion pkgs.codex;
in
lib.mkIf (agentic.enable && agentic.codex) {
  programs.codex = {
    enable = true;
    mutableSettings = true;
    package = pkgs.symlinkJoin {
      name = "codex-with-bubblewrap-${codexVersion}";
      version = codexVersion;
      paths = [ pkgs.codex ];
      nativeBuildInputs = [
        pkgs.makeWrapper
      ];
      postBuild = ''
        wrapProgram $out/bin/codex \
          --prefix PATH : ${
            pkgs.lib.makeBinPath [
              pkgs.bubblewrap
            ]
          }
      '';
    };
    settings = {
      model_reasoning_effort = "high";
      default_permissions = "workspace-network";
      permissions = {
        "workspace-network" = {
          extends = ":workspace";
          network = {
            enabled = true;
          };
        };
      };
      tui = {
        status_line = [
          "model-with-reasoning"
          "project-name"
          "git-branch"
          "context-used"
          "used-tokens"
          "thread-name"
        ];
        status_line_use_colors = true;
      };
    };
  };
}
