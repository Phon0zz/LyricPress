/* ============================================================================
   网易云音乐（Mac 3.x）—— 现在在放哪一首、放到哪儿了
   ----------------------------------------------------------------------------
   为什么走这条路：网易云这个壳是 CEF（Chromium 120），辅助功能（AX）两个开门
   属性一律 -25208 / -25205，窗口标题恒为空，摸不进去；elog 日志是 CTENFDAM 容器，
   key 区能解（AES-128-ECB + 111 字节真 key），正文熵 7.98、强加密，解不开。
   MediaRemote（控制中心那层「正在播放」）在 macOS 26 之后收紧，对谁都不写。

   剩下能读的只有它自己的 SQLite：
     ~/Library/Application Support/com.netease.163music/Documents/storage/
       sqlite_storage.sqlite3  →  historyTracks(playtime BIGINT, id VARCHAR, jsonStr TEXT)
   jsonStr 是一整条曲目对象（name / duration / artists / album），playtime 是
   **这一首开始播的时刻**（毫秒时间戳）。核对过：第一首 194.006 秒的歌起播
   22:55:38.864，第二首起播 22:58:53.798，差 194.934 秒 = 歌长 + 0.93 秒切歌开销。
   所以「放到哪儿了」＝ 现在 － playtime，不用问它要。

   播放/暂停从 CoreAudio 的进程对象拿：
     kAudioHardwarePropertyProcessObjectList('prs#')
       → 每个音频进程的 kAudioProcessPropertyIsRunningOutput('piro')
   这是 macOS 14.2 起的公开 API，不挑机器、不用授权，比 pmset 断言可靠
   （pmset 里那条 "NetEase CloudMusic is playing music" 时有时无）。
   ============================================================================ */

import Cocoa
import CoreAudio
import SQLite3

/// 网易云当前这一首的快照
struct NeSnapshot {
    var songID: String
    var title: String
    var artist: String
    var album: String
    /// 秒
    var duration: Double
    /// 起播时刻（Unix 秒）
    var startedAt: Double
}

enum NeteaseMac {

    static let bundleID = "com.netease.163music"

    static var dbPath: String {
        (NSHomeDirectory() as NSString).appendingPathComponent(
            "Library/Application Support/com.netease.163music/Documents/storage/sqlite_storage.sqlite3")
    }

    /// 装着没装（不看 .app 在不在，只看这个库在不在：库在就说明它跑起来过）
    static var hasDatabase: Bool {
        FileManager.default.fileExists(atPath: dbPath)
    }

    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    // MARK: - 读库

    /* 每次现开现关。SQLite 只读打开一份 1.7MB 的库、走主键外的一次排序，
       实测零点几毫秒 —— 比维护一条长连接、还得操心网易云那边 vacuum 时
       我们的句柄失效，省事得多。 */
    static func latest() -> NeSnapshot? {
        guard hasDatabase else { return nil }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbPath, &handle, flags, nil) == SQLITE_OK, let db = handle else {
            if let h = handle { sqlite3_close(h) }
            return nil
        }
        defer { sqlite3_close(db) }
        // 网易云正在写的时候别硬等，这一拍拿不到就等下一拍（0.4 秒后）
        sqlite3_busy_timeout(db, 120)

        let sql = "SELECT playtime, id, jsonStr FROM historyTracks ORDER BY playtime DESC LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let st = stmt else { return nil }
        defer { sqlite3_finalize(st) }
        guard sqlite3_step(st) == SQLITE_ROW else { return nil }

        let playtime = sqlite3_column_int64(st, 0)
        guard playtime > 0 else { return nil }
        let songID = sqlite3_column_text(st, 1).map { String(cString: $0) } ?? ""
        let json = sqlite3_column_text(st, 2).map { String(cString: $0) } ?? ""

        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let name = (obj["name"] as? String) ?? ""
        guard !name.isEmpty else { return nil }

        // 多歌手的曲子，用第一个署名去搜歌词命中率最高（"A / B" 拼起来反而搜不到）
        var artist = ""
        if let arr = obj["artists"] as? [[String: Any]], let first = arr.first {
            artist = (first["name"] as? String) ?? ""
        }
        var album = ""
        if let a = obj["album"] as? [String: Any] {
            album = (a["name"] as? String) ?? (a["albumName"] as? String) ?? ""
        }
        let ms = (obj["duration"] as? Double) ?? 0

        return NeSnapshot(songID: songID,
                          title: name,
                          artist: artist,
                          album: album,
                          duration: ms > 0 ? ms / 1000.0 : 0,
                          startedAt: Double(playtime) / 1000.0)
    }

    // MARK: - 在不在放

    private static func addr(_ sel: String) -> AudioObjectPropertyAddress {
        let v = sel.utf8.reduce(UInt32(0)) { ($0 << 8) + UInt32($1) }
        return AudioObjectPropertyAddress(mSelector: v,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    }

    private static func readU32(_ obj: AudioObjectID, _ sel: String) -> UInt32? {
        var a = addr(sel)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var val: UInt32 = 0
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &val) == noErr ? val : nil
    }

    private static func readString(_ obj: AudioObjectID, _ sel: String) -> String? {
        var a = addr(sel)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var cf: CFString?
        let ok = withUnsafeMutablePointer(to: &cf) { p in
            AudioObjectGetPropertyData(obj, &a, 0, nil, &size, p)
        }
        guard ok == noErr, let s = cf else { return nil }
        return s as String
    }

    /* 整个进程列表一次扫完（本机二十来个音频进程，一次全扫不到 1 毫秒）。
       不缓存 objectID：网易云重启后那个号会变，缓存反而要多写一套失效逻辑。 */
    static func isPlayingAudio() -> Bool {
        var a = addr("prs#")
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject),
                                             &a, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var list = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &a, 0, nil, &size, &list) == noErr else { return false }
        for obj in list {
            guard readString(obj, "pbid") == bundleID else { continue }
            return (readU32(obj, "piro") ?? 0) != 0
        }
        return false
    }
}
