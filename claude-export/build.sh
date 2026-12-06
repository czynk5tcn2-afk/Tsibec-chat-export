#!/bin/zsh
# Build Claude Export. Use `./build.sh install` to install to ~/Applications/Claude Export.app
set -e
cd "$(dirname "$0")"
APP="build/Claude Export.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 Sources/main.swift Sources/ChatReader.swift -o "$APP/Contents/MacOS/ClaudeExport" -framework AppKit
cp Resources/claude_export_core.py "$APP/Contents/Resources/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
VERSION=$(cat VERSION)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Claude Export</string>
  <key>CFBundleDisplayName</key><string>Claude Export</string>
  <key>CFBundleIdentifier</key><string>com.tsibec.claude-export</string>
  <key>CFBundleExecutable</key><string>ClaudeExport</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSDocumentsFolderUsageDescription</key><string>Exported conversations are saved to Documents/Claude-Exports by default.</string>
</dict></plist>
PLIST
# Optionally sign with CODESIGN_IDENTITY to preserve macOS Accessibility permissions across rebuilds; defaults to ad-hoc.
SIGN_ID="${CODESIGN_IDENTITY:--}"
codesign --force --sign "$SIGN_ID" "$APP" >/dev/null 2>&1
if [ "$1" = "install" ]; then
  pkill -x ClaudeExport 2>/dev/null && sleep 1 || true
  mkdir -p ~/Applications
  rm -rf ~/Applications/"Claude Export.app"
  cp -R "$APP" ~/Applications/
  open ~/Applications/"Claude Export.app"
  echo "Installed and launched ~/Applications/Claude Export.app (v$VERSION)"
else
  echo "Built $APP (v$VERSION)"
fi
