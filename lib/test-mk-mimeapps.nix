{
  lib,
  pkgs,
  mkMimeapps,
}:
let
  # Single MIME-capable desktop (plus an auxiliary desktop without MimeType,
  # CRLF endings, spaces around '=', and a [Desktop Action] section to ignore).
  pkgAuto = pkgs.runCommand "test-app-auto" { } ''
    mkdir -p "$out/share/applications"
    printf '[Desktop Entry]\r\nType=Application\r\nName=Auto\r\nMimeType = image/png ; image/jpeg ;\r\n[Desktop Action Edit]\r\nMimeType=image/gif;\r\n' \
      > "$out/share/applications/org.example.Auto.desktop"
    printf '[Desktop Entry]\nType=Application\nName=Auto Settings\n' \
      > "$out/share/applications/org.example.AutoSettings.desktop"
    ln -s /nonexistent/broken.desktop "$out/share/applications/broken.desktop"
  '';

  # Multi-output package whose default output ("bin") lacks share/applications,
  # while "out" ships the desktop entry in a subdirectory.
  pkgMultiOut =
    pkgs.runCommand "test-app-multiout"
      {
        outputs = [
          "bin"
          "out"
        ];
      }
      ''
        mkdir -p "$bin/bin" "$out/share/applications/sub"
        touch "$bin/bin/demo"
        cat > "$out/share/applications/sub/viewer.desktop" <<'EOF'
        [Desktop Entry]
        Type=Application
        Name=Sub Viewer
        MimeType=image/jpeg;image/webp;
        EOF
        cat > "$out/share/applications/other.desktop" <<'EOF'
        [Desktop Entry]
        Type=Application
        Name=Other
        MimeType=image/bmp;
        EOF
      '';

  generated = mkMimeapps [
    pkgAuto
    {
      package = pkgMultiOut;
      desktop = "sub/viewer.desktop";
    }
    pkgAuto
  ];

  expected = pkgs.writeText "expected-mimeapps.list" ''
    [Default Applications]
    image/jpeg=org.example.Auto.desktop;sub-viewer.desktop
    image/png=org.example.Auto.desktop
    image/webp=sub-viewer.desktop
  '';
in
assert lib.isDerivation generated;
pkgs.runCommand "mk-mimeapps-check" { } ''
  diff -u ${expected} ${generated}
  touch "$out"
''
