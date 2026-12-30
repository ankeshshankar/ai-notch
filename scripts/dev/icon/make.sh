#!/bin/zsh
# Draws the app icon again and puts it in Resources (about a minute on the graphics chip).
set -e
cd "$(dirname "$0")"; root="$(cd ../../.. && pwd)"; tmp="$(mktemp -d)"; set="$root/Resources/AppIcon.iconset"
swiftc -O render.swift -o "$tmp/render"; swiftc -O compose.swift -o "$tmp/compose"
"$tmp/render" 1648 "${1:-1400}" "$tmp/art.png"; "$tmp/compose" "$tmp/art.png" "$tmp/icon.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$tmp/icon.png" --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$tmp/icon.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o "$root/Resources/AppIcon.icns"
