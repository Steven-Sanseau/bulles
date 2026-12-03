#!/bin/bash
# Builds build/Bulles.app and signs it. With --install, moves it to /Applications and starts it.
# The icon comes from Resources/AppIcon.icns; scripts/make-icon.swift draws its source image.
# A stable signing identity keeps the macOS permissions (Accessibility, screen, microphone)
# from one build to the next; an ad-hoc signature would lose them at each rebuild.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

swift build -c release
binary="$(swift build -c release --show-bin-path)/Bulles"

app="$root/build/Bulles.app"
/bin/rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/bin/cp -f "$root/Resources/ObscuredValue.png" "$root/Resources/Interface.tsv" "$app/Contents/Resources/"
/bin/cp -f "$root/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
/bin/cp -f "$binary" "$app/Contents/MacOS/Bulles"
/bin/cp -f "$root/Resources/Info.plist" "$app/Contents/Info.plist"

"$root/scripts/build-surfaces.sh" "$app/Contents/Resources"
ditto "$root/Resources/Fonts" "$app/Contents/Resources/Fonts"
plutil -insert RocTextFont -string Fonts/Geist.ttf "$app/Contents/Info.plist"
plutil -insert RocWindowMaterial -string sidebar "$app/Contents/Info.plist"
plutil -insert RocInterfacePreferences -string app.bulles.interface "$app/Contents/Info.plist"
identity="${BULLES_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
codesign --force --sign "${identity:--}" --identifier app.bulles.Bulles "$app"
echo "built $app"

if [ "${1:-}" = "--install" ]; then
    installed="/Applications/Bulles.app"
    pkill -x Bulles 2>/dev/null || true
    sleep 1
    /bin/rm -rf "$installed"
    ditto "$app" "$installed"
    # A single copy on the Mac, so that Spotlight and the permissions point to one app.
    /bin/rm -rf "$app"
    touch "$installed"
    open "$installed"
    echo "installed $installed"
fi
