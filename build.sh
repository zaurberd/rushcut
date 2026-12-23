#!/bin/sh
# Builds Rushcut.app into ~/Applications (or the folder given as $1).
set -e
cd "$(dirname "$0")"
DEST="${1:-$HOME/Applications}"
APP="$DEST/Rushcut.app"
swift build -c release
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
rm -f "$APP/Contents/MacOS/Rushcut"   # a running copy keeps its old file
cp .build/release/Rushcut "$APP/Contents/MacOS/Rushcut"
if [ ! -f .build/AppIcon.icns ]; then
  set=.build/AppIcon.iconset; mkdir -p "$set"
  swift tools/icon.swift .build/icon.png
  for s in 16 32 128 256 512; do
    sips -z $s $s .build/icon.png --out "$set/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) .build/icon.png --out "$set/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$set" -o .build/AppIcon.icns
fi
cp .build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Rushcut</string>
  <key>CFBundleDisplayName</key><string>Rushcut</string>
  <key>CFBundleIdentifier</key><string>io.github.zaurberd.rushcut</string>
  <key>CFBundleExecutable</key><string>Rushcut</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSRemovableVolumesUsageDescription</key><string>Чтобы открывать записи с внешнего диска.</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Video</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>public.movie</string><string>public.mpeg-4</string><string>com.apple.quicktime-movie</string><string>org.matroska.mkv</string></array>
  </dict></array>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "$APP"
