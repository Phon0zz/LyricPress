#!/bin/bash
# 打一个能直接发给别人的 dmg：里面是「LyricPress.app」+ 指向 /Applications 的快捷方式，
# 拖一下就装好了。产物：build/LyricPress-<版本号>.dmg
#
# 关于「朋友的机器上第一次打不开」：
# 这个 app 只有 ad-hoc 签名、没有做公证，从网上下载后系统会拦一次。
# 所以 dmg 里附了一份说明，让朋友右键 → 打开（或在隐私与安全性里放行）。
set -e
cd "$(dirname "$0")"

APP="build/LyricPress.app"
VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" src/Info.plist)
OUT="build/LyricPress-${VER}.dmg"

./bundle.sh

# staging 放在 /tmp，而不是项目里的 build/：
# 项目目录在 iCloud 里，同步会给 .app 贴 com.apple.FinderInfo，
# 带着它签名会通不过 codesign --strict，别人那边更容易报「已损坏」。
# /tmp 是本地盘，清掉属性就真的清掉了。
STAGE=$(mktemp -d /tmp/lyricpress-dmg.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT

ditto "$APP" "$STAGE/LyricPress.app"
xattr -cr "$STAGE/LyricPress.app"
codesign --force --sign - --identifier local.xu.lyricpress "$STAGE/LyricPress.app"
ln -s /Applications "$STAGE/Applications"
cp README.md "$STAGE/首次打开请读我.md"

rm -f "$OUT"
diskutil image create from --format UDZO --volumeName "LyricPress" "$STAGE" "$OUT" >/dev/null

# 自检：把打好的 dmg 挂起来，确认里面那份 app 的签名是完整的
MNT=$(mktemp -d /tmp/lyricpress-mnt.XXXXXX)
diskutil image attach --nobrowse --mountPoint "$MNT" "$OUT" >/dev/null 2>&1
if codesign --verify --strict "$MNT/LyricPress.app" 2>/dev/null; then
    echo "signature ok"
else
    echo "!! 警告：dmg 里的 app 签名验证没通过" >&2
fi
diskutil eject "$MNT" >/dev/null 2>&1 || true
rmdir "$MNT" 2>/dev/null || true

echo "dmg: $OUT ($(du -h "$OUT" | cut -f1))"
