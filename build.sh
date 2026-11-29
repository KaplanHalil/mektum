#!/bin/bash
# Hushbox.app paketini oluşturur. Yalnızca Command Line Tools yeterlidir.
#   ./build.sh            -> build/Hushbox.app
#   ./build.sh --test     -> önce öz-testleri çalıştırır
set -euo pipefail
cd "$(dirname "$0")"

if [[ "${1:-}" == "--test" ]]; then
  swift run -c release HushboxSelfTest
fi

swift build -c release --product Hushbox
BIN="$(swift build -c release --product Hushbox --show-bin-path)/Hushbox"

APP="build/Hushbox.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hushbox"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" && \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"

# Ad-hoc imza (dağıtım için kendi Developer ID'nizle imzalayıp notarize edin).
codesign --force --deep --options runtime --sign - "$APP"
echo "Hazır: $APP"
