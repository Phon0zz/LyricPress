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

# 装到「应用程序」文件夹，这样退出之后能在启动台／聚焦里重新打开
INSTALL="/Applications/词卷.app"
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [ -w /Applications ]; then
    was_running=0
    pgrep -f "$INSTALL/Contents/MacOS/CiJuan" >/dev/null 2>&1 && was_running=1
    if [ "$was_running" = "1" ]; then
        pkill -f "$INSTALL/Contents/MacOS/CiJuan" 2>/dev/null || true
        # 等它真正退干净，否则覆盖文件会碰上「正在使用」
        for i in 1 2 3 4 5 6 7 8 9 10; do
            pgrep -f "$INSTALL/Contents/MacOS/CiJuan" >/dev/null 2>&1 || break
            sleep 0.2
        done
    fi
    rm -rf "$INSTALL"
    ditto "$APP" "$INSTALL"
    "$LSR" -f "$INSTALL" >/dev/null 2>&1 || true
    echo "installed: $INSTALL"
    [ "$was_running" = "1" ] && open "$INSTALL" || true
else
    echo "未安装：/Applications 不可写"
fi
