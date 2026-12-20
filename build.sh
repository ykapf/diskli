#!/bin/zsh
# Builds "Diskli.app" and installs it into ~/Applications
set -e
cd "$(dirname "$0")"
APP="build/Diskli.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/Diskli"

[ -f build/AppIcon.icns ] || swift icon/make_icon.swift build
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Diskli</string>
  <key>CFBundleDisplayName</key><string>Diskli</string>
  <key>CFBundleIdentifier</key><string>com.diskli.app</string>
  <key>CFBundleExecutable</key><string>Diskli</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSDesktopFolderUsageDescription</key><string>Diskli measures how much space your Desktop uses.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>Diskli measures how much space your Documents use.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Diskli measures how much space your Downloads use.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>Diskli measures how much space is used on this drive.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>Diskli measures how much space is used on this drive.</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Sign with the Apple Development certificate if there is one, so macOS remembers
# permissions (Full Disk Access etc.) across rebuilds. Falls back to ad-hoc signing.
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')
if [ -n "$IDENTITY" ]; then
  codesign --force --options runtime --sign "$IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
mkdir -p ~/Applications
pkill -x Diskli 2>/dev/null || true
rm -rf ~/Applications/"Diskli.app"
ditto "$APP" ~/Applications/"Diskli.app"
echo "Installed to ~/Applications/Diskli.app"
