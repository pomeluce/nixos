{
  config,
  lib,
  pkgs,
  ...
}:
let
  layoutPath = "${config.xdg.configHome}/niri/output.kdl";
  locale = config.home.sessionVariables;

  initializeLayout = pkgs.writeShellApplication {
    name = "niri-initialize-layout";
    runtimeInputs = [
      pkgs.niri
      pkgs.systemd
    ];
    text = ''
      exec ${lib.getExe pkgs.python3} ${./init_displays.py} ${lib.escapeShellArg layoutPath} "$@"
    '';
  };

  niriDisplaySettings = pkgs.python3Packages.buildPythonApplication {
    pname = "niri-display-settings";
    version = "0.1.0-unstable-2026-09-12";
    pyproject = true;

    src = pkgs.fetchFromGitHub {
      owner = "SHORiN-KiWATA";
      repo = "niri-display-settings";
      rev = "5f76b3f39b6a2dcf93e8ab41bd734dd7b44dd366";
      hash = "sha256-KbVqBSP1r3pKpBRivXDjMHo0+4dqE7b7zkbpOPMWPqU=";
    };

    build-system = [ pkgs.python3Packages.setuptools ];

    nativeBuildInputs = [
      pkgs.gobject-introspection
      pkgs.wrapGAppsHook4
    ];

    buildInputs = [
      pkgs.gsettings-desktop-schemas
      pkgs.gtk4
      pkgs.libadwaita
      pkgs.pango
    ];

    dependencies = [ pkgs.python3Packages.pygobject3 ];

    dontWrapGApps = true;

    postPatch = ''
      ${lib.getExe pkgs.python3} - <<'EOF'
      from pathlib import Path

      def replace_once(path: Path, old: str, new: str) -> None:
          text = path.read_text()
          assert text.count(old) == 1, f"expected 1 occurrence in {path}: {old!r}"
          path.write_text(text.replace(old, new, 1))

      kdl = Path("niri_display_settings/kdl_edit.py")
      replace_once(
          kdl,
          "    seen = _seen if _seen is not None else set()\n"
          "    config = config.resolve()\n"
          "    if config in seen or not config.is_file():\n"
          "        return []\n"
          "    seen.add(config)",
          "    seen = _seen if _seen is not None else set()\n"
          "    config = Path(os.path.abspath(config))\n"
          "    real = config.resolve()\n"
          "    if real in seen or not config.is_file():\n"
          "        return []\n"
          "    seen.add(real)",
      )
      replace_once(
          kdl,
          "    main = (config or default_config_path()).resolve()\n"
          "    files = resolve_includes(main) or [main]",
          "    main = Path(os.path.abspath(config or default_config_path()))\n"
          "    files = resolve_includes(main) or [main]",
      )
      replace_once(
          kdl,
          "    if extra_file is not None:\n"
          "        ef = extra_file.resolve()\n"
          "        info.extra_file = ef\n"
          "        info.extra_included = ef in files",
          "    if extra_file is not None:\n"
          "        ef = Path(os.path.abspath(extra_file))\n"
          "        info.extra_file = ef\n"
          "        info.extra_included = ef.resolve() in {f.resolve() for f in files}",
      )
      replace_once(
          kdl,
          'def new_block_text(identifier: str, s: OutputSettings) -> str:\n'
          '    lines = [f\'output "{identifier}" {{\']',
          'def new_block_text(identifier: str, s: OutputSettings) -> str:\n'
          '    escaped = identifier.replace(chr(92), chr(92) * 2).replace(chr(34), chr(92) + chr(34))\n'
          '    lines = [f\'output "{escaped}" {{\']',
      )
      replace_once(
          kdl,
          "def apply_settings(info: ConfigInfo, desired: dict[str, OutputSettings],\n"
          "                   aliases: dict[str, list[str]]) -> dict[Path, str]:",
          "def apply_settings(info: ConfigInfo, desired: dict[str, OutputSettings],\n"
          "                   aliases: dict[str, list[str]],\n"
          "                   preferred_ids: dict[str, str] | None = None) -> dict[Path, str]:",
      )
      replace_once(
          kdl,
          '        for connector, s in missing:\n'
          '            if text and not text.endswith("\\n"):\n'
          '                text += "\\n"\n'
          '            text += new_block_text(connector, s) + "\\n"',
          '        for connector, s in missing:\n'
          '            if text and not text.endswith("\\n"):\n'
          '                text += "\\n"\n'
          '            identifier = (preferred_ids or {}).get(connector, connector)\n'
          '            text += new_block_text(identifier, s) + "\\n"',
      )

      window = Path("niri_display_settings/window.py")
      replace_once(
          window,
          "    def _persist(self) -> None:\n"
          "        info = self.info\n"
          "        aliases = {name: o.aliases() for name, o in self.outputs.items()}\n"
          "        changed = kdl_edit.apply_settings(info, self._desired_settings(), aliases)",
          "    def _persist(self) -> None:\n"
          "        info = self.info\n"
          "        aliases = {name: o.aliases() for name, o in self.outputs.items()}\n"
          "        descs = [\n"
          "            o.mms_identifier\n"
          '            if o.make and o.model and o.serial and o.make != "Unknown" and o.model != "Unknown"\n'
          "            else name\n"
          "            for name, o in self.outputs.items()\n"
          "        ]\n"
          "        counts = {d: descs.count(d) for d in descs}\n"
          "        preferred_ids = {\n"
          "            name: (desc if counts[desc] == 1 else name)\n"
          "            for (name, _o), desc in zip(self.outputs.items(), descs)\n"
          "        }\n"
          "        changed = kdl_edit.apply_settings(\n"
          "            info, self._desired_settings(), aliases, preferred_ids=preferred_ids\n"
          "        )",
      )
      EOF
    '';

    postInstall = ''
      install -Dm444 io.github.shorin_kiwata.NiriDisplaySettings.desktop -t "$out/share/applications"
      install -Dm444 icons/niri-display-settings.png -t "$out/share/icons/hicolor/512x512/apps"
      install -Dm444 pics/icon-128.png "$out/share/icons/hicolor/128x128/apps/niri-display-settings.png"
    '';

    preFixup = ''
      makeWrapperArgs+=(
        "''${gappsWrapperArgs[@]}"
        --prefix PATH : ${lib.makeBinPath [ pkgs.niri ]}
        --set-default LANG ${lib.escapeShellArg locale.LANG}
        --set-default LANGUAGE ${lib.escapeShellArg locale.LANGUAGE}
        --set-default LC_ALL ${lib.escapeShellArg locale.LC_ALL}
        --set-default LC_MESSAGES ${lib.escapeShellArg locale.LC_ALL}
      )
    '';

    checkPhase = ''
      runHook preCheck
      python - <<'EOF'
      import inspect
      import sys
      import tempfile
      from pathlib import Path

      sys.path.insert(0, str(Path("tests").resolve()))
      import test_kdl_edit
      import test_layout

      passed = 0
      for mod in (test_kdl_edit, test_layout):
          for name, fn in sorted(vars(mod).items()):
              if not name.startswith("test_") or not callable(fn):
                  continue
              if "tmp_path" in inspect.signature(fn).parameters:
                  with tempfile.TemporaryDirectory() as d:
                      fn(tmp_path=Path(d))
              else:
                  fn()
              passed += 1
      assert passed > 0, "no upstream headless tests ran"
      print(f"{passed} upstream headless tests passed")

      from niri_display_settings import kdl_edit

      with tempfile.TemporaryDirectory() as tmp:
          root = Path(tmp)
          store_dir = root / "store"
          cfg_dir = root / "cfg"
          store_dir.mkdir()
          cfg_dir.mkdir()

          real_cfg = store_dir / "config.kdl"
          real_cfg.write_text('include optional=true "./output.kdl"\n')
          link_cfg = cfg_dir / "config.kdl"
          link_cfg.symlink_to(real_cfg)

          out_file = cfg_dir / "output.kdl"
          out_file.write_text("")

          info = kdl_edit.load_config(link_cfg)
          assert info.target_file() == out_file, info.target_file()
          assert kdl_edit.is_included(info, out_file)

          changed = kdl_edit.apply_settings(
              info,
              {"DP-1": kdl_edit.OutputSettings(scale=1.5)},
              {"DP-1": ["DP-1", 'Maker "Pro" 123']},
              preferred_ids={"DP-1": 'Maker "Pro" 123'},
          )
          assert out_file in changed, changed
          assert 'output "Maker \\"Pro\\" 123" {' in changed[out_file]
      EOF
      runHook postCheck
    '';

    meta = {
      homepage = "https://github.com/SHORiN-KiWATA/niri-display-settings";
      description = "GTK4/libadwaita GUI to configure monitors for the niri compositor";
      license = lib.licenses.mit;
      platforms = lib.platforms.linux;
      mainProgram = "niri-display-settings";
    };
  };
in
lib.mkIf (config.mo.desktop.enable && config.mo.desktop.wm.niri) {
  home.packages = [ niriDisplaySettings ];

  # Capture the old output settings before linking config.kdl triggers a reload.
  home.activation.initializeNiriLayout =
    lib.hm.dag.entryBetween
      [ "linkGeneration" ]
      [
        "writeBoundary"
      ]
      ''
        run ${lib.getExe initializeLayout} --ensure
      '';

  home.activation.stopLegacyKanshi = lib.hm.dag.entryAfter [ "reloadSystemd" ] ''
    if XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/${toString config.mo.uid}}" \
      ${lib.getExe' pkgs.systemd "systemctl"} --user --quiet is-active kanshi.service; then
      run ${pkgs.coreutils}/bin/env XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/${toString config.mo.uid}}" \
        ${lib.getExe' pkgs.systemd "systemctl"} --user stop kanshi.service
    fi
  '';
}
