{
  lib,
  pkgs,
  ...
}:
let
  nvimBin = lib.getExe pkgs.neovim;
  sopsBin = lib.getExe pkgs.sops;
in
{
  config.environment.systemPackages = [
    (pkgs.mkShellTool {
      name = "sopsctl";
      runtimeInputs = [
        pkgs.neovim
        pkgs.sops
      ];
      text = ''
        exec /run/wrappers/bin/sudo \
          SOPS_AGE_KEY_FILE=/etc/ssh/age/keys.txt \
          EDITOR=${nvimBin} \
          VISUAL=${nvimBin} \
          ${sopsBin} "$@"
      '';
      bashCompletion = ''
        _sopsctl() {
          local cur="''${COMP_WORDS[COMP_CWORD]}"
          local prev="''${COMP_WORDS[COMP_CWORD-1]:-}"
          local -a args=()
          local opts="" arg
          local has_action_flag=0 has_positional=0 skip_next=0

          COMPREPLY=()

          if ((COMP_CWORD > 1)); then
            args=("''${COMP_WORDS[@]:1:$((COMP_CWORD - 1))}")
          fi

          case "$prev" in
            --config|--output|--filename-override|--value-file)
              return 0
              ;;
          esac

          if [[ "$cur" == -* ]]; then
            opts="$(${sopsBin} "''${args[@]}" "$cur" --generate-bash-completion 2>/dev/null || true)"
            if [[ -n "$opts" ]]; then
              mapfile -t COMPREPLY < <(compgen -W "$opts" -- "$cur")
            fi
            return 0
          fi

          for arg in "''${args[@]}"; do
            if ((skip_next == 1)); then
              skip_next=0
              continue
            fi
            case "$arg" in
              -d|--decrypt|-e|--encrypt|-r|--rotate)
                has_action_flag=1
                ;;
              -i|--in-place|--verbose|--ignore-mac|--mac-only-encrypted|--enable-local-keyservice|--disable-version-check|--check-for-updates|-s|--show-master-keys|-h|--help|-v|--version)
                ;;
              -*=*)
                ;;
              -*)
                skip_next=1
                ;;
              *)
                has_positional=1
                ;;
            esac
          done

          if ((has_action_flag == 1)); then
            return 0
          fi

          opts="$(${sopsBin} "''${args[@]}" "" --generate-bash-completion 2>/dev/null || true)"
          if [[ -n "$opts" ]]; then
            if ((has_positional == 1)) && [[ $'\n'"$opts"$'\n' == *$'\n'edit$'\n'* ]]; then
              return 0
            fi
            mapfile -t COMPREPLY < <(compgen -W "$opts" -- "$cur")
          fi
        }

        complete -o bashdefault -o default -o plusdirs -F _sopsctl sopsctl
      '';
      zshCompletion = ''
        #compdef sopsctl

        _sopsctl() {
          local cur="''${words[CURRENT]}"
          local prev="''${words[CURRENT-1]:-}"
          local -a args=() opts=()
          local arg
          local has_action_flag=0 has_positional=0 skip_next=0

          if (( CURRENT > 2 )); then
            args=("''${(@)words[2,CURRENT-1]}")
          fi

          case "$prev" in
            --config|--output|--filename-override|--value-file)
              _files
              return
              ;;
          esac

          if [[ "$cur" == -* ]]; then
            opts=("''${(@f)$(_CLI_ZSH_AUTOCOMPLETE_HACK=1 ${sopsBin} "''${args[@]}" "$cur" --generate-bash-completion 2>/dev/null)}")
            opts=("''${(@)opts:#}")
            if (( ''${#opts} > 0 )); then
              _describe -t options 'sops option' opts
            fi
            return
          fi

          for arg in "''${args[@]}"; do
            if (( skip_next == 1 )); then
              skip_next=0
              continue
            fi
            case "$arg" in
              -d|--decrypt|-e|--encrypt|-r|--rotate)
                has_action_flag=1
                ;;
              -i|--in-place|--verbose|--ignore-mac|--mac-only-encrypted|--enable-local-keyservice|--disable-version-check|--check-for-updates|-s|--show-master-keys|-h|--help|-v|--version)
                ;;
              -*=*)
                ;;
              -*)
                skip_next=1
                ;;
              *)
                has_positional=1
                ;;
            esac
          done

          if (( has_action_flag == 1 )); then
            _files
            return
          fi

          opts=("''${(@f)$(_CLI_ZSH_AUTOCOMPLETE_HACK=1 ${sopsBin} "''${args[@]}" "" --generate-bash-completion 2>/dev/null)}")
          opts=("''${(@)opts:#}")

          if (( ''${#opts} > 0 )); then
            if (( ''${opts[(I)edit:*]} > 0 )); then
              if (( has_positional == 1 )); then
                _message 'no more arguments'
                return 0
              fi
              local ret=1
              _describe -t commands 'sops command' opts && ret=0
              _files && ret=0
              return ret
            fi
            _describe -t commands 'sops command' opts
          else
            _files
          fi
        }

        _sopsctl "$@"
      '';
    })
  ];
}
