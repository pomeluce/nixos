{
  config,
  lib,
  pkgs,
  ...
}:
let
  themes = ".local/share/fcitx5/themes";
  gruvbox = pkgs.fetchFromGitHub {
    owner = "ayamir";
    repo = "fcitx5-gruvbox";
    rev = "80bd3ab4c723fc6fcc4a222b6cede6f8337eedda";
    sha256 = "UZc6UTpodxP3pJ6q58FZsJaHr1Wwl/NLYYmo22QYmNk=";
  };
  # 上游 fcitx5-qt 与 fcitx5-configtool 未调用 fcitx::registerDomain，
  # 在 NixOS 下 libFcitx5Utils 会回退到 fcitx5 本体的 share/locale（不含其 .mo），
  # 导致配置界面退回英文；这里显式注册对应翻译域的 Nix store 路径。
  fcitx5Qt6 = pkgs.qt6Packages.fcitx5-qt.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace qt6/guiwrapper/main.cpp \
        --replace-fail '#include <locale.h>' \
          $'#include <fcitx-utils/i18n.h>\n#include <locale.h>' \
        --replace-fail 'setlocale(LC_ALL, "");' \
          $'setlocale(LC_ALL, "");\n    fcitx::registerDomain("fcitx5-qt", "${placeholder "out"}/share/locale");'
    '';
  });
  fcitx5Configtool =
    (pkgs.qt6Packages.fcitx5-configtool.override {
      fcitx5-qt = fcitx5Qt6;
    }).overrideAttrs
      (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/configtool/main.cpp \
            --replace-fail '#include "config.h"' \
              $'#include "config.h"\n#include <fcitx-utils/i18n.h>' \
            --replace-fail 'QApplication app(argc, argv);' \
              $'QApplication app(argc, argv);\n    fcitx::registerDomain("fcitx5-configtool", "${placeholder "out"}/share/locale");\n    fcitx::registerDomain("fcitx5-qt", "${fcitx5Qt6}/share/locale");\n    fcitx::registerDomain("iso_639-2", "${pkgs.isocodes}/share/locale");\n    fcitx::registerDomain("iso_639-3", "${pkgs.isocodes}/share/locale");\n    fcitx::registerDomain("iso_639-5", "${pkgs.isocodes}/share/locale");\n    fcitx::registerDomain("iso_3166", "${pkgs.isocodes}/share/locale");'
          substituteInPlace src/migrator/app/main.cpp layout/main.cpp \
            --replace-fail 'QApplication app(argc, argv);' \
              $'QApplication app(argc, argv);\n    fcitx::registerDomain("fcitx5-configtool", "${placeholder "out"}/share/locale");\n    fcitx::registerDomain("fcitx5-qt", "${fcitx5Qt6}/share/locale");'
        '';
      });
  commonKeyBindings = [
    {
      when = "paging";
      accept = "comma";
      send = "Page_Up";
    }
    {
      when = "has_menu";
      accept = "period";
      send = "Page_Down";
    }
    {
      when = "always";
      accept = "Control+comma";
      toggle = "full_shape";
    }
    {
      when = "always";
      accept = "Control+period";
      toggle = "ascii_punct";
    }
  ];
  commonDefaultPatch = {
    "switcher/hotkeys" = [
      "Control+F4"
      "Control+grave"
      "Control+Shift+grave"
    ];
    "ascii_composer/switch_key/Shift_L" = "clear";
    "key_binder/bindings/+" = commonKeyBindings;
  };
  rimePackages = {
    ice = pkgs.rime-ice.override {
      schemas = [ "double_pinyin_flypy" ];
      schemaSwitches.double_pinyin_flypy = {
        ascii_mode.reset = 1;
        ascii_punct.reset = 1;
        full_shape.reset = 0;
      };
      defaultPatch = commonDefaultPatch;
    };
    vientiane = pkgs.rime-vientiane.override {
      inputScheme = "flypy";
      switches = {
        ascii_mode = {
          states = [
            "中"
            "Ａ"
          ];
          reset = 1;
        };
        ascii_punct = {
          states = [
            "¥"
            "$"
          ];
          reset = 1;
        };
        emoji = {
          states = [
            "💀"
            "😄"
          ];
          reset = 1;
        };
        full_shape = {
          states = [
            "半角"
            "全角"
          ];
          reset = 0;
        };
        tone_display = {
          reset = 1;
        };
        comment_off = {
          reset = 0;
        };
      };
      defaultPatch = commonDefaultPatch // {
        "ascii_composer/switch_key/Shift_R" = "noop";
        "key_binder/bindings/+" = [
          {
            when = "composing";
            accept = "Shift+Tab";
            send = "Shift+Left";
          }
          {
            when = "composing";
            accept = "Tab";
            send = "Shift+Right";
          }
        ]
        ++ commonKeyBindings;
      };
      schemaPatch = {
        # 避开 super_tips 默认占用 comma (,) 的冲突
        "super_tips/tips_key" = "semicolon";
      };
    };
  };
in
{
  config = lib.mkIf config.mo.desktop.enable {
    i18n.inputMethod = {
      enable = true;
      type = "fcitx5";
      fcitx5 = {
        waylandFrontend = true;
        fcitx5-with-addons = pkgs.qt6Packages.fcitx5-with-addons.override {
          fcitx5-configtool = fcitx5Configtool;
          qt6Packages = pkgs.qt6Packages // {
            fcitx5-qt = fcitx5Qt6;
          };
        };
        addons = with pkgs; [
          qt6Packages.fcitx5-chinese-addons
          (fcitx5-rime.override {
            rimeDataPkgs = [ rimePackages.${config.mo.programs.fcitx5.rime} ];
          })
        ];
      };
    };

    home.file = {
      "${themes}/Gruvbox-Dark".source = "${gruvbox}/Gruvbox-Dark";
      "${themes}/Gruvbox-Light".source = "${gruvbox}/Gruvbox-Light";
      "${themes}/macos-light".source = ./themes/macos-light;
      "${themes}/macos-dark".source = ./themes/macos-dark;
    };
  };
}
