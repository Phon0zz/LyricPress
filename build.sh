#!/bin/bash
set -e
cd "$(dirname "$0")"

APP="build/LyricPress.app"
INSTALL="/Applications/LyricPress.app"
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# 编译 + 组装成 .app（与打 dmg 共用同一段，见 bundle.sh）
./bundle.sh

# 装到「应用程序」。装完之后把沙箱里这份删掉：
# 机器上只允许存在一个可运行的副本。两份同时存在时，双击「应用程序」里那个
# 往往只是激活已经在跑的那一个进程，看起来就像「更新了还是旧行为」。
if [ -w /Applications ]; then
    was_running=0
    pgrep -f "$INSTALL/Contents/MacOS/LyricPress" >/dev/null 2>&1 && was_running=1
    if [ "$was_running" = "1" ]; then
        pkill -f "$INSTALL/Contents/MacOS/LyricPress" 2>/dev/null || true
        # 等它真正退干净，否则覆盖文件会碰上「正在使用」
        for i in 1 2 3 4 5 6 7 8 9 10; do
            pgrep -f "$INSTALL/Contents/MacOS/LyricPress" >/dev/null 2>&1 || break
            sleep 0.2
        done
    fi
    # 先拷到临时路径再替换：拷贝失败时旧版本还在，不至于把自己搞没
    TMP="/Applications/.LyricPress.new.app"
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
            pgrep -f "$INSTALL/Contents/MacOS/LyricPress" >/dev/null 2>&1 && break
        done
    fi
else
    echo "未安装：/Applications 不可写，产物保留在 $APP"
fi
