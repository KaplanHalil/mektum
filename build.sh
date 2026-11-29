#!/bin/bash
# GizliKasa.app paketini oluşturur. Yalnızca Command Line Tools yeterlidir.
#   ./build.sh            -> build/GizliKasa.app
#   ./build.sh --test     -> önce öz-testleri çalıştırır
set -euo pipefail
cd "$(dirname "$0")"

if [[ "${1:-}" == "--test" ]]; then
  swift run -c release GizliKasaSelfTest
fi

swift build -c release --product GizliKasa
BIN="$(swift build -c release --product GizliKasa --show-bin-path)/GizliKasa"

APP="build/GizliKasa.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/GizliKasa"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" && \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"

# Ad-hoc imza (dağıtım için kendi Developer ID'nizle imzalayıp notarize edin).
codesign --force --deep --options runtime --sign - "$APP"
echo "Hazır: $APP"
