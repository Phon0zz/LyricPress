#!/bin/bash
# 只做一件事：把源码编译、组装成 build/LyricPress.app。
# 不安装到 /Applications，也不打 dmg —— 那两件事分别交给 build.sh 和 make-dmg.sh，
# 免得「装一份、再打包一份」时重复编译。
set -e
cd "$(dirname "$0")"

APP="build/LyricPress.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O src/main.swift src/AppleLyrics.swift src/NeteaseYRC.swift src/NeteaseMac.swift src/SpectrumTap.swift \
    src/TitleParse.swift src/MediaRemoteBridge.swift \
    -o "$APP/Contents/MacOS/LyricPress" \
    -framework Cocoa -framework WebKit -framework CoreAudio -framework Accelerate \
    -lsqlite3

cp src/Info.plist "$APP/Contents/Info.plist"
cp src/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 页面本体：与 Windows 版共用同一份
cp src/verse.html "$APP/Contents/Resources/verse.html"

# 系统级「正在播放」的桥：perl 脚本 + 小 framework（BSD-3-Clause，见 vendor/mediaremote/LICENSE）。
# 只作为数据文件分发，绝不链接进主程序 —— 问 mediaremoted 的必须是系统 perl。
rm -rf "$APP/Contents/Resources/mediaremote"
cp -R vendor/mediaremote "$APP/Contents/Resources/mediaremote"
chmod +x "$APP/Contents/Resources/mediaremote/MediaRemoteAdapterTestClient"

# 先清掉可能继承来的扩展属性，再就地 ad-hoc 签名。
# 没有开发者证书，这个签名只保证 app 自身完整，不代表通过公证（见 make-dmg.sh 里的说明）。
xattr -cr "$APP" 2>/dev/null || true
codesign --force --sign - --identifier local.xu.lyricpress "$APP" >/dev/null 2>&1 || true

echo "bundled: $APP"
