#!/bin/bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export EPUB_FIXTURE_BOOKS_DIRECTORY="$repo_root/DerivedData/FixtureBooks"
python3 "$repo_root/scripts/make-fixture-corpus.py" "$EPUB_FIXTURE_BOOKS_DIRECTORY"

xcodebuild -project "$repo_root/EPUBQuickLookHost.xcodeproj" \
    -scheme EPUBQuickLookHost -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$repo_root/DerivedData" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build-for-testing

host_path="$repo_root/DerivedData/Build/Products/Debug/EPUBQuickLookHost.app"
# Invoke Xcode's runner directly; xcrun can strip the debug library environment.
# This tests the real controller without launching Finder or an XCTest host UI.
export DYLD_LIBRARY_PATH="$host_path/Contents/MacOS${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
export LLVM_PROFILE_FILE="$repo_root/DerivedData/preview-tests-%p.profraw"
"$DEVELOPER_DIR/usr/bin/xctest" \
    "$host_path/Contents/PlugIns/EPUBQuickLookHostTests.xctest"
