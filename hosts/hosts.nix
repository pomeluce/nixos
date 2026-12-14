[
  { host = "ltb16p"; }
  {
    host = "ltpt14p";
    extraOSModules = [ { nixpkgs.hostPlatform = "x86_64-linux"; } ];
  }
  {
    host = "rackvps";
    extraOSModules = [
      {
        # 安装所有终端 terminfo 条目(如 xterm-ghostty),
        # 避免 SSH 登录时 "unknown terminal type" 错误.
        # 放在 extraOSModules 中确保只对 NixOS 生效, Home Manager 不可见.
        environment.enableAllTerminfo = true;
      }
    ];
  }
]
