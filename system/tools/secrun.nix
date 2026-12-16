{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  libnodump = pkgs.runCommand "libnodump" { nativeBuildInputs = [ pkgs.stdenv.cc ]; } ''
    mkdir -p "$out/lib"
    cat > nodump.c <<'EOF'
    #include <sys/prctl.h>
    __attribute__((constructor)) static void secrun_nodump_init(void) {
      prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
    }
    EOF
    "$CC" -shared -fPIC -O2 -Wall -Wextra -Werror nodump.c -o "$out/lib/libnodump.so"
  '';

  secrun = pkgs.mkShellTool {
    name = "secrun";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.python3
      pkgs.rbw
    ];
    text = ''
      export SECRUN_NODUMP_LIB="${libnodump}/lib/libnodump.so"
      exec python3 ${./secrun.py} "$@"
    '';
    bashCompletion = ''
      _secrun() {
        local cur="''${COMP_WORDS[COMP_CWORD]}"
        local prev="''${COMP_WORDS[COMP_CWORD-1]:-}"
        local i skip_next=0 seen_cmd=0

        COMPREPLY=()

        for ((i = 1; i < COMP_CWORD; i++)); do
          if ((skip_next == 1)); then
            skip_next=0
            continue
          fi
          case "''${COMP_WORDS[i]}" in
            --)
              seen_cmd=1
              break
              ;;
            -f|--env-file|-e|--env|--folder)
              skip_next=1
              ;;
            --no-dump|--keep-unlocked|--sync|-h|--help|--env-file=*|--env=*|--folder=*)
              ;;
            -*)
              ;;
            *)
              seen_cmd=1
              break
              ;;
          esac
        done

        if ((seen_cmd == 1)); then
          return 0
        fi

        case "$prev" in
          -f|--env-file)
            mapfile -t COMPREPLY < <(compgen -f -- "$cur")
            return 0
            ;;
          -e|--env|--folder)
            return 0
            ;;
        esac

        if [[ "$cur" == -* ]]; then
          mapfile -t COMPREPLY < <(compgen -W "-f --env-file -e --env --folder --no-dump --keep-unlocked --sync -h --help" -- "$cur")
        else
          mapfile -t COMPREPLY < <(compgen -c -- "$cur")
        fi
      }

      complete -o bashdefault -o default -F _secrun secrun
    '';
    zshCompletion = ''
      #compdef secrun

      _secrun() {
        _arguments -S \
          '*-f[Load KEY=VALUE pairs from env file]:env file:_files' \
          '*--env-file[Load KEY=VALUE pairs from env file]:env file:_files' \
          '*-e[Set KEY=VALUE or rbw:// reference]:assignment:' \
          '*--env[Set KEY=VALUE or rbw:// reference]:assignment:' \
          '--folder[Default Bitwarden folder for rbw:// lookups]:folder:' \
          '--no-dump[Preload libnodump.so (PR_SET_DUMPABLE=0)]' \
          '--keep-unlocked[Keep rbw unlocked after resolving secrets]' \
          '--sync[Run rbw sync before resolving secrets]' \
          '(- *)'{-h,--help}'[Show help message]' \
          '1:command:_command_names -e' \
          '*::command arg:_normal'
      }

      _secrun "$@"
    '';
  };
in
{
  options.mo.programs.bitwarden.secrunPackage = lib.mkOption {
    type = lib.types.package;
    internal = true;
    readOnly = true;
    default = secrun;
    description = "Internal secrun package reference for NixOS modules.";
  };

  config = lib.mkIf mo.programs.bitwarden.enable {
    environment.systemPackages = [ secrun ];
  };
}
