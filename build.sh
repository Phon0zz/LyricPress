#!/bin/bash
set -e
cd "$(dirname "$0")"

APP="build/词卷.app"
INSTALL="/Applications/词卷.app"
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O src/main.swift src/AppleLyrics.swift src/NeteaseYRC.swift src/SpectrumTap.swift \
    -o "$APP/Contents/MacOS/CiJuan" \
    -framework Cocoa -framework WebKit -framework CoreAudio -framework Accelerate

cp src/Info.plist "$APP/Contents/Info.plist"
cp src/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
xattr -cr "$APP" 2>/dev/null || true
codesign --force --sign - --identifier local.xu.cijuan "$APP" >/dev/null 2>&1 || true
echo "built: $APP"

# 装到「应用程序」。装完之后把沙箱里这份删掉：
# 机器上只允许存在一个可运行的副本。两份同时存在时，双击「应用程序」里那个
# 往往只是激活已经在跑的那一个进程，看起来就像「更新了还是旧行为」。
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
    # 先拷到临时路径再替换：拷贝失败时旧版本还在，不至于把自己搞没
    TMP="/Applications/.词卷.new.app"
    rm -rf "$TMP"
    ditto "$APP" "$TMP"
    rm -rf "$INSTALL"
    mv "$TMP" "$INSTALL"
    "$LSR" -f "$INSTALL" >/dev/null 2>&1 || true
    rm -rf "$APP"
    echo "installed: $INSTALL"
    if [ "$was_running" = "1" ]; then
        # 刚 pkill 完马上 open，系统可能还在等旧实例退出、把请求吞掉，所以重试
        for i in 1 2 3 4 5; do
            open "$INSTALL" 2>/dev/null || true
            sleep 1
            pgrep -f "$INSTALL/Contents/MacOS/CiJuan" >/dev/null 2>&1 && break
        done
    fi
else
    echo "未安装：/Applications 不可写，产物保留在 $APP"
fi
