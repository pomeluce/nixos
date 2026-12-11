{
  config,
  lib,
  pkgs,
  ...
}:
let
  agentic = config.mo.agentic;
in
lib.mkIf (agentic.enable && agentic.claude) {
  programs.claude-code = {
    enable = true;
    mutableSettings = true;
    package = pkgs.llm-agents.claude-code;
    settings = {
      attribution = {
        commit = "";
        pr = "";
      };
      env = {
        CLAUDE_CODE_ATTRIBUTION_HEADER = 0;
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = 1;
        CLAUDE_CODE_DISABLE_NONSTREAMING_FALLBACK = 1;
        CLAUDE_CODE_EFFORT_LEVEL = "max";
        CLAUDE_CODE_AUTO_COMPACT_WINDOW = 786432;
      };
      language = "Chinese";
      statusLine = {
        type = "command";
        command = "ccline";
        padding = 0;
      };
    };
  };

  home.packages = with pkgs; [ ccline ];
  home.file.".claude/ccline/config.toml".source = ./cclc.toml;
}
