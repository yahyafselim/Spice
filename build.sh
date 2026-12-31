#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd -P)"
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "Build Spice on an Apple Silicon Mac in a native arm64 shell." >&2
    exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Install Xcode or the Xcode Command Line Tools (xcode-select --install)." >&2
    exit 1
fi

app="$root/build/Spice.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Studio" "$root/build/module-cache"
mkdir -p "$contents/Resources/Skills"
rsync --recursive --delete --delete-excluded --exclude='.*' "$root/Skills/" "$contents/Resources/Skills/"
cp "$root/Info.plist" "$contents/"
cp "$root"/Studio/{index.html,studio.css,studio.js,grain.svg} "$contents/Resources/Studio/"
cp "$root"/Studio/{document.py,voice.py,spoken_reply.py,research.py,search_service.py,Spice.icns} "$contents/Resources/"
xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 \
    -module-cache-path "$root/build/module-cache" \
    "$root"/Sources/*.swift -o "$contents/MacOS/Spice"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
