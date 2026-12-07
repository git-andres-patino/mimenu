#!/bin/bash
# Compila y empaqueta MiMenu.app. Uso: ./build.sh  (luego: open MiMenu.app)
set -euo pipefail
cd "$(dirname "$0")"

# ./build.sh test: debug build + self-test (exit code 1 if any check fails)
if [ "${1:-}" = test ]; then
    swift build
    exec .build/debug/MiMenu --selftest
fi

swift build -c release

APP=MiMenu.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/MiMenu "$APP/Contents/MacOS/"
cp AppIcon.icns "$APP/Contents/Resources/" # regenerar con: swift icon.swift
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>MiMenu</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>local.mimenu</string>
  <key>CFBundleName</key><string>MiMenu</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# Ad-hoc signature: each rebuild changes it, so macOS may ask for Accessibility again.
codesign --force --sign - "$APP"
echo "Listo: $(pwd)/$APP"
