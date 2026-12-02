{
  config,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf (config.mo.desktop.enable && config.mo.programs.firefox.enable) {
    programs.firefox = {
      enable = true;
      languagePacks = [ "zh-CN" ];
      profiles.default = {
        name = "Default";
        settings = {
          "browser.tabs.loadInBackground" = true;
          "widget.gtk.rounded-bottom-corners.enabled" = true;
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
          "svg.context-properties.content.enabled" = true;
        };
      };
    };
    home.packages = with pkgs; [ pywalfox-native ];
    # TODO: 主题安装: https://github.com/vinceliuice/WhiteSur-firefox-theme
  };
}
