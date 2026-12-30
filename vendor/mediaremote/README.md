# mediaremote-adapter（随包副本）

上游：https://github.com/ungive/mediaremote-adapter
版本来源：boringNotch 2.7.3 自带的那份（upstream v0.7.x 线）
许可证：BSD 3-Clause，见同目录 LICENSE

## 为什么需要它

macOS 15.4 起，mediaremoted 只回应持 MediaRemote entitlement 的进程。第三方 app 自己
dlopen `MediaRemote.framework` 调 `MRMediaRemoteGetNowPlayingInfo`，拿到的是空字典、
PID 0 —— 声音在响，但读不到是谁在放。系统里唯一带这个 entitlement、又能被应用拉起来的
进程是 `/usr/bin/perl`，所以由它加载本目录的 framework，把结果以 NDJSON 打到 stdout。

实测覆盖：Safari、Edge、Chrome、Spotify、网易云音乐、QQ 音乐。

## 文件

- `mediaremote-adapter.pl` —— CLI 入口，参数解析 + DynaLoader 加载 framework
- `MediaRemoteAdapter.framework` —— 真正调 MediaRemote 的代码（universal：x86_64 + arm64）
- `MediaRemoteAdapterTestClient` —— 只给 `test` 子命令用，启动自检走它

## 升级

上游修了 macOS 兼容性问题时，用新版本整体替换本目录（保持文件名不变），
LyricPress 侧不需要改代码。替换后跑一次：

    /usr/bin/perl vendor/mediaremote/mediaremote-adapter.pl \
        "$PWD/vendor/mediaremote/MediaRemoteAdapter.framework" \
        "$PWD/vendor/mediaremote/MediaRemoteAdapterTestClient" test

退出码 0 表示这条链在这个系统上还能用。
