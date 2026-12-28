#!/bin/bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if [[ ! -d "$DEVELOPER_DIR" ]]; then
    echo "Install Xcode, or set DEVELOPER_DIR to its Contents/Developer directory." >&2
    exit 1
fi

xcodebuild -project "$repo_root/EPUBQuickLookHost.xcodeproj" \
    -scheme EPUBQuickLookHost -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$repo_root/DerivedData" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build

app_path="$repo_root/DerivedData/Build/Products/Release/EPUBQuickLookHost.app"
codesign --verify --deep --strict "$app_path"
lipo -archs "$app_path/Contents/MacOS/EPUBQuickLookHost"
lipo -archs "$app_path/Contents/PlugIns/EPUBQuickLook.appex/Contents/MacOS/EPUBQuickLook"
printf '\nBuilt and verified: %s\n' "$app_path"
