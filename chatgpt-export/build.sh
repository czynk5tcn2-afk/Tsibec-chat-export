#!/bin/zsh
# Build ChatGPT Export. Use `./build.sh install` to install to ~/Applications/ChatGPT Export.app
set -e
cd "$(dirname "$0")"
APP="build/ChatGPT Export.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 Sources/main.swift -o "$APP/Contents/MacOS/ChatGPTExport" -framework AppKit
cp Resources/chatgpt_export_core.py "$APP/Contents/Resources/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
VERSION=$(cat VERSION)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>ChatGPT Export</string>
  <key>CFBundleDisplayName</key><string>ChatGPT Export</string>
  <key>CFBundleIdentifier</key><string>com.tsibec.chatgpt-export</string>
  <key>CFBundleExecutable</key><string>ChatGPTExport</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSDocumentsFolderUsageDescription</key><string>Exported conversations are saved to Documents/ChatGPT-Exports by default.</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1
if [ "$1" = "install" ]; then
  pkill -x ChatGPTExport 2>/dev/null && sleep 1 || true
  mkdir -p ~/Applications
  rm -rf ~/Applications/"ChatGPT Export.app"
  cp -R "$APP" ~/Applications/
  open ~/Applications/"ChatGPT Export.app"
  echo "Installed and launched ~/Applications/ChatGPT Export.app (v$VERSION)"
else
  echo "Built $APP (v$VERSION)"
fi
