#!/bin/bash
# 只做一件事：把源码编译、组装成 build/词卷.app。
# 不安装到 /Applications，也不打 dmg —— 那两件事分别交给 build.sh 和 make-dmg.sh，
# 免得「装一份、再打包一份」时重复编译。
set -e
cd "$(dirname "$0")"

APP="build/词卷.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O src/main.swift src/AppleLyrics.swift src/NeteaseYRC.swift src/SpectrumTap.swift \
    -o "$APP/Contents/MacOS/CiJuan" \
    -framework Cocoa -framework WebKit -framework CoreAudio -framework Accelerate

cp src/Info.plist "$APP/Contents/Info.plist"
cp src/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# 先清掉可能继承来的扩展属性，再就地 ad-hoc 签名。
# 没有开发者证书，这个签名只保证 app 自身完整，不代表通过公证（见 make-dmg.sh 里的说明）。
xattr -cr "$APP" 2>/dev/null || true
codesign --force --sign - --identifier local.xu.cijuan "$APP" >/dev/null 2>&1 || true

echo "bundled: $APP"
