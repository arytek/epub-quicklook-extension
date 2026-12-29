#!/bin/bash
set -euo pipefail

# Builds the app and packages it as DerivedData/Release/BookPeek-<version>[-label].dmg.
# Usage: ./scripts/make-dmg.sh [label], for example: ./scripts/make-dmg.sh beta
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
"$repo_root/scripts/build-local.sh"

app_path="$repo_root/DerivedData/Build/Products/Release/BookPeek.app"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_path/Contents/Info.plist")"
name="BookPeek-$version${1:+-$1}"
output="$repo_root/DerivedData/Release"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT

mkdir -p "$output"
chmod 755 "$staging"
ditto "$app_path" "$staging/BookPeek.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname "BookPeek $version" -srcfolder "$staging" -fs HFS+ \
    -format UDZO -ov "$output/$name.dmg"
hdiutil verify -quiet "$output/$name.dmg"
(cd "$output" && shasum -a 256 "$name.dmg" | tee "$name.dmg.sha256")
printf '\nPackaged: %s\n' "$output/$name.dmg"
