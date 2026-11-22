#!/bin/bash
set -e
cd "$(dirname "$0")"

APP="build/词卷.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O src/main.swift src/AppleLyrics.swift src/NeteaseYRC.swift -o "$APP/Contents/MacOS/CiJuan" \
    -framework Cocoa -framework WebKit

cp src/Info.plist "$APP/Contents/Info.plist"
xattr -cr "$APP" 2>/dev/null || true
codesign --force --sign - --identifier local.xu.cijuan "$APP" >/dev/null 2>&1 || true
echo "built: $APP"
