/* ============================================================================
   词卷 —— 贴在桌面上的同步歌词
   ----------------------------------------------------------------------------
   它做什么：读 Apple Music 正在播的那首歌，找歌词，在一扇点不到、也不抢焦点的
   窄窗里跟着唱。窗口是 NSPanel（非激活、点击穿透），内容全部是 WKWebView 里的
   一段 HTML + CSS + JS。

   一首歌是怎么走完的：
     sample()   每 0.4 秒问一次 Music 的歌名/歌手/时长/进度（AppleScript）
     estimatedPosition  0.12 秒一帧，用「上次采样 + 已过时间」插值，暂停即冻住
     tick()     每帧把位置推给网页（setClock），网页自己决定画到哪
     fetchLyrics 先 lrclib，再网易云，最后翻 Apple Music 的本地 TTML 缓存
     parseLRC / AppleLyrics / NeteaseYRC  三种来源归一成 [LyricLine]，都带逐字时间

   四套版式（网页里叫 layoutMode，菜单里是「排版」）：
     scan    滚动：三列竖排，整条带子横移换句，逐字点亮
     reveal  逐词浮现：一行一句，词一个个浮上来
     card    预告信：一个字剪成一张纸片贴上去，长句顶上会叠出一小摞
     纯音乐 / 间奏：scan 与 reveal 有棍列 / 三点，card 让纸一张张塌下去，只余起头字

   改哪里看哪里：
     样式 → 本文件 HTML 字符串开头「样式目录」
     脚本 → 同一段开头「脚本目录」（十一节，逐节标了横幅）
     歌词源 → parseLRC / AppleLyrics.swift / NeteaseYRC.swift
     桌面窗口行为 → 「窗口」「位置」两节
     两个彩蛋（金箔字、信封印）→ 脚本第六节，概率写在 GOLD_P / STAMP_P

   分发给别人时注意：本机构建是 ad-hoc 签名（codesign --sign -），
   拷到别的机器上第一次打开会被 Gatekeeper 拦，需要右键「打开」一次，
   或先跑 xattr -dr com.apple.quarantine /Applications/词卷.app。
   第一次运行时系统会问「词卷 想要控制 Music」，必须点允许，否则读不到播放状态。
   ============================================================================ */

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
    // 空行的时间戳＝「这里没词了」。LRC 里间奏几乎都是这么标的（[01:52.976] 后面没字），
    // 它不是废行，是这一句真正唱完的地方。以前直接丢掉，结果上一句的结束时间只能取
    // 下一句的开始时间，整段间奏被摊进这一句——字一个一个慢慢贴，就是「拉长着唱」。
    var blanks: [Double] = []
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
        if text.isEmpty { blanks.append(contentsOf: times); continue }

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
    return fillEndTimes(out, blanks: blanks.sorted())
}

/// 这一句有多少「演唱单位」：一个汉字算 1，一个拉丁字母/数字算 0.18。
/// 标点、空格不算——它们不占拍子，算进去会把间奏误判成「句子还在唱」。
func speakUnits(_ text: String) -> Double {
    var han = 0.0, latin = 0.0
    for u in text.unicodeScalars {
        let v = u.value
        if (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) {
            han += 1
        } else if (0x30...0x39).contains(v) || (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) {
            latin += 1
        }
    }
    return han + latin * 0.18
}

/// 普通 LRC 只有行首时间，没有「这一句什么时候唱完」。
/// 以前直接把下一行的开始时间当结束——一旦下一行前面是间奏（常有四五秒甚至十几秒），
/// 整段空拍就被摊进这一句：字一个一个慢慢贴，纸片一路拖到间奏结束，
/// 看起来就是「上一句被拉长着唱」。间奏判定 span = nextT0 - t1 也因此恒等于 0，
/// 撕走那一套永远等不到触发条件。
///
/// 这里做两件事：
///  1. 用本曲「像正常换句」的那些行拟合一条「一句唱多久 = a + b × 字数」的线，
///     慢歌、快嘴各自量出自己的语速，不用写死一个拍子；
///  2. 行间隔远大于本曲典型行距（说明中间是间奏）时，结束时间取这条线的估计，
///     普通连唱仍然用下一行的开始时间——跟以前一模一样。
/// 估计宁可短一点：早了只是纸散得稍快，长了就是用户看到的那种「一句拖着唱」。
func fillEndTimes(_ lines: [LyricLine], blanks: [Double] = []) -> [LyricLine] {
    guard lines.count >= 2 else { return lines }
    var out = lines

    // 本曲的典型行距：拿它当尺子区分「正常换句」和「中间有空档」
    var gaps: [Double] = []
    for i in 0..<out.count - 1 {
        let g = out[i + 1].time - out[i].time
        if g > 0.4 && g < 9 { gaps.append(g) }
    }
    let medGap = gaps.isEmpty ? 2.6 : gaps.sorted()[gaps.count / 2]
    let thr = max(3.0, medGap * 1.45 + 0.6)

    // 拟合语速：只用看起来是正常换句、且没有自带结束时间的行
    var xs: [Double] = [], ys: [Double] = []
    for i in 0..<out.count - 1 {
        let g = out[i + 1].time - out[i].time
        guard g > 0.6, g < thr, out[i].endTime <= out[i].time else { continue }
        let u = speakUnits(out[i].text)
        guard u >= 1 else { continue }
        xs.append(u); ys.append(g)
    }
    var a = 1.35, b = 0.26              // 样本不够时的兜底：约一个字 0.26 秒
    if xs.count >= 6 {
        let n = Double(xs.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for i in 0..<xs.count {
            sxy += (xs[i] - mx) * (ys[i] - my)
            sxx += (xs[i] - mx) * (xs[i] - mx)
        }
        if sxx > 0.01 {
            b = min(0.6, max(0.06, sxy / sxx))
            a = min(2.6, max(0.5, my - b * mx))
        }
    }

    for i in 0..<out.count {
        let cur = out[i]
        if cur.endTime > cur.time { continue }        // TTML / YRC 自带结束时间，不动
        var est = a + b * speakUnits(cur.text)
        // 有逐字时间就以末字为准：末字开口 + 一个字的中位间隔，比字数估计更接近真实
        if cur.wt.count >= 2, let last = cur.wt.last {
            var gg: [Double] = []
            for j in 1..<cur.wt.count {
                let g = cur.wt[j] - cur.wt[j - 1]
                if g > 0 { gg.append(g) }
            }
            var med = 0.34
            if !gg.isEmpty { let s = gg.sorted(); med = s[s.count / 2] }
            est = max(est, (last - cur.time) + max(0.35, med))
        }
        est = min(14, max(1.6, est))
        let next = i + 1 < out.count ? out[i + 1].time : 0
        // 最准的信号：这一句和下一句之间那个空行时间戳。
        // LRC 的空行就写在「这一句唱完、后面没词了」的位置上，比任何估算都可靠。
        var brk: Double? = nil
        for b in blanks where b > cur.time + 0.6 && (next <= 0 || b < next - 0.05) {
            brk = b
            break
        }
        if let b = brk {
            out[i].endTime = b
        } else if next > cur.time && next - cur.time > thr {
            // 没有空行，但行间隔明显长于本曲的普通换句：按估计的演唱长度收住
            out[i].endTime = min(next - 0.35, cur.time + est)
        } else if next > cur.time {
            out[i].endTime = next
        } else {
            out[i].endTime = cur.time + est
        }
    }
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
    /// 自定义配色只存一个基色，页面上那五档（实字/暗字/光晕/频谱/高光）
    /// 全部由它按同一套衰减规则推出来，跟三套预设是同一套关系，不会配出脏色。
    var customHex: String = "#C6F4E4"
    /// 「自定义…」那一项要拿它换前面的色块小图
    var customThemeItem: NSMenuItem?
    /// 取色面板是否已经按我们的默认值配过一次（模式、透明度）
    var panelConfigured = false
    var halo: String = "ink"
    /// 排版方式 scan=逐字点亮（默认） reveal=逐词浮现
    var layoutMode: String = "scan"

    // ---- 频谱的能量从哪来 ----
    // rand：按 120 BPM 生成拍子，不碰任何权限（默认）
    // audio：Core Audio process tap 读真实响度 —— 需要「系统音频录制」授权，
    //        这一权限在词卷里唯一的用途就是画那列棍，不录音不落盘。
    var spectrumMode: String = "rand"
    let sNames = ["rand", "audio"]
    let spectrum = SpectrumTap()
    var lastTapTry = Date.distantPast
    /// 已经告诉页面的能量来源，避免每拍都往 JS 里塞同一个字符串
    var energySent = ""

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
        if let c = UserDefaults.standard.string(forKey: "customColor") { customHex = c }
        if let b = UserDefaults.standard.string(forKey: "halo") { halo = b }
        if let l = UserDefaults.standard.string(forKey: "layout"), lNames.contains(l) { layoutMode = l }
        if let sp = UserDefaults.standard.string(forKey: "spectrum"), sNames.contains(sp) { spectrumMode = sp }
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
            // 真实响度每 ~50ms 来一个 0..1 的数，直接转给页面上的棍列
            self.spectrum.onLevel = { [weak self] v in
                self?.web.evaluateJavaScript(String(format: "setLevel(%.3f);", v))
            }
            self.tick()
        }
    }

    @objc func screenChanged() {
        panel.setFrame(targetFrame(), display: true)
    }

    // MARK: 位置

    let hNames = ["left", "center", "right"]
    let vNames = ["top", "middle", "bottom"]
    let lNames = ["scan", "reveal", "card"]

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

    /// 让页面知道现在该用哪套能量：真实音频还没跑起来（没授权 / 刚启动）就用生成的，
    /// 页面那边两套数据同形，切换不会闪。
    func syncEnergy() {
        var want = "rand"
        if spectrumMode == "audio" {
            if !spectrum.running, Date().timeIntervalSince(lastTapTry) > 2 {
                lastTapTry = Date()
                _ = spectrum.start()
            }
            want = spectrum.running ? "audio" : "rand"
        } else if spectrum.running {
            spectrum.stop()
        }
        if want != energySent {
            energySent = want
            dbgLog("energy=\(want) mode=\(spectrumMode) running=\(spectrum.running)")
            web.evaluateJavaScript("setEnergy('\(want)');")
        }
    }

    func tick() {
        syncEnergy()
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
        // 先把自定义色推过去，再切主题：第一次切到 custom 时页面就已有色可用
        let js = "setCustomColor('\(customHex)'); setFont(\(Int(fontSize))); setTheme('\(themeName)'); setColumns(\(showNext)); setHalo('\(halo)'); setLayout('\(layoutMode)');"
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

        // 自定义：三套预设不动，底下单开一个入口。
        // 下拉菜单里塞不进真正的 RGB 滑杆（菜单会把鼠标事件吃掉），
        // 所以这里只负责「切到自定义 + 打开系统取色器」，调色交给 NSColorPanel。
        tcMenu.addItem(.separator())
        let customItem = NSMenuItem(title: "自定义…", action: #selector(openColorPanel(_:)), keyEquivalent: "")
        customItem.target = self
        customItem.tag = 3
        customItem.state = (themeName == "custom") ? .on : .off
        customItem.image = swatchImage(customHex)
        tcMenu.addItem(customItem)
        customThemeItem = customItem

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
        for (idx, pair) in [("逐字点亮", "scan"), ("逐词浮现", "reveal"), ("预告信", "card")].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(setLayoutMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = idx
            item.state = (layoutMode == pair.1) ? .on : .off
            layMenu.addItem(item)
        }
        layItem.submenu = layMenu
        menu.addItem(layItem)

        let specItem = NSMenuItem(title: "频谱数据源", action: nil, keyEquivalent: "")
        let specMenu = NSMenu()
        for (idx, pair) in [("生成（无需授权）", "rand"), ("真实音频（读系统声音）", "audio")].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(setSpectrumMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = idx
            item.state = (spectrumMode == pair.1) ? .on : .off
            specMenu.addItem(item)
        }
        specItem.submenu = specMenu
        menu.addItem(specItem)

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
        dismissColorPanel()
        rebuildMenuStates()
        applyStyle()
    }

    // MARK: 自定义配色

    /// 点「自定义…」：先切过去（页面立刻变成上次存下的颜色），再把取色器叫出来。
    @objc func openColorPanel(_ sender: NSMenuItem) {
        let firstEntry = (themeName != "custom")
        themeName = "custom"
        UserDefaults.standard.set(themeName, forKey: "theme")
        // 头一次进自定义，按基色的深浅替你选一次字晕；之后你手改过就不再插手
        if firstEntry { autoHaloFor(customHex) }
        rebuildMenuStates()
        applyStyle()
        presentColorPanel()
    }

    func presentColorPanel() {
        // 等菜单收完再叫面板：在菜单 action 里同步 makeKeyAndOrderFront，
        // 状态栏菜单关闭的过程会把它吞掉（面板不出现，但 target 已经设好了）
        DispatchQueue.main.async {
            let p = NSColorPanel.shared
            p.showsAlpha = false          // 透明度由那五档派生规则自己管，别让人手调出透明字
            p.isContinuous = true         // 拖动过程中每一帧都回传，边调边看
            if !self.panelConfigured {    // 第一次打开落在 RGB 滑杆上；之后你换到色轮/吸管就不再改
                p.mode = .RGB             // 「RGB 滑杆」那一页
                self.panelConfigured = true
            }
            p.setTarget(self)
            p.setAction(#selector(self.colorPicked(_:)))
            if let c = NSColor(hex: self.customHex) { p.color = c }
            NSApp.activate(ignoringOtherApps: true)
            p.makeKeyAndOrderFront(nil)
        }
    }

    /// 切回预设时把取色器关掉并解绑，免得它继续往页面推颜色
    func dismissColorPanel() {
        let p = NSColorPanel.shared
        p.setTarget(nil)
        if p.isVisible { p.orderOut(nil) }
    }

    @objc func colorPicked(_ sender: NSColorPanel) {
        guard themeName == "custom" else { return }
        guard let rgb = sender.color.usingColorSpace(.sRGB) else { return }
        let hex = String(format: "#%02X%02X%02X",
                         Int(round(rgb.redComponent * 255)),
                         Int(round(rgb.greenComponent * 255)),
                         Int(round(rgb.blueComponent * 255)))
        if hex == customHex { return }
        customHex = hex
        UserDefaults.standard.set(hex, forKey: "customColor")
        customThemeItem?.image = swatchImage(hex)
        // 只推颜色，不走 applyStyle：那里面带 setLayout/setFont，拖一下就把频谱棍和碎片
        // 全部重置一遍，拖动过程中整块画面会一直在闪。
        web.evaluateJavaScript("setCustomColor('\(hex)');")
    }

    /// 自定义色的深浅决定字晕方向：浅色字配墨晕，深色字配光晕
    func autoHaloFor(_ hex: String) {
        guard let c = NSColor(hex: hex)?.usingColorSpace(.sRGB) else { return }
        let lum = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        halo = (lum > 0.5) ? "ink" : "light"
        UserDefaults.standard.set(halo, forKey: "halo")
    }

    /// 菜单项前面那颗圆角色块，一眼看出当前自定义色是什么
    func swatchImage(_ hex: String) -> NSImage {
        let side: CGFloat = 14
        let img = NSImage(size: NSSize(width: side, height: side))
        img.lockFocus()
        let rect = NSRect(x: 0.5, y: 0.5, width: side - 1, height: side - 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        (NSColor(hex: hex) ?? .white).setFill()
        path.fill()
        NSColor(white: 0.5, alpha: 0.5).setStroke()
        path.lineWidth = 1
        path.stroke()
        img.unlockFocus()
        return img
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

    @objc func setSpectrumMode(_ sender: NSMenuItem) {
        spectrumMode = sNames[sender.tag]
        UserDefaults.standard.set(spectrumMode, forKey: "spectrum")
        rebuildMenuStates()
        energySent = ""
        if spectrumMode == "audio" {
            lastTapTry = Date()
            if !spectrum.start() { guideAudioPermission() }
        } else {
            spectrum.stop()
        }
        syncEnergy()
    }

    /// 授权引导。只在用户主动选了「真实音频」而建 tap 失败时出现一次，不反复弹。
    /// 开好之后重启程序就生效（macOS 对这类权限按进程缓存）。
    func guideAudioPermission() {
        let alert = NSAlert()
        alert.messageText = "读系统音频需要一次授权"
        alert.informativeText =
            "真实音频频谱要读正在播放的声音。这个权限在词卷里只用来算一个响度值、" +
            "画桌面上那列棍：不录音、不保存、不外传。读不到的时候，频谱会自动退回" +
            "生成的那套拍子，不会空着。\n\n" +
            "做法：在「系统设置 › 隐私与安全性 › 屏幕与系统音频录制」里勾上词卷，" +
            "然后退出并重新打开词卷。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "先用生成的")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
        }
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
        customThemeItem?.image = swatchImage(customHex)
        for item in menu.items {
            if item.title == "双列显示" { item.state = showNext ? .on : .off }
            if item.title == "频谱数据源" {
                for child in item.submenu?.items ?? [] {
                    if child.action == #selector(setSpectrumMode) {
                        child.state = (sNames[child.tag] == spectrumMode) ? .on : .off
                    }
                }
            }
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
                    if child.isSeparatorItem { continue }
                    if item.title == "字号" { child.state = (child.tag == Int(fontSize)) ? .on : .off }
                    if item.title == "配色" {
                        let names = ["ink", "paper", "jade", "custom"]
                        if child.tag < names.count {
                            child.state = (names[child.tag] == themeName) ? .on : .off
                        }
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
    /* ==========================================================================
       样式目录
         一 骨架         #wrap / #strip / 三列 / 逐字点亮（.col.lit .w）
         二 间奏与纯音乐 .dots 三点、#spec 与 #restcol 棍列
         三 逐词浮现     reveal 那一套，与三列完全独立
         四 切句退场     浮层容器 .flyw、碎片 .shard
         五 预告信       纸片、撕口、彩蛋（金箔 / 信印）、顶端纸摞
       颜色全部走 CSS 变量（--c1 / --c2 / --glow / --sh…），由脚本里的 setTheme 写入，
       所以换配色只改那边的表，不用动样式表。
       ========================================================================== */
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
    /* ---- 文字棍列：纯音乐的频谱、间奏的占位，同一副身板 ----
       12 行，行距 1.16 字，棍从右缘向左长，最长一个字宽。
       纯音乐时它靠在歌名左边，间奏时它站到歌词那一列——也就是下一句要出现的位置，
       所以读起来是同一列东西：先是棍，然后被飞上来的字顶掉。 */
    #spec, #restcol{position:absolute;top:var(--pad,40px);
          width:calc(var(--fs,22px) * 1.06);height:auto;
          pointer-events:none;display:none;opacity:0;transition:opacity .45s ease;}
    #spec{right:calc(var(--pad,40px) + var(--cw,32px) + var(--gap,14px));transition-duration:.50s;}
    #restcol{right:var(--pad,40px);}
    /* 这两列棍只属于「逐词浮现」。逐字点亮那套原样不动——那边纯音乐照旧只显示歌名与歌手。 */
    body[data-layout="reveal"] #spec.on,
    body[data-layout="reveal"] #restcol.on{display:block;opacity:1;}
    /* 间奏的棍列是从歌词同一行起手的，再叠着一句 10% 的残影就糊了——这套里让旧句整个退干净 */
    body[data-layout="reveal"] #cstage.rest .col{opacity:0;}

    #spec .sb, #restcol .sb{position:absolute;top:0;right:0;width:100%;text-align:right;white-space:nowrap;
          display:block;font-family:"Songti SC","STSong","Noto Serif CJK SC",serif;
          font-size:var(--fs,22px);line-height:1;letter-spacing:0;
          color:var(--c1);text-shadow:var(--sh2,none);opacity:.92;}
    /* 棍头那一小截：还是同一个「━」，只是把盒子掐窄、把剩下的裁掉。
       制表符里的「半格线」U+257A/U+2576 在宋体里其实被画成实心方块，接头是个疙瘩，不能用。 */
    #spec .tip, #restcol .tip{display:inline-block;height:1em;line-height:1;overflow:hidden;
          vertical-align:top;white-space:nowrap;}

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
    /* 碎片里的那一小截棍头：克隆出来的 .tip 已经不在 #spec 里了，
       上面那条 #spec .tip / #restcol .tip 选不中它，样式要在这里再给一次，
       否则它会按行内盒画成一整根、而且基线位置差几像素，看着像多出一条线。 */
    #ghost .tip{display:inline-block;height:1em;line-height:1;overflow:hidden;
           vertical-align:top;white-space:nowrap;}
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

    /* ---- 第三种排版：预告信 ----
       一个词剪成一张纸，纸与纸叠着贴。配色锁死成纸白/血红/墨黑三色，
       不吃上面那套 --c1 透明度衰减——这套是平涂的印刷品，不是发光的字。
       前两套的所有规则都不作用于这里，这里也不反向污染它们。 */
    body[data-layout="card"] #w2,
    body[data-layout="card"] #w3{display:none !important;}
    /* 旧的两层只留布局、不留墨：opacity 而不是 display，量尺寸的函数还要用它们 */
    body[data-layout="card"] #curDim,
    body[data-layout="card"] #curLit{opacity:0 !important;}
    body[data-layout="card"] #cstage.rest .col{opacity:0 !important;}
    #cards{position:absolute;top:var(--pad,40px);right:var(--pad,40px);
      display:flex;flex-direction:column;align-items:center;
      width:calc((var(--fs,22px) + 2px)*1.55);pointer-events:none;
      z-index:5;will-change:transform;}
    /* 间奏时不藏这一叠：它要一张张塌下去（见第九节的 cardSink）。
       塌掉的那些是「看不见但还占着位置」，用 visibility 控，
       所以这里也不再需要盖一层 opacity。 */
    /* 预告信的纸片整体比别的排版大 2：字号放在 .slip 上，
       纸上的字是相对它的 em，撕走时的克隆（挂到 #tear 下）也继承同一档，不会缩水。 */
    .slip{position:relative;display:block;transform-origin:50% 50%;
      font-size:calc(var(--fs,22px) + 2px);
      box-shadow:3px 4px 0 rgba(0,0,0,.62);will-change:transform,opacity;}
    #cards .slip{margin-top:calc(var(--fs,22px)*.02);}
    #cards .slip:first-child{margin-top:0;}
    .slip .face{display:block;writing-mode:vertical-rl;text-orientation:mixed;
      font-size:calc(var(--fs,22px)*.94);line-height:1.0;letter-spacing:.03em;
      padding:.12em .14em;background:#FAF7F0;color:#0B0B0B;
      white-space:nowrap;text-shadow:none;overflow:hidden;}
    .slip .face i{display:inline-block;font-style:normal;
      transition:none;will-change:transform;}
    .slip.r .face{background:#C1121F;color:#FAF7F0;}
    .slip.k .face{background:#0B0B0B;color:#FAF7F0;}
    /* 纸片不是规矩的长方形：一角斜切，或一条边带着锯齿 */
    .slip .face.c1{clip-path:polygon(3% 0,100% 2%,97% 97%,0 100%);}
    .slip .face.c2{clip-path:polygon(0 0,100% 0,96% 11%,100% 23%,95% 35%,100% 48%,
                                    96% 61%,100% 74%,95% 87%,100% 100%,0 100%);}
    /* —— 彩蛋一：金箔字。只把字的颜色换成金色，纸还是原来那张纸，
       底色、剪口、倾角全都不动，所以它依旧是一张「剪下来的纸」而不是一张卡片。
       金分两种，因为同一种金压不住两种底：
         gk 黑纸上用亮金（暗底上亮度要够，不然像脏了）
         gw 白纸上用暗金（白底上亮金会糊成一片黄，读不出来）
         gr 红纸上打不了金——红配金糊成一片橙，两种金都不成立，于是反过来打墨：
            纸还是那张红纸，字从米白换成墨黑，像同一副版翻过来印了一次。 */
    .slip.gk .face{color:#E9C877;text-shadow:0 0 .16em rgba(233,200,119,.42);}
    .slip.gw .face{color:#B0841C;text-shadow:0 0 .10em rgba(176,132,28,.32);}
    .slip.gr .face{color:#0B0B0B;text-shadow:none;}
    /* —— 彩蛋二：信封形的印。一条方框加一道折口，挂在最后一张纸的下缘，
       一半露在纸外，像顺手盖的。挂在纸片内部而不是纸片列上：
       换句撕走时它跟着那张纸一起飞，不会凭空消失。
       墨色按纸的颜色换：白纸红印（正片叠底，像压进去的），
       黑纸用不叠底的偏亮红（正片叠底会直接看不见），红纸换黑印。 */
    .slip .stamp{position:absolute;left:0;top:0;width:36px;height:27px;
      display:none;z-index:3;opacity:.9;color:#C1121F;
      mix-blend-mode:multiply;transform:rotate(-8deg);pointer-events:none;}
    .slip .stamp.on{display:block;}
    .slip .stamp.on-k{color:#D8202B;mix-blend-mode:normal;opacity:.82;}
    .slip .stamp.on-r{color:#0B0B0B;mix-blend-mode:normal;opacity:.78;}
    .slip .stamp svg{display:block;width:100%;height:100%;}
    /* 盖下去这一下：从大一号压到原寸，只有 170ms，慢一点就成了「贴」而不是「盖」 */
    .slip .stamp.stamp-in{animation:stampin 170ms cubic-bezier(.2,.85,.3,1) both;}
    @keyframes stampin{
      0%{opacity:0;transform:rotate(-8deg) scale(1.85);}
      55%{opacity:.95;}
      100%{opacity:.9;transform:rotate(-8deg) scale(1);}
    }
    /* 撕走的纸压在纸片列下面（#cards 是 5）：新句是立刻贴上的，
       旧句要是压在它上面，这两百毫秒里两行字会互相盖，谁都读不成句。
       藏在后面反而对——旧纸从新纸背后被抽走，只在列的右缘露出来。 */
    #tear{position:fixed;left:0;top:0;width:100%;height:100%;
      pointer-events:none;z-index:4;}
    /* 收摞专用的一层。纸列在 #cards（z5），撕走层 #tear 在它下面（z4）——
       换句时那一叠本来就散场了，被挡住不要紧；但间奏收摞要一路飞到顶端，
       压在 z4 就整段看不见。所以单开一层压在纸列上面——
       纸是从上往下一张张收的，飞行路线走的是已经空出来的位置，不会压住别的纸。 */
    #stow{position:fixed;left:0;top:0;width:100%;height:100%;
      pointer-events:none;z-index:7;}
    /* 撕走这一下拆成两层：外层 .flyw 只管位置、角度、大小，内层克隆的 .slip 只管淡化。
       两件事各挂一条时间线，才能「有的纸先化、有的纸一路清楚到最后」，
       挤在一个 keyframes 里就只能同涨同落。 */
    #tear .flyw,#stow .flyw{position:absolute;transform-origin:50% 50%;will-change:transform;}
    #tear .slip,#stow .slip{position:absolute;left:0;top:0;margin:0;transform:none;}
    #tear .flyw.fly{animation:cardtear var(--dur,420ms) var(--dl,0ms) var(--ez,linear) both;}
    /* 46% 那个停靠点就是「被气流顶起来」：先抬一下再往右甩，不是贴着墙横滑。
       --ay 是抬升量（负值向上），--sm 是半程的大小，让远近两档在中途就分开。 */
    @keyframes cardtear{
      0%{transform:translate(0,0) rotate(var(--r0,0deg)) scale(1);}
      46%{transform:translate(calc(var(--tx,36px)*.52),var(--ay,0px))
            rotate(var(--rm,0deg)) scale(var(--sm,.98));}
      100%{transform:translate(var(--tx,36px),var(--ty,0px))
            rotate(var(--tr,0deg)) scale(var(--sc,.94));}
    }
    #tear .slip.diss{animation:cardfade var(--fd,300ms) var(--fdl,0ms) linear both;}
    @keyframes cardfade{0%{opacity:1;}100%{opacity:0;}}
    /* ---- 间奏：纸一张张被收上去，叠成顶上那一摞 ----
       往下掉这条路在这个窗口里走不通：单列竖排几乎填满 112×720，
       最后一张纸下沿离窗口底只剩 26px（左 48、右 31、上 37），
       任何「走出去」的动作都只有一眨眼，读起来就是「啪」地消失。
       所以换个方向——不往外走，往上收：最下面那张一路飞到顶端，
       叠进这一句起头那张底下，一张压一张，越叠越厚。行程几百像素，想看不见都难。

       transform-origin 放在顶边：到最后一段不是淡出，而是纵向压到 0.06，
       像纸被压进摞里，留下一条纸边。不摘掉——摘掉摞就没了。 */
    #stow .flyw.stow{transform-origin:50% 0%;
        animation:cardstow var(--dur,760ms) 0ms cubic-bezier(.30,.02,.34,1) both;
        will-change:transform;}
    /* 落定之后把这张纸「放回空白」：字去掉，黑纸红纸也一并褪回纸色。
       压到 3.4px 高的时候，字会糊成一条黑道，黑纸是纯黑、红纸是纯红，
       二十张摞起来就成了斑马线——读不出「一沓纸」，只像一叠色块。
       飞行途中这些都还在：那一段要让人认出「飞上去的是哪一张」，
       落定之后它才变回一张没有字的纸边。剪口也一并抹掉：
       百分比 polygon 切在 3.4px 上只剩锯齿。 */
    #stow .flyw.stow.flat .face{color:transparent !important;text-shadow:none !important;
        background:var(--tone,#F5F1E8) !important;clip-path:none !important;filter:none;
        transition:color .18s linear,background-color .18s linear;}
    /* 纸边自带的硬投影必须掐掉。.slip 上那道是 `3px 4px 0 rgba(0,0,0,.62)`，
       硬边、不模糊；裁进 4px 高的壳里就剩右边一道黑竖条、底下一道黑线，
       二十张摞起来是一片黑栅栏——看着就是几个长方形，不是一沓纸。 */
    #stow .flyw.stow.flat .slip{box-shadow:none !important;}
    /* 立体感交给壳：底下一道实线，再加一点柔影，像纸边压出来的印 */
    #stow .flyw.stow.flat{box-shadow:0 1px 0 rgba(0,0,0,.12),
        1px 1px 2px rgba(0,0,0,.10);}
    /* 每张成色略差一点：一沓真纸不会是一条颜色。差 1~2% 就够看出层，
       再多就成了条纹。用奇偶交替，省掉每张算一次随机色。 */

    /* 每层纸边一暗一亮：底下压一条暗线，上面留一条高光。
       只有暗线的话，层与层之间是「缝隙」；加上高光才像一张纸的厚度，
       光打在纸边上方的那一线白。 */
    #stow .flyw.stow::after{content:'';position:absolute;left:0;right:0;bottom:0;
      height:1px;background:rgba(0,0,0,.16);pointer-events:none;}
    #stow .flyw.stow.flat::before{content:'';position:absolute;left:0;right:0;top:0;
      height:1px;background:rgba(255,255,255,.85);pointer-events:none;}
    /* 飞行中放大 4~6%：纸是被「抽起来」的，离眼睛近一点、影子散开一点，
       和还躺在列里那些才有前后关系；不然一摞纸互相压着，看不出谁在动。 */
    #stow .flyw.stow .slip{box-shadow:2px 3px 7px rgba(0,0,0,.34);}
    @keyframes cardstow{
      0%{transform:translate(0,0) rotate(var(--r0,0deg)) scale(1) scaleY(1);}
      18%{transform:translate(calc(var(--sx,0px)*.16),calc(var(--sy,0px)*.10))
            rotate(calc(var(--r0,0deg) + 2deg)) scale(1.055) scaleY(1);}
      76%{transform:translate(var(--sx,0px),var(--sy,0px))
            rotate(var(--r1,0deg)) scale(1.015) scaleY(1);}
      100%{transform:translate(var(--sx,0px),calc(var(--sy,0px) + 1px))
            rotate(var(--r1,0deg)) scale(1) scaleY(.10);}
    }
    /* ---- 一句太长时，顶上那几张叠成一摞 ----
       以前是压扁之后继续往上推，推出窗口就没了；现在收进摞里就不走了：
       最早顶出去的那张整张压在垛顶当封面（字还看得见），
       后面顶出去的折成薄条塞到它底下，一张压一张，越码越厚。
       摞是 fixed 的、不跟 #cards 的 translateY 走：被收的那张本来就顶在
       窗口上沿了，摞长在它原来的位置上才接得住。
       z 在 #cards(5) 之上——摞是压在最上面那张纸身上的。 */
    #pile{position:fixed;left:0;top:0;width:100%;height:100%;
      pointer-events:none;z-index:6;}
    #pile .pk{position:absolute;left:0;top:0;transform-origin:50% 50%;
      will-change:transform,opacity;}
    #pile .pk .slip{position:absolute;left:0;top:0;margin:0;transform:none;}
    /* 折起来只要一成厚，3px 的硬影会变成一根粗灰杠，看着像块脏东西。
       换成贴着下沿的一道细暗边：一摞纸的厚度就是靠这条边一层层数出来的。 */
    #pile .pk .slip{box-shadow:none;}
    /* 折条上的字看不见：字朝里折进去了，露在外面的这一面是纸背。
       留着字反而压成一排横纹，像画面坏了；只剩纸色，才是一条条真的纸。
       斜切/锯齿轮廓（c1、c2）留着——那是这张纸的撕口，压扁了也该在。
       封面例外：它是整张纸，字要留着；也因为有整张纸的身板，才敢把硬影加回来——
       一张纸压在整摞纸上，边上没有影就浮起来了。 */
    #pile .pk:not(.cover) .face{color:transparent !important;text-shadow:none !important;
      /* 折起来的纸条看到的是纸的切边，是齐的。斜切和锯齿（c1、c2）是整张纸的撕口，
         压在 5px 高的条上就成了几粒咬痕，反倒碎。 */
      clip-path:none !important;}
    #pile .pk.cover .slip{box-shadow:2px 3px 0 rgba(0,0,0,.5);}
    /* 这道暗边按 sy 反向补高：折条被压到只剩一成厚，1px 的线也会跟着被压成
       0.12px。所以写成 calc(1px / --sy)，压多少补多少，落在眼里始终是一条线。
       只留一道很淡的影：白纸上压一点点黑就发灰，太实会变成几根水泥棱。
       一摞纸的厚度是靠这条边＋每层错开的那一两像素数出来的，不是靠加黑。 */
    #pile .pk::after{content:'';position:absolute;left:0;right:0;bottom:0;
      height:calc(1px / var(--sy,1));
      background:rgba(0,0,0,.3);pointer-events:none;}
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
      <div id="cards"></div>
      <div id="pile"></div>
      <div id="tear"></div>
      <div id="stow"></div>
    </div>
    <script>window.__err=[];window.onerror=function(m,src,l,c){window.__err.push(m+' @'+l+':'+c);};</script>
    <script>
    /* ==========================================================================
       脚本目录
         一 主题与配色   paint / setTheme / setHalo / setFont / setColumns
         二 时钟与位置   setClock / nowPos —— Swift 每 0.12 秒推一次位置
         三 切词与分列   tokenize / layoutChars / buildLine / endOf*
         四 三套绘制     paintAt 总入口 → paintReveal（逐词）/ paintScroll（滚动）
         五 棍列         makeBarCol / burstBar —— 纯音乐的频谱、间奏的占位
         六 预告信纸片   buildCards / paintCard / refitCards ＋ 两个彩蛋
         七 顶端纸摞     pileCard / layoutPile / dropPile / clearPile
         八 撕走         tearCards —— 换句与间奏共用同一套
         九 换句与间奏   applySlots / slideTo / updateRest / cardSwap（间奏塌陷见 cardSink）
         十 碎掉退场     shard* / smash* —— 另外两套切句时用的碎片
        十一 对外接口    render / setLayout / setText / setEnergy / dbgProbe

       三套排版各自完整，彼此只共享「切词」与「时钟」两件事。
       动其中一套之前先跑一遍 scan 与 reveal 的九拍指纹，确认另外两套 0 差异。
       ========================================================================== */
    const themes={
      ink:{c1:'rgba(255,255,255,.97)',c2:'rgba(255,255,255,.42)',g:'rgba(255,255,255,.50)',
           s:'#ffffff',hl:'rgba(255,255,255,.86)'},
      paper:{c1:'rgba(28,26,24,.95)',c2:'rgba(28,26,24,.38)',g:'rgba(28,26,24,.30)',
           s:'rgba(16,14,12,1)',hl:'rgba(0,0,0,.50)'},
      jade:{c1:'rgba(198,244,228,.97)',c2:'rgba(198,244,228,.42)',g:'rgba(198,244,228,.55)',
           s:'rgba(242,255,251,1)',hl:'rgba(214,255,247,.90)'}
    };
    // ---- 自定义配色：一个基色推五档 ----
    // 上面三套预设其实是同一个色相、固定比例的明度与透明度衰减：
    //   青瓷 198,244,228 → 频谱 242,255,251（朝白推 ~70%）  高光 214,255,247（朝白推 ~26%）
    //   纸色 28,26,24    → 频谱 16,14,12  （朝黑推 ~43%）
    // 所以自定义不需要五根滑杆，按同一套比例还原即可，不会配出字和频谱打架的脏色。
    function hex2rgb(h){
      h=(h||'').trim().replace('#','');
      if(h.length===3) h=h[0]+h[0]+h[1]+h[1]+h[2]+h[2];
      if(!/^[0-9a-fA-F]{6}$/.test(h)) return null;
      return [parseInt(h.slice(0,2),16),parseInt(h.slice(2,4),16),parseInt(h.slice(4,6),16)];
    }
    // 朝 白/黑 推 k 比例
    function tint(c,to,k){return c.map(v=>v+(to-v)*k);}
    // 往「远离中灰」的方向推：浅基色推白，深基色推黑
    function awayDir(c){return (Math.max(c[0],c[1],c[2])+Math.min(c[0],c[1],c[2]))/2/255>0.35?255:0;}
    function mkPalette(hex){
      const c=hex2rgb(hex)||[198,244,228];
      const to=awayDir(c);
      // 亮色要多推一点才有「光」的感觉（青瓷实测 ~70%），暗色推到近黑即可（纸色实测 ~45%）
      const sp=tint(c,to,to===255?0.70:0.45);
      const rgba=(a,alpha)=>'rgba('+Math.round(a[0])+','+Math.round(a[1])+','+Math.round(a[2])+','+alpha+')';
      return {
        c1:rgba(c,'.97'),
        c2:rgba(c,'.42'),
        g:rgba(c,to===255?'.50':'.30'),
        s:rgba(sp,'1'),
        hl:rgba(tint(c,to,0.26), to===255?'.90':'.50')
      };
    }
    function setCustomColor(hex){
      themes.custom=mkPalette(hex);
      if(curTheme==='custom') paint();
    }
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
    /* ==================== 一、主题与配色 ==================== */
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
                                  else { specBar.rebuild(); restBar.rebuild(); }
                                  // 纸片的字号是从 --fs 派生的，换了字号得整叠重贴
                                  if(layoutMode==='card' && kind==='lyrics'){
                                    buildCards(lastState&&typeof lastState.idx==='number'?lastState.idx:-1);
                                    paintAt(nowPos());
                                  } });
    }
    function setColumns(on){ w2.style.display = on?'':'none'; }
    // 排版方式：切换时按同一份数据重建，避免残留上一种状态的字形
    function setLayout(n){
      const changed = (layoutMode!==n);
      layoutMode=n;
      document.body.dataset.layout=n;
      clearGhost();      // 切换排版时正在退场的碎片不属于任何一套，直接收掉
      finishGlow();      // 扫到一半的光同样作废，别让字停在半暗
      restBar.end();     // 棍列重新起算，别停在旧的时刻上
      specBar.end();
      // 纯音乐状态不会重进 render，切回逐词浮现时得自己把谱子重新立起来
      if(kind==='title' && n==='reveal') specBar.begin();
      // 离开预告信时把纸片和那刀一起收干净；切进来时若正在放纯音乐，得自己把纸片钉上
      if(n!=='card') cardClear();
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
    /* ==================== 二、时钟与位置 ==================== */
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

    /* ==================== 三、切词、分列、建行 ==================== */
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
    /* ==================== 四、三套绘制的入口 ==================== */
    function paintAt(p){
      if(!toks.length) return;
      if(layoutMode==='card'){ paintCard(p); return; }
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
      if(layoutMode==='card') return;    // 那一叠纸自己按进度上移，不走列位移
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

    // ---- 文字棍列：纯音乐的频谱、间奏的占位，共用同一副身板 ----
    // 一条 12 根的竖列：0.46 秒从底部进一根，整串上移一格，顶上那根炸成三段散掉。
    // 每根棍 = 一颗「━」(U+2501，满 em 宽、首尾相接无缝) 装进窄盒子裁短，
    // 所以最长一个字宽，精度 1/8 字。制表符里的「半格线」U+257A/U+2576 在宋体里
    // 被画成实心方块，接在棍头上是个疙瘩，不能用。
    /* ==================== 五、棍列：纯音乐频谱 / 间奏占位 ==================== */
    const BAR_SEATS=12, BAR_STEP=0.46, BAR_SLIDE=0.30, BAR_DASH='━';

    // 能量的来源。'rand' 是生成的拍子（默认，不需要任何授权）；
    // 'audio' 由 Swift 侧推真实响度过来——那需要「系统音频录制」授权，
    // 这一权限在本程序里唯一的用途就是算这个响度、画这列棍，不录音不落盘。
    let energyMode='rand', audioLevel=0, audioPeak=0, audioAt=0;
    function setEnergy(m){ energyMode=(m==='audio')?'audio':'rand'; }
    function setLevel(v){
      audioLevel=Math.max(0,Math.min(1,+v||0));
      if(audioLevel>audioPeak) audioPeak=audioLevel;
      audioAt=performance.now();
    }
    // 真数据掉线（权限没给、播放器静音）时不装死，退回生成的那套
    function audioAlive(){ return energyMode==='audio' && (performance.now()-audioAt)<3000; }

    // 棍是横的，切成三段要顺着长度切（字是竖着切的，对横棍只能切出一条线）。
    // 碎片的去向交给物理：每片独立的速度与角速度，imp 是撞它那一下给的冲量。
    function burstBar(el, op, imp){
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
        // 三段朝两边掰开；被打中的那根再承一记向上的速度，所以是先冲上去再落下来
        const side=(k===0?-1:(k===N-1?1:(Math.random()<0.5?-1:1)));
        const vx=side*(70+Math.random()*180)+(Math.random()-0.5)*110+(imp?imp.vx*0.25:0);
        const vy=(imp?imp.vy*0.55:-(40+Math.random()*120))+(Math.random()-0.5)*140;
        shardAdd(f, op, vx, vy, (Math.random()-0.5)*560, 0.55+Math.random()*0.35);
      }
    }

    // 一列棍。两处各实例化一份：纯音乐挂在歌名左边，间奏挂在歌词那一列。
    // 时间轴一律用真实播放位置 p 驱动，所以暂停会冻住、拖进度不会补播一堆。
    function makeBarCol(el, op){
      let chain=[], next=0, on=false, cell=26, idx=0, t=0, epoch=0;

      // 0..1 → 棍长。一根最多一个字宽，所以只有一颗「━」，靠把盒子掐窄来控制，
      // 1/8 字（约 2.75px）一档。
      function paint(n,v){
        const q=Math.max(1,Math.min(8,Math.round(1+v*7)));
        n.textContent='';
        const tip=document.createElement('span');
        tip.className='tip';
        tip.style.width=(q/8)+'em';
        tip.textContent=BAR_DASH;
        n.appendChild(tip);
      }
      function genLevel(){
        const sw=0.5+0.5*Math.sin(t*0.33+1.1);        // 六七秒一次的起伏，像一段乐句
        const accent=(idx%4===0)?0.24:0;              // 每四下一记重音，看出 4/4 的骨架
        const v=0.14+0.50*sw*(0.55+Math.random()*0.65)+accent+(Math.random()-0.5)*0.10;
        return Math.max(0.05,Math.min(1,v));
      }
      // 这一格该多长：真音频取「这一段窗口里的峰值」，不然重音会整段被漏掉
      function take(){
        if(audioAlive()){
          const v=Math.max(0.03,audioPeak);
          audioPeak=audioLevel;
          return v;
        }
        return genLevel();
      }
      function node(v){
        const n=document.createElement('span');
        n.className='sb';
        paint(n,v);
        el.appendChild(n);
        chain.push(n);
        return n;
      }
      function begin(p){
        if(on) return;
        epoch++;
        cell=Math.round((parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--fs'))||22)*1.16);
        el.style.height=(BAR_SEATS*cell)+'px';
        el.textContent=''; chain=[]; on=true; idx=0; t=0;
        el.classList.add('on');
        // 先铺一列。真音频没有历史可查，就用当前响度按位置错开一点，
        // 读起来是「刚起来」而不是「凭空捏造了一整段过去」。
        const real=audioAlive(), base=audioPeak||0.5;
        for(let k=0;k<BAR_SEATS;k++){
          const v=real ? Math.max(0.05, base*(0.55+0.45*k/(BAR_SEATS-1))) : genLevel();
          const n=node(v);
          n.style.transition='none';
          n.style.transform='translateY('+(k*cell)+'px)';
          n.style.opacity=op;
        }
        next=((typeof p==='number' && isFinite(p))?p:0)+0.22;   // 一进来就先走一格，让人看到它在动
      }
      function step(){
        // 头上一根炸开；碎片已经复制出去了，本体立刻让位（走淡出过渡会和碎片叠成重影）
        const head=chain.shift();
        if(head){ burstBar(head,op); head.style.transition='none'; head.remove(); }
        for(let i=0;i<chain.length;i++){
          const n=chain[i];
          n.style.transition='transform '+BAR_SLIDE+'s cubic-bezier(.22,.61,.36,1) .06s';
          n.style.transform='translateY('+(i*cell)+'px)';
        }
        const n=node(take()); idx++; t+=BAR_STEP;
        n.style.transition='none';
        n.style.transform='translateY('+(BAR_SEATS*cell)+'px)';
        n.style.opacity='0';
        requestAnimationFrame(()=>{
          n.style.transition='transform '+BAR_SLIDE+'s cubic-bezier(.22,.61,.36,1) .06s,'
                           +'opacity .24s ease';
          n.style.transform='translateY('+((BAR_SEATS-1)*cell)+'px)';
          n.style.opacity=op;
        });
      }
      function tick(p){
        if(!on || typeof p!=='number' || !isFinite(p)) return;
        // 拖进度、切歌：落后或超过一格就直接重新起算，不补播中间欠下的那几根
        if(p<next-BAR_STEP || p-next>BAR_STEP*4){ next=p+BAR_STEP; return; }
        let guard=0;
        while(p>=next && guard++<3){ step(); next+=BAR_STEP; }
      }
      // 被新句子顶掉。waitForHit 时不一刀切：整列立着不动，
      // 等新句第一个字从下面顶上来，撞到哪根碎哪根（顺序天然自下而上）。
      // 锤子一直不来（暂停、拖进度、没有新词）就由引信统一炸掉。
      function exit(waitForHit){
        if(!on) return;
        on=false;
        const rows=chain; chain=[];
        const token=++epoch;
        if(waitForHit && rows.length && !smash){
          smash={targets:rows, col:el, op:op,
                 fuse:setTimeout(smashAll, 1200)};
          if(!fxRAF){ fxLast=0; fxRAF=requestAnimationFrame(fxFrame); }
          return;
        }
        rows.forEach((n,i)=>setTimeout(()=>{ burstBar(n,op); n.remove(); }, i*18));
        setTimeout(()=>{ if(epoch===token){ el.textContent=''; el.classList.remove('on'); } },
                   rows.length*18+140);
      }
      // 立刻收掉（切排版、拖进度这种不该有动画的场合）
      function end(){
        if(smash && smash.col===el){
          if(smash.fuse) clearTimeout(smash.fuse);
          smash=null;
        }
        epoch++; on=false; chain=[];
        el.classList.remove('on');
        el.textContent='';
      }
      function rebuild(){ if(on){ end(); begin(0); } }
      return {begin:begin, tick:tick, exit:exit, end:end, rebuild:rebuild,
              isOn:function(){ return on; }};
    }
    const specBar=makeBarCol(document.getElementById('spec'), 0.92);
    const restBar=makeBarCol(document.getElementById('restcol'), 0.94);

    // ---- 第三种排版：预告信 ----
    // 一个词一张剪下来的纸，纸与纸叠着贴。配色锁死：纸白 / 血红 / 墨黑，
    // 不读 --c1 那套透明度衰减——这套是平涂印刷品，重色块不重光。
    // 时间轴上「提前一个词」：某张纸的贴出时刻 = 前一个词开口的时刻（leadAt 已算好），
    // 所以画面上永远比声音多一个词，纸先到、字后唱到。
    /* ==================== 六、预告信：纸片本身与两个彩蛋 ==================== */
    const CARD_ENTRY=0.12;      // 贴上去用多久（秒）
    // 剪下来的字来自不同的地方：报纸正文、标题、手写便条、公文、碑帖……
    // n 是权重，池子里重复几份。宋体、黑体留得多，花体只偶尔出现——
    // 手写和碑帖撒满了就不是「拼贴」而是「字体展」，整句会读不动。
    const SLIP_FONTS=[
      {f:'"Songti SC","STSong",serif',            wt:'400', n:4},   // 报纸正文
      {f:'"Songti SC","STSong",serif',            wt:'700', n:2},   // 粗宋，标题
      {f:'"Heiti SC","PingFang SC",sans-serif',   wt:'600', n:3},   // 黑体
      {f:'"Kaiti SC","STKaiti",serif',            wt:'400', n:2},   // 楷体
      {f:'"STFangsong","Songti SC",serif',        wt:'400', n:2},   // 仿宋，公文气
      {f:'"Lantinghei SC","Heiti SC",sans-serif', wt:'600', n:2},   // 兰亭黑
      {f:'"Yuanti SC","Hiragino Sans GB",sans-serif',wt:'500', n:1},
      {f:'"HanziPen SC","Hannotate SC",cursive',  wt:'400', n:1},   // 手写
      {f:'"Hannotate SC","HanziPen SC",cursive',  wt:'400', n:1},   // 手迹
      {f:'"Xingkai SC","Kaiti SC",cursive',       wt:'400', n:1},   // 行楷
      {f:'"Baoli SC","Songti SC",serif',          wt:'400', n:1},   // 报隶
      {f:'"Weibei SC","Songti SC",serif',         wt:'400', n:1}    // 魏碑
    ];
    const FONT_POOL=[];
    for(const e of SLIP_FONTS) for(let i=0;i<e.n;i++) FONT_POOL.push(e);
    const cardWrap=document.getElementById('cards');
    const pileLayer=document.getElementById('pile');
    const tearLayer=document.getElementById('tear');
    const stowLayer=document.getElementById('stow');
    let slips=[], cardAvail=0;
    let stampOn=false, stampDone=false;      // 这一句要不要盖印、盖过了没有

    // 纸片长什么样必须由种子定死：每帧重抽的话整面墙会像噪点一样抖。
    function h32(a,b){
      let h=(Math.imul(a|0,73856093)^Math.imul(b|0,19349663))>>>0;
      h=Math.imul(h^(h>>>15),2246822519)>>>0;
      return (h^(h>>>13))>>>0;
    }
    /* 把一张纸克隆到浮层。撕走、折进摞里都要用，所以只管「复制干净」这一件事：
       外层容器已经定好位置和角度，内层再叠一次就会歪两倍；宽度也要显式给，
       竖排的 .slip 自己只有几像素宽。盖印那一下的动画类必须摘掉，
       否则在新容器里重播一次，成了重影。 */
    function cloneSlip(s, w, h){
      const c=s.el.cloneNode(true);
      const st=c.querySelector('.stamp');
      if(st) st.classList.remove('stamp-in');
      c.style.left='0'; c.style.top='0'; c.style.margin='0';
      c.style.width=w+'px'; c.style.height=h+'px';
      c.style.opacity='1'; c.style.transform='none';
      // 必须显式抹掉 visibility：cloneNode 连内联样式一起复制，
      // 谁要是先把本体设成 hidden 再克隆，飞出去的就是一张隐形纸。
      // 收摞正是这个顺序，结果整段动画在跑、屏幕上却什么都没有。
      c.style.visibility='visible';
      return c;
    }
    function cardClear(){
      cardSinkReset();
      cardWrap.textContent='';
      slips=[];
      clearPile(true);
      for(const el of Array.from(tearLayer.children)) el.remove();
      for(const el of Array.from(stowLayer.children)) el.remove();
    }
    /* ---- 间奏：把这一句收进顶上一摞 ----
       以前是整叠一下撕走，屏幕空到下一句飞进来，四五秒的间奏看着像掉帧。
       也试过让纸往下掉：单列竖排几乎顶满窗口，最后一张下方只剩 26 像素
       （左 48、右 31、上 37），任何「走出去」的动作都只有一眨眼，读起来就是消失。
       所以换个方向——往上收：
         · 从最上面一张（起头字）起，逐张飞到窗口顶端，落到它原来的位置；
         · 每张落点比上一张低 3.4px，二十张正好堆出 68px 的一沓；
         · 落定后去掉墨、压到纸厚的十分之一，只留一条纸边，像一沓纸的侧脸；
         · 整段收摞占间奏长度的 78%，剩下那截留给这沓纸自己待着。
       收齐之后屏幕上没有字了，只有那一沓纸边——这是「这一句被收好了」，
       不是「只剩一个字」：要留字就得挤在 71px 里每张 1.15px，叠出来看不见。 */
    let sinkQ=[], sunkN=0, sinkT0=0, sinkSpan=0, sinkOn=false;
    // 收摞：落点（x、y）和已经收上来几张——摞的厚度就靠它累
    let stowX=0, stowY=0, stowW=0, stowN=0;

    function cardSinkReset(){
      if(!sinkOn && !sinkQ.length) return;
      cardSinkRestore();          // 先把塌下去的那几张扶回来，再清状态
      sinkQ=[]; sunkN=0; sinkSpan=0; sinkOn=false;
    }
    function cardSinkInit(){
      sinkQ=[];
      const live=[];
      for(let i=0;i<slips.length;i++){
        const s=slips[i];
        if(s.k<=0.15 || s.el.style.visibility==='hidden') continue;
        live.push(s);
      }
      // 这一句的纸全部收进去——包括起头那张。
      // 试过把起头字留在原处当封面，但顶部只有 71px，19 张挤进去每张只剩 1.15px，
      // 叠出来是一条 22px 的细边，肉眼等于没有。要看出「一摞」，每张至少占 3.4px。
      sinkQ = live.slice();
      sunkN=0; sinkT0=t1; sinkSpan=Math.max(0.1,nextT0-t1);
      stowN=0;
      // 摞从哪儿起：这一句起头那张的顶边，和它左对齐。
      const cap = pileCover ? pileCover.el.querySelector('.face')
                            : (slips[0] && slips[0].el.querySelector('.face'));
      if(cap){
        const cr=cap.getBoundingClientRect();
        stowX=cr.left; stowY=cr.top; stowW=cr.width;
      }else{
        stowX=0; stowY=48; stowW=0;
      }
      /* 长句折过的（顶上已经立着一摞），收起的新纸要压到那一摞下面去。
         直接盖上去会和折条打架：封面被二十条纸边切成一块黑楔子，
         看着像烧糊了。所以把起摞点挪到那一摞的下沿。 */
      if(pileCover){
        let b=pileCover.el.getBoundingClientRect().bottom;
        for(const it of pile){
          const rr=it.el.getBoundingClientRect();
          if(rr.bottom>b) b=rr.bottom;
        }
        stowY=b+2;
      }
    }
    /* 收一张：从原位一路飞到顶端，落定后纵向压成一条留在那儿。
       每张比上一张多压 1.7px，摞是一点点变厚的；不监听 animationend，
       落定的这张要留着堆起来，摘掉摞就没了。
       z 序靠 append 顺序——后收的落在先收的上面，正好一张压一张。 */
    function stowOne(s){
      const f=s.el.querySelector('.face');
      if(!f) return;
      const r=f.getBoundingClientRect();
      if(r.width<2||r.height<2) return;
      const k=stowN++;                 // 第几个被收（0 = 最下面那张）
      const n0=sinkQ.length;
      // 宽度统一：全用起头那张的宽度。每张按自己的宽度落位的话，右边会参差成
      // 一排台阶——同一个摞里伸出来十几条长短不一的纸边，看着像梳子。
      // 宽度也抖半分：完全等宽的二十条边像百叶窗，手码的纸不会那么齐。
      const wid = (stowW>2 ? stowW : r.width) + (Math.random()*1.0-0.5);
      // 横向只错开一点点：够让边上数得出层，又不至于歪出窗口
      const tx=stowX - r.left + (k-(n0-1)/2)*0.35 + (Math.random()*0.6-0.3);
      // 每张占 3.4px：这是「看得出厚度」的下限，正好让 20 张填满顶部的 68px。
      // 顺序是「从上往下收」：先收的那张（起头字）落在最上面，之后一张张往下垒。
      // 这样摞只长在已经空出来的位置上，绝不会压到还没收的纸——
      // 从下往上收的话，摞会长在还站着的那几张纸头顶上，糊成一团。
      // 位置抖 ±0.4：等距叠出来是二十条平行线，像百叶窗；手码的纸不会那么齐。
      const ty=(stowY + k*3.4 + Math.random()*0.8-0.4) - r.top;
      const w=document.createElement('div');
      w.className='flyw stow';
      w.style.left=r.left+'px'; w.style.top=r.top+'px';
      w.style.width=wid+'px'; w.style.height=r.height+'px';
      w.style.setProperty('--sx',tx.toFixed(1)+'px');
      w.style.setProperty('--sy',ty.toFixed(1)+'px');
      // 成色三档随机：一沓纸不会是一条颜色，差 2~3% 就够看出层，再多成条纹
      const TONES=['#F7F3EA','#F2EDE2','#EBE5D8'];
      w.style.setProperty('--tone',TONES[Math.random()*TONES.length|0]);
      w.style.setProperty('--r0',s.rot.toFixed(1)+'deg');
      // 落进摞里要把角度收平，歪着摞不起来
      w.style.setProperty('--r1',(s.rot*0.25).toFixed(1)+'deg');
      // 行程越远飞得越久；下面几张距离最长，慢一点才看得出是在往上去
      // 飞行时长收短一档。原来一张飞一秒多，而每 0.3 秒就起一张，
      // 同一时刻空中有三四张全尺寸的纸压在纸列上，看着就是一团。
      // 现在压到七八百毫秒，同屏最多两张，视线跟得住。
      const dur=Math.min(780,Math.max(440,320+0.32*Math.abs(ty)));
      w.style.setProperty('--dur',dur.toFixed(0)+'ms');
      w.appendChild(cloneSlip(s, r.width, r.height));
      /* 落定这一刻换成真高度。
         动画里是用 scaleY 压的，压完连伪元素那道 1px 的纸边也一起变成 0.1px，
         整摞就淡成几丝灰线。这里把 scaleY 撤掉、直接把 height 改成纸厚的十倍之一，
         纸边才是实打实的一像素。位置不变：origin 本来就在顶边。

         用定时器而不是 animationend：一层上同时有二十来个动画，
         animationend 漏掉的比想象中多（实测二十张只落到六张），
         漏掉的会一直保持压扁的字，整摞就糊成一条黑带。
         两条都挂上、靠 done 保证只跑一次，谁先到都不影响结果。 */
      const r1=s.rot*0.25;
      let done=false;
      const finish=function(){
        if(done) return;
        done=true;
        w.style.animation='none';
        w.style.transform='translate('+tx.toFixed(1)+'px,'+(ty+1).toFixed(1)+'px) rotate('+r1.toFixed(1)+'deg)';
        w.style.height=(r.height*0.10).toFixed(1)+'px';
        w.style.overflow='hidden';
        w.classList.add('flat');
      };
      w.addEventListener('animationend',function(e){ if(e.target===w) finish(); });
      setTimeout(finish, dur+60);
      stowLayer.appendChild(w);
      // 本体最后才设「看不见」，不摘：它在 flex 列里，摘掉上面的纸会往下挤一格。
      // 顺序要紧——先隐藏再克隆的话，副本会带着 visibility:hidden 飞出去。
      s.el.style.visibility='hidden';
    }
    function cardSinkTick(p, span){
      if(!sinkOn){ sinkOn=true; cardSinkInit(); }
      if(span>0) sinkSpan=span;
      const n=sinkQ.length;
      if(n){
        // 收摞只占间奏的 78%：最后那张落定后还剩一段，让那一摞自己待着
        const step=Math.max(0.10, sinkSpan*0.78/n);
        let want=Math.floor(Math.max(0,p-sinkT0-0.25)/step)+1;   // 起手先停四分之一秒，别一句唱完就急着收
        if(want>n) want=n;
        if(want<sunkN){ cardSinkRestore(); return; }    // 往回拖进度：把塌下去的纸扶回来
        while(sunkN<want){ stowOne(sinkQ[sunkN]); sunkN++; }   // 从最上面那张开始收
      }
      humLast(p);
    }
    function cardSinkRestore(){
      for(const el of Array.from(stowLayer.children)) el.remove();
      stowN=0;
      for(const s of sinkQ){
        s.el.style.visibility='';
        s.el.style.transition='none';
        s.el.style.transform='translate('+s.dx+'px,0px) rotate('+s.rot.toFixed(1)+'deg)';
      }
      // 余韵那张也要归位：它可能已经被缓沉推下去几像素
      const top=slips[0];
      if(top && top.hum){
        top.hum=0;
        top.el.style.transition='none';
        top.el.style.transform='translate('+top.dx+'px,0px) rotate('+top.rot.toFixed(1)+'deg)';
      }
      sunkN=0;
    }
    // 余韵：8 秒之后才开始缓沉，最多 6px。四五秒的间奏里完全看不出任何位移。
    /* 余韵：八秒之后开始极缓地下沉，最多 6px。
       只有「长句折过、顶上立着一摞」时才动——那一摞是这一句的实体，
       沉一点像被风慢慢带远。普通间奏已经被收成一沓纸边，不再动，一动就散。 */
    function humLast(p){
      if(!pileCover) return;
      const dt=p-sinkT0;
      if(dt<=8) return;
      const dy=Math.min(6,(dt-8)*0.5);
      if(Math.abs(dy-(pileCover.hum||0))<0.4) return;
      pileCover.hum=dy;
      // 整摞一起沉：只动封面的话，底下那几条折条会留在原处，摞就散开了
      const sink=function(it){
        it.el.style.transition='transform 1.4s linear';
        it.el.style.transform=pileStyle(it, dy);
      };
      sink(pileCover);
      for(const it of pile) sink(it);
    }
    // 红:黑:白 = 1:3:6。有色纸只插在白纸之间的空隙里，一格最多一张，
    // 所以永远不会两张红或两张黑挨着；位置与谁当红都由句号做种子，同句重绘不变。
    function cardColors(n, seed){
      let nr = n>=4 ? Math.max(1, Math.round(n*0.1)) : 0;
      let nk = Math.round(n*0.3);
      if(nr+nk>n-1) nk=Math.max(0, n-1-nr);      // 至少留一张纸白，不然整句没有底
      const ne=nr+nk, nw=n-ne;
      let st=(seed>>>0)||0x9e3779b9;
      const rnd=()=>{ st=(Math.imul(st,1664525)+1013904223)>>>0; return st/4294967296; };
      const gaps=[];
      for(let i=0;i<=nw;i++) gaps.push(i);
      for(let i=gaps.length-1;i>0;i--){ const j=(rnd()*(i+1))|0; const t=gaps[i]; gaps[i]=gaps[j]; gaps[j]=t; }
      const hot=gaps.slice(0,ne);               // 哪些空隙里放有色纸
      for(let i=hot.length-1;i>0;i--){ const j=(rnd()*(i+1))|0; const t=hot[i]; hot[i]=hot[j]; hot[j]=t; }
      const redSet=new Set(hot.slice(0,nr));    // 其中哪几张是红的
      const hotSet=new Set(hot);
      const out=[];
      for(let g=0;g<=nw;g++){
        if(g>0) out.push('w');
        if(hotSet.has(g)) out.push(redSet.has(g)?'r':'k');
      }
      return out;
    }
    /* —— 预告信的两个彩蛋。都按「一句抽一次」，不按词抽：
       短句里挤进两个彩蛋就不像彩蛋了，像坏了。
       频率只改这两个数：0.025 大约四十句撞一次；想先看效果，临时写成 1。
       两者都只在预告信这一套里，别的排版一行都不碰。 */
    const GOLD_P=0.025;      // 整句里有一张纸换字：黑/白纸打金，红纸翻成黑字
    const STAMP_P=0.025;     // 整句的最后一张纸上盖一个信封印
    function buildCards(lineIdx){
      cardSinkReset();          // 新句来了：上一句塌剩下的状态一并清掉
      cardWrap.textContent='';
      slips=[];
      // 顶上那一摞是上一句留下的：跟着淡掉，不要「啪」地消失，
      // 也不要用 clearPile(true)——换句那 0.4 秒里整句纸都在被撕走，
      // 只有顶上这一下凭空不见，会显得是画面掉了一帧。
      clearPile(false);
      cardAvail=0;
      cardWrap.style.transform='translateY(0)';
      if(!toks.length) return;
      const fs=pxVar('--fs')||22;
      const items=[];
      for(let i=0;i<toks.length;i++) if(toks[i].k!=='sp') items.push(i);
      if(!items.length) return;
      const seed=((lineIdx>=0?lineIdx:0)*977+13)|0;
      // 红:黑:白 = 1:3:6，按这一句的词数算配额，位置用种子打散。
      // 红与黑是「层级工具」不是花样，所以两张有色纸之间必须隔着一张白纸——
      // 三块黑连成一条黑杠比配色失衡更难看，这一条比比例本身更硬。
      const plan=cardColors(items.length, seed);
      // 金箔抽中了，整句里随便挑一张纸换字。红纸上打不了金，
      // 但那一次抽签不该白抽——落在红纸就换成黑字（gr），纸不动，只翻墨。
      // 所以候选不再排除红纸，红纸按它本来那一成的配额参与。
      let goldAt=-1;
      stampOn = Math.random()<STAMP_P;
      stampDone = false;
      if(Math.random()<GOLD_P){
        goldAt=(Math.random()*items.length)|0;
      }
      for(let n=0;n<items.length;n++){
        const ti=items[n], tk=toks[ti];
        let c=0;
        for(const ch of Array.from(tk.s)) c+=ch.codePointAt(0);
        const h=h32(seed+n*31,c), g=h32(seed+n*17,c+5);
        const sl=document.createElement('span');
        sl.className='slip';
        const face=document.createElement('b');
        face.className='face';
        const ink=document.createElement('i');
        ink.textContent=tk.s;
        face.appendChild(ink);
        sl.appendChild(face);
        if(plan[n]==='r') sl.className='slip r';
        else if(plan[n]==='k') sl.className='slip k';
        // 抽中的那张：黑纸配亮金、白纸配暗金，红纸翻成黑字，纸本身都不动
        if(n===goldAt) sl.classList.add(plan[n]==='k'?'gk':(plan[n]==='r'?'gr':'gw'));
        // 字体、边型、倾角、左右偏移、字号、内边距——六轴都从种子里取
        const fam=FONT_POOL[h%FONT_POOL.length];
        face.style.fontFamily=fam.f;
        face.style.fontWeight=fam.wt;
        // 这里用 h 的低位取字体、另外几位取边型：字体池长度 21 能被 3 整除，
        // 若两者都从低位取，“某几种字体永远配某一种边”就会露出来
        const edge=(h>>>3)%3;
        if(edge===1) face.className+=' c1';
        else if(edge===2) face.className+=' c2';
        face.style.fontSize=(0.84+((h>>>9)%6)*0.05).toFixed(3)+'em';
        const pad=0.06+(g%5)*0.05;
        face.style.padding=pad.toFixed(3)+'em '+(pad*0.72).toFixed(3)+'em';
        const rot=-9+((h>>>5)%181)/10;
        const dx=((g>>>7)%19)-9;
        // 剪下来的字很少正好在纸片正中：让它偏个两三像素，才像随手一剪
        const iox=((h>>>11)%7)-3, ioy=((g>>>11)%7)-3;
        let tp=leadAt[ti];
        if(tp==null||tp===undefined) tp=starts[tk.a]||0;
        sl.style.opacity='0';
        sl.style.transform='translate('+dx+'px,'+(-fs*0.22).toFixed(1)+'px) rotate('+(rot+13).toFixed(1)+'deg) scale(1.18)';
        cardWrap.appendChild(sl);
        // 高度量一次存下来：后面每帧算位移要用它，量 getBoundingClientRect 会被
        // 正在跑的入场 transform 缩水，所以用 offsetHeight（不含变换），
        // 再加一行 margin-top 的零头，否则一长串累加下来会差出小半张纸。
        const hh=(sl.offsetHeight||fs*1.2)+fs*0.02;
        slips.push({el:sl, ink:ink, fs:fs, rot:rot, dx:dx, tp:tp, io:[iox,ioy], k:-1, h:hh});
      }
      cardAvail=Math.max(0, window.innerHeight-pxVar('--pad')*2);
    }
    // 全部由歌词时钟算：暂停会冻在半空，拖回去纸片会自己缩回没贴的状态。
    function paintCard(p){
      for(let i=0;i<slips.length;i++){
        const s=slips[i];
        let k=(p-s.tp)/CARD_ENTRY;
        if(k<=0){
          if(s.k!==0){
            s.k=0;
            s.el.style.opacity='0';
            s.el.style.transform='translate('+s.dx+'px,'+(-s.fs*0.22).toFixed(1)+'px) rotate('+
              (s.rot+13).toFixed(1)+'deg) scale(1.18)';
          }
          continue;
        }
        if(k>1) k=1;
        if(k===1 && s.k===1) continue;
        s.k=k;
        const e=1-Math.pow(1-k,3), q=1-e;      // 硬停，不回弹
        s.el.style.opacity=(k<0.3?(k/0.3):1).toFixed(2);
        s.el.style.transform='translate('+s.dx+'px,'+(-s.fs*0.22*q).toFixed(1)+'px) rotate('+
          (s.rot+13*q).toFixed(1)+'deg) scale('+(1+0.18*q).toFixed(3)+')';
        // 套印不准：墨先偏一点再归位，看着像印上去的而不是排上去的
        s.ink.style.transform='translate('+(s.io[0]+1.8*q).toFixed(2)+'px,'+(s.io[1]-1.4*q).toFixed(2)+'px)';
      }
      // 印要等最后一个字贴稳了再盖：盖在半空里、或者盖在还没贴上的空白纸上，都不像真的
      if(stampOn && !stampDone && slips.length){
        const last=slips[slips.length-1];
        if(last.k>=1){ stampDone=true; addStamp(last); }
      }
      if(cardAvail>0) refitCards();
    }
    /* 一句太长，纸片列就顶出窗口。以前这里按句子的演唱进度把整列匀速往上推
       （translateY(-溢出量 * prog)），句子唱到一半就已经在滚，唱到句末位移最大，
       最上面那张被窗口硬切成直角——这就是长句看起来「上面被削掉」的原因。
       现在改成按需让位：
         · 位移永远等于「已经贴上的纸总高 - 可见高度」，也就是让最后一张刚好贴在窗口底；
         · 新纸每贴下来一张，总高涨一张，整列才跟着上推一格，不再匀速滚；
         · 顶到看不见的那张，折起来叠到窗口顶端那一摞上（见 pileCard），
           从 slips 里摘掉，总高减一张、位移同时退一张 ——
           这两件事同帧相抵，剩下的纸原地不动，不会跳。
       高度用 k 加权，所以整列是随着纸「贴下来」一起走的，拖进度条也会跟着回退。 */
    function refitCards(){
      let H=0;
      for(let i=0;i<slips.length;i++){
        const s=slips[i];
        const kk=s.k<0?0:(s.k>1?1:s.k);
        H+=s.h*kk;
      }
      let shift=Math.max(0, H-cardAvail);
      const padV=pxVar('--pad')||40;
      // 什么时候收进摞里：这张纸露在外面的那一截，正好等于「它收进去之后那一摞有多厚」。
      // 折走它，窗口顶上空出来的洞正好被摞填满——折早了会露出一段天窗，
      // 折晚了窗口顶上这张纸已经被切掉半边，正是长句看着「上面被削了」的由来。
      // 头一张不用减：它整张留下来当封面，洞就是它自己的高度。
      // 一次最多三张：长句后半段可能一次贴上来好几张，但一次全收会叠成一团——
      // 它们落在同一小片地方，错开反而像一张张压上去。
      let guard=0;
      while(slips.length>1 && guard++<3){
        const s=slips[0];
        if(s.k<1) break;                    // 还在贴的不动，动了等于把半空中的纸撕掉
        // 收进去之后这一摞会有多厚：没封面时它自己就是封面，之后每多一条再加一格
        const after=(pileCover?pileCover.h:s.h)
                  + (pileCover?(pile.length+1)*PILE_STEP:0);
        if(shift<padV+s.h-after) break;     // 还露着比一摞更厚的一截，先不收
        pileCard(s);
        slips.shift();
        H-=s.h;
        shift=Math.max(0, H-cardAvail);
      }
      cardWrap.style.transform='translateY('+(-shift).toFixed(1)+'px)';
    }
    /* ==================== 七、顶端纸摞：一张压一张 ==================== */
    /* ---- 窗口顶端那一摞 ----
       长句一张张把纸顶出窗口，顶出去的不飞走，而是码成一小摞：
         · 最早顶出去的那张当「封面」，整张留着、字也留着——这一句是从这个字起的，
           它就该一直看得见，不然顶上只剩一叠没有字的纸边，不知道是哪一句。
         · 后面顶出去的都折成薄条，塞到封面底下，一张压一张，越码越厚。
       不能直接给 .slip 加动画——它的 transform 每帧被入场动画写死，两条动画抢同一个
       属性，谁后写谁生效；所以照旧克隆到浮层，只是这回落下就不走了。 */
    const PILE_MAX=6;          // 封面底下最多再压几张折条
    const PILE_SLICE=5;        // 折起来之后那一条有多高（px）
    const PILE_STEP=1.6;       // 每多一张，下面那些各沉多少（px）——这一格就是厚度
    let pile=[], pileCover=null;
    // 一摞纸共用那一条 transform。先 translate 到落点、再 -50% 归到中心，
    // 缩放和旋转才绕着自己的中心走，压扁时是一条横着的纸，不会一头扎到旁边去。
    // dy 是散场时额外加的量：淡出往下沉、散掉往上浮，默认 0。
    function pileStyle(it, dy){
      const ty=it.ty+(dy||0);
      return 'translate('+it.tx.toFixed(1)+'px,'+ty.toFixed(1)+'px)'+
             ' translate(-50%,-50%) rotate('+it.rot.toFixed(2)+'deg) scale('+
             (it.sx||1).toFixed(2)+','+it.sy.toFixed(3)+')';
    }
    function layoutPile(anim){
      // 横向对齐纸列中心：纸是随手贴的、本来就左右歪，码成一摞还歪着会像一堆碎纸
      const cw=cardWrap.getBoundingClientRect();
      const cx=cw.left+cw.width/2;
      const tr=anim?'transform .40s cubic-bezier(.3,.72,.2,1)':'none';
      if(pileCover){
        const c=pileCover;
        c.tx=cx; c.ty=3+c.h/2;          // 整张顶在窗口上沿，不再压扁
        c.el.style.transition=tr;
        c.el.style.transform=pileStyle(c);
        c.el.style.setProperty('--sy',c.sy.toFixed(3));
      }
      // 折条一律排在封面底下：下标 0 紧贴封面，越往后越靠下，整摞是往下长的。
      const base=3+(pileCover?pileCover.h:0);
      for(let i=0;i<pile.length;i++){
        const it=pile[i];
        it.tx=cx+it.jx;
        // 每张多沉的那一格带一点随手误差：真叠出来的摞不会是一格一格的等距，
        // 但差太多就成了散纸，所以只给 ±0.15。
        it.ty=base+PILE_SLICE/2+i*PILE_STEP+(it.jt||0);
        // 宽度统一收成封面的宽：纸本来就是一张张一样的，只有进了这一摞才被折起来。
        // 各按各的原宽摆，边上就参差成几块长短不一的小方块——那不是纸摞，是色块。
        it.sx=pileCover?(pileCover.w/it.w):0.94;
        it.el.style.transition=tr;
        it.el.style.transform=pileStyle(it);
        it.el.style.setProperty('--sy',it.sy.toFixed(3));
        // 折进去的纸落在摞的阴影里，统一压暗一档——不逐层递减：
        // 递减会让白纸越往下越像灰条，成了在纸上码水泥。
        // 只压这一档，红黑两色条就没那么跳，整摞看着是一叠，不是几道横杠。
        it.el.style.filter='brightness(.95)';
      }
    }
    // 放不下了就把压在底下的那张淡掉。不封顶的话这一摞会顺着窗口一路长下去，盖住整句。
    function dropPile(it){
      const el=it.el;
      // 和纸片同一档时长：摞先散完、纸片还在飞，会像两件事
      el.style.transition='transform .38s cubic-bezier(.3,.7,.2,1), opacity .34s linear';
      el.style.transform=pileStyle(it, 9);
      el.style.opacity='0';
      setTimeout(function(){ el.remove(); },460);
    }
    // 换句 / 进间奏：这一摞跟着一起散，不是凭空留在窗口顶上
    function clearPile(instant){
      if(!pile.length && !pileCover) return;
      const gone=pile.slice(); pile=[];
      if(pileCover) gone.push(pileCover);
      pileCover=null;
      for(let i=0;i<gone.length;i++){
        const it=gone[i], el=it.el;
        if(instant){ el.remove(); continue; }
        el.style.transition='transform .44s cubic-bezier(.3,.7,.2,1), opacity .40s linear';
        el.style.transform=pileStyle(it, -6);
        el.style.opacity='0';
        setTimeout(function(){ el.remove(); },520);
      }
    }
    /* 把顶上那张收进摞里：克隆进浮层，本体立刻摘掉。
       尺寸必须量 .face——竖排的 .slip 只有几像素宽（宽度在纸上不在容器上），
       拿它的矩形去折，纸会缩成一根竖线，还会因为缩放中心落在窄盒子里甩到旁边。 */
    function pileCard(s){
      const f=s.el.querySelector('.face');
      if(!f){ s.el.remove(); return; }
      const w0=f.offsetWidth, h0=f.offsetHeight;
      const r=f.getBoundingClientRect();
      if(!w0||!h0||r.width<2||r.height<2){ s.el.remove(); return; }
      const c=cloneSlip(s, w0, h0);
      const w=document.createElement('div');
      w.className='pk';
      w.style.width=w0+'px'; w.style.height=h0+'px';
      w.appendChild(c);
      const it={el:w, tx:r.left+r.width/2, ty:r.top+r.height/2, h:h0, w:w0,
                rot:s.rot, sx:1, sy:1, jx:0};
      // 起手钉在原位：这一帧它和 #cards 里那张正好重合，看不出换了容器
      w.style.setProperty('--sy',it.sy.toFixed(3));
      w.style.transition='none';
      w.style.transform='translate('+it.tx.toFixed(1)+'px,'+it.ty.toFixed(1)+'px)'+
        ' translate(-50%,-50%) rotate('+s.rot.toFixed(2)+'deg) scale(1,1)';
      pileLayer.appendChild(w);
      if(!pileCover){
        // 第一张：整张留下来当封面。角度不动（它就是原来那张纸，只是停住了），
        // 字也不抹掉——这一句的起头字得一直看得见，否则顶上只剩一叠没有字的纸边。
        w.className='pk cover';
        pileCover=it;
      }else{
        // 后面那些折成薄条塞到封面底下。角度只留四分之一：
        // 一摞纸是一张张码齐的，原封不动带过来会斜得像一摊碎纸；
        // 但也不能全正，留一点点歪才看得出是一张张压上去的。
        it.sy=PILE_SLICE/h0;
        it.sx=0.94;
        it.rot=(Math.random()*1.1-0.55);
        it.jx=(Math.random()*1.7-0.85);
        it.jt=(Math.random()*0.3-0.15);
        w.style.setProperty('--sy',it.sy.toFixed(3));
        pile.unshift(it);                                // 新的紧贴封面
        while(pile.length>PILE_MAX) dropPile(pile.pop());
      }
      void w.offsetWidth;   // 先把「原位置」这一帧定下来，否则下一行的过渡起点会被并掉
      layoutPile(true);
      s.el.remove();
    }
    /* ==================== 八、撕走：换句与间奏共用 ==================== */
    // 换句：这一叠纸被撕走。本体立刻收掉，纸在浮层里各自飞散。
    // 每张纸抽一整套自己的参数：什么时候起跑、走多久、走哪条曲线、
    // 离墙多远（景深三档）、中途抬多高、什么时候化掉。
    // 景深用固定配额轮着分、快慢两组都必须有——纯随机又会糊回一团噪点。
    const TEAR_DEPTH=[1,2,0,2,0,1,2,1,0,2,1,0];
    const TEAR_EASE=['cubic-bezier(.10,.84,.20,1)','cubic-bezier(.50,.04,.82,.28)'];
    // 信封印：一条方框加一道折口（外加一个小点当封口扣），红墨压进纸里。
    // 用 currentColor 画，三种纸各自换墨色，靠 CSS 里 .on / .on-k / .on-r 决定。
    // 挂在最后一张纸的内部，换句撕走时它跟着这张纸一起飞。
    const STAMP_SVG='<svg viewBox="0 0 54 41" xmlns="http://www.w3.org/2000/svg">'+
      '<rect x="1.7" y="1.7" width="50.6" height="37.6" fill="none" '+
      'stroke="currentColor" stroke-width="2.6"/>'+
      '<path d="M1.7 1.7 L27 21.6 L52.3 1.7" fill="none" stroke="currentColor" '+
      'stroke-width="2.6" stroke-linejoin="miter"/>'+
      '<circle cx="27" cy="21.6" r="2.1" fill="currentColor"/></svg>';
    function addStamp(s){
      if(s.el.querySelector('.stamp')) return;
      const d=document.createElement('div');
      // 墨色跟着纸走：白纸正片叠底的红印最像压进去的，黑纸得换成不叠底的亮红，红纸换黑印
      d.className='stamp on'+(s.el.classList.contains('k')?' on-k':(s.el.classList.contains('r')?' on-r':''));
      // 位置按纸上那一块的实际矩形算。这叠纸是竖排的，.slip 自己的 offsetWidth
      // 只有几像素（宽度不在它身上），拿它定位会把印甩到纸外面去。
      const r=s.el.querySelector('.face').getBoundingClientRect();
      // 偏左挂出去一半，一半压在纸上，才像随手盖的而不是居中排的
      d.style.left=(-r.width*0.55).toFixed(1)+'px';
      d.style.top=(r.height-15).toFixed(1)+'px';
      d.innerHTML=STAMP_SVG;
      s.el.appendChild(d);
      void d.offsetHeight;             // 先落一次样式，进场动画才会从头播
      d.classList.add('stamp-in');
    }
    // calm = 间奏/纯音乐用：那时没有新纸挡在前面，右边只剩 --pad 那么宽的空档，
    // 照换句的量走会在窗口右缘被切成一条直线，所以横移收到 0.85 一档，靠抬高与褪色收场。
    function tearCards(calm){
      const live=[];
      for(let i=0;i<slips.length;i++) if(slips[i].k>0.15 && slips[i].el.style.visibility!=='hidden') live.push(i);
      const n=live.length; if(!n) return;
      const mid=(n-1)/2;
      const cx=calm?0.85:1;
      const fromMid=Math.random()<.6;      // 多数从中缝两头断，偶尔从最上面往下传
      const phase=Math.random()*TEAR_DEPTH.length|0;
      for(let j=0;j<n;j++){
        const i=live[j], s=slips[i];
        const r=s.el.getBoundingClientRect();
        if(r.width<2||r.height<2) continue;
        const d=TEAR_DEPTH[(i+phase)%TEAR_DEPTH.length];   // 0 远 1 中 2 近
        // 新句是立刻贴上的，纸得赶紧让开：大半先快后慢地抽走，
        // 少数留下来「被风卷」——先原地飘一点再猛地被带走，乱就乱在这几张身上。
        const out=Math.random()<.65;
        let tx,sc,ay,mag,sm;
        // 远端:16~24 → 34~46，中:28~38 → 58~72，近:42~52 → 82~98。
        // 之前飞得太客气：窗口就这么宽，纸横向挪不到半列就开始淡，
        // 看着不像被抽走，倒像自己褪色。宁可在窗口边缘被裁一刀——那正是抽走的痕迹。
        if(d===0){ tx=(50+Math.random()*16)*cx; sc=.83+Math.random()*.05;
                   ay=-(2+Math.random()*3); mag=3+Math.random()*4; sm=.94; }
        else if(d===1){ tx=(86+Math.random()*18)*cx; sc=.92+Math.random()*.04;
                   ay=-(4+Math.random()*4); mag=6+Math.random()*6; sm=.97; }
        else { tx=(120+Math.random()*25)*cx; sc=1+Math.random()*.06;
                   ay=-(7+Math.random()*5); mag=9+Math.random()*9; sm=1.01; }
        // 飞行时长整体放宽一档：以前 240~330ms，纸刚离位就已经淡到看不见，
        // 像是被「擦」掉而不是被抽走。现在留出足够的时间让它飞一段、慢慢散。
        const dur=out?320+Math.random()*90:470+Math.random()*100;
        const span=fromMid?Math.abs(j-mid)/Math.max(1,mid):j/Math.max(1,n-1);
        const dl=span*85+Math.random()*14;
        const sign=Math.random()<.5?-1:1;
        const r0=s.rot;
        const w=document.createElement('div');
        w.className='flyw fly';
        w.style.left=r.left+'px'; w.style.top=r.top+'px';
        w.style.width=r.width+'px'; w.style.height=r.height+'px';
        w.style.setProperty('--dur',dur.toFixed(0)+'ms');
        w.style.setProperty('--dl',dl.toFixed(0)+'ms');
        w.style.setProperty('--ez',out?TEAR_EASE[0]:TEAR_EASE[1]);
        w.style.setProperty('--tx',tx.toFixed(0)+'px');
        w.style.setProperty('--ty',((j-mid)*8+(Math.random()*12-6)).toFixed(0)+'px');
        w.style.setProperty('--ay',ay.toFixed(0)+'px');
        w.style.setProperty('--r0',r0.toFixed(1)+'deg');
        w.style.setProperty('--rm',(r0+mag*sign*.45).toFixed(1)+'deg');
        w.style.setProperty('--tr',(r0+mag*sign).toFixed(1)+'deg');
        w.style.setProperty('--sc',sc.toFixed(3));
        w.style.setProperty('--sm',sm.toFixed(3));
        const c=cloneSlip(s, r.width, r.height);
        // 渐隐全部改成按飞行时长的比例算，不再各档写死毫秒。
        // 原来远端只给 110ms：纸刚离开原位就淡没了，看着像画面闪了一下。
        // 现在每档都拿七八成的时间去淡，收尾拖到整段飞行的末尾；
        // 而且「延迟 + 渐隐」始终留一成余量——外壳的 animationend 一到就把整张
        // 摘掉，渐隐要是比外壳还长，后半截就被硬切，等于白加。
        let fd,fdl;
        if(d===0){ fdl=dl+dur*0.10; fd=dur*0.80; }        // 远端：淡得略急，靠消失得快显出远
        else if(d===1){ fdl=dl+dur*0.14; fd=dur*0.80; }
        else { fdl=dl+dur*0.18; fd=dur*0.78; }            // 近端：一路拖着最后一丝
        c.style.setProperty('--fd',fd.toFixed(0)+'ms');
        c.style.setProperty('--fdl',fdl.toFixed(0)+'ms');
        c.classList.add('diss');
        w.appendChild(c);
        // 内层的褪色也会往上冒 animationend，别让它把还在飞的纸提前摘掉
        w.addEventListener('animationend',function(e){ if(e.target===w) w.remove(); });
        tearLayer.appendChild(w);
      }
      // 连着切句时别让浮层堆成山
      while(tearLayer.children.length>30) tearLayer.firstChild.remove();
    }

    /* ==================== 九、换句与间奏 ==================== */
    function hideDots(){
      interlude=false;
      stage.classList.remove('rest');
      dots.classList.remove('on');
      for(const d of dotEls) d.classList.remove('on');
    }
    function updateRest(p){
      const span=nextT0-t1;
      const card=(layoutMode==='card');
      // 预告信：四五秒的空白根本不用填。撕了再飞一张进来，读起来像掉了一帧；
      // 让上一句就停在那儿更像一张纸。所以这一套的间奏门槛比另外两套宽。
      const gate=card?4.0:2.2;
      const on=(span>=gate) && p>t1-0.02;
      const reveal=(layoutMode==='reveal');
      if(on!==interlude){
        interlude=on;
        stage.classList.toggle('rest', on);
      }
      // 逐词浮现这套里，间奏那列站着棍子，三点让开；预告信这套两样都不要
      dots.classList.toggle('on', on && layoutMode==='scan');
      // 预告信：进间奏让纸一张张塌下去，塌完只剩起头字；离开间奏就还原
      if(card){
        if(on) cardSinkTick(p, span); else cardSinkReset();
      }
      if(!on){
        for(const d of dotEls) d.classList.remove('on');
        if(restBar.isOn()) restBar.end();     // exit() 已经在退场的不再打断它
        return;
      }
      const prog=Math.max(0,Math.min(1,(p-t1)/Math.max(0.1,span)));
      const lit=Math.min(3, 1+Math.floor(prog*3));
      for(let i=0;i<dotEls.length;i++) dotEls[i].classList.toggle('on', i<lit);
      if(reveal){
        if(!restBar.isOn()) restBar.begin(p);
        restBar.tick(p);      // 只靠真实播放位置推进，暂停就冻住
      } else restBar.end();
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
      setText(w2, s.next); setText(w3, s.next2);
      layoutChars(); measure(); setRiseVector();
      if(layoutMode==='card') buildCards(typeof s.idx==='number'?s.idx:-1);
      paintAt(nowPos()); paintScroll(nowPos());
    }
    function placeNow(s){
      stopSlide();
      clearGhost();      // 拖进度、切歌：正在散的碎片一律清掉，不留残影
      restBar.end();     // 间奏的棍列重新起算，免得停在旧的时刻上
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

    /* ==================== 十、碎掉退场：另外两套切句时用 ==================== */
    // ---- 切句退场：旧句被复制到 fixed 浮层里，切成碎片由物理带走 ----
    // 本体立刻换成新句，退场和入场并行，歌词节奏一点不耽误，也不会出现半秒空白。
    const FRAG=3;        // 每个字切成几段
    let ghostTimer=0;

    // ---- 碎片物理 ----
    // 一次冲量之后交给积分：位置、速度、角速度、阻力、重力，逐帧算。
    // 原来用 CSS transition 走向预先算好的终态，同一批同时起爆、方向几乎一样，
    // 所以整组碎片看起来只是往上平移再淡掉，没有崩开的劲。
    const SHARD_DRAG=2.4;   // 每秒衰减，空气阻力
    const SHARD_G=420;      // 重力，冲上去之后会微微回落，走的是弧线
    let shards=[], fxRAF=0, fxLast=0;
    let smash=null;         // 立着等人来撞的那一列棍 {targets, col, op, fuse}

    function shardAdd(f, op, vx, vy, vr, life){
      f.style.transform='translate(0,0)';
      f.style.opacity=op;
      shards.push({f:f, x:0, y:0, vx:vx, vy:vy, rot:0, vr:vr, t:0, life:life, op:op});
      if(!fxRAF){ fxLast=0; fxRAF=requestAnimationFrame(fxFrame); }
    }

    // 新句第一个字此刻的位置：它就是那记锤子，正从起飞线往上顶。
    // 每一帧读一次矩形，只有正在撞的那一秒才会走到这里。
    function hammerNow(){
      for(const el of litEl.querySelectorAll('.w')){
        if(el.classList.contains('sp')) continue;
        const r=el.getBoundingClientRect();
        if(!r.width||!r.height) return null;
        return {top:r.top, bottom:r.bottom, y:r.top+r.height/2};
      }
      return null;
    }

    // 锤子扫过哪根，哪根这一帧就碎。判定用「这一帧扫过的那条带」而不是当前矩形：
    // 字飞得快（近 800px/s），掉帧时一帧能跳过十几二十像素，只比矩形会漏掉中间的棍。
    function smashStep(){
      if(!smash) return;
      const h=hammerNow();
      if(!h) return;
      // 记住锤子到过的最高点：只要它已经升过某根棍的下沿，那根就算被撞穿。
      // 比「当前矩形相交」稳——掉帧时一帧能跳过十几像素，棍也还在滑动，只比矩形会漏。
      smash.topMost=Math.min(smash.topMost===undefined?h.top:smash.topMost, h.top);
      const list=smash.targets;
      for(let i=list.length-1;i>=0;i--){
        const n=list[i];
        const r=n.getBoundingClientRect();
        if(!r.width){ list.splice(i,1); continue; }
        if(r.bottom>=smash.topMost-2){
          burstBar(n, smash.op, {vx:0, vy:-480});
          n.remove();
          list.splice(i,1);
        }
      }
      if(!list.length) smashDone();
    }
    function smashDone(){
      if(!smash) return;
      const col=smash.col;
      if(smash.fuse) clearTimeout(smash.fuse);
      smash=null;
      if(col && !col.querySelector('.sb')){
        col.textContent='';
        setTimeout(()=>{ if(!col.querySelector('.sb')) col.classList.remove('on'); }, 60);
      }
    }
    // 引信：锤子没来（暂停、拖进度、没有新词）就把剩下的统一炸掉，不留残骸
    function smashAll(){
      if(!smash) return;
      const list=smash.targets, op=smash.op;
      smash.targets=[];
      for(const n of list){ burstBar(n, op, {vx:0, vy:-300}); n.remove(); }
      smashDone();
    }

    function fxFrame(ts){
      const dt=fxLast?Math.min(0.05,(ts-fxLast)/1000):0.016;
      fxLast=ts;
      smashStep();
      for(let i=shards.length-1;i>=0;i--){
        const s=shards[i];
        const d=Math.exp(-SHARD_DRAG*dt);
        s.vx*=d;
        s.vy=s.vy*d+SHARD_G*dt;
        s.x+=s.vx*dt; s.y+=s.vy*dt; s.rot+=s.vr*dt; s.t+=dt;
        const k=s.t/s.life;
        if(k>=1){ s.f.remove(); shards.splice(i,1); continue; }
        s.f.style.transform='translate('+s.x.toFixed(1)+'px,'+s.y.toFixed(1)+'px)'
                          +' rotate('+s.rot.toFixed(1)+'deg)';
        // 前七成保持原本的亮度，最后三成才退，免得一开始就发灰
        s.f.style.opacity=(s.op*Math.min(1,(1-k)/0.30)).toFixed(3);
      }
      const g=document.getElementById('ghost');
      if(g && !shards.length && !g.children.length) g.remove();
      if(shards.length || smash) fxRAF=requestAnimationFrame(fxFrame);
      else fxRAF=0;
    }

    function clearGhost(){
      if(ghostTimer){ clearTimeout(ghostTimer); ghostTimer=0; }
      shards=[];                    // 元素就在浮层里，跟着浮层一起没
      if(smash){ if(smash.fuse) clearTimeout(smash.fuse); smash=null; }
      const g=document.getElementById('ghost');
      if(g) g.remove();
    }

    function ghostLayer(){
      let g=document.getElementById('ghost');
      if(!g){ g=document.createElement('div'); g.id='ghost'; document.getElementById('wrap').appendChild(g); }
      return g;
    }

    // 旧句退场：从句子下面（新句第一个字的起飞线）给一记冲量，
    // 碎片被从下往上顶开——越靠下的字冲得越猛，整句读起来是挨了一下，而不是自己散开。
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

      const g=ghostLayer();
      const colR=litEl.getBoundingClientRect();
      const srcX=colR.left+colR.width/2;
      const srcY=Math.max(colR.bottom+340, 720);     // 力源就在起飞线上，句子底下

      for(const it of words){
        const r=it.r, segH=r.height/FRAG, cx=r.left+r.width/2;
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

          const cy=r.top+segH*(k+0.5);
          const dx=cx-srcX, dy=cy-srcY;
          const d=Math.max(40,Math.hypot(dx,dy));
          const near=Math.min(1.5, 300/d+0.45);       // 离力源越近，冲得越猛
          const vx=(dx/d)*430*near+(Math.random()-0.5)*320;
          const vy=(dy/d)*430*near-(90+Math.random()*130);
          shardAdd(f, it.op, vx, vy, (Math.random()-0.5)*520, 0.60+Math.random()*0.35);
        }
      }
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

    // 预告信换句：这一叠纸被撕走，新句的纸立刻从头开始贴。
    // 撕走的是浮层里的克隆，本体直接换掉，所以不留半秒空白。
    function cardSwap(s){
      if(slideTimer){ clearTimeout(slideTimer); slideTimer=0; }
      strip.style.transition='none';
      strip.style.transform='translateX(0)';
      w3.classList.remove('in');
      w3.style.opacity='0';
      hideDots();
      tearCards();
      stage.style.transition='none';
      stage.style.opacity='1';
      applySlots(s);
    }

    /* ==================== 十一、对外接口 ==================== */
    function render(s){
      lastState=s;
      const k=s.kind||'idle';
      if(k!=='lyrics'){
        const changed=(kind!==k);
        kind=k; document.body.dataset.kind=kind;
        starts=[]; toks=[]; tops=[]; heights=[]; charsArr=[]; totalH=0; overflow=0; hotIdx=-1;
        lastIdx=-100;
        dimEl.textContent=s.cur||''; litEl.textContent='';
        stopSlide();
        // 纯音乐状态 Swift 每拍都推一次 render，这里不能每来一次就把浮层清掉，
        // 否则棍子炸出来的碎片活不过 125ms
        if(changed){ clearGhost(); finishGlow(); restBar.end(); }
        // 没有歌词的纯音乐：逐词浮现这套里换成文字棍频谱；其余状态、以及逐字点亮那套，一律收掉
        if(k==='title' && layoutMode==='reveal') specBar.begin(); else specBar.exit();
        if(layoutMode==='card' && changed) cardClear();
        setText(w2, s.next); setText(w3, '');
        stage.style.transform='translateY(0)';
        w1.classList.remove('fade'); w2.classList.remove('fade'); w3.classList.remove('fade');
        hideDots();
        return;
      }
      kind='lyrics'; document.body.dataset.kind='lyrics';
      specBar.exit();      // 歌词一起来，纯音乐那列棍整列炸掉

      t0=s.t0||0; t1=s.t1||t0+6; nextT0=s.nextT0||t1+1;
      const idx=(typeof s.idx==='number')?s.idx:-1;
      const cont=(idx>=0 && lastIdx>=0 && idx===lastIdx+1);
      lastIdx=idx;
      if(cont){ if(layoutMode==='reveal') revealSwap(s); else if(layoutMode==='card') cardSwap(s); else slideTo(s); } else placeNow(s);
      // 间奏那列棍放在换句之后交出去：要靠刚立起来的新句第一个字当锤子。
      // 跳跃换句时 placeNow 已经把棍列收干净，这里自然什么都不做。
      restBar.exit(layoutMode==='reveal' && cont);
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

    (function loop(){
      const p=nowPos();
      if(specBar.isOn()) specBar.tick(p);       // 纯音乐：也吃真实播放位置，暂停即冻住
      if(kind==='lyrics' && !paused){ paintAt(p); paintScroll(p); updateRest(p); }
      requestAnimationFrame(loop);
    })();

    paint();setFont(22);setColumns(true);
    </script></body></html>
    """
}

// MARK: - 颜色小工具

extension NSColor {
    /// "#C6F4E4" → sRGB
    convenience init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: 1)
    }
}

// MARK: - 入口

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
