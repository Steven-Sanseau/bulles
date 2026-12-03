#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
kit=${ROC_UI:-"$root/../roc/roc-ui"}
studio="$root/build/Bulles Studio.app"
ROC_UI_MATERIAL=sidebar "$kit/build-app" "$root/Studio/Main.roc" "$studio" app.bulles.Studio
"$root/scripts/build-app.sh"
ditto "$root/build/Bulles.app" "$studio/Contents/Resources/Bulles.app"
cp "$root/Resources/AppIcon.icns" "$studio/Contents/Resources/"
plutil -insert CFBundleIconFile -string AppIcon "$studio/Contents/Info.plist"
codesign --force --sign - "$studio"
