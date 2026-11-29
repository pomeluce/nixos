{
  config,
  lib,
  pkgs,
  ...
}:
let
  agentic = config.mo.agentic;
in
lib.mkIf (agentic.enable && agentic.antigravity) {
  programs.antigravity-cli = {
    enable = true;
    package = pkgs.llm-agents.antigravity-cli;
    mutableSettings = true;
    settings = {
      context.fileName = [
        "AGENTS.md"
        "GEMINI.md"
      ];
    };
    context.AGENTS = ./.agents/AGENTS.md;
    context.GEMINI = ./.agents/AGENTS.md;
  };
}
