{
  config,
  lib,
  pkgs,
  ...
}:
let
  # The launcher initializes preferences before Chromium's first-run UI can reset them.
  browser = pkgs.chromium.override { commandLineArgs = "--enable-wayland-ime --no-first-run"; };
  preferences = removeAttrs config.programs.chromium.initialPrefs [ "distribution" ];
  defaults = pkgs.writeText "chromium-profile-defaults.json" (builtins.toJSON preferences);
  googleItem = config.mo.programs.chromium.googleCredentialsItem;
  injectGoogleSecrets = config.mo.programs.bitwarden.enable && googleItem != null;
  secrunPkg = config.mo.programs.bitwarden.secrunPackage;
  launcher = pkgs.writeShellApplication {
    name = "chromium";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.python3
      pkgs.zenity
    ];
    text = ''
      python3 ${./profile.py} ${defaults} "$@"

      ${lib.optionalString injectGoogleSecrets ''
                skip_secrets="''${CHROMIUM_SKIP_GOOGLE_SECRETS:-0}"
                user_data_dir="''${XDG_CONFIG_HOME:-$HOME/.config}/chromium"
                expect_dir=0

                for arg in "$@"; do
                  if ((expect_dir == 1)); then
                    user_data_dir="$arg"
                    expect_dir=0
                    continue
                  fi
                  case "$arg" in
                    --version|--product-version|--help)
                      skip_secrets=1
                      ;;
                    --user-data-dir)
                      expect_dir=1
                      ;;
                    --user-data-dir=*)
                      user_data_dir="''${arg#--user-data-dir=}"
                      ;;
                  esac
                done

                is_running=0
        lock_path="$user_data_dir/SingletonLock"
        if [[ -L "$lock_path" ]]; then
          lock_target="$(readlink "$lock_path" || true)"
          lock_pid="''${lock_target##*-}"
          if [[ "$lock_pid" =~ ^[0-9]+$ ]] && kill -0 "$lock_pid" 2>/dev/null; then
            is_running=1
          fi
        elif [[ -e "$lock_path" ]]; then
          is_running=1
        fi

        if [[ "$skip_secrets" != "1" ]] && ((is_running == 0)); then
                  start_ts="$(date +%s)"
                  set +e
                  ${lib.getExe secrunPkg} --no-dump \
                    -e ${lib.escapeShellArg "GOOGLE_API_KEY=rbw://${googleItem}/GOOGLE_API_KEY"} \
                    -e ${lib.escapeShellArg "GOOGLE_DEFAULT_CLIENT_ID=rbw://${googleItem}/GOOGLE_DEFAULT_CLIENT_ID"} \
                    -e ${lib.escapeShellArg "GOOGLE_DEFAULT_CLIENT_SECRET=rbw://${googleItem}/GOOGLE_DEFAULT_CLIENT_SECRET"} \
                    -- ${lib.getExe browser} "$@"
                  rc=$?
                  set -e
                  if ((rc != 0)); then
                    elapsed=$(( $(date +%s) - start_ts ))
                    if [[ ! -t 2 ]] && ((elapsed < 15)) && [[ -n "''${WAYLAND_DISPLAY:-}''${DISPLAY:-}" ]]; then
                      zenity --error --no-markup \
                        --title="Chromium Google Credentials" \
                        --text="Failed to load Bitwarden item '${googleItem}' via secrun (exit $rc).

        Run in terminal to inspect stderr, or launch without Google sync keys:
        CHROMIUM_SKIP_GOOGLE_SECRETS=1 chromium" \
                        </dev/null >/dev/null 2>&1 || true
                    fi
                    exit "$rc"
                  fi
                  exit 0
                fi
      ''}

      exec ${lib.getExe browser} "$@"
    '';
  };
in
{
  config = lib.mkIf (config.mo.desktop.enable && config.mo.programs.chromium.enable) {
    environment.systemPackages = [
      (pkgs.symlinkJoin {
        name = "chromium-managed-${browser.version}";
        paths = [ browser ];
        postBuild = ''
          rm "$out/bin/chromium"
          ln -s ${lib.getExe launcher} "$out/bin/chromium"
        '';
      })
    ];

    programs.chromium = {
      enable = true;
      extensions = lib.optional config.mo.programs.bitwarden.enable "nngceckbapebfimnlniiiahkandclblb";
      extraOpts = {
        # Runs after all browser windows close, provided Chromium exits cleanly.
        ClearBrowsingDataOnExitList = [
          "browsing_history"
          "download_history"
          "cached_images_and_files"
          "autofill"
          "site_settings"
        ];
        AllowDeletingBrowserHistory = true;
        BackgroundModeEnabled = false;
        RestoreOnStartup = 5; # Open a new tab instead of restoring the last session.
        DefaultBrowserSettingEnabled = false;
        PromotionsEnabled = false;
        BrowserSignin = 1;
        SyncDisabled = false;
        SearchSuggestEnabled = false;
        UrlKeyedAnonymizedDataCollectionEnabled = false;
        MetricsReportingEnabled = false;
        AutofillAddressEnabled = false;
        AutofillCreditCardEnabled = false;
        PasswordManagerEnabled = false;
        # Disabling password saving alone still permits filling saved passwords.
        PasswordManagerBlocklist = [ "*" ];

        # GenAiDefaultSettings is cloud-only; local policies must disable each feature.
        AIModeSettings = 1;
        ThirdPartyAiChatSettings = 1;
        ChromeSuggestionsSettings = 1;
        SearchContentSharingSettings = 1;
        SmartTabSharingSettings = 1;
        GeminiActOnWebSettings = 1;
        GeminiSparkSettings = 1;
        GenAILocalFoundationalModelSettings = 1;
        AutofillGenAiSettings = 2;
        AutomatedPasswordChangeSettings = 2;
        CreateThemesSettings = 2;
        DevToolsGenAiSettings = 2;
        HelpMeWriteSettings = 2;
        HistorySearchSettings = 2;
        TabCompareSettings = 2;
        TryOnYouSettings = 2;
        VoiceTypingSettings = 2;
      };
      # The launcher also merges these preferences into existing, closed profiles.
      initialPrefs = {
        browser = {
          custom_chrome_frame = false;
          show_home_button = true;
        };
        bookmark_bar.show_tab_groups = false;
        tab_search.pinned_to_tabstrip = false;
        in_product_help.ntp_promos.disabled = true;
        toolbar.pinned_actions = [
          "kActionShowDownloads"
          "kActionClearBrowsingData"
        ];
        vertical_tabs = {
          enabled = true;
          collapsed_state = true;
        };
        profile = {
          name = config.mo.username;
          using_default_name = false;
        };
        credentials_enable_autosignin = false;
        distribution = {
          skip_first_run_ui = true;
          import_history = false;
          import_search_engine = false;
          import_bookmarks = false;
          import_saved_passwords = false;
        };
      };
    };
  };
}
