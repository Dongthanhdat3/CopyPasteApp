#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="Sixtwo Stash.app/Contents"
mkdir -p "$dest/MacOS"
cp Info.plist "$dest/Info.plist"
ditto Resources "$dest/Resources"
ditto Sources/Stash/SiteIcons "$dest/Resources/SiteIcons"
swiftc -target arm64-apple-macosx26.0 -swift-version 5 -parse-as-library Sources/Stash/*.swift Sources/Stash/*/*.swift -O -whole-module-optimization -o "$dest/MacOS/Sixtwo Stash"
codesign --force --sign "${CP_SIGN_IDENTITY:--}" "Sixtwo Stash.app"
codesign --verify --deep --strict "Sixtwo Stash.app"
if [[ "${1:-}" == "--dmg" ]]; then
  python3 Installer/package.py "Sixtwo Stash"
fi
