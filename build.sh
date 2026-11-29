#!/bin/bash
# Mektum.app paketini oluşturur. Yalnızca Command Line Tools yeterlidir.
#   ./build.sh            -> build/Mektum.app
#   ./build.sh --test     -> önce öz-testleri çalıştırır
set -euo pipefail
cd "$(dirname "$0")"

if [[ "${1:-}" == "--test" ]]; then
  swift run -c release MektumSelfTest
fi

swift build -c release --product Mektum
BIN="$(swift build -c release --product Mektum --show-bin-path)/Mektum"

APP="build/Mektum.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Mektum"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" && \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"

# Ad-hoc imza (dağıtım için kendi Developer ID'nizle imzalayıp notarize edin).
codesign --force --deep --options runtime --sign - "$APP"
echo "Hazır: $APP"
