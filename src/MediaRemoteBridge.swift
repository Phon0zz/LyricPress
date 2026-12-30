import Foundation

/// mac 上「谁在放音乐」这件事，Apple 从 macOS 15.4 起只让持 MediaRemote entitlement 的
/// 进程去问 mediaremoted。第三方 app 自己 dlopen 私有框架，拿到的永远是空字典、PID 0、
/// isPlaying false —— 声音在响，但它装作什么都不知道。
///
/// 系统里唯一带这个 entitlement、又能被我们拉起来的，是 /usr/bin/perl。所以这里照
/// ungive/mediaremote-adapter（BSD-3-Clause，boringNotch 用的也是它）的做法：
/// 起一个常驻 perl 子进程，让 perl 加载 vendor 里的小 framework，把 now playing 以
/// NDJSON 打到 stdout，我们逐行读。问数据的是 perl，不需要我们签任何东西。
final class MediaRemoteBridge {

    struct Snapshot {
        var bundleId = ""
        var title = ""
        var artist = ""
        var album = ""
        var duration: Double = 0
        var elapsed: Double = 0        /// 上一帧写入时的位置
        var stamp = Date()             /// 那个位置对应的时刻
        var rate: Double = 0           /// 1 播放 / 0 暂停
        var playing = false
        var artworkData: String = ""   /// 封面 base64（每帧内嵌，framework 已编码成 base64）

        /// 按速率外推到「现在」。暂停时 rate 是 0，位置自然停住。
        func positionNow() -> Double {
            var p = elapsed
            if rate > 0 { p += max(0, Date().timeIntervalSince(stamp)) * rate }
            if duration > 0 { p = min(p, duration) }
            return max(0, p)
        }

        /// 自称在放、但按自己的 elapsed/timestamp/rate 外推到当下已经越过曲尾 2 秒以上。
        /// 真正在播的会话曲终会再发新帧；这种「时间戳停在很久以前、位置却还在放」的帧
        /// 只可能来自退到后台后残留的会话（实测 djay Pro：Apple Music 在放，它回了
        /// 13 分钟前停在 270s/272s 的快照，rate=1）。
        func isStale(now: Date = Date()) -> Bool {
            guard playing, rate > 0, duration > 0 else { return false }
            let projected = elapsed + max(0, now.timeIntervalSince(stamp)) * rate
            return projected > duration + 2.0
        }
    }

    private let lock = NSLock()
    private var _latest: Snapshot?
    private var emptyAt: Date?          /// 最近一次收到空 payload 的时刻
    private var proc: Process?
    private var buf = Data()
    private var backoff: TimeInterval = 2
    private var stopped = false

    /// 最近一帧。没有在放就是 nil。
    /* 空 payload 不立刻作废旧快照：Chrome / WebKit 这类网页播放器会在
       正常播放中偶发一帧空的（封面换图、页面重绘都会碰一下），立刻清掉
       会让歌词闪一下再回来。给两秒宽限，真停了自然会一直空下去。 */
    var latest: Snapshot? {
        lock.lock(); defer { lock.unlock() }
        if let e = emptyAt, Date().timeIntervalSince(e) > 2 { return nil }
        return _latest
    }

    var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return proc?.isRunning == true
    }

    // MARK: 生命周期

    func start() {
        lock.lock()
        if proc != nil { lock.unlock(); return }
        stopped = false
        lock.unlock()
        spawn()
    }

    func stop() {
        lock.lock()
        stopped = true
        let p = proc
        proc = nil
        _latest = nil
        emptyAt = nil
        lock.unlock()
        p?.terminate()
    }

    private var vendorDir: URL? {
        guard let r = Bundle.main.resourceURL else { return nil }
        return r.appendingPathComponent("mediaremote")
    }

    private func spawn() {
        guard let dir = vendorDir else { return }
        let script = dir.appendingPathComponent("mediaremote-adapter.pl")
        let fw = dir.appendingPathComponent("MediaRemoteAdapter.framework")
        guard FileManager.default.fileExists(atPath: script.path),
              FileManager.default.fileExists(atPath: fw.path) else {
            return
        }

        reapOrphans(script)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // 路径必须绝对，脚本内部靠自己拼 framework 的 dlopen 路径
        p.arguments = [script.path, fw.path, "stream", "--no-diff"]

        let out = Pipe()
        let err = Pipe()
        p.standardOutput = out
        p.standardError = err

        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            self?.feed(d)
        }
        err.fileHandleForReading.readabilityHandler = { h in
            _ = h.availableData     // 只排空 stderr，避免管道写满卡住子进程
        }

        p.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            self?.restartSoon()
        }

        do {
            try p.run()
        } catch {
            restartSoon()
            return
        }

        lock.lock()
        proc = p
        lock.unlock()
    }

    /// 上一次被强杀（pkill、崩溃）时 perl 会变成孤儿继续跑。
    /// 起新的之前按脚本路径扫一遍，把上一代收掉，免得越攒越多。
    private func reapOrphans(_ script: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-f", script.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    private func restartSoon() {
        lock.lock()
        proc = nil
        _latest = nil
        emptyAt = nil
        let wait = backoff
        backoff = min(backoff * 2, 60)
        let isStopped = stopped
        lock.unlock()
        guard !isStopped else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let s = self.stopped
            self.lock.unlock()
            if !s { self.spawn() }
        }
    }

    // MARK: 解析

    private func feed(_ d: Data) {
        lock.lock()
        buf.append(d)
        // 一帧一行；按 4MB 一刀切，防止哪天输出了半个字节流把内存撑爆
        var lines: [Data] = []
        while let nl = buf.firstIndex(of: 0x0A) {
            let line = buf[buf.startIndex..<nl]
            lines.append(Data(line))
            buf.removeSubrange(buf.startIndex...nl)
        }
        /* 上限必须远大于一帧的正常长度：Apple Music 每帧内嵌一张封面，
           JSON 单行实测 180~200KB。原来卡在 64KB，等于每一帧都在切行之后
           被当成「异常长行」清掉，桥起来了却永远没有数据，system 源只能
           每 6 秒回落一次 AppleScript —— 表现就是歌词时不时卡住。
           4MB 只用来兜底真正的坏流，正常帧远够。 */
        if buf.count > 4_000_000 { buf.removeAll() }
        lock.unlock()

        for line in lines where !line.isEmpty {
            handle(line)
        }
    }

    private func handle(_ line: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        guard let payload = obj["payload"] as? [String: Any] else { return }

        // 空 payload：系统说现在没有在播。先记时刻，两秒内还有旧帧就先留着。
        guard let title = payload["title"] as? String, !title.isEmpty else {
            lock.lock()
            if _latest == nil { emptyAt = nil } else if emptyAt == nil { emptyAt = Date() }
            lock.unlock()
            return
        }

        var s = Snapshot()
        s.title = title
        s.bundleId = (payload["bundleIdentifier"] as? String) ?? ""
        s.artist = (payload["artist"] as? String) ?? ""
        s.album = (payload["album"] as? String) ?? ""
        s.duration = (payload["duration"] as? NSNumber)?.doubleValue ?? 0
        s.elapsed = (payload["elapsedTime"] as? NSNumber)?.doubleValue ?? 0
        s.rate = (payload["playbackRate"] as? NSNumber)?.doubleValue ?? 0
        s.playing = (payload["playing"] as? Bool) ?? (s.rate > 0)
        s.artworkData = (payload["artworkData"] as? String) ?? ""

        // timestamp 是 ISO8601，用来把 elapsedTime 外推到当下
        if let ts = payload["timestamp"] as? String {
            s.stamp = Self.parseISO(ts) ?? Date()
        } else {
            s.stamp = Date()
        }
        if s.stamp > Date() { s.stamp = Date() }

        lock.lock()
        _latest = s
        emptyAt = nil         // 拿到真数据，之前那次空帧作废
        backoff = 2          // 拿到数据就说明这条链是活的，重置退避
        lock.unlock()
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static func parseISO(_ s: String) -> Date? { iso.date(from: s) ?? isoPlain.date(from: s) }
}
