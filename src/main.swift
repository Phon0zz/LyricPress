import Cocoa
import WebKit

// MARK: - 数据结构

struct LyricLine {
    var time: Double
    var text: String
    /// 逐字起始时间（与 text 的字符一一对应）；为空表示没有逐字时间轴
    var wt: [Double] = []
    /// 这一句的结束时间（0 表示未知，退回用下一句的时间）
    var endTime: Double = 0
}

struct NowPlaying {
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var position: Double
}

// MARK: - LRC 解析

func parseTimestamp(_ tag: String) -> Double? {
    let parts = tag.split(separator: ":")
    guard parts.count >= 2, let minutes = Double(parts[0]) else { return nil }
    let secParts = parts[1].split(separator: ".")
    guard let seconds = Double(secParts[0]) else { return nil }
    var frac = 0.0
    if secParts.count > 1, let f = Double("0." + secParts[1]) { frac = f }
    return minutes * 60 + seconds + frac
}

func parseLRC(_ raw: String) -> [LyricLine] {
    var out: [LyricLine] = []
    let normalized = raw.replacingOccurrences(of: "\r", with: "")
    for rawLine in normalized.components(separatedBy: "\n") {
        var rest = rawLine.trimmingCharacters(in: .whitespaces)
        guard rest.hasPrefix("[") else { continue }
        var times: [Double] = []
        while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
            let tag = String(rest[rest.index(after: rest.startIndex)..<close])
            if let t = parseTimestamp(tag) { times.append(t) }
            rest = String(rest[rest.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        if times.isEmpty { continue }

        // 增强 LRC：正文里的 <mm:ss.xx> 标记每个字/词的起始时间
        var plain = ""
        var marks: [(time: Double, at: Int)] = []
        var cursor = rest.startIndex
        while cursor < rest.endIndex {
            if rest[cursor] == "<", let close = rest[cursor...].firstIndex(of: ">") {
                let tag = String(rest[rest.index(after: cursor)..<close])
                if let t = parseTimestamp(tag) { marks.append((t, plain.count)) }
                cursor = rest.index(after: close)
            } else {
                plain.append(rest[cursor])
                cursor = rest.index(after: cursor)
            }
        }
        let text = plain.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { continue }

        // 把「段落起始时间」摊到每个字上
        var wt: [Double] = []
        if !marks.isEmpty {
            let chars = Array(text)
            var mi = 0
            for i in 0..<chars.count {
                while mi + 1 < marks.count && marks[mi + 1].at <= i { mi += 1 }
                wt.append(marks[mi].time)
            }
        }
        for t in times {
            out.append(LyricLine(time: t, text: text, wt: wt))
        }
    }
    out.sort { $0.time < $1.time }
    return out
}

// MARK: - 网络

func enc(_ s: String) -> String {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&+=?#")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
}

let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

func getJSON(_ urlString: String, headers: [String: String] = [:], done: @escaping (Any?) -> Void) {
    guard let url = URL(string: urlString) else { done(nil); return }
    var req = URLRequest(url: url)
    req.timeoutInterval = 5
    req.setValue("CiJuan/1.0 (personal lyrics viewer)", forHTTPHeaderField: "User-Agent")
    for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
    URLSession.shared.dataTask(with: req) { data, _, _ in
        var obj: Any? = nil
        if let data = data { obj = try? JSONSerialization.jsonObject(with: data) }
        DispatchQueue.main.async { done(obj) }
    }.resume()
}

// MARK: - 调试（只有存在 /tmp/cijuan-debug 时才写日志）

func dbgLog(_ s: String) {
    guard FileManager.default.fileExists(atPath: "/tmp/cijuan-debug") else { return }
    let path = "/tmp/cijuan-src.log"
    let line = "\(Int(Date().timeIntervalSince1970)) \(s)\n"
    let bytes = Array(line.utf8)
    let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
    if fd >= 0 {
        _ = bytes.withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }
}


/// 一次解析的结果：Apple 逐字 / Apple 行 + 网易云逐字 / 仅 Apple 行 / 无
enum ResolvedLyrics {
    case apple(AppleLyricSet)
    case mixed([LyricLine])
    case lineOnly(AppleLyricSet)
    case none

    var isWordTimed: Bool {
        switch self {
        case .apple(let s): return s.wordTimed
        case .mixed: return true
        case .lineOnly, .none: return false
        }
    }
}

// MARK: - 应用

final class AppDelegate: NSObject, NSApplicationDelegate {

    var panel: NSPanel!
    var web: WKWebView!
    var statusItem: NSStatusItem!
    /// 摆放位置：水平 left/center/right，垂直 top/middle/bottom
    var anchorH = "right"
    var anchorV = "middle"

    var nowPlaying: NowPlaying?
    var lines: [LyricLine] = []
    var currentIdx = -1
    var basePosition: Double = 0
    var baseAt = Date()
    var isPlaying = false
    var lastKey = ""
    var fetchedKey = ""
    var latestFetch = 0

    var fontSize: Double = 22
    var showNext: Bool = true
    var themeName: String = "ink"
    var halo: String = "ink"
    /// 排版方式 scan=逐字点亮（默认） reveal=逐词浮现
    var layoutMode: String = "scan"

    var cache: [String: String] = [:]
    /// 抢跑：先用本地缓存顶上屏，逐字到手再换
    var quickShown = false
    var quickKey = ""

    /// 歌词查找放在独立队列，免得等待缓存写入时把采样也堵住
    let lyricQueue = DispatchQueue(label: "local.xu.cijuan.lyrics")

    /// Apple 缓存里的歌词索引（lyricQueue 独占访问）
    var appleEntries: [AppleEntry] = []
    var appleIndexAt = Date.distantPast
    var appleMemo: [String: AppleLyricSet] = [:]
    var dbgTick = 0
    var wordTimingActive = false
    var neMemo: [String: String] = [:]
    var sampleCount = 0

    // MARK: 启动

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        if let saved = UserDefaults.standard.dictionary(forKey: "lrcCache") as? [String: String] {
            cache = saved
        }
        if UserDefaults.standard.object(forKey: "fontSize") != nil {
            fontSize = UserDefaults.standard.double(forKey: "fontSize")
        }
        if UserDefaults.standard.object(forKey: "showNext") != nil {
            showNext = UserDefaults.standard.bool(forKey: "showNext")
        }
        if let t = UserDefaults.standard.string(forKey: "theme") { themeName = t }
        if let b = UserDefaults.standard.string(forKey: "halo") { halo = b }
        if let l = UserDefaults.standard.string(forKey: "layout"), lNames.contains(l) { layoutMode = l }
        if let h = UserDefaults.standard.string(forKey: "anchorH"), hNames.contains(h) { anchorH = h }
        if let v = UserDefaults.standard.string(forKey: "anchorV"), vNames.contains(v) { anchorV = v }

        buildPanel()
        buildStatusItem()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.sample()
        }
        Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.tick()
        }
        sample()
    }

    // MARK: 窗口

    func columnWidth() -> CGFloat { CGFloat(fontSize) * 1.45 }

    /// 字晕要往外散，窗口四边各留这么宽的余量，晕在碰到边界前就散没了
    func haloPad() -> CGFloat { ceil(CGFloat(fontSize) * 1.8) }

    func windowWidth() -> CGFloat {
        let cols: CGFloat = showNext ? 2 : 1
        let gap: CGFloat = showNext ? CGFloat(fontSize) * 0.62 : 0
        return ceil(columnWidth() * cols + gap + haloPad() * 2)
    }

    func targetSize() -> NSSize {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let pad = haloPad()
        let band = floor(vf.height * 0.76)
        return NSSize(width: windowWidth(), height: band + pad * 2)
    }

    /// 按「水平 + 垂直」两个锚点算窗口原点
    func originFor(size: NSSize, on screen: NSScreen) -> NSPoint {
        let vf = screen.visibleFrame
        let pad = haloPad()
        var x: CGFloat
        switch anchorH {
        case "left":   x = vf.minX + 34 - pad          // 文字左缘离屏左 34pt
        case "center": x = vf.minX + (vf.width - size.width) / 2
        default:       x = vf.maxX - 34 - size.width + pad  // 文字右缘离屏右 34pt
        }
        var y: CGFloat
        switch anchorV {
        case "top":    y = vf.maxY - size.height
        case "bottom": y = vf.minY
        default:       y = vf.minY + (vf.height - size.height) / 2
        }
        return NSPoint(x: x, y: y)
    }

    func targetFrame() -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let size = targetSize()
        return NSRect(origin: originFor(size: size, on: screen), size: size)
    }

    func buildPanel() {
        panel = NSPanel(contentRect: targetFrame(),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let bounds = panel.contentView!.bounds
        let config = WKWebViewConfiguration()
        web = WKWebView(frame: bounds, configuration: config)
        web.autoresizingMask = [.width, .height]
        web.setValue(false, forKey: "drawsBackground")
        web.wantsLayer = true
        web.layer?.backgroundColor = .clear

        panel.contentView?.addSubview(web)
        web.loadHTMLString(html, baseURL: nil)
        panel.orderFrontRegardless()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self = self else { return }
            self.applyStyle()
            self.currentIdx = -1
            self.tick()
        }
    }

    @objc func screenChanged() {
        panel.setFrame(targetFrame(), display: true)
    }

    // MARK: 位置

    let hNames = ["left", "center", "right"]
    let vNames = ["top", "middle", "bottom"]
    let lNames = ["scan", "reveal"]

    @objc func setAnchorH(_ sender: NSMenuItem) {
        anchorH = hNames[sender.tag]
        UserDefaults.standard.set(anchorH, forKey: "anchorH")
        rebuildMenuStates()
        panel.setFrame(targetFrame(), display: true)
    }

    @objc func setAnchorV(_ sender: NSMenuItem) {
        anchorV = vNames[sender.tag]
        UserDefaults.standard.set(anchorV, forKey: "anchorV")
        rebuildMenuStates()
        panel.setFrame(targetFrame(), display: true)
    }

    // MARK: 采样播放器

    // AppleScript 放到后台队列，等授权弹窗时不会把界面顶住
    let appleQueue = DispatchQueue(label: "local.xu.cijuan.applescript")

    func sample() {
        appleQueue.async { [weak self] in
            guard let self = self else { return }
            let source = """
            if application "Music" is running then
                tell application "Music"
                    if player state is playing then
                        set t to name of current track
                        set ar to artist of current track
                        set al to album of current track
                        set d to (duration of current track * 1000) as integer
                        set p to (player position * 1000) as integer
                        return t & tab & ar & tab & al & tab & (d as string) & tab & (p as string)
                    end if
                end tell
            end if
            return ""
            """
            guard let script = NSAppleScript(source: source) else { return }
            var err: NSDictionary?
            let result = script.executeAndReturnError(&err)
            let raw = result.stringValue ?? ""
            let code = (err?["NSAppleScriptErrorNumber"] as? Int) ?? 0
            DispatchQueue.main.async {
                if code == -1743 { self.showAuthHint(); return }
                if raw.isEmpty {
                    // 暂停：把位置冻在「暂停前一刻」的估计值上。
                    // 直接置 false 会让 estimatedPosition 退回最后一次采样点，画面往回跳一格。
                    if self.isPlaying {
                        self.basePosition = self.estimatedPosition
                        self.baseAt = Date()
                        self.isPlaying = false
                    }
                    return
                }
                let parts = raw.components(separatedBy: "\t")
                guard parts.count >= 5 else { return }
                let np = NowPlaying(
                    title: parts[0],
                    artist: parts[1],
                    album: parts[2],
                    duration: (Double(parts[3]) ?? 0) / 1000.0,
                    position: (Double(parts[4]) ?? 0) / 1000.0
                )
                self.nowPlaying = np
                let prevEst = self.estimatedPosition
                self.basePosition = np.position
                self.baseAt = Date()
                self.sampleCount += 1
                if self.sampleCount % 5 == 0 {
                    dbgLog("sample drift=\(String(format: "%.2f", np.position - prevEst)) pos=\(String(format: "%.2f", np.position))")
                }
                self.isPlaying = true
                self.loadLyricsIfNeeded(for: np)
            }
        }
    }

    var authHintShown = false
    func showAuthHint() {
        guard !authHintShown else { return }
        authHintShown = true
        let alert = NSAlert()
        alert.messageText = "需要授权读取 Apple Music"
        alert.informativeText = "系统拒绝了自动化权限。请到「系统设置 → 隐私与安全性 → 自动化」里，允许「词卷」控制「音乐」。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    // MARK: 进度与渲染

    var estimatedPosition: Double {
        isPlaying ? basePosition + Date().timeIntervalSince(baseAt) : basePosition
    }

    func tick() {
        guard let np = nowPlaying else { return }
        let pos = estimatedPosition
        // 时钟每拍都推，不分有没有歌词：纯音乐那个频谱要靠它分清「在放」还是「暂停」，
        // 以前这一句在下面的提前 return 之后，所以 title 状态永远收不到播放状态。
        web.evaluateJavaScript("setClock(\(pos), \(isPlaying ? "true" : "false"));")
        if lines.isEmpty {
            push(cur: np.title, next: np.artist, kind: "title")
            return
        }
        var idx = 0
        for (i, line) in lines.enumerated() {
            if line.time <= pos + 0.05 { idx = i } else { break }
        }
        if idx != currentIdx {
            currentIdx = idx
            let cur = lines[idx]
            let prev = idx > 0 ? lines[idx - 1].text : ""
            let next = idx + 1 < lines.count ? lines[idx + 1].text : ""
            let next2 = idx + 2 < lines.count ? lines[idx + 2].text : ""
            let fallback = idx + 1 < lines.count ? lines[idx + 1].time : cur.time + 8
            let t1 = cur.endTime > cur.time ? cur.endTime : fallback
            let nextT0 = idx + 1 < lines.count ? lines[idx + 1].time : t1 + 1
            push(prev: prev, cur: cur.text, next: next, next2: next2,
                 kind: "lyrics", idx: idx, t0: cur.time, t1: t1,
                 nextT0: nextT0, wt: cur.wt)
        }

        dbgTick += 1
        if dbgTick % 25 == 0 {
            web.evaluateJavaScript("typeof dbgProbe==='function'?dbgProbe():'nostart'") { v, e in
                dbgLog("probe \(v ?? "nil") clock=\(String(format: "%.2f", pos)) err=\(e == nil ? "-" : "e")")
            }
        }
    }

    /// 页面需要「上一句/当前/下一句/再下一句」四条，vier 列常驻才能做出整条滚动的效果
    func push(prev: String = "", cur: String, next: String, next2: String = "",
              kind: String, idx: Int = -1,
              t0: Double = 0, t1: Double = 0, nextT0: Double = 0, wt: [Double] = []) {
        let payload: [String: Any] = [
            "prev": prev, "cur": cur, "next": next, "next2": next2,
            "kind": kind, "idx": idx,
            "t0": t0, "t1": t1, "nextT0": nextT0, "wt": wt
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("render(\(json));")
    }

    func applyStyle() {
        let js = "setFont(\(Int(fontSize))); setTheme('\(themeName)'); setColumns(\(showNext)); setHalo('\(halo)'); setLayout('\(layoutMode)');"
        web.evaluateJavaScript(js)
        panel.setFrame(targetFrame(), display: true)
    }

    // MARK: 歌词抓取

    func loadLyricsIfNeeded(for np: NowPlaying) {
        let key = np.title + "|" + np.artist
        dbgLog("load? key=\(key) last=\(lastKey)")
        if key == lastKey { return }
        lastKey = key
        lines = []
        currentIdx = -1
        wordTimingActive = false
        quickShown = false
        quickKey = ""

        // 抢跑：本地缓存里有这首的整行歌词就先上屏，别让前奏干等着
        if let cached = cache[key] {
            let lrc = parseLRC(cached)
            if lrc.count >= 3 {
                quickShown = true
                quickKey = key
                lines = lrc
                currentIdx = -1
                wordTimingActive = lrc.contains { !$0.wt.isEmpty }
                dbgLog("quick \(np.title) lines=\(lrc.count)")
                tick()
            }
        }

        // 开播瞬间 Music 往往还没把歌词缓存写完，隔一会儿回来补几次
        for delay in [2.0, 5.0, 11.0, 22.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.upgradeWordTiming(np: np, key: key)
            }
        }

        // 先问 Apple 自己的 TTML，没有再问网易云的逐字
        dbgLog("enqueue resolve \(np.title)")
        lyricQueue.async { [weak self] in
            guard let self = self else { return }
            dbgLog("start resolve \(np.title)")
            let picked = self.resolveLyrics(np)
            dbgLog("done resolve \(np.title)")
            DispatchQueue.main.async {
                guard self.lastKey == key else { return }
                self.applyResolved(picked, np: np, key: key)
            }
        }
    }

    /// 在歌词队列上解析出最好的一份
    func resolveLyrics(_ np: NowPlaying) -> ResolvedLyrics {
        let apple = appleSet(for: np)
        if let apple = apple, apple.wordTimed { return .apple(apple) }

        let yrc = neteaseCachedYRC(for: np)
        if let yrc = yrc, let apple = apple,
           let merged = mergeWordTiming(appleLines: apple.lines, yrcRaw: yrc) {
            return .mixed(merged)
        }
        if apple == nil, let yrc = yrc {
            let lines = parseYRC(yrc)
            if lines.count >= 3 { return .mixed(lines) }
        }
        if let apple = apple { return .lineOnly(apple) }
        return .none
    }

    /// 网易云的 YRC 原文（带内存缓存）
    func neteaseCachedYRC(for np: NowPlaying) -> String? {
        let key = np.title + "|" + np.artist
        if let memo = neMemo[key] { return memo.isEmpty ? nil : memo }
        let raw = neteaseYRC(title: np.title, artist: np.artist, duration: np.duration) ?? ""
        if neMemo.count > 60 { neMemo.removeAll() }
        neMemo[key] = raw
        dbgLog("netease \(np.title) yrc=\(raw.count)")
        return raw.isEmpty ? nil : raw
    }

    func applyResolved(_ r: ResolvedLyrics, np: NowPlaying, key: String) {
        switch r {
        case .apple(let set):
            dbgLog("apply apple word lines=\(set.lines.count)")
            applyApple(set)
        case .mixed(let lines):
            dbgLog("apply mixed lines=\(lines.count)")
            applyLines(lines, word: true, source: "mixed")
        case .lineOnly(let set):
            dbgLog("apply apple lineOnly lines=\(set.lines.count)")
            loadFromNetwork(np: np, key: key, appleLine: set)
        case .none:
            loadFromNetwork(np: np, key: key, appleLine: nil)
        }
    }

    /// 换上一份歌词，并记录它是否带逐字
    func applyLines(_ ls: [LyricLine], word: Bool, source: String) {
        lines = ls
        currentIdx = -1
        wordTimingActive = word
        dbgLog("apply \(source) lines=\(ls.count) word=\(word)")
        tick()
    }

    /// 只在 appleQueue 上调用
    func appleSet(for np: NowPlaying, force: Bool = false) -> AppleLyricSet? {
        let key = np.title + "|" + np.artist
        if force { appleMemo.removeValue(forKey: key) }
        if let memo = appleMemo[key] { return memo }
        if appleEntries.isEmpty || Date().timeIntervalSince(appleIndexAt) > 60 {
            appleEntries = scanAppleIndex()
            appleIndexAt = Date()
        }
        if let set = tryApple(np, key: key) { return set }

        // 不再原地等 Music 写缓存：开播瞬间十有八九还没写完，阻塞在这里
        // 只会让前奏空着。交给 2/5/11/22 秒的补抓兜底。
        dbgLog("miss \(np.title) / \(np.artist) idx=\(appleEntries.count)")
        return nil
    }

    private func tryApple(_ np: NowPlaying, key: String) -> AppleLyricSet? {
        guard let entry = pickAppleEntry(appleEntries,
                                         title: np.title,
                                         artist: np.artist,
                                         duration: np.duration),
              let set = appleLyrics(entry) else { return nil }
        dbgLog("hit \(np.title) -> \(entry.title) / \(entry.artist) word=\(set.wordTimed) lines=\(set.lines.count)")
        if appleMemo.count > 40 { appleMemo.removeAll() }
        appleMemo[key] = set
        return set
    }

    /// 当前这一份是不是已经带逐字时间了
    var hasWordTiming: Bool { lines.contains { !$0.wt.isEmpty } }

    /// 开播时可能缓存还没写，后面补抓：拿到逐字就悄悄换上去
    func upgradeWordTiming(np: NowPlaying, key: String) {
        guard lastKey == key, !wordTimingActive else { return }
        lyricQueue.async { [weak self] in
            guard let self = self, self.lastKey == key, !self.wordTimingActive else { return }

            self.appleIndexAt = .distantPast          // 强制重扫，文件可能刚落地
            self.appleMemo.removeValue(forKey: np.title + "|" + np.artist)
            let picked = self.resolveLyrics(np)
            guard picked.isWordTimed else { return }
            DispatchQueue.main.async {
                guard self.lastKey == key, !self.wordTimingActive else { return }
                dbgLog("upgrade \(np.title)")
                self.applyResolved(picked, np: np, key: key)
            }
        }
    }

    func applyApple(_ set: AppleLyricSet) {
        lines = set.lines
        currentIdx = -1
        wordTimingActive = set.wordTimed
        tick()
    }

    func loadFromNetwork(np: NowPlaying, key: String, appleLine: AppleLyricSet?) {
        if let cached = cache[key] {
            let lrc = parseLRC(cached)
            if !lrc.isEmpty {
                // 抢跑已经把同一份摆上去了，又没拿到更准的行边界，就别重建
                if quickShown, quickKey == key, appleLine == nil {
                    dbgLog("skip quick-same \(np.title)")
                    return
                }
                adopt(lrc: lrc, raw: nil, key: key, appleLine: appleLine, np: np)
                return
            }
        }
        if key == fetchedKey {
            if let appleLine = appleLine { applyApple(appleLine) }
            return
        }
        fetchedKey = key
        fetchLyrics(np) { [weak self] raw in
            guard let self = self, self.lastKey == key else { return }
            let lrc = raw.map { parseLRC($0) } ?? []
            if lrc.isEmpty && appleLine == nil {
                // 网络也没抓到，就别把已经抢跑出来的歌词顶成歌名
                if !self.quickShown {
                    self.push(cur: np.title, next: np.artist, kind: "title")
                }
                return
            }
            self.adopt(lrc: lrc, raw: raw, key: key, appleLine: appleLine, np: np)
        }
    }

    /// 选更细的那一份：有逐字就用逐字，没有就用 Apple 的行边界
    func adopt(lrc: [LyricLine], raw: String?, key: String,
               appleLine: AppleLyricSet?, np: NowPlaying) {
        let wordSynced = lrc.contains { !$0.wt.isEmpty }
        dbgLog("adopt \(np.title) lrc=\(lrc.count) wordSynced=\(wordSynced) appleLine=\(appleLine != nil)")
        if wordSynced || appleLine == nil {
            guard !lrc.isEmpty else {
                if let appleLine = appleLine { applyApple(appleLine) }
                return
            }
            lines = lrc
            if let raw = raw {
                cache[key] = raw
                if cache.count > 300 { cache.removeAll() }
                UserDefaults.standard.set(cache, forKey: "lrcCache")
            }
            currentIdx = -1
            tick()
        } else if let appleLine = appleLine {
            // 屏幕上已经是这一份 Apple 行级了，别再拆了重建
            if lines.count == appleLine.lines.count,
               lines.first?.text == appleLine.lines.first?.text,
               lines.last?.text == appleLine.lines.last?.text {
                return
            }
            applyApple(appleLine)
        }
    }

    func fetchLyrics(_ np: NowPlaying, done: @escaping (String?) -> Void) {
        let t = enc(np.title)
        let a = enc(np.artist)
        let al = enc(np.album)

        let lrclib = "https://lrclib.net/api/search?track_name=\(t)&artist_name=\(a)&album_name=\(al)"
        getJSON(lrclib) { obj in
            var best: (String, Double)? = nil
            if let arr = obj as? [[String: Any]] {
                for item in arr {
                    guard let synced = item["syncedLyrics"] as? String, !synced.isEmpty else { continue }
                    let dur = (item["duration"] as? Double) ?? 0
                    let diff = abs(dur - np.duration)
                    if best == nil || diff < best!.1 { best = (synced, diff) }
                }
            }
            if let best = best, best.1 < 12 {
                done(best.0)
                return
            }
            self.fetchFromNetEase(np, done: done)
        }
    }

    func fetchFromNetEase(_ np: NowPlaying, done: @escaping (String?) -> Void) {
        let q = enc(np.title + " " + np.artist)
        let searchURL = "https://music.163.com/api/search/get/web?s=\(q)&type=1&limit=5&offset=0"
        let headers = ["Referer": "https://music.163.com/", "User-Agent": browserUA]
        getJSON(searchURL, headers: headers) { obj in
            guard let dict = obj as? [String: Any],
                  let result = dict["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]],
                  let first = songs.first,
                  let sid = first["id"] as? Int else {
                done(nil)
                return
            }
            let lyricURL = "https://music.163.com/api/song/lyric?id=\(sid)&lv=1&kv=1&tv=-1"
            getJSON(lyricURL, headers: headers) { obj2 in
                guard let d = obj2 as? [String: Any],
                      let lrc = d["lrc"] as? [String: Any],
                      let text = lrc["lyric"] as? String, !text.isEmpty else {
                    done(nil)
                    return
                }
                done(text)
            }
        }
    }

    // MARK: 菜单栏

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = nil
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 1.5
            shadow.shadowOffset = .zero
            button.attributedTitle = NSAttributedString(
                string: "🎧",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 15),
                    .shadow: shadow
                ]
            )
            button.toolTip = "词卷 · 竖排歌词"
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "词卷 · 竖排歌词", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())

        let sizeItem = NSMenuItem(title: "字号", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for size in [18.0, 22.0, 26.0, 30.0] {
            let item = NSMenuItem(title: "\(Int(size)) pt", action: #selector(setSize(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(size)
            item.state = (Int(fontSize) == Int(size)) ? .on : .off
            sizeMenu.addItem(item)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        let tcItem = NSMenuItem(title: "配色", action: nil, keyEquivalent: "")
        let tcMenu = NSMenu()
        for (idx, pair) in [("墨色", "ink"), ("纸色", "paper"), ("青瓷", "jade")].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(setTheme(_:)), keyEquivalent: "")
            item.target = self
            item.tag = idx
            item.state = (themeName == pair.1) ? .on : .off
            tcMenu.addItem(item)
        }
        tcItem.submenu = tcMenu
        menu.addItem(tcItem)

        let haloItem = NSMenuItem(title: "字晕", action: nil, keyEquivalent: "")
        let haloMenu = NSMenu()
        for (idx, pair) in [("无", "none"), ("墨晕", "ink"), ("光晕", "light"), ("浓墨", "heavy")].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(setHalo(_:)), keyEquivalent: "")
            item.target = self
            item.tag = idx
            item.state = (halo == pair.1) ? .on : .off
            haloMenu.addItem(item)
        }
        haloItem.submenu = haloMenu
        menu.addItem(haloItem)

        let layItem = NSMenuItem(title: "排版方式", action: nil, keyEquivalent: "")
        let layMenu = NSMenu()
        for (idx, pair) in [("逐字点亮", "scan"), ("逐词浮现", "reveal")].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(setLayoutMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = idx
            item.state = (layoutMode == pair.1) ? .on : .off
            layMenu.addItem(item)
        }
        layItem.submenu = layMenu
        menu.addItem(layItem)

        let colsItem = NSMenuItem(title: "双列显示", action: #selector(toggleColumns(_:)), keyEquivalent: "")
        colsItem.target = self
        colsItem.state = showNext ? .on : .off
        menu.addItem(colsItem)

        let posItem = NSMenuItem(title: "位置", action: nil, keyEquivalent: "")
        let posMenu = NSMenu()
        for (tag, title) in ["贴左", "居中", "贴右"].enumerated() {
            let item = NSMenuItem(title: title, action: #selector(setAnchorH(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.state = (hNames[tag] == anchorH) ? .on : .off
            posMenu.addItem(item)
        }
        posMenu.addItem(.separator())
        for (tag, title) in ["靠上", "垂直居中", "靠下"].enumerated() {
            let item = NSMenuItem(title: title, action: #selector(setAnchorV(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.state = (vNames[tag] == anchorV) ? .on : .off
            posMenu.addItem(item)
        }
        posItem.submenu = posMenu
        menu.addItem(posItem)

        menu.addItem(.separator())
        let reItem = NSMenuItem(title: "重新搜索歌词", action: #selector(refetch), keyEquivalent: "")
        reItem.target = self
        menu.addItem(reItem)

        let hideItem = NSMenuItem(title: "隐藏 / 显示", action: #selector(toggleVisible), keyEquivalent: "")
        hideItem.target = self
        menu.addItem(hideItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc func setSize(_ sender: NSMenuItem) {
        fontSize = Double(sender.tag)
        UserDefaults.standard.set(fontSize, forKey: "fontSize")
        rebuildMenuStates()
        applyStyle()
    }

    @objc func setTheme(_ sender: NSMenuItem) {
        themeName = ["ink", "paper", "jade"][sender.tag]
        UserDefaults.standard.set(themeName, forKey: "theme")
        rebuildMenuStates()
        applyStyle()
    }

    @objc func setHalo(_ sender: NSMenuItem) {
        halo = ["none", "ink", "light", "heavy"][sender.tag]
        UserDefaults.standard.set(halo, forKey: "halo")
        rebuildMenuStates()
        applyStyle()
    }

    @objc func setLayoutMode(_ sender: NSMenuItem) {
        layoutMode = lNames[sender.tag]
        UserDefaults.standard.set(layoutMode, forKey: "layout")
        rebuildMenuStates()
        applyStyle()
    }

    @objc func toggleColumns(_ sender: NSMenuItem) {
        showNext.toggle()
        UserDefaults.standard.set(showNext, forKey: "showNext")
        rebuildMenuStates()
        applyStyle()
    }

    @objc func refetch() {
        guard let np = nowPlaying else { return }
        cache.removeValue(forKey: lastKey)
        UserDefaults.standard.set(cache, forKey: "lrcCache")
        lastKey = ""
        fetchedKey = ""
        loadLyricsIfNeeded(for: np)
    }

    @objc func toggleVisible() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }

    func rebuildMenuStates() {
        guard let menu = statusItem.menu else { return }
        for item in menu.items {
            if item.title == "双列显示" { item.state = showNext ? .on : .off }
            if item.title == "位置" {
                for child in item.submenu?.items ?? [] {
                    if child.action == #selector(setAnchorH) {
                        child.state = (hNames[child.tag] == anchorH) ? .on : .off
                    }
                    if child.action == #selector(setAnchorV) {
                        child.state = (vNames[child.tag] == anchorV) ? .on : .off
                    }
                }
            }

            if let sub = item.submenu {
                for child in sub.items {
                    if item.title == "字号" { child.state = (child.tag == Int(fontSize)) ? .on : .off }
                    if item.title == "配色" {
                        let names = ["ink", "paper", "jade"]
                        child.state = (names[child.tag] == themeName) ? .on : .off
                    }
                    if item.title == "字晕" {
                        let names = ["none", "ink", "light", "heavy"]
                        child.state = (names[child.tag] == halo) ? .on : .off
                    }
                    if item.title == "排版方式" {
                        child.state = (lNames[child.tag] == layoutMode) ? .on : .off
                    }
                }
            }
        }
    }

    // MARK: HTML

    let html = """
    <!doctype html><html><head><meta charset="utf-8"><style>
    html,body{margin:0;padding:0;background:transparent;overflow:hidden;}
    *{-webkit-user-select:none;user-select:none;cursor:default;}
    #wrap{position:relative;height:100vh;padding:var(--pad,40px);box-sizing:border-box;overflow:hidden;}
    /* 三列排在一条带上，只露出右边两列。切句时整条右移一格：
       最右那列（刚唱完的）滑出窗口右缘并淡掉，下一句从左边补进主位。 */
    #strip{position:absolute;top:var(--pad,40px);right:var(--pad,40px);
           height:calc(100vh - var(--pad,40px) * 2);
           display:flex;flex-direction:row;gap:var(--gap,14px);
           transform:translateX(0);will-change:transform;}
    .colwrap{position:relative;height:100%;flex:0 0 auto;width:var(--cw,32px);}
    /* 左边第三列是为了「从左侧滑入」预置的，静止时它有一角还压在窗口左内边距里，
       露出来就成了「凭空多出一句」。所以平时整列隐形，滑动时再随位移淡入。
       用关键帧而不是过渡：关键帧的起点是固定的，不依赖前一帧的计算值。 */
    #w3{opacity:0;}
    #w3.in{animation:w3in 340ms ease-out both;}
    @keyframes w3in{from{opacity:0}to{opacity:1}}
    .stage{position:absolute;top:0;right:0;width:var(--cw,32px);will-change:transform;
           display:flex;flex-direction:row;justify-content:flex-end;align-items:flex-start;}
    /* mixed：汉字正立，拉丁字母整词侧躺，不会被拆成一竖列字母 */
    .col{writing-mode:vertical-rl;text-orientation:mixed;
         font-family:"Songti SC","STSong","Noto Serif CJK SC",serif;
         font-size:var(--fs,22px);letter-spacing:.08em;line-height:1.15;
         white-space:nowrap;text-shadow:var(--sh);flex:0 0 auto;
         transition:color .5s ease,opacity .5s ease,text-shadow .4s ease;}
    .col.dim{color:var(--c2);text-shadow:var(--sh2,none);}
    /* 亮字层：逐字/逐词独立点亮，不用任何遮罩，所以不会再出现矩形边界 */
    .col.lit{position:absolute;top:0;right:0;color:var(--c1);text-shadow:none;}
    .col.lit .w{opacity:0;
         /* 三层阴影的数量和参数与 .hot 完全一致，只有颜色透明度不同，
            这样「热字去光」和「下一个字亮起」可以插值过渡，光不会断掉 */
         filter:drop-shadow(0 0 .07em rgba(255,255,255,0))
                drop-shadow(0 0 .20em rgba(255,255,255,0))
                drop-shadow(0 0 .48em rgba(255,255,255,0));
         transition:filter .20s ease;}
    .col.lit .w.done{opacity:1;}
    /* 正在唱的那一个：交界线上方是一条最亮的白光刃，往下随进度扫；
       字底停在普通亮色，所以唱完的那一刻字色不跳变，只有光慢慢退掉。 */
    .col.lit .w.hot{opacity:1;color:transparent;
         background-image:linear-gradient(to bottom,
             var(--c1) 0,
             var(--c1) calc(var(--py,0px) - 11px),
             var(--sp, #fff) calc(var(--py,0px) - 5px),
             var(--sp, #fff) calc(var(--py,0px) - 1px),
             var(--c1) var(--py,0px),
             rgba(255,255,255,0) calc(var(--py,0px) + 6px));
         -webkit-background-clip:text;background-clip:text;
         -webkit-text-fill-color:transparent;
         filter:drop-shadow(0 0 .07em var(--hl,rgba(255,255,255,.85)))
                drop-shadow(0 0 .20em var(--glow))
                drop-shadow(0 0 .48em var(--glow));}
    .colwrap.fade{-webkit-mask-image:linear-gradient(to bottom,
        rgba(0,0,0,0) 0%,rgba(0,0,0,.35) 3%,rgba(0,0,0,.86) 12%,#000 26%,#000 100%);
        -webkit-mask-size:600% 100%;-webkit-mask-position:50% 0;-webkit-mask-repeat:no-repeat;}
    /* 间奏：字沉下去，中间三颗点按进度点亮 */
    #cstage.rest .col{opacity:.10;}
    .dots{position:absolute;top:50%;right:calc(var(--pad,40px) + var(--cw,32px) / 2);
          transform:translate(50%,-50%);pointer-events:none;
          display:flex;flex-direction:column;align-items:center;
          gap:calc(var(--fs,22px) * .30);opacity:0;transition:opacity .45s ease;}
    .dots.on{opacity:1;}
    .dots i{width:calc(var(--fs,22px) * .17);height:calc(var(--fs,22px) * .17);
            border-radius:50%;background:var(--c2);
            transition:background .4s ease,box-shadow .4s ease;}
    .dots i.on{background:var(--c1);box-shadow:0 0 .34em var(--glow);}
    body[data-kind="title"] #curDim{color:var(--c1);letter-spacing:.14em;}
    body[data-kind="title"] #w2 .col{font-size:calc(var(--fs,22px) * .62);letter-spacing:.1em;}
    body[data-kind="idle"] .col{opacity:0;}
    /* ---- 间奏字符流：只在逐词浮现这套里出现，用一串随机字把没有歌词的空档填住 ----
       形态是一串珠子：贴着窗口底边长出来，头上一颗炸掉，整串往上合拢一格，尾巴再补一颗。 */
    #restcol{position:absolute;top:var(--pad,40px);right:var(--pad,40px);
             width:calc(var(--cw,32px) + 2px);height:auto;
             pointer-events:none;display:none;opacity:0;transition:opacity .45s ease;}
    body[data-layout="reveal"] #restcol.on{display:block;opacity:1;}
    /* 珠链是从歌词同一行起手的，再叠着一句 10% 的残影就糊了——这套里让旧句整个退干净 */
    body[data-layout="reveal"] #cstage.rest .col{opacity:0;}

    /* ---- 纯音乐：文字棍频谱 ----
       跟珠链同一段高度、同一个节奏：12 行，底下进新的、顶上炸掉，整串往上走。
       每行的棍用「重右半」U+257A +「重横」U+2501 拼，棍长精确到半格。
       放在歌名那一列的左边：歌名照旧竖排，频谱从它左手边向左长出去。 */
    #spec{position:absolute;top:var(--pad,40px);
          right:calc(var(--pad,40px) + var(--cw,32px) + var(--gap,14px));
          width:calc(var(--fs,22px) * 1.06);height:auto;
          pointer-events:none;display:none;opacity:0;transition:opacity .50s ease;}
    body[data-kind="title"] #spec.on{display:block;opacity:1;}
    #spec .sb{position:absolute;top:0;right:0;width:100%;text-align:right;white-space:nowrap;
          display:block;font-family:"Songti SC","STSong","Noto Serif CJK SC",serif;
          font-size:var(--fs,22px);line-height:1;letter-spacing:0;
          color:var(--c1);text-shadow:var(--sh2,none);opacity:.92;}
    /* 棍头那一小截：还是同一个「━」，只是把盒子掐窄、把剩下的裁掉。
       制表符里的「半格线」U+257A/U+2576 在宋体里其实被画成实心方块，接头是个疙瘩，不能用。 */
    #spec .tip{display:inline-block;height:1em;line-height:1;overflow:hidden;
          vertical-align:top;white-space:nowrap;}
    #restcol .rg{position:absolute;top:0;right:0;width:100%;text-align:right;
             display:block;font-family:"Songti SC","STSong","Noto Serif CJK SC",serif;
             font-size:var(--fs,22px);line-height:1;letter-spacing:0;
             color:var(--c1);text-shadow:var(--sh2,none);opacity:0;
             will-change:transform,opacity;}

    /* ---- 逐词浮现：完全独立的一套，不借三列横移 ----
       只留当前一列：左边那句预览、切句时的整条横移，在这里一律不出现。
       每个词在唱到的时刻从窗口下方升起，落到自己的格子里，句子从上往下拼起来。
       未唱的词留在 DOM 里占位（不可见），所以句子长短一开始就定了，浮现时不会挤动。 */
    body[data-layout="reveal"] #w2,
    body[data-layout="reveal"] #w3{display:none !important;}
    body[data-layout="reveal"]:not([data-kind="title"]) #curDim{opacity:0;}
    /* inline-block 是必须的：transform 对普通行内盒（display:inline）不生效，
       之前写成 <span> 时 translateY 被浏览器直接忽略，只剩透明度在变，
       看着就是「字在原地淡入」。 */
    body[data-layout="reveal"] .col.lit .w{
        display:inline-block;vertical-align:top;
        opacity:0;transform:translateY(var(--dy,680px));
        transition:none;filter:none;background-image:none;
        will-change:transform,opacity;}
    /* 切换排版时可能残留扫描态的类，防御性地把它们拉回纯亮色 */
    body[data-layout="reveal"] .col.lit .w.done,
    body[data-layout="reveal"] .col.lit .w.hot{
        color:var(--c1);-webkit-text-fill-color:currentColor;background-image:none;filter:none;}
    /* ---- 切句退场：旧句在浮层里碎掉，本体立刻换新句 ----
       浮层用 fixed，碎片坐标直接取 viewport 坐标，不参与任何列的布局；
       文字样式单独声明，不继承列上的 writing-mode，避免被排成横排。 */
    #ghost{position:fixed;left:0;top:0;width:100%;height:100%;
           pointer-events:none;z-index:9;will-change:transform;}
    #ghost .frag{position:absolute;overflow:hidden;
           transform:translate(0,0);opacity:1;
           will-change:transform,opacity;}
    #ghost .frag > span{position:absolute;left:0;
           writing-mode:vertical-rl;text-orientation:mixed;
           font-family:"Songti SC","STSong","Noto Serif CJK SC",serif;
           font-size:var(--fs,22px);letter-spacing:.08em;line-height:1.15;
           white-space:nowrap;color:var(--c1);text-shadow:var(--sh);
           -webkit-text-fill-color:currentColor;}
    /* 刚落位的词：整字先暗一档，一道白光从上往下扫，扫过的部分点亮成全亮色，
       扫完正好整字亮透，光晕同时退掉。深色主题里字本就接近纯白，
       只加白光看不出来，所以用「暗→亮」的填充来表现光。
       --py 是光带位置，--cd 是未扫到的暗色，--hlg/--glw 是光晕。 */
    body[data-layout="reveal"] .col.lit .w.glow{
        color:transparent;
        background-image:linear-gradient(to bottom,
            var(--c1) 0,
            var(--c1) calc(var(--py,0px) - 9px),
            var(--sp,#fff) calc(var(--py,0px)),
            var(--cd,var(--c1)) calc(var(--py,0px) + 11px),
            var(--cd,var(--c1)) 100%);
        -webkit-background-clip:text;background-clip:text;
        -webkit-text-fill-color:transparent;
        text-shadow:0 0 .10em var(--hlg,transparent),
                   0 0 .28em var(--glw,transparent),
                   0 0 .58em var(--glw,transparent);}
    </style></head><body data-kind="idle">
    <div id="wrap">
      <div id="strip">
        <div class="colwrap" id="w3"><div class="stage"><div class="col dim"></div></div></div>
        <div class="colwrap" id="w2"><div class="stage"><div class="col dim"></div></div></div>
        <div class="colwrap" id="w1"><div class="stage" id="cstage">
          <div class="col dim" id="curDim"></div>
          <div class="col lit" id="curLit"></div>
        </div></div>
      </div>
      <div class="dots" id="dots"><i></i><i></i><i></i></div>
      <div id="restcol"></div>
      <div id="spec"></div>
    </div>
    <script>window.__err=[];window.onerror=function(m,src,l,c){window.__err.push(m+' @'+l+':'+c);};</script>
    <script>
    const themes={
      ink:{c1:'rgba(255,255,255,.97)',c2:'rgba(255,255,255,.42)',g:'rgba(255,255,255,.50)',
           s:'#ffffff',hl:'rgba(255,255,255,.86)'},
      paper:{c1:'rgba(28,26,24,.95)',c2:'rgba(28,26,24,.38)',g:'rgba(28,26,24,.30)',
           s:'rgba(16,14,12,1)',hl:'rgba(0,0,0,.50)'},
      jade:{c1:'rgba(198,244,228,.97)',c2:'rgba(198,244,228,.42)',g:'rgba(198,244,228,.55)',
           s:'rgba(242,255,251,1)',hl:'rgba(214,255,247,.90)'}
    };
    const halos={
      none:'none',
      ink:'0 0 .03em rgba(0,0,0,.95),0 0 .10em rgba(0,0,0,.80),0 0 .24em rgba(0,0,0,.60),0 0 .46em rgba(0,0,0,.42),0 0 .72em rgba(0,0,0,.20)',
      heavy:'0 0 .05em rgba(0,0,0,1),0 0 .16em rgba(0,0,0,.92),0 0 .34em rgba(0,0,0,.78),0 0 .66em rgba(0,0,0,.56),0 0 1.05em rgba(0,0,0,.30)',
      light:'0 0 .03em rgba(255,255,255,.90),0 0 .10em rgba(255,255,255,.80),0 0 .24em rgba(255,255,255,.60),0 0 .46em rgba(255,255,255,.42),0 0 .72em rgba(255,255,255,.20)'
    };
    const halos2={
      none:'none',
      ink:'0 0 .12em rgba(0,0,0,.58)',
      heavy:'0 0 .14em rgba(0,0,0,.70)',
      light:'0 0 .12em rgba(255,255,255,.55)'
    };
    const dimEl=document.getElementById('curDim'), litEl=document.getElementById('curLit');
    const stage=document.getElementById('cstage');
    const strip=document.getElementById('strip');
    const w1=document.getElementById('w1'), w2=document.getElementById('w2'), w3=document.getElementById('w3');
    const dots=document.getElementById('dots');
    const dotEls=dots?Array.from(dots.children):[];
    let curTheme='ink', curHalo='ink';
    function paint(){
      const t=themes[curTheme]||themes.ink;
      const s=document.documentElement.style;
      s.setProperty('--c1',t.c1);
      s.setProperty('--c2',t.c2);
      s.setProperty('--glow',t.g);
      s.setProperty('--sp',t.s||t.c1);
      s.setProperty('--hl',t.hl||t.g);
      s.setProperty('--sh',halos[curHalo]||halos.ink);
      s.setProperty('--sh2',halos2[curHalo]||halos2.ink);
    }
    function setTheme(n){curTheme=n;paint();}
    function setHalo(n){curHalo=n;paint();}
    function setFont(px){
      const s=document.documentElement.style;
      s.setProperty('--fs',px+'px');
      s.setProperty('--gap',Math.round(px*0.62)+'px');
      s.setProperty('--cw',Math.round(px*1.45)+'px');
      s.setProperty('--pad',Math.round(px*1.8)+'px');
      requestAnimationFrame(()=>{ if(kind==='lyrics'){ layoutChars(); measure(); }
                                  else if(specOn){ specEnd(); specBegin(); } });
    }
    function setColumns(on){ w2.style.display = on?'':'none'; }
    // 排版方式：切换时按同一份数据重建，避免残留上一种状态的字形
    function setLayout(n){
      const changed = (layoutMode!==n);
      layoutMode=n;
      document.body.dataset.layout=n;
      clearGhost();      // 切换排版时正在退场的碎片不属于任何一套，直接收掉
      finishGlow();      // 扫到一半的光同样作废，别让字停在半暗
      restEnd();         // 字符流只属于逐词浮现
      specEnd();         // 频谱也一样，切排版时整层重建
      if(changed && kind==='lyrics' && lastState){
        lastIdx=-100;
        render(lastState);
      }
    }
    function pxVar(n){ return parseFloat(getComputedStyle(document.documentElement).getPropertyValue(n))||0; }
    function setText(el, text){
      const c=el.querySelector('.col');
      if(c) c.textContent=text||'';
    }

    // 时钟：Swift 每 0.12 秒推一次，页面自己插值补帧
    // 暂停时必须彻底冻结：否则页面还在往前跑，每 0.12 秒又被拉回同步值，
    // 热字的字内进度就在「满—回零」之间来回冲刷，看着就是一闪一闪。
    // 播放中也不无脑硬对齐：偏差小于 0.25 秒只软纠偏，避免每拍一次可见回跳。
    let syncPos=0, syncAt=performance.now(), paused=false;
    function setClock(p, playing){
      if(playing===false){
        paused=true;
        syncPos=p; syncAt=performance.now();
        clearGhost();    // 暂停时把还在散的碎片收掉，画面干净
        if(kind==='lyrics'){ paintAt(p); paintScroll(p); updateRest(p); }
        finishGlow();    // 扫到一半的光就地收尾，别让字停在半暗
        return;
      }
      paused=false;
      const t=performance.now();
      const cur=syncPos+(t-syncAt)/1000;
      const d=p-cur;
      if(Math.abs(d)>0.25){ syncPos=p; syncAt=t; return; }   // 切歌、拖进度条：硬对齐
      syncPos=cur+d*(d>0?0.5:0.15);                          // 日常采样：软纠偏，不回退
      syncAt=t;
    }
    function nowPos(){ return paused ? syncPos : syncPos + (performance.now()-syncAt)/1000; }

    let starts=[], toks=[], tops=[], heights=[], charsArr=[], kind='idle', t0=0, t1=0, nextT0=0;
    let totalH=0, overflow=0, hotIdx=-1, interlude=false;
    let leadAt=[];
    let dys=[];
    const RISE=0.9;
    let layoutMode='scan';

    // 一句话拆成三种单元：汉字一字，英文整词，空格只占位
    function tokenize(chars){
      const out=[]; let i=0;
      const wordCh=/[A-Za-z0-9'’&.,!?-]/;
      while(i<chars.length){
        const c=chars[i];
        if(c===' '||c==='　'){ out.push({k:'sp',s:' ',a:i,b:i+1}); i++; continue; }
        if(/[A-Za-z0-9]/.test(c)){
          let j=i+1;
          while(j<chars.length && wordCh.test(chars[j])) j++;
          out.push({k:'w',s:chars.slice(i,j).join(''),a:i,b:j}); i=j; continue;
        }
        out.push({k:'c',s:c,a:i,b:i+1}); i++;
      }
      return out;
    }

    // 量每个单元在页面上的位置（亮字层和暗字层字宽一致，量一边就够）
    function layoutChars(){
      tops=[]; heights=[];
      const base=stage.getBoundingClientRect().top;
      // 量之前先把 transform 清掉：浮现模式下词身上挂着 translateY，
      // 不清就会量到「飞行途中」的坐标，起飞线跟着往上漂，位移量越算越小，
      // 最后看起来就是字在原地淡入。统一在同一任务里改回来，中间不会重绘。
      const saved=[];
      for(const tk of toks){
        if(!tk.el) continue;
        saved.push([tk.el, tk.el.style.transform]);
        tk.el.style.transform='none';
      }
      totalH=dimEl.getBoundingClientRect().height;
      for(let i=0;i<toks.length;i++){
        const tk=toks[i];
        if(tk.k==='sp'||!tk.el){ tops.push(null); heights.push(0); continue; }
        const r=tk.el.getBoundingClientRect();
        tops.push(r.top-base); heights.push(r.height||0);
      }
      for(const [el,t] of saved) el.style.transform=t;
    }

    // 起飞线：一条固定的水平线（y≈720），x 与字列完全对齐，所以只有垂直运动。
    // 句子长到句尾逼近这条线时，就把线再往下推，保证它永远在本句之外（可以到屏幕外）。
    function setRiseVector(){
      const base=w1.getBoundingClientRect().top;
      let bottom=0;
      for(let i=0;i<toks.length;i++){
        const t=tops[i];
        if(t==null) continue;
        bottom=Math.max(bottom, t+(heights[i]||0));
      }
      const line=Math.max(720, base+bottom+120);
      dys=[];
      for(let i=0;i<toks.length;i++){
        const tk=toks[i];
        if(tk.k==='sp'||!tk.el) continue;
        const t=tops[i];
        if(t==null) continue;
        const dy=Math.max(40,line-(base+t));
        dys[i]=dy;
        tk.el.style.setProperty('--dy',dy.toFixed(0)+'px');
      }
    }

    function buildLine(text,start,end,wt){
      stage.style.transform='translateY(0)';
      dimEl.textContent='';
      litEl.textContent='';
      hotIdx=-1;
      glowSet.clear();   // 换句后旧词已不在 DOM 里，光跟着作废
      const chars=Array.from(text);
      charsArr=chars;
      restPoolAdd(chars);        // 间奏用的随机字就从这个池子里取
      if(wt && wt.length===chars.length){ starts=wt.slice(); }
      else {
        const dur=Math.max(0.6,end-start);
        starts=chars.map((_,i)=>start+dur*i/chars.length);
      }
      toks=tokenize(chars);
      // 两层用完全相同的单元结构，中英混排时才不会错位
      const fd=document.createDocumentFragment(), fl=document.createDocumentFragment();
      for(const tk of toks){
        const a=document.createElement('span');
        a.className='s';
        a.textContent=tk.s;
        fd.appendChild(a);
        const b=document.createElement('span');
        b.className=(tk.k==='sp')?'w sp':'w';
        // 空格在 inline-block 里会被折叠成零宽（英文会粘成 Iwillbethere），
        // 改用不折叠的 nbsp，占位宽度和空格一致。
        b.textContent=(tk.k==='sp')?String.fromCharCode(160):tk.s;
        tk.el=b;
        fl.appendChild(b);
      }
      dimEl.appendChild(fd);
      litEl.appendChild(fl);
      // 提前一个词：某个词的浮现由「前一个词开口」触发。
      // 动画在走，所以等它落到位置上，正好是它自己该被唱的时刻。
      leadAt=[];
      let prevS=null;
      for(const tk of toks){
        if(tk.k==='sp'){ leadAt.push(null); continue; }
        const s=starts[tk.a];
        leadAt.push(prevS===null?s:prevS);
        prevS=s;
      }
    }

    function endOf(i){
      if(i+1<starts.length) return Math.max(starts[i+1], starts[i]+0.05);
      return Math.max(starts[i]+0.30, t1);
    }

    // 一个单元唱到哪：同词内字符时间相同就往后找真正更晚的那个。
    // 空格不算「唱完」——光要一直留到下一个真正有声音的字开口，否则每过一个空格就闪一下。
    function endOfTok(tk,s){
      let j=tk.b;
      while(j<starts.length && (starts[j]<=s+0.001 || charsArr[j]===' ' || charsArr[j]==='　')) j++;
      if(j<starts.length) return starts[j];
      return Math.max(s+0.30,t1);
    }

    // 逐单元点亮：唱过的钉死为亮，正在唱的那个做字内上下渐变
    function paintAt(p){
      if(!toks.length) return;
      if(layoutMode==='reveal'){ paintReveal(p); return; }
      let seenHot=false;
      for(let i=0;i<toks.length;i++){
        const tk=toks[i];
        if(tk.k==='sp') continue;
        const s=starts[tk.a];
        if(s===undefined) continue;
        const e=endOfTok(tk,s);
        if(p>=e){
          if(tk.el.className!=='w done') tk.el.className='w done';
          if(hotIdx===i) hotIdx=-1;
          continue;
        }
        // 还没到、或已经有过热字了：一律压回暗态（拖回进度时不会留残亮）
        if(p<=s || seenHot){
          if(tk.el.className!=='w') tk.el.className='w';
          continue;
        }
        seenHot=true;
        if(hotIdx!==i){
          if(hotIdx>=0 && toks[hotIdx]) toks[hotIdx].el.className='w done';
          tk.el.className='w hot';
          hotIdx=i;
        }
        const h=heights[i]||0;
        const frac=Math.max(0,Math.min(1,(p-s)/(e-s)));
        tk.el.style.setProperty('--py',(frac*h).toFixed(1)+'px');
      }
    }

    // 逐词浮现：唱到哪，哪个词就从下方浮上来落到自己的位置上。
    // 用 class 切换（而不是逐帧改样式），浮现动画交给 CSS，拖回进度时直接消失不留尾。
    // 逐词浮现：位置完全由歌词时钟算，不用 CSS 动画。
    // 这样暂停时字会停在半空，拖进度条也能精确倒回去，不会自己跑完。
    // 每个词从 y≈720 那条线上生成，垂直往上走到自己的格子；所有词时长相同。
    function paintReveal(p){
      if(hotIdx!==-1) hotIdx=-1;
      for(let i=0;i<toks.length;i++){
        const tk=toks[i];
        if(tk.k==='sp'||!tk.el) continue;
        let s=leadAt[i];
        if(s===null||s===undefined) s=starts[tk.a];
        if(s===undefined) continue;
        let k=(p-s)/RISE;
        if(k<0) k=0; else if(k>1) k=1;
        if(k>=1 && tk._k===1) continue;      // 已经落位，不用再写
        tk._k=k;
        const e=1-Math.pow(1-k,4);            // 起手更冲，贴到句子上时明显慢下来
        const dy=dys[i]||0;
        tk.el.style.transform='translateY('+(dy*(1-e)).toFixed(1)+'px)';
        tk.el.style.opacity=(k<=0?0:(k<0.12?(k/0.12)*0.45:0.45+(k-0.12)/0.88*0.55)).toFixed(3);
      }
      paintGlow(p);
    }

    // 落位的词带一道扫光：字从暗被光填满，光晕同步退去。
    // 每个词的扫光时长固定（不按词间距压缩），所以快歌慢歌节奏一致；
    // 相邻两个词的光可以短暂并存，前一个扫完自然收掉，不会在交接的一瞬间被硬掐成一次闪烁。
    const SWEEP=0.46;
    const glowSet=new Map();   // el -> {i, bt}，同时最多两三个
    function resetGlowEl(el){
      el.classList.remove('glow');
      el.style.removeProperty('--py'); el.style.removeProperty('--cd');
      el.style.removeProperty('--hlg'); el.style.removeProperty('--glw');
    }
    // 把还在扫的光全部收尾（暂停、拖进度、换排版时用，避免字停在半暗）
    function finishGlow(){
      for(const el of glowSet.keys()) resetGlowEl(el);
      glowSet.clear();
    }
    // 按比例压暗一个颜色（主题里的光晕是 rgba 字符串）
    function fadeCol(s,a){
      if(!s) return 'transparent';
      const i=s.indexOf('('), j=s.indexOf(')');
      if(i<0||j<0) return s;                 // #ffffff 这类不处理
      const p=s.slice(i+1,j).split(',').map(v=>parseFloat(v));
      if(p.length<4) p.push(1);
      return 'rgba('+p[0]+','+p[1]+','+p[2]+','+(p[3]*a).toFixed(3)+')';
    }
    function paintGlow(p){
      if(kind!=='lyrics' || layoutMode!=='reveal'){ if(glowSet.size) finishGlow(); return; }
      // 新落位、光还没起过的词，加入扫光队列。
      // 每个词的光只定一次起点并记住（挂在元素上），之后不再重算——
      // 否则「与在扫的光错开」这一步会被反复叠加，把早就扫完的词又推回队列里重亮一次。
      for(let i=0;i<toks.length;i++){
        const tk=toks[i];
        if(tk.k==='sp'||!tk.el) continue;
        if(tk.el.__glowAt===undefined){
          let s=leadAt[i];
          if(s===null||s===undefined) s=starts[tk.a];
          if(s===undefined) continue;
          let done=s+RISE;                       // 落位时刻
          // 开头的词可能都「没有前一个词可提前」，会撞在同一刻。
          // 撞上了就往后让一档，免得两个字一起暗、一起亮。
          let near=-1;
          for(let j=0;j<toks.length;j++){
            const o=toks[j].el;
            if(!o||o===tk.el||o.__glowAt===undefined) continue;
            if(Math.abs(o.__glowAt-done)<0.07) near=Math.max(near,o.__glowAt);
          }
          if(near>0) done=near+0.07;
          tk.el.__glowAt=done;
        }
        const bt=tk.el.__glowAt;
        if(!glowSet.has(tk.el) && p>=bt && p<bt+SWEEP) glowSet.set(tk.el,{i:i,bt:bt});
      }
      const th=themes[curTheme]||themes.ink;
      for(const [el,g] of [...glowSet]){
        if(!el.isConnected){ glowSet.delete(el); continue; }
        const u=(p-g.bt)/SWEEP;
        if(u>1 || u<0){ resetGlowEl(el); glowSet.delete(el); continue; }
        if(!el.classList.contains('glow')) el.classList.add('glow');
        const h=heights[g.i]||22;
        const ga=Math.max(0,1-u*1.15);           // 光晕全程缓慢退去，不提前断
        // 起手那一瞬整字还是亮的，随后才压暗——不然字落位会「啪」地暗一下再被点亮。
        // 光带同时从字头下来，看着就是光追着暗区把它填满。
        const cdA=0.50+0.50*Math.max(0,1-u/0.20);
        // 起点在字头之外，终点越过字尾一整个羽化宽，保证收尾时整字已亮透
        el.style.setProperty('--py',(-10+u*(h+36)).toFixed(1)+'px');
        el.style.setProperty('--cd',fadeCol(th.c1,cdA));
        el.style.setProperty('--hlg',ga>0?fadeCol(th.hl,ga):'transparent');
        el.style.setProperty('--glw',ga>0?fadeCol(th.g,ga):'transparent');
      }
    }

    // 长句：随唱到的位置把整列轻轻向上带，尾巴就露出来了
    function paintScroll(p){
      if(overflow<=0.5) return;
      let prog = t1>t0 ? (p-t0)/(t1-t0) : 1;
      prog = Math.max(0,Math.min(1,prog));
      stage.style.transform='translateY('+(-overflow*prog).toFixed(1)+'px)';
    }

    function measure(){
      overflow=Math.max(0, totalH - w1.clientHeight);
      w1.classList.toggle('fade', overflow>1);
      const c2=w2.querySelector('.col'), c3=w3.querySelector('.col');
      w2.classList.toggle('fade', !!c2 && c2.getBoundingClientRect().height > w2.clientHeight+1);
      w3.classList.toggle('fade', !!c3 && c3.getBoundingClientRect().height > w3.clientHeight+1);
    }

    // ---- 间奏：字沉下去；逐词浮现这套用一串随机字把空档填住 ----
    // 取字优先用这首歌已经唱过的字，所以间奏里的碎字看起来不像乱码，仍像这首歌。
    // 形态照祖玛那样：一串 12 颗珠子贴着底边长出来，头上一颗炸掉，整串往上合拢一格，
    // 尾巴从屏幕底下再补一颗进来。所以它一直在「流」，不是一列钉死在那儿的字。
    const restCol=document.getElementById('restcol');
    const restPool=new Set();
    const REST_SEATS=12;      // 链子长度：12 颗，大约半屏
    const REST_STEP=0.46;     // 每隔多久咬掉头上一颗
    const REST_SLIDE=0.30;    // 整串上移的时长（合拢那一下的手感）
    let restChain=[], restNext=0, restOn=false, restCell=26;

    function restPoolAdd(chars){
      for(const c of chars){
        const cp=c.codePointAt(0)||0;
        if(cp>=0x4E00 && cp<=0x9FA5) restPool.add(c);
      }
    }
    function pickRestChar(){
      const pool=restPool.size?Array.from(restPool):['嗯','啊','哦','唔','呀'];
      const last=restChain.length?restChain[restChain.length-1].ch:'';
      let c=pool[Math.floor(Math.random()*pool.length)], n=0;
      while(c===last && n++<8) c=pool[Math.floor(Math.random()*pool.length)];
      return c;
    }
    function restNode(){
      const el=document.createElement('span');
      el.className='rg';
      const ch=pickRestChar();
      el.textContent=ch;
      restCol.appendChild(el);
      restChain.push({el:el,ch:ch});
      return el;
    }
    function restBegin(p){
      const fs=parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--fs'))||22;
      restCell=Math.round(fs*1.16);       // 珠子挨着排，不留大空档
      restCol.style.height=(REST_SEATS*restCell)+'px';
      restCol.textContent='';
      restChain=[]; restOn=true;
      restCol.classList.add('on');
      for(let k=0;k<REST_SEATS;k++){
        const el=restNode();
        el.style.transition='none';
        el.style.transform='translateY('+(k*restCell)+'px)';
        el.style.opacity='0.94';
      }
      restNext=p+0.22;      // 一进来就先咬掉一颗，让人看到它是在动的
    }
    function restEnd(){
      if(!restOn) return;
      restOn=false;
      restCol.classList.remove('on');
      restCol.textContent='';
      restChain=[];
    }
    function restStep(){
      // 头上一颗炸开；碎片已经复制出去了，本体立刻让位（不能走淡出过渡，否则和碎片叠成重影）
      const head=restChain.shift();
      if(head){
        burstWord(head.el,0.94);
        head.el.style.transition='none';
        head.el.style.opacity='0';
        head.el.remove();
      }
      // 剩下的整串往上合拢一格
      for(let i=0;i<restChain.length;i++){
        const el=restChain[i].el;
        el.style.transition='transform '+REST_SLIDE+'s cubic-bezier(.22,.61,.36,1) .06s';
        el.style.transform='translateY('+(i*restCell)+'px)';
      }
      // 尾巴从屏幕底下补一颗上来
      const el=restNode();
      el.style.transition='none';
      el.style.transform='translateY('+(REST_SEATS*restCell)+'px)';
      el.style.opacity='0';
      requestAnimationFrame(()=>{
        el.style.transition='transform '+REST_SLIDE+'s cubic-bezier(.22,.61,.36,1) .06s,'
                         +'opacity .24s ease';
        el.style.transform='translateY('+((REST_SEATS-1)*restCell)+'px)';
        el.style.opacity='0.94';
      });
    }
    function restTick(p){
      if(!restOn || p<restNext) return;
      // 拖进度跳太远：不补播中间那几颗，重新起算
      if(p-restNext > REST_STEP*4){ restNext=p+REST_STEP; return; }
      let guard=0;
      while(p>=restNext && guard++<4){ restStep(); restNext+=REST_STEP; }
    }

    // ---- 纯音乐：文字棍频谱 ----
    // 一串 12 根棍，和间奏珠链在同一个竖直带里、同一个节奏往上走：
    // 底下进一根新的（长度=这一刻的能量），整串上移一格，顶上那根炸掉收场。
    // 每根棍都是一颗「重横」U+2501（满 em 宽、无接缝），装进窄盒子裁短，
    // 所以棍长永远不超过一个字宽，精度还能细到 1/8 字。
    const specEl=document.getElementById('spec');
    const SPEC_SEATS=12;
    const SPEC_STEP=0.46;      // 和珠链同拍：0.46 秒进一根
    const SPEC_SLIDE=0.30;
    let specChain=[], specNext=0, specOn=false, specCell=26, specT=0, specIdx=0;

    // 0..1 → 棍。一根棍最多一个字宽，所以只有一颗「━」，靠把盒子掐窄来控制长短，
    // 1/8 字（≈2.75px）一档，短到只剩一截、长到占满一个字。
    function specPaint(el, v){
      const q=Math.max(1,Math.min(8,Math.round(1+v*7)));
      el.textContent='';
      const tip=document.createElement('span');
      tip.className='tip';
      tip.style.width=(q/8)+'em';
      tip.textContent='━';
      el.appendChild(tip);
    }
    function specLevel(){
      const sw=0.5+0.5*Math.sin(specT*0.33+1.1);        // 六七秒一次的起伏，像一段乐句
      const accent=(specIdx%4===0)?0.24:0;              // 每四下一记重音，看出 4/4 的骨架
      const v=0.14+0.50*sw*(0.55+Math.random()*0.65)+accent+(Math.random()-0.5)*0.10;
      return Math.max(0.05,Math.min(1,v));
    }
    function specNode(v){
      const el=document.createElement('span');
      el.className='sb';
      specPaint(el, v);
      specEl.appendChild(el);
      specChain.push({el:el});
      return el;
    }
    // 棍是横的，切成三段要顺着长度切（burstWord 是竖着切的，对横棍只能切出一条线）
    function burstBar(el, op){
      const r=el.getBoundingClientRect();
      if(r.width<2 || r.height<2) return;
      const g=ghostLayer();
      const N=3, segW=r.width/N;
      for(let k=0;k<N;k++){
        const f=document.createElement('div');
        f.className='frag';
        f.style.left=(r.left+segW*k)+'px';
        f.style.top=r.top+'px';
        f.style.width=(segW+0.6)+'px';
        f.style.height=(r.height+1)+'px';
        const c=el.cloneNode(true);
        c.removeAttribute('style');
        // 克隆要按整条棍的宽度重画、再往左推，片段里才露出「这一段」而不是一个靠右的对齐头
        c.style.position='absolute'; c.style.right='auto'; c.style.left=(-segW*k)+'px';
        c.style.width=r.width+'px'; c.style.height=r.height+'px';
        c.style.writingMode='horizontal-tb'; c.style.letterSpacing='0';
        c.style.lineHeight='1'; c.style.textAlign='right';
        c.style.textShadow='var(--sh2,none)'; c.style.opacity=op;
        f.appendChild(c);
        g.appendChild(f);
        const dx=(Math.random()-0.5)*46;
        const dy=-(26+Math.random()*58);
        const rot=(Math.random()-0.5)*10;
        requestAnimationFrame(()=>{
          f.style.transition='transform '+SCATTER+'ms cubic-bezier(.18,.72,.32,1),'
                          +'opacity '+(SCATTER-60)+'ms linear';
          f.style.transform='translate('+dx.toFixed(1)+'px,'+dy.toFixed(1)+'px) rotate('+rot.toFixed(1)+'deg)';
          f.style.opacity='0';
        });
        setTimeout(()=>{ f.remove(); if(g.parentNode && !g.children.length) g.remove(); }, SCATTER+150);
      }
    }
    function specBegin(){
      if(specOn) return;
      const fs=parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--fs'))||22;
      specCell=Math.round(fs*1.16);
      specEl.style.height=(SPEC_SEATS*specCell)+'px';
      specEl.textContent='';
      specChain=[]; specOn=true; specT=0; specIdx=0;
      specEl.classList.add('on');
      // 先铺一列「走过一遍」的痕迹：越靠下越新，长度错开，看起来不是刚启动
      for(let k=0;k<SPEC_SEATS;k++){
        const el=specNode(0.18+0.5*Math.random()*(0.5+k/SPEC_SEATS));
        el.style.transition='none';
        el.style.transform='translateY('+(k*specCell)+'px)';
        el.style.opacity='0.92';
      }
      specNext=0.30;
    }
    function specEnd(){
      if(!specOn) return;
      specOn=false;
      specEl.classList.remove('on');
      specEl.textContent='';
      specChain=[];
    }
    function specStep(){
      const head=specChain.shift();
      if(head){ burstBar(head.el,0.92); head.el.style.transition='none'; head.el.remove(); }
      for(let i=0;i<specChain.length;i++){
        const el=specChain[i].el;
        el.style.transition='transform '+SPEC_SLIDE+'s cubic-bezier(.22,.61,.36,1) .06s';
        el.style.transform='translateY('+(i*specCell)+'px)';
      }
      const el=specNode(specLevel());
      specIdx++;
      el.style.transition='none';
      el.style.transform='translateY('+(SPEC_SEATS*specCell)+'px)';
      el.style.opacity='0';
      requestAnimationFrame(()=>{
        el.style.transition='transform '+SPEC_SLIDE+'s cubic-bezier(.22,.61,.36,1) .06s,'
                         +'opacity .24s ease';
        el.style.transform='translateY('+((SPEC_SEATS-1)*specCell)+'px)';
        el.style.opacity='0.92';
      });
    }
    function specTick(dt){
      if(!specOn) return;
      specT+=dt;
      if(paused){ specNext=specT+SPEC_STEP; return; }      // 暂停：冻住，不补播
      if(specT-specNext>SPEC_STEP*3){ specNext=specT+SPEC_STEP; return; }
      let guard=0;
      while(specT>=specNext && guard++<3){ specStep(); specNext+=SPEC_STEP; }
    }

    function hideDots(){
      interlude=false;
      stage.classList.remove('rest');
      dots.classList.remove('on');
      for(const d of dotEls) d.classList.remove('on');
    }
    function updateRest(p){
      const span=nextT0-t1;
      const on=(span>=2.2) && p>t1-0.02;
      const reveal=(layoutMode==='reveal');
      if(on!==interlude){
        interlude=on;
        stage.classList.toggle('rest', on);
      }
      // 逐词浮现这套里，中间那列已经被字符流占住了，三点让开
      dots.classList.toggle('on', on && !reveal);
      if(!on){
        for(const d of dotEls) d.classList.remove('on');
        restEnd();
        return;
      }
      const prog=Math.max(0,Math.min(1,(p-t1)/Math.max(0.1,span)));
      const lit=Math.min(3, 1+Math.floor(prog*3));
      for(let i=0;i<dotEls.length;i++) dotEls[i].classList.toggle('on', i<lit);
      if(reveal){
        if(!restOn) restBegin(p);
        restTick(p);
      } else restEnd();
    }

    // ---- 换句：整条带子右移一格，最右那列滑出窗口并淡掉 ----
    let slideTimer=0, pending=null, lastIdx=-100;
    let lastState=null;
    const SLIDE=380;

    function resetStrip(){
      strip.style.transition='none';
      strip.style.transform='translateX(0)';
      stage.style.transition='none';
      stage.style.opacity='1';
      // 第三列回到「还没进场」的状态：撤掉动画，立刻归零，不留淡出尾巴
      w3.classList.remove('in');
      w3.style.opacity='0';
    }
    function stopSlide(){
      if(slideTimer){ clearTimeout(slideTimer); slideTimer=0; }
      resetStrip();
    }
    function applySlots(s){
      buildLine(s.cur||'', s.t0||0, s.t1||0, s.wt);
      if(s.next) restPoolAdd(Array.from(s.next));   // 下一句的字先收进间奏用的池子
      setText(w2, s.next); setText(w3, s.next2);
      layoutChars(); measure(); setRiseVector();
      paintAt(nowPos()); paintScroll(nowPos());
    }
    function placeNow(s){
      stopSlide();
      clearGhost();      // 拖进度、切歌：正在散的碎片一律清掉，不留残影
      restEnd();         // 间奏字符流重新起算，免得停在旧的时刻上
      hideDots();
      applySlots(s);
    }
    function slideTo(s){
      pending=s;
      if(slideTimer){ clearTimeout(slideTimer); slideTimer=0; }
      resetStrip();
      void strip.offsetHeight;
      void w3.offsetWidth;   // 单独摸一下第三列，保证「撤掉动画」这一步已生效，淡入才会从头播
      const step=pxVar('--cw')+pxVar('--gap');
      strip.style.transition='transform '+SLIDE+'ms cubic-bezier(.22,.61,.36,1)';
      strip.style.transform='translateX('+step.toFixed(1)+'px)';
      stage.style.transition='opacity '+SLIDE+'ms ease';
      stage.style.opacity='0';
      // 第三列跟着位移一起淡入，看起来是从窗口左外滑进来的，而不是早就在那儿等着
      w3.classList.add('in');
      hideDots();
      slideTimer=setTimeout(()=>{
        slideTimer=0;
        // 归位和换内容必须同一帧做完，否则会看见跳一下
        resetStrip();
        const q=pending||s;
        applySlots(q);
                    }, SLIDE+10);
    }

    // ---- 切句退场：先整体上浮蓄力，再逐字炸成三段向上散开 ----
    // 旧句被复制到一个 fixed 浮层里退场，本体立刻换成新句：退场和入场并行，
    // 歌词节奏一点不耽误，也不会出现半秒空白。
    const FRAG=3;        // 每个字切成几段
    const LIFT=80;       // 蓄力时长(ms)
    const LIFT_PX=9;     // 蓄力上浮距离
    const STAGGER=7;     // 相邻字的起爆间隔(ms)
    const SCATTER=340;   // 单段散开时长(ms)
    let ghostTimer=0;

    function clearGhost(){
      if(ghostTimer){ clearTimeout(ghostTimer); ghostTimer=0; }
      const g=document.getElementById('ghost');
      if(g) g.remove();
    }

    function ghostLayer(){
      let g=document.getElementById('ghost');
      if(!g){ g=document.createElement('div'); g.id='ghost'; document.getElementById('wrap').appendChild(g); }
      return g;
    }

    // 单个字碎裂：切成 FRAG 段各自往上散掉。
    // 每片自带清理定时器，不用全局 ghostTimer——间奏里是一串字接连不断地炸。
    function burstWord(el, op){
      const r=el.getBoundingClientRect();
      if(r.width<1 || r.height<1) return;
      const g=ghostLayer();
      const segH=r.height/FRAG;
      for(let k=0;k<FRAG;k++){
        const f=document.createElement('div');
        f.className='frag';
        f.style.left=r.left+'px';
        f.style.top=(r.top+segH*k)+'px';
        f.style.width=(r.width+1)+'px';
        f.style.height=(segH+0.6)+'px';
        const c=el.cloneNode(true);
        c.removeAttribute('style');
        c.style.top=(-segH*k)+'px';
        // 间奏的字是整列宽、靠右画的，碎片盒只包住字本身，
        // 不把对齐方式带过来的话，炸开的瞬间字会整体左移十来像素。
        c.style.left='auto'; c.style.right='0'; c.style.width='100%';
        c.style.opacity=op;
        f.appendChild(c);
        g.appendChild(f);
        const dx=(Math.random()-0.5)*22;
        const dy=-(44+Math.random()*58+(FRAG-1-k)*8);
        const rot=(Math.random()-0.5)*14;
        requestAnimationFrame(()=>{
          f.style.transition='transform '+SCATTER+'ms cubic-bezier(.18,.72,.32,1),'
                          +'opacity '+(SCATTER-60)+'ms linear';
          f.style.transform='translate('+dx.toFixed(1)+'px,'+dy.toFixed(1)+'px)'
                           +' rotate('+rot.toFixed(1)+'deg)';
          f.style.opacity='0';
        });
        setTimeout(()=>{
          f.remove();
          if(g.parentNode && !g.children.length) g.remove();
        }, SCATTER+150);
      }
    }

    function shatterExit(){
      clearGhost();
      if(kind!=='lyrics') return;
      // 只抓已经露过面的词：还没出现的词位置在起飞线上，不该跟着碎
      // 亮度要乘上整列本身的不透明度：间奏时整列只有 0.10，碎片不能按全亮飞出来
      const base=parseFloat(getComputedStyle(litEl).opacity||'1');
      const words=[];
      for(const el of litEl.querySelectorAll('.w')){
        if(el.classList.contains('sp')) continue;
        const op=parseFloat(getComputedStyle(el).opacity||'0')*base;
        if(!(op>0.04)) continue;
        words.push({el:el, r:el.getBoundingClientRect(), op:op});
      }
      if(!words.length) return;

      const g=document.createElement('div');
      g.id='ghost';
      document.getElementById('wrap').appendChild(g);

      const frags=[];
      const n=words.length;
      for(let i=0;i<n;i++){
        const it=words[i], r=it.r;
        const segH=r.height/FRAG;
        for(let k=0;k<FRAG;k++){
          const f=document.createElement('div');
          f.className='frag';
          f.style.left=r.left+'px';
          f.style.top=(r.top+segH*k)+'px';
          f.style.width=(r.width+1)+'px';
          f.style.height=(segH+0.6)+'px';
          const c=it.el.cloneNode(true);
          c.removeAttribute('style');           // 丢掉飞行中的 transform，位置由碎片盒决定
          c.style.top=(-segH*k)+'px';
          c.style.opacity=it.op;
          f.appendChild(c);
          g.appendChild(f);
          frags.push({f:f,i:i,k:k});
        }
      }

      // 蓄力：整句轻轻抬起来，像被吸住再松开
      g.style.transition='transform '+LIFT+'ms cubic-bezier(.2,.8,.3,1)';
      requestAnimationFrame(()=>{ g.style.transform='translateY(-'+LIFT_PX+'px)'; });

      // 起爆：从句子末尾往前，一段接一段向上散开
      setTimeout(()=>{
        for(const o of frags){
          const f=o.f;
          const back=(n-1-o.i);                        // 句尾先炸
          const d=back*STAGGER + o.k*12;               // 上段比下段先走
          const dx=(Math.random()-0.5)*26;
          const dy=-(58 + Math.random()*72 + (FRAG-1-o.k)*10);
          const rot=(Math.random()-0.5)*16;
          f.style.transition='transform '+SCATTER+'ms cubic-bezier(.18,.72,.32,1) '+d+'ms,'
                           + 'opacity '+(SCATTER-50)+'ms linear '+d+'ms';
          f.style.transform='translate('+dx.toFixed(1)+'px,'+dy.toFixed(1)+'px)'
                           +' rotate('+rot.toFixed(1)+'deg)';
          f.style.opacity='0';
        }
      }, LIFT);

      ghostTimer=setTimeout(clearGhost, LIFT+SCATTER+n*STAGGER+180);
    }

    // 浮现模式换句：旧句碎掉，本体原地立刻换成新句。
    // 新句本来就是空白的，词一个个从下方升上来，自己把句子拼出来。
    function revealSwap(s){
      if(slideTimer){ clearTimeout(slideTimer); slideTimer=0; }
      strip.style.transition='none';
      strip.style.transform='translateX(0)';
      w3.classList.remove('in');
      w3.style.opacity='0';
      hideDots();
      shatterExit();                 // 先把旧句抓进浮层，再换内容
      stage.style.transition='none';
      stage.style.opacity='1';
      applySlots(s);
    }

    function render(s){
      lastState=s;
      const k=s.kind||'idle';
      if(k!=='lyrics'){
        kind=k; document.body.dataset.kind=kind;
        starts=[]; toks=[]; tops=[]; heights=[]; charsArr=[]; totalH=0; overflow=0; hotIdx=-1;
        lastIdx=-100;
        dimEl.textContent=s.cur||''; litEl.textContent='';
        stopSlide();
        clearGhost();
        finishGlow();
        restEnd();
        // 没有歌词的纯音乐：换成文字棍频谱；其余非歌词状态一律收掉
        if(k==='title') specBegin(); else specEnd();
        setText(w2, s.next); setText(w3, '');
        stage.style.transform='translateY(0)';
        w1.classList.remove('fade'); w2.classList.remove('fade'); w3.classList.remove('fade');
        hideDots();
        return;
      }
      kind='lyrics'; document.body.dataset.kind='lyrics';
      specEnd();
      t0=s.t0||0; t1=s.t1||t0+6; nextT0=s.nextT0||t1+1;
      const idx=(typeof s.idx==='number')?s.idx:-1;
      const cont=(idx>=0 && lastIdx>=0 && idx===lastIdx+1);
      lastIdx=idx;
      if(cont){ if(layoutMode==='reveal') revealSwap(s); else slideTo(s); } else placeNow(s);
    }

    function dbgProbe(){
      try{
        const p=nowPos();
        let idx=-1, frac=0;
        for(let k=0;k<starts.length;k++){
          if(p>=endOf(k)) continue;
          idx=k; frac=(p<=starts[k])?0:(p-starts[k])/(endOf(k)-starts[k]);
          break;
        }
        return JSON.stringify({pos:+p.toFixed(2),kind:kind,n:starts.length,
          first:starts.slice(0,6).map(v=>+v.toFixed(2)),
          t0:+t0.toFixed(2),t1:+t1.toFixed(2),idx:idx,frac:+frac.toFixed(2),
          toks:toks.length,hot:hotIdx,
          tk:toks.slice(0,40).map(t=>t.s).join('/'),
          dh:Math.round(dimEl.getBoundingClientRect().height),
          lh:Math.round(litEl.getBoundingClientRect().height),
          kids:litEl.children.length,dkids:dimEl.children.length});
      }catch(e){ return 'ERR '+e.message }
    }

    var specLast=0;
    (function loop(){
      const tms=performance.now();
      const dt=specLast?Math.min(0.10,(tms-specLast)/1000):0;
      specLast=tms;
      if(specOn) specTick(dt);
      if(kind==='lyrics' && !paused){ const p=nowPos(); paintAt(p); paintScroll(p); updateRest(p); }
      requestAnimationFrame(loop);
    })();

    paint();setFont(22);setColumns(true);
    </script></body></html>
    """
}

// MARK: - 入口

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
