{
  config,
  lib,
  ...
}:
let
  mo = config.mo;
  cursorName = mo.desktop.cursor.theme;
  cursorSize = mo.desktop.cursor.size;
in
{

  config = lib.mkIf (mo.desktop.enable && mo.desktop.wm.hyprland) {
    wayland.windowManager.hyprland = {
      enable = true;
      systemd.enable = true;
      portalPackage = null;

      settings = {
        # 显示器配置
        monitor = mo.programs.hyprland.monitors;
        # 自动启动配置
        exec-once = [
          "noctalia" # 桌面 Shell
          "echo 'Xft.dpi: ${toString (builtins.floor (96 * mo.desktop.scaling.xwayland))}' | xrdb -merge" # 设置 xwayland 应用 dpi
          "xsettingsd"
          "wl-paste --watch cliphist store" # 剪切板
        ]
        ++ lib.optionals mo.desktop.wallpaper.enable [
          "wallpaper-daemon" # 壁纸
        ];

        env = [
          # 光标主题
          "HYPRCURSOR_THEME,${cursorName}"
          "HYPRCURSOR_SIZE,${toString cursorSize}"
        ];

        bind = [
          "SUPER, B, exec, firefox"
          "SUPER, E, exec, pkill nautilus; nautilus"
          "SUPER, R, exec, noctalia msg panel-toggle launcher"
          "SUPER, V, exec, noctalia msg panel-toggle clipboard"
          "SUPER, F11, exec, noctalia msg panel-toggle session"
          "SUPER, Return, exec, ${mo.programs.terminal}"
          "SUPER SHIFT, R, exec, pkill noctalia; noctalia"
          "SUPER ALT, L, exec, noctalia msg session lock"

          ",Print, exec, mark-shot"
          "SHIFT, Print, exec, mark-shot --fullscreen"
          "SUPER, Print, exec, mark-shot --record-select"
          "SUPER SHIFT, Print, exec, mark-shot --record"

          ",XF86AudioPlay, exec, playerctl play-pause"
          ",XF86AudioPrev, exec, playerctl previous"
          ",XF86AudioNext, exec, playerctl next"

          "SUPER CTRL, Q, killactive,"

          "SUPER, Space, cyclenext,"
          # "SUPER SHIFT, Space, cyclenext, prev"
          "SUPER SHIFT, Space, togglefloating,"
          "SUPER SHIFT, Space, centerwindow,"

          "SUPER, F12, exit,"
          "SUPER, P, pseudo,"

          # Move focus
          "SUPER, left, movefocus, l"
          "SUPER, right, movefocus, r"
          "SUPER, up, movefocus, u"
          "SUPER, down, movefocus, d"
          "SUPER, H, movefocus, l"
          "SUPER, L, movefocus, r"
          "SUPER, K, movefocus, u"
          "SUPER, J, movefocus, d"
          # "SUPER SHIFT, J, togglesplit,"

          # Workspaces
          "SUPER, 1, workspace, 1"
          "SUPER, 2, workspace, 2"
          "SUPER, 3, workspace, 3"
          "SUPER, 4, workspace, 4"
          "SUPER, 5, workspace, 5"
          "SUPER, 6, workspace, 6"
          "SUPER, 7, workspace, 7"
          "SUPER, 8, workspace, 8"
          "SUPER, 9, workspace, 9"
          "SUPER, 0, workspace, 10"

          "SUPER SHIFT, 1, movetoworkspace, 1"
          "SUPER SHIFT, 2, movetoworkspace, 2"
          "SUPER SHIFT, 3, movetoworkspace, 3"
          "SUPER SHIFT, 4, movetoworkspace, 4"
          "SUPER SHIFT, 5, movetoworkspace, 5"
          "SUPER SHIFT, 6, movetoworkspace, 6"
          "SUPER SHIFT, 7, movetoworkspace, 7"
          "SUPER SHIFT, 8, movetoworkspace, 8"
          "SUPER SHIFT, 9, movetoworkspace, 9"
          "SUPER SHIFT, 0, movetoworkspace, 10"

          # Move / Resize
          "CTRL SUPER, L, resizeactive, 30 0"
          "CTRL SUPER, H, resizeactive, -30 0"
          "CTRL SUPER, K, resizeactive, 0 -20"
          "CTRL SUPER, J, resizeactive, 0 20"
          "SUPER SHIFT, H, movewindow, l"
          "SUPER SHIFT, L, movewindow, r"
          "SUPER SHIFT, K, movewindow, u"
          "SUPER SHIFT, J, movewindow, d"

          # Fullscreen
          "SUPER SHIFT, F, fullscreen"

          # Special workspace
          "SUPER, S, togglespecialworkspace, magic"
          "SUPER SHIFT, S, movetoworkspace, special:magic"

          # Scroll through workspaces
          "SUPER, mouse_down, workspace, e+1"
          "SUPER, mouse_up, workspace, e-1"
        ];

        bindm = [
          "SUPER, mouse:272, movewindow"
          "SUPER, mouse:273, resizewindow"
        ];

        windowrulev2 = [
          "center,floating:true"
          "float,class:^(.*fcitx5-config-qt.*)$"
          "float,class:firefox,title:我的足迹"
          "opacity 0.85 override 0.85 override,class:^(.*jetbrains.*)$"
          "float,class:QQ,title:^(.*)$"
          "tile,class:QQ,title:QQ"
          "float,class:org.pulseaudio.pavucontrol"
          "float,class:blueman-manager"
          "size 40% 50%,class:blueman-manager"
          "float,class:nm-connection-editor"
          "float,class:steam,title:好友列表"
          "float,class:steam,title:Steam 设置"
          "float,class:^mark-shot-(pin|recording|recording-result|color|history-clear)$"
          "opacity 1 override 1 override,class:^mark-shot-(pin|color)$"
          "noblur,class:^mark-shot-pin$"
          "rounding 0,class:^mark-shot-pin$"
          "noblur,title:^()$,class:^()$"
          "opacity 1 override 1 override,title:^()$,class:^()$"
        ];

        # 键盘与输入设备配置
        input = {
          kb_layout = "us";
          kb_variant = "";
          kb_model = "";
          kb_options = "";
          kb_rules = "";

          follow_mouse = 1;

          touchpad = {
            natural_scroll = "no";
          };

          sensitivity = 0.5;
          repeat_delay = 170;
          repeat_rate = 50;
        };

        general = {
          gaps_in = 5;
          gaps_out = 15;
          border_size = 3;
          "col.active_border" = "rgba(33ccffee) rgba(00ff99ee) 45deg";
          "col.inactive_border" = "rgba(595959aa)";
          layout = "dwindle";
          allow_tearing = false;
        };

        decoration = {
          rounding = 15;
          active_opacity = 0.85;
          fullscreen_opacity = 0.95;
          inactive_opacity = 0.9;
          blur = {
            enabled = true;
            xray = true;
            size = 15;
            passes = 4;
            ignore_opacity = true;
            popups = true;
          };
          shadow = {
            enabled = true;
            range = 4;
            render_power = 3;
            color = "rgba(1a1a1aee)";
          };
        };

        animations = {
          enabled = true;
          bezier = [
            "myBezier, 0.05, 0.9, 0.1, 1.05"
          ];
          animation = [
            "windows, 1, 7, myBezier"
            "windowsOut, 1, 7, default, popin 80%"
            "border, 1, 10, default"
            "borderangle, 1, 8, default"
            "fade, 1, 7, default"
            "workspaces, 1, 6, default"
          ];
        };

        dwindle = {
          pseudotile = true;
          preserve_split = true;
          force_split = 2;
        };

        master = {
          new_status = false;
        };

        gesture = [
          "3, horizontal, workspace, next"
        ];

        misc = {
          force_default_wallpaper = -1;
        };

        device = [
          {
            name = "epic-mouse-v1";
            sensitivity = -0.5;
          }
        ];
        ecosystem = {
          no_update_news = true;
          no_donation_nag = true;
        };
      };
    };
  };
}
