{ lib, pkgs, ... }:
{
  environment.variables = {
    EDITOR = "nvim";
    VISUAL = "nvim";

    PYTHON = lib.getExe pkgs.python3;
  };
}
