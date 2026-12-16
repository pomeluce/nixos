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
      policies = lib.mkIf config.mo.programs.bitwarden.enable {
        OfferToSaveLogins = false;
        PasswordManagerEnabled = false;
        ExtensionSettings = {
          "{446900e4-71c2-419f-a6a7-df9c091e268b}" = {
            installation_mode = "normal_installed";
            install_url = "https://addons.mozilla.org/firefox/downloads/latest/bitwarden-password-manager/latest.xpi";
            default_area = "navbar";
          };
        };
      };
    };
    home.packages = with pkgs; [ pywalfox-native ];
    # 主题安装: https://github.com/vinceliuice/WhiteSur-firefox-theme
  };
}
