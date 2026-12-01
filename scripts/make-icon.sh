#!/bin/bash
# Redraws the app icon from the logo defined in Sources/Bulles/Mascot.swift:
# writes Resources/AppIcon.png (1024 px) and Resources/AppIcon.icns (all sizes).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

swift build
"$(swift build --show-bin-path)/Bulles" --icon "$root/Resources/AppIcon.png"

work="$(mktemp -d)"
iconset="$work/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$root/Resources/AppIcon.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$root/Resources/AppIcon.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$root/Resources/AppIcon.icns"
/bin/rm -rf "$work"
echo "wrote Resources/AppIcon.png and Resources/AppIcon.icns"
