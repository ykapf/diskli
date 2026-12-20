#!/bin/zsh
# Builds "Disk Map.app" and installs it into ~/Applications
set -e
cd "$(dirname "$0")"
APP="build/Disk Map.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/DiskMap"

[ -f build/AppIcon.icns ] || swift icon/make_icon.swift build
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Disk Map</string>
  <key>CFBundleDisplayName</key><string>Disk Map</string>
  <key>CFBundleIdentifier</key><string>local.diskmap</string>
  <key>CFBundleExecutable</key><string>DiskMap</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSDesktopFolderUsageDescription</key><string>Disk Map measures how much space your Desktop uses.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>Disk Map measures how much space your Documents use.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Disk Map measures how much space your Downloads use.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>Disk Map measures how much space is used on this drive.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>Disk Map measures how much space is used on this drive.</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
mkdir -p ~/Applications
pkill -x DiskMap 2>/dev/null || true
rm -rf ~/Applications/"Disk Map.app"
ditto "$APP" ~/Applications/"Disk Map.app"
echo "Installed to ~/Applications/Disk Map.app"
