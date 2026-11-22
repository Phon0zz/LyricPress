import Foundation

// Apple 的 TTML 有一半歌曲只有整行时间（itunes:timing="Line"），没有逐字。
// 网易云的 YRC 带真正的逐字时间，这里在 Apple 没有逐字时补上。

private let neHeaders: [String: String] = [
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
    "Referer": "https://music.163.com/",
    "Cookie": "os=pc; appver=8.9.70",
    "Accept": "*/*"
]

/// 同步 GET：只在歌词队列上调用，不阻塞主线程
func neGet(_ urlString: String, timeout: TimeInterval = 3.5) -> Data? {
    guard let url = URL(string: urlString) else { return nil }
    var req = URLRequest(url: url)
    req.timeoutInterval = timeout
    for (k, v) in neHeaders { req.setValue(v, forHTTPHeaderField: k) }
    let sem = DispatchSemaphore(value: 0)
    var out: Data?
    let task = URLSession.shared.dataTask(with: req) { data, _, _ in
        out = data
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
    let q = neEncode("\(title) \(artist)")
    guard let data = neGet("https://music.163.com/api/search/get/web?s=\(q)&type=1&limit=10&offset=0"),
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

func nePick(_ songs: [NeSong], title: String, artist: String, duration: Double) -> NeSong? {
    let nt = normKey(title)
    guard !nt.isEmpty else { return nil }
    var best: (NeSong, Double)?
    for s in songs {
        let st = normKey(s.title)
        var score = 0.0
        if st == nt {
            score = 0
        } else if st.contains(nt) || nt.contains(st) {
            score = 1.5
        } else {
            continue
        }
        if !artistMatches(s.artists, artist) { score += 3 }
        let dd = s.duration > 0 && duration > 0 ? abs(s.duration - duration) : 0
        if dd > 12 { score += 6 }
        score += dd * 0.05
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
func neteaseYRC(title: String, artist: String, duration: Double) -> String? {
    let songs = neSearch(title: title, artist: artist)
    guard !songs.isEmpty else { return nil }
    guard let song = nePick(songs, title: title, artist: artist, duration: duration) else { return nil }

    guard let data = neGet("https://music.163.com/api/song/lyric?os=pc&id=\(song.id)&lv=-1&tv=-1&kv=-1&yv=-1"),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

    if let yrc = root["yrc"] as? [String: Any],
       let body = yrc["lyric"] as? String, !body.isEmpty {
        let flat = parseYRCChars(body)
        // 太短的（只有几行）不算可用逐字
        if flat.count > 12 { return body }
    }
    return nil
}

/// 没有 Apple 歌词时，直接用网易云的行切分
func neteaseWordLyrics(title: String, artist: String, duration: Double) -> [LyricLine]? {
    guard let raw = neteaseYRC(title: title, artist: artist, duration: duration) else { return nil }
    let lines = parseYRC(raw)
    return lines.count >= 3 ? lines : nil
}
