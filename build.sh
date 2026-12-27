#!/bin/bash
# Build CP 1.22 for Apple Silicon.
set -euo pipefail
cd "$(dirname "$0")"
dest="CP.app/Contents"
mkdir -p "$dest/MacOS"
cp Info.plist "$dest/Info.plist"
ditto Resources "$dest/Resources"
ditto Sources/Pesty/SiteIcons "$dest/Resources/SiteIcons"
swiftc -target arm64-apple-macosx26.0 -swift-version 5 -parse-as-library Sources/Pesty/*.swift Sources/Pesty/*/*.swift -O -whole-module-optimization -o "$dest/MacOS/CP"
codesign --force --sign - CP.app
codesign --verify --deep --strict CP.app
if [[ "${1:-}" == "--dmg" ]]; then
  dmgbuild -s dmg.py CP CP.dmg
  hdiutil verify CP.dmg
fi
