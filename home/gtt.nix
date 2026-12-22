{ config, ... }:
let
  mo = config.mo;
  defaultLanguages = {
    apertium = "English";
    bing = "English";
    deepl = "English";
    deeplx = "English";
    google = "English";
    libre = "English";
    reverso = "English";
  };
in
{
  programs.gtt = {
    enable = true;
    settings = {
      translator = "Google";
      theme = "gruvbox";
      transparent = true;
      hide_below = false;
      # 非桌面主机(无头 SSH / WSL)无系统剪贴板工具, 启用 OSC 52 通过终端写入宿主剪贴板
      osc52 = !mo.desktop.enable;
      source = {
        border_color = "red";
        language = defaultLanguages;
      };
      destination = {
        border_color = "blue";
        language = defaultLanguages // {
          google = "Chinese (Simplified)";
        };
      };
    };
  };
}
