{
  config,
  lib,
  pkgs,
  ...
}:
let
  agentic = config.mo.agentic;
in
lib.mkIf (agentic.enable && agentic.codex) {
  programs.codex = {
    enable = true;
    mutableSettings = true;
    package = pkgs.llm-agents.codex;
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
