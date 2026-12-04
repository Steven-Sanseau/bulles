#!/bin/bash
# Package the current Studio build. Set BULLES_NOTARY_PROFILE to staple an Apple ticket.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$root/build/Bulles-Studio-macOS-arm64.dmg"}
identity=${BULLES_DISTRIBUTION_IDENTITY:-"Developer ID Application: Steven Sanseau (7KWPPD859R)"}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/volume"
app="$stage/volume/Bulles Studio.app"
ditto "$root/build/Bulles Studio.app" "$app"
res="$app/Contents/Resources"
helper="$res/Bulles.app"
for key in CFBundleVersion CFBundleShortVersionString LSMinimumSystemVersion; do
    value=$(plutil -extract "$key" raw "$helper/Contents/Info.plist")
    plutil -replace "$key" -string "$value" "$app/Contents/Info.plist"
done

sign() { codesign --force --options runtime --timestamp --sign "$identity" "$@"; }
for engine in ink panel; do
    sign --identifier "app.bulles.$engine" "$helper/Contents/Resources/$engine"
done
sign --entitlements "$root/Resources/Recording.entitlements" "$helper"
sign --identifier app.bulles.studio.engine "$res/engine"
sign --entitlements "$root/Resources/Recording.entitlements" "$app"
codesign --verify --deep --strict "$app"
for recorder_bundle in "$helper" "$app"; do
    codesign --display --xml --entitlements "$stage/entitlements.plist" "$recorder_bundle"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.device.audio-input' "$stage/entitlements.plist")" == true ]]
    rm "$stage/entitlements.plist"
done
for engine in "$res/engine" "$helper/Contents/Resources/ink" "$helper/Contents/Resources/panel"; do
    codesign --verify --strict "$engine"
done
ln -s /Applications "$stage/volume/Applications"
hdiutil create -quiet -volname "Bulles Studio" -srcfolder "$stage/volume" -format UDZO "$stage/Bulles.dmg"
codesign --timestamp --sign "$identity" "$stage/Bulles.dmg"
codesign --verify --strict "$stage/Bulles.dmg"
if [[ -n "${BULLES_NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$stage/Bulles.dmg" --keychain-profile "$BULLES_NOTARY_PROFILE" --wait
    xcrun stapler staple "$stage/Bulles.dmg"
    xcrun stapler validate "$stage/Bulles.dmg"
    spctl --assess --type open --context context:primary-signature "$stage/Bulles.dmg"
fi
mkdir -p "$(dirname "$output")"
mv "$stage/Bulles.dmg" "$output"
echo "$output"
