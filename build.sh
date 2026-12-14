#!/bin/zsh
set -e
cd "$(dirname "$0")"
mkdir -p dist
APP="$PWD/dist/Subtitry.app"
if [[ -e "$APP" ]]; then echo "Remove or move dist/Subtitry.app before rebuilding." >&2; exit 2; fi
echo "→ компилирую"
swiftc -O -o Subtitry main.swift -framework Cocoa -framework AVFoundation -framework ScreenCaptureKit -framework CoreMedia
echo "→ иконка"
swiftc -O -o icongen icon.swift -framework Cocoa
./icongen icon.png
rm -rf S.iconset && mkdir S.iconset
for sz in 16 32 64 128 256 512; do
  sips -z $sz $sz icon.png --out S.iconset/icon_${sz}x${sz}.png >/dev/null
  sips -z $((sz*2)) $((sz*2)) icon.png --out S.iconset/icon_${sz}x${sz}@2x.png >/dev/null
done
iconutil -c icns S.iconset -o Subtitry.icns
echo "→ бандл"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Subtitry "$APP/Contents/MacOS/Subtitry"
cp Subtitry.icns "$APP/Contents/Resources/Subtitry.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Субтитры</string>
  <key>CFBundleDisplayName</key><string>Субтитры</string>
  <key>CFBundleExecutable</key><string>Subtitry</string>
  <key>CFBundleIdentifier</key><string>io.github.sourvillo.subtitry</string>
  <key>CFBundleIconFile</key><string>Subtitry</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Чтобы показывать субтитрами то, что говорят рядом с тобой. Звук не уходит с мака.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
rm -rf S.iconset icongen icon.png Subtitry.icns Subtitry
echo "✓ готово: $APP"
