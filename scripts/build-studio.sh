#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
kit=${ROC_UI:-"$root/../roc/roc-ui"}
studio="$root/build/Bulles Studio.app"
ROC_UI_MATERIAL=sidebar "$kit/build-app" "$root/Studio/Main.roc" "$studio" app.bulles.Studio
"$root/scripts/build-app.sh"
# Replace the generic window host with the recorder linked against RocDesktop.
rm -rf "$studio/Contents/Resources/Bulles.app"
mkdir -p "$studio/Contents/Helpers"
cp "$(cd "$root" && swift build -c release --show-bin-path)/SessionIndex" "$studio/Contents/Helpers/"
cp "$root/build/Bulles.app/Contents/MacOS/Bulles" "$studio/Contents/MacOS/Window"
ditto "$root/build/Bulles.app/Contents/Resources" "$studio/Contents/Resources"
for key in CFBundleVersion CFBundleShortVersionString LSMinimumSystemVersion; do
    plutil -replace "$key" -string "$(plutil -extract "$key" raw "$root/Resources/Info.plist")" "$studio/Contents/Info.plist"
done
plutil -insert CFBundleURLTypes -json "$(plutil -extract CFBundleURLTypes json -o - "$root/Resources/Info.plist")" "$studio/Contents/Info.plist"
cp "$root/Resources/Interface.tsv" "$studio/Contents/Resources/"
ditto "$root/Resources/Fonts" "$studio/Contents/Resources/Fonts"
plutil -insert RocTextFont -string Fonts/Geist.ttf "$studio/Contents/Info.plist"
plutil -insert RocInterfacePreferences -string app.bulles.interface "$studio/Contents/Info.plist"
cp "$root/Resources/BullesWordmark.png" "$root/Resources/SettingsGear.png" "$root/Resources/StudioArtwork.jpg" "$root/Resources/AppIcon.icns" "$studio/Contents/Resources/"
plutil -insert RocIntegratedTitlebar -bool YES "$studio/Contents/Info.plist"
plutil -insert RocSettingsShortcut -bool YES "$studio/Contents/Info.plist"
plutil -insert RocExternalRefresh -bool YES "$studio/Contents/Info.plist"
plutil -insert CFBundleIconFile -string AppIcon "$studio/Contents/Info.plist"
# Studio itself now records the microphone.
usage=$(plutil -extract NSMicrophoneUsageDescription raw "$root/Resources/Info.plist")
plutil -insert NSMicrophoneUsageDescription -string "$usage" "$studio/Contents/Info.plist"
identity=${BULLES_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
codesign --force --sign "${identity:--}" "$studio"
codesign --verify --deep --strict "$studio"
