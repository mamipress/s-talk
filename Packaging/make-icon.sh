#!/bin/sh
# Regenerates the icons: Packaging/Resources/s-talk.icns (IDE) and app-default.icns (applications made with s-talk).
# The drawing code is Packaging/make-icon.swift. Needs the Swift compiler and iconutil.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/stalk-icon.XXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc -O -o "$work/make-icon" "$here/make-icon.swift"
mkdir -p "$here/Resources"
for pair in ide:s-talk app:app-default; do
    variant="${pair%%:*}"; name="${pair##*:}"
    "$work/make-icon" "$variant" "$work/$name.iconset"
    iconutil -c icns "$work/$name.iconset" -o "$here/Resources/$name.icns"
    echo "wrote $here/Resources/$name.icns"
    # Optional: keep a PNG preview (ICON_PREVIEW_DIR=dir).
    if [ -n "${ICON_PREVIEW_DIR:-}" ]; then
        mkdir -p "$ICON_PREVIEW_DIR"
        cp "$work/$name.iconset/icon_256x256.png" "$ICON_PREVIEW_DIR/$name-256.png"
        cp "$work/$name.iconset/icon_16x16@2x.png" "$ICON_PREVIEW_DIR/$name-32.png"
    fi
done
