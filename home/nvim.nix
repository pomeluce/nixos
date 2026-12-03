{ config, ... }:
let
  mo = config.mo;
in
{
  programs.akvim = {
    enable = true;
    profile = if mo.profiles.dev.enable then "full" else "minimal";
    settings = mo.programs.nvim.settings;
  };
}
