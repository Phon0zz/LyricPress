import Foundation

// Apple 的 TTML 有一半歌曲只有整行时间（itunes:timing="Line"），没有逐字。
// 网易云的 YRC 带真正的逐字时间，这里在 Apple 没有逐字时补上。

private let neHeaders: [String: String] = [
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
    "Referer": "https://music.163.com/",
    "Cookie": "os=pc; appver=8.9.70",
    "Accept": "*/*"
]

/// 同步 GET：只在歌词队列上调用，不阻塞主线程。
/// 网易云对密集请求会回 200 + `{"code":405,"msg":"操作频繁，请稍候再试"}`：
/// 这里识别到就进冷却（cooldown）并直接返回 nil，冷却期内不再打接口（越打封得越久）；
/// 同时对 music.163.com 的请求做最小间隔节流，正常取词根本碰不到限流。
private let neGateLock = NSLock()
private var neCoolUntil = Date.distantPast
private var neLastReqAt = Date.distantPast

func neCooldownRemaining() -> TimeInterval {
    neGateLock.lock(); defer { neGateLock.unlock() }
    return max(0, neCoolUntil.timeIntervalSinceNow)
}
func neCoolingDown() -> Bool { neCooldownRemaining() > 0 }
func neTripCooldown(_ seconds: TimeInterval = 60) {
    neGateLock.lock()
    let until = Date().addingTimeInterval(seconds)
    if until > neCoolUntil { neCoolUntil = until }
    neGateLock.unlock()
}
/// 给网易云请求让出节拍：同一时刻只发一条，间隔至少 0.45s
private func neWaitTurn() {
    neGateLock.lock()
    let now = Date()
    let slot = max(now, neLastReqAt.addingTimeInterval(0.45))
    neLastReqAt = slot
    neGateLock.unlock()
    let wait = slot.timeIntervalSince(now)
    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
}
private func neBodyIsRateLimited(_ data: Data) -> Bool {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let code = root["code"] as? Int else { return false }
    // 405 = 操作频繁；-462 = 要求手机验证（同样是限流风控）
    return code == 405 || code == -462
}

func neGet(_ urlString: String, timeout: TimeInterval = 3.5,
           headers: [String: String]? = nil) -> Data? {
    guard let url = URL(string: urlString) else { return nil }
    let isNE = (url.host ?? "").hasSuffix("music.163.com")
    if isNE {
        if neCoolingDown() { return nil }
        neWaitTurn()
    }
    var req = URLRequest(url: url)
    req.timeoutInterval = timeout
    for (k, v) in (headers ?? neHeaders) { req.setValue(v, forHTTPHeaderField: k) }
    let sem = DispatchSemaphore(value: 0)
    var out: Data?
    let task = URLSession.shared.dataTask(with: req) { data, _, _ in
        if isNE, let d = data, neBodyIsRateLimited(d) {
            neTripCooldown(60)
            out = nil
        } else {
            out = data
        }
        sem.signal()
    }
    task.resume()
    if sem.wait(timeout: .now() + timeout + 2) == .timedOut { task.cancel(); return nil }
    return out
}

func neEncode(_ s: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}

// MARK: 搜索与挑版本

struct NeSong {
    var id: Int
    var title: String
    var artists: String
    var duration: Double
}

func neSearch(title: String, artist: String) -> [NeSong] {
    let q = neEncode(artist.isEmpty ? title : "\(title) \(artist)")
    /* 注意是 `/api/search/get`，不是 `/api/search/get/web`：
       后者被网易云单独上了严格限流（2026-12-27 实测连续请求就全回 405
       「操作频繁」，导致所有 Edge 网页视频都查不到词、全掉进无歌词 DVD 模式）；
       `/api/search/get` 同结构、同字段，搜索正常。 */
    guard let data = neGet("https://music.163.com/api/search/get?s=\(q)&type=1&limit=10&offset=0"),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let result = root["result"] as? [String: Any],
          let songs = result["songs"] as? [[String: Any]] else { return [] }
    var out: [NeSong] = []
    for s in songs {
        guard let id = s["id"] as? Int,
              let name = s["name"] as? String else { continue }
        let artistArr = (s["artists"] as? [[String: Any]]) ?? []
        let names = artistArr.compactMap { $0["name"] as? String }.joined(separator: "/")
        out.append(NeSong(id: id, title: name,
                          artists: names,
                          duration: Double((s["duration"] as? Int) ?? 0) / 1000.0))
    }
    return out
}

/// 版本标记：候选带、原曲没带，就是另一个录音，不能拿来当歌词。
/// 英文按词边界匹配（否则 "Live" 会命中 "Alive"、"Olive"），中文直接包含。
private let variantWords = ["remix", "live", "cover", "instrumental", "karaoke", "acoustic",
                            "demo", "nightcore", "remaster", "reprise", "reverb", "slowed", "mv", "solo", "ver",
                            "music box", "piano", "guitar", "sped up",
                            "伴奏", "翻唱", "翻自", "现场", "纯音乐", "重制", "原唱",
                            "女声版", "男声版", "童声版", "钢琴版", "吉他版",
                            "加速版", "降速版", "片段", "剪辑", "dj版", "慢摇",
                            // 视频源常撞上的「另一个录音」：八音盒、指弹、各种乐器改编
                            "オルゴール", "八音盒", "指弹", "カバー", "歌ってみた", "弾いてみた",
                            "钢琴", "吉他", "小提琴", "大提琴", "弦乐", "口琴", "洋琴"]

private func containsWord(_ hay: String, _ w: String) -> Bool {
    if w.unicodeScalars.allSatisfy({ $0.isASCII }) {
        return hay.range(of: "\\b\(w)\\b", options: .regularExpression) != nil
    }
    return hay.contains(w)
}

private func hasOtherVersion(_ cand: String, than origin: String) -> Bool {
    let c = foldScript(cand).lowercased()
    let o = foldScript(origin).lowercased()
    for w in variantWords where containsWord(c, w) && !containsWord(o, w) { return true }
    return false
}

/* 挑版本，宁缺毋滥。
   之前只打分不拒绝：歌手差一个人只加 3 分、时长差十几秒只加 6 分，
   于是《Slow Down》搜出十条同名歌，选了个别人唱的 198 秒版本，
   屏幕上就一直是另一首歌的词。现在三条硬门槛，过不了直接丢掉：
     1. 不能是 remix / live / 翻唱 / 伴奏 之类的另一个录音；
     2. 歌手必须对得上（简繁折叠后比较，多歌手取首段）；
     3. 时长差超过 6 秒的不是同一段录音。
   标题归一化后不完全一样的，只在时长差 2 秒以内才放行。 */
func nePick(_ songs: [NeSong], title: String, artist: String, duration: Double,
            tolerance: Double = 6) -> NeSong? {
    let nt = normKey(foldScript(title))
    guard !nt.isEmpty else { return nil }
    /* 网页源传进来的时长是「视频长度」，带片头片尾，比录音本身长一两分钟很正常。
       但现在不再给视频源放宽时长门槛：tolerance 统一 20 秒，时长差超过就判无命中，
       撞名歌十有八九时长不一样，靠这一刀直接筛掉。歌手匹配仍照旧（不必完全一致）。 */
    let loose = tolerance > 10
    let noArtist = artist.trimmingCharacters(in: .whitespaces).isEmpty
    var best: (NeSong, Double)?
    for s in songs {
        if hasOtherVersion(s.title, than: title) { continue }
        /* 版本词也可能只在歌手栏里：「打上花火 (DAOKO×米津玄師)」的歌手是
           「コロムビアオルゴール」—— 标题看着像原唱，其实是八音盒改编。 */
        if hasOtherVersion(s.artists, than: artist) { continue }

        let st = normKey(foldScript(s.title))
        guard !st.isEmpty else { continue }
        var score = 0.0
        if st == nt {
            score = 0
        } else if st.contains(nt) || nt.contains(st) {
            let dd0 = (s.duration > 0 && duration > 0) ? abs(s.duration - duration) : 99
            if dd0 > tolerance { continue }
            score = 1.5
        } else {
            continue
        }

        if s.duration > 0 && duration > 0 {
            let dd = abs(s.duration - duration)
            if dd > tolerance { continue }
            score += dd * 0.2        // 剩下的差别按接近程度排序
        }

        if !noArtist && !artistMatches(s.artists, artist) {
            /* 歌手名对不上是常事：Apple 记 "Jay Chou"，网易云写「周杰伦」。
               但这也是串歌最容易钻的口子，所以只留一条窄路：
               标题一字不差、时长差 1.5 秒以内，才认。
               网页源的歌手字段经常是频道名（「某某音乐台」），放宽到标题一字不差即可。 */
            if loose {
                guard st == nt else { continue }
                score += 2
            } else {
                guard st == nt, s.duration > 0, duration > 0,
                      abs(s.duration - duration) <= 1.5 else { continue }
                score += 2
            }
        }
        if best == nil || score < best!.1 { best = (s, score) }
    }
    return best?.0
}

// MARK: YRC 解析

private let creditPattern = try! NSRegularExpression(
    pattern: "^(作词|作曲|编曲|制作人?|监制|录音|混音|母带|出品|发行|词|曲|OP|SP|Producer|Composer|Lyricist|Arranger|Mixing|Mastering)\\s*[：:]",
    options: [])

func isCreditLine(_ text: String) -> Bool {
    let t = text.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return true }
    let r = NSRange(location: 0, length: (t as NSString).length)
    return creditPattern.firstMatch(in: t, range: r) != nil
}

/// YRC 形如：[6240,10000](6240,1250,0)监(7490,1250,0)制…
/// 网易云常把「唱一句 → 停几秒 → 再唱一句」写成同一行，
/// 这里按字间停顿把长行拆开，避免一个字被拉成好几秒。
func parseYRC(_ raw: String) -> [LyricLine] {
    let lineRe = try! NSRegularExpression(pattern: "^\\[(\\d+),(\\d+)\\](.*)$", options: [])
    let wordRe = try! NSRegularExpression(pattern: "\\((\\d+),(\\d+),(\\d+)\\)([^\\(]*)", options: [])
    var out: [LyricLine] = []

    for rawLine in raw.components(separatedBy: "\n") {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard let lm = lineRe.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { continue }
        let ns = line as NSString
        let body = ns.substring(with: lm.range(at: 3))

        let wmatches = wordRe.matches(in: body, range: NSRange(location: 0, length: (body as NSString).length))
        guard !wmatches.isEmpty else { continue }
        let bns = body as NSString

        var chars: [Character] = []
        var starts: [Double] = []
        var ends: [Double] = []
        for wm in wmatches {
            let wStart = (Double(bns.substring(with: wm.range(at: 1))) ?? 0) / 1000.0
            let wDur = (Double(bns.substring(with: wm.range(at: 2))) ?? 0) / 1000.0
            let text = bns.substring(with: wm.range(at: 4))
            let cs = Array(text)
            if cs.isEmpty { continue }
            for (i, ch) in cs.enumerated() {
                chars.append(ch)
                // 一个词里多个字（如英文单词）在词内均分
                if cs.count > 1 {
                    let a = wStart + wDur * Double(i) / Double(cs.count)
                    let b = wStart + wDur * Double(i + 1) / Double(cs.count)
                    starts.append(a); ends.append(b)
                } else {
                    starts.append(wStart); ends.append(wStart + max(0.12, wDur))
                }
            }
        }
        guard !chars.isEmpty else { continue }

        // 去掉首尾空白，并保持三组数组对齐
        while let f = chars.first, f == " " || f == "　" { chars.removeFirst(); starts.removeFirst(); ends.removeFirst() }
        while let l = chars.last, l == " " || l == "　" { chars.removeLast(); starts.removeLast(); ends.removeLast() }
        guard !chars.isEmpty else { continue }

        // 按长停顿切段：句间空拍不该由一个字的填色兜着。
        // 阈值取「字间距中位数」的倍数，慢歌不会被误切。
        var segStart = 0
        var segs: [(Int, Int)] = []
        if chars.count > 2 {
            var gaps: [Double] = []
            for i in 1..<chars.count { gaps.append(max(0, starts[i] - starts[i - 1])) }
            let sorted = gaps.sorted()
            let median = sorted[sorted.count / 2]
            let limit = max(1.6, median * 2.8)
            for i in 1..<chars.count where starts[i] - starts[i - 1] > limit {
                segs.append((segStart, i))
                segStart = i
            }
        }
        segs.append((segStart, chars.count))

        for (a, b) in segs {
            let chunk = Array(chars[a..<b])
            let text = String(chunk)
            if isCreditLine(text) { continue }
            let wts = Array(starts[a..<b])
            let e = ends[b - 1]
            out.append(LyricLine(time: wts[0], text: text, wt: wts,
                                 endTime: e > wts[0] ? e : wts[0] + 1.2))
        }
    }
    out.sort { $0.time < $1.time }
    return out
}

/// 把 YRC 摊平成「一个字 + 它的起点」，空格丢掉
func parseYRCChars(_ raw: String) -> [(ch: Character, time: Double)] {
    let lineRe = try! NSRegularExpression(pattern: "^\\[(\\d+),(\\d+)\\](.*)$", options: [])
    let wordRe = try! NSRegularExpression(pattern: "\\((\\d+),(\\d+),(\\d+)\\)([^\\(]*)", options: [])
    var out: [(Character, Double)] = []
    for rawLine in raw.components(separatedBy: "\n") {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard let lm = lineRe.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { continue }
        let body = (line as NSString).substring(with: lm.range(at: 3))
        let bns = body as NSString
        for wm in wordRe.matches(in: body, range: NSRange(location: 0, length: bns.length)) {
            let wStart = (Double(bns.substring(with: wm.range(at: 1))) ?? 0) / 1000.0
            let wDur = (Double(bns.substring(with: wm.range(at: 2))) ?? 0) / 1000.0
            let cs = Array(bns.substring(with: wm.range(at: 4)))
            for (i, ch) in cs.enumerated() {
                if ch == " " || ch == "　" { continue }
                out.append((ch, cs.count > 1 ? wStart + wDur * Double(i) / Double(cs.count) : wStart))
            }
        }
    }
    return out
}

/// Apple 只给整行时间时：行与行的切分听 Apple 的，行内每个字听网易云的。
/// 每行按自己的首尾做一次归一化，所以网易云整体偏了也能拉回来。
func mergeWordTiming(appleLines: [LyricLine], yrcRaw: String) -> [LyricLine]? {
    let flat = parseYRCChars(yrcRaw)
    guard flat.count > 20 else { return nil }

    var out: [LyricLine] = []
    var idx = 0
    var detailed = 0

    for L in appleLines {
        let chars = Array(L.text).filter { $0 != " " && $0 != "　" }
        guard !chars.isEmpty else { continue }

        // 用时间对齐当前位置：简繁或标点差一个，会靠这一步自愈
        var bestJ = idx
        var bestD = Double.infinity
        let lo = max(0, idx - 3), hi = min(flat.count - 1, idx + 3)
        if lo <= hi {
            for j in lo...hi {
                let d = abs(flat[j].time - L.time)
                if d < bestD { bestD = d; bestJ = j }
            }
        }
        if bestD < 2.0 { idx = bestJ }
        guard idx + chars.count <= flat.count else { break }

        let slice = Array(flat[idx ..< idx + chars.count])
        idx += chars.count

        let b = L.time
        let e = max(b + 0.4, L.endTime)
        var starts: [Double]

        if slice.count == 1 {
            starts = [b]
        } else {
            let u0 = slice.first!.time
            let u1 = slice.last!.time
            let usable = max(0.3, (e - b) - 0.25)
            if u1 - u0 < 0.15 {
                starts = (0..<slice.count).map { b + usable * Double($0) / Double(slice.count) }
            } else {
                starts = slice.map { b + max(0, min(usable, ($0.time - u0) / (u1 - u0) * usable)) }
                for i in 1..<starts.count where starts[i] <= starts[i - 1] {
                    starts[i] = starts[i - 1] + 0.02
                }
            }
            detailed += 1
        }
        out.append(LyricLine(time: b, text: L.text, wt: starts, endTime: e))
    }

    guard detailed >= max(3, appleLines.count / 2) else { return nil }
    return out
}

// MARK: 对外入口

/// 取网易云的 YRC 原文（没有逐字时返回 nil）
/// 一条候选的取证结果：命中的是哪一首、这份证据算不算「认死了」
struct NeProbe {
    /// 原文，格式看 kind：
    ///   kind == "yrc" —— 逐字歌词 `[毫秒,毫秒](起始,时长,0)字…`
    ///   kind == "lrc" —— 行级歌词 `[mm:ss.xx]整句`
    var yrc: String
    /// "yrc" / "lrc"。没有逐字的歌以前整首被丢掉，导致外语歌里大量
    /// 「有原文有译文、只是没有卡拉OK时间轴」的曲目拿不到任何歌词。
    var kind: String = "yrc"
    /// 行级译文（tlyric），可能为空。和原文同一个响应里拿到，不额外发请求。
    var tlyric: String = ""
    var song: NeSong
    /// 歌名归一化后完全一致、歌手也对得上。这种基本不会串歌
    var strong: Bool
}

/// 网易云的 tlyric：行级译文，格式 `[mm:ss.xx]译文`，开头可能夹 `[by:译者]`。
/// 毫秒位有时两位有时三位（`.410` / `.89`），按位数换算，不能一律除以 1000。
/// 空译文行（`[00:16.85]` 后面什么都没有）直接丢掉——它们只占位，没有内容。
func parseTLYRIC(_ raw: String) -> [(Double, String)] {
    let re = try! NSRegularExpression(pattern: "^\\[(\\d{1,3}):(\\d{2})[.:](\\d{1,3})\\](.*)$", options: [])
    var out: [(Double, String)] = []
    for line in raw.components(separatedBy: "\n") {
        let s = line.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { continue }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { continue }
        let mm = Double(ns.substring(with: m.range(at: 1))) ?? 0
        let ss = Double(ns.substring(with: m.range(at: 2))) ?? 0
        let msText = ns.substring(with: m.range(at: 3))
        let ms = (Double(msText) ?? 0) / pow(10.0, Double(max(1, msText.count)))
        let body = ns.substring(with: m.range(at: 4)).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { continue }
        out.append((mm * 60 + ss + ms, body))
    }
    return out
}

/// 把行级译文贴到原文行上。
/// 不能按行号对：tlyric 里混着 `[by:译者]` 和被漏翻的空行，时间戳也和 YRC 的行首
/// 差几十毫秒（实测同一句 19.51 对 19.41）。所以按「最近时间戳」匹配，容差半秒，
/// 已经用掉的译文不重复用。
func attachTranslation(_ lines: [LyricLine], tlyric: String?) -> [LyricLine] {
    guard let raw = tlyric, !raw.isEmpty else { return lines }
    let map = parseTLYRIC(raw)
    guard map.count >= 3 else { return lines }
    var used = [Bool](repeating: false, count: map.count)
    var out = lines
    for i in out.indices {
        var best = -1
        var bestD = 0.55
        for (j, item) in map.enumerated() where !used[j] {
            let d = abs(item.0 - out[i].time)
            if d < bestD { bestD = d; best = j }
        }
        guard best >= 0 else { continue }
        used[best] = true
        out[i].trans = map[best].1
    }
    return out
}

/// 中文歌不需要译文。
/// 判据不是「含汉字」——日文歌词里汉字也不少，那种恰恰最需要翻译。
/// 所以先看有没有假名/谚文，有就一票否决；剩下汉字占比过半才算中文歌。
func isMostlyChinese(_ lines: [LyricLine]) -> Bool {
    var han = 0, total = 0
    for l in lines {
        for s in l.text.unicodeScalars {
            let v = s.value
            if (0x3040...0x30FF).contains(v) { return false }   // 平假名 / 片假名
            if (0xAC00...0xD7AF).contains(v) { return false }   // 谚文
            if v == 0x20 || v == 0x09 { continue }
            total += 1
            if (0x4E00...0x9FFF).contains(v) { han += 1 }
        }
    }
    guard total > 0 else { return false }
    return Double(han) / Double(total) >= 0.5
}

/// 多歌手整串丢进搜索会把翻唱全捞上来，原曲反而掉出去：
/// 搜「打上花火 DAOKO × 米津玄師」十条全是 Cover，退成「打上花火 DAOKO」
/// 第一条就是原曲。所以拿不到时逐级截短歌手名再试。
/// 不按 "/" 切 —— AC/DC 会被切成 AC。
func artistSearchVariants(_ artist: String) -> [String] {
    var out = [artist]
    var first = artist
    for sep in [" × ", "×", " & ", " &", " feat. ", " feat ", "、", "／", " vs. ", " vs ", " with "] {
        if let r = first.range(of: sep) { first = String(first[..<r.lowerBound]) }
    }
    first = first.trimmingCharacters(in: .whitespaces)
    if !first.isEmpty, first != artist { out.append(first) }
    return out
}

/// 带上「选中的是哪首、有多可信」去取逐字。
/// 光有结果不够 —— 搜「For You」也能搜出一堆别的歌来，
/// 必须让调用方知道这份是不是认死了，才能决定要不要再看看别的候选。
func neteaseProbe(title: String, artist: String, duration: Double,
                  tolerance: Double = 6) -> NeProbe? {
    for a in artistSearchVariants(artist) {
        let songs = neSearch(title: title, artist: a)
        if songs.isEmpty { continue }
        /* 同名的另一个录音经常排在正主前面，而且时长更接近 ——
           按标题/歌手/时长挑出来的那首，点进去可能只有一句「纯音乐，请欣赏」。
           所以不能只挑一次：挑中的没词就把它从池子里剔掉再挑，最多试三首。 */
        var pool = songs
        for _ in 0..<3 {
            guard let song = nePick(pool, title: title, artist: a,
                                    duration: duration, tolerance: tolerance) else { break }
            if let p = neLoad(song: song, title: title, artist: a) { return p }
            pool.removeAll { $0.id == song.id }
        }
    }
    return nil
}

/// 拉一首歌的歌词，成不成都要给出明确答案。
private func neLoad(song: NeSong, title: String, artist: String) -> NeProbe? {
    guard let data = neGet("https://music.163.com/api/song/lyric?os=pc&id=\(song.id)&lv=-1&tv=-1&kv=-1&yv=-1"),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

    let yrcBody = ((root["yrc"] as? [String: Any])?["lyric"] as? String) ?? ""
    let lrcBody = ((root["lrc"] as? [String: Any])?["lyric"] as? String) ?? ""
    /* tv=-1 早就写在请求里了，译文一直躺在同一个响应中，只是以前没人读。 */
    let trans = ((root["tlyric"] as? [String: Any])?["lyric"] as? String) ?? ""

    /* 优先逐字；逐字太短（只有几行，或者压根没有）就退回行级原文。
       以前这里没有逐字就直接放弃，结果「有原文、有译文、就是没卡拉OK轴」
       的歌整首拿不到 —— 葡语、西语这类冷门语种几乎全是这种。
       行级原文至少要三行才认，免得拿一句「纯音乐，请欣赏」当歌词。 */
    var kind = "yrc"
    var body = yrcBody
    if parseYRCChars(yrcBody).count <= 12 {
        /* 这里必须用 parseLRC：parseYRC 只认 `[毫秒,毫秒]`，
           拿它去解 `[00:11.548]` 会一行都解不出来，等于把这条路焊死。 */
        guard parseLRC(lrcBody).count >= 3 else { return nil }
        kind = "lrc"
        body = lrcBody
    }
    let strong = normKey(foldScript(song.title)) == normKey(foldScript(title))
        && artistMatches(song.artists, artist)
    return NeProbe(yrc: body, kind: kind, tlyric: trans, song: song, strong: strong)
}

func neteaseYRC(title: String, artist: String, duration: Double,
                tolerance: Double = 6) -> String? {
    guard let p = neteaseProbe(title: title, artist: artist, duration: duration, tolerance: tolerance),
          p.kind == "yrc" else { return nil }
    return p.yrc
}

/// 没有 Apple 歌词时，直接用网易云的行切分
func neteaseWordLyrics(title: String, artist: String, duration: Double) -> [LyricLine]? {
    guard let raw = neteaseYRC(title: title, artist: artist, duration: duration) else { return nil }
    let lines = parseYRC(raw)
    return lines.count >= 3 ? lines : nil
}

// MARK: - 整专（专辑搜索 / 详情）

struct NeAlbumHit {
    var id: Int
    var name: String
    var artist: String
    var size: Int
}

struct NeAlbumTrack {
    var no: Int
    var id: Int
    var name: String
    var artist: String
    var dur: Double
}

struct NeAlbumDetail {
    var id: Int
    var name: String
    var artist: String
    var tracks: [NeAlbumTrack]
}

/// 搜专辑（type=10）。只在专辑队列上同步调用，走 neGet 的节流闸门。
func neAlbumSearch(_ query: String) -> [NeAlbumHit] {
    let q = neEncode(query)
    guard let data = neGet("https://music.163.com/api/search/get?s=\(q)&type=10&limit=8&offset=0"),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let result = root["result"] as? [String: Any] else { return [] }
    let albums = (result["albums"] as? [[String: Any]]) ?? []
    var out: [NeAlbumHit] = []
    var seen = Set<Int>()
    for a in albums {
        guard let id = (a["id"] as? NSNumber)?.intValue,
              let name = a["name"] as? String, !name.isEmpty,
              seen.insert(id).inserted else { continue }
        let artist = ((a["artist"] as? [String: Any])?["name"] as? String) ?? ""
        out.append(NeAlbumHit(id: id, name: name, artist: artist,
                              size: (a["size"] as? NSNumber)?.intValue ?? 0))
    }
    return out
}

/// 专辑详情：按返回顺序（即曲序）取每首曲目名、歌手与时长（秒）。
func neAlbumDetail(_ id: Int) -> NeAlbumDetail? {
    guard let data = neGet("https://music.163.com/api/album/\(id)", timeout: 5),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let album = root["album"] as? [String: Any],
          let name = album["name"] as? String, !name.isEmpty else { return nil }
    let artistObj = ((album["artist"] as? [String: Any])?["name"] as? String) ?? ""
    let artist = artistObj.isEmpty
        ? (((album["artists"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.joined(separator: "/"))
        : artistObj
    let rawSongs = (album["songs"] as? [[String: Any]]) ?? []
    var tracks: [NeAlbumTrack] = []
    for (i, s) in rawSongs.enumerated() {
        guard let sname = s["name"] as? String, !sname.isEmpty else { continue }
        let sid = (s["id"] as? NSNumber)?.intValue ?? 0
        let durMs = (s["duration"] as? NSNumber)?.doubleValue
            ?? (s["dt"] as? NSNumber)?.doubleValue ?? 0
        let ars = ((s["artists"] as? [[String: Any]]) ?? (s["ar"] as? [[String: Any]]) ?? [])
            .compactMap { $0["name"] as? String }
        let ar = ars.isEmpty ? artist : ars.joined(separator: "/")
        tracks.append(NeAlbumTrack(no: i + 1, id: sid, name: sname, artist: ar,
                                   dur: durMs / 1000.0))
    }
    guard tracks.count >= 2 else { return nil }
    return NeAlbumDetail(id: id, name: name, artist: artist, tracks: tracks)
}
