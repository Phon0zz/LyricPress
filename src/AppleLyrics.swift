import Foundation

// Apple Music 每次开播都会把歌词（TTML）写进 URLCache 的 fsCachedData。
// 这里把它挖出来，拿到 Apple 自己的逐字时间；没有逐字时至少有准确的行边界。

struct AppleEntry {
    var path: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var mtime: Date
}

struct AppleLyricSet {
    var lines: [LyricLine]
    /// 是否带逐字时间（itunes:timing="Word" 且有 span）
    var wordTimed: Bool
}

let appleCacheDir: URL = URL(fileURLWithPath: NSHomeDirectory())
    .appendingPathComponent("Library/Caches/com.apple.Music/fsCachedData")

let ttmlMarker = Data("<tt ".utf8)

// MARK: 归一化与匹配

func normKey(_ s: String) -> String {
    var out = ""
    var depth = 0
    for ch in s.lowercased() {
        if "([{（［【".contains(ch) { depth += 1; continue }
        if ")]}）］】".contains(ch) { if depth > 0 { depth -= 1 }; continue }
        if depth > 0 { continue }
        if ch.isLetter || ch.isNumber { out.append(ch) }
    }
    return out
}

func artistMatches(_ a: String, _ b: String) -> Bool {
    let na = normKey(a), nb = normKey(b)
    if na.isEmpty || nb.isEmpty { return true }
    if na == nb { return true }
    if na.contains(nb) || nb.contains(na) { return true }
    // "Lu1" vs "路壹Lu1" 这类中英混写：比首段
    let sa = na.components(separatedBy: CharacterSet(charactersIn: "&/,")).first ?? na
    let sb = nb.components(separatedBy: CharacterSet(charactersIn: "&/,")).first ?? nb
    return !sa.isEmpty && (sa.contains(sb) || sb.contains(sa))
}

// MARK: 扫描索引

func scanAppleIndex() -> [AppleEntry] {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: appleCacheDir.path) else { return [] }
    var out: [AppleEntry] = []
    for name in names {
        let url = appleCacheDir.appendingPathComponent(name)
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int, size > 1200, size < 8_000_000,
              let mtime = attrs[.modificationDate] as? Date else { continue }
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              data.range(of: ttmlMarker) != nil else { continue }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = root["data"] as? [[String: Any]],
              let first = arr.first,
              let at = first["attributes"] as? [String: Any],
              let title = at["name"] as? String, !title.isEmpty else { continue }
        out.append(AppleEntry(
            path: url.path,
            title: title,
            artist: (at["artistName"] as? String) ?? "",
            album: (at["albumName"] as? String) ?? "",
            duration: Double((at["durationInMillis"] as? Int) ?? 0) / 1000.0,
            mtime: mtime
        ))
    }
    out.sort { $0.mtime > $1.mtime }
    return out
}

func pickAppleEntry(_ entries: [AppleEntry], title: String, artist: String, duration: Double) -> AppleEntry? {
    let nt = normKey(title)
    guard !nt.isEmpty else { return nil }
    var best: (AppleEntry, Double)?
    for e in entries {
        let et = normKey(e.title)
        var score = 0.0
        if et == nt {
            score = 0
        } else if et.contains(nt) || nt.contains(et) {
            score = 1
        } else {
            continue
        }
        if !artistMatches(e.artist, artist) { score += 3 }
        let dd = e.duration > 0 ? abs(e.duration - duration) : 0
        if dd > 10 { score += 5 }
        score += dd * 0.02
        if best == nil || score < best!.1 { best = (e, score) }
    }
    return best?.0
}

// MARK: TTML 解析

func ttmlTime(_ s: String) -> Double? {
    let t = s.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return nil }
    let parts = t.split(separator: ":")
    if parts.count == 1 { return Double(t) }
    var total = 0.0
    for p in parts {
        guard let v = Double(p) else { return nil }
        total = total * 60 + v
    }
    return total
}

func decodeEntities(_ s: String) -> String {
    guard s.contains("&") else { return s }
    var out = s
    let map = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'"]
    for (k, v) in map { out = out.replacingOccurrences(of: k, with: v) }
    return out
}

func stripTags(_ s: String) -> String {
    var out = ""
    var inside = false
    for ch in s {
        if ch == "<" { inside = true; continue }
        if ch == ">" { inside = false; continue }
        if !inside { out.append(ch) }
    }
    return out
}

func attrValue(_ tag: String, _ name: String) -> String? {
    guard let r = tag.range(of: name + "=") else { return nil }
    var rest = tag[r.upperBound...]
    while let f = rest.first, f == " " || f == "\"" || f == "'" { rest = rest.dropFirst() }
    guard let end = rest.firstIndex(where: { $0 == "\"" || $0 == "'" }) else { return nil }
    return String(rest[..<end])
}

func parseTTML(_ xml: String) -> AppleLyricSet {
    let ns = xml as NSString
    var out: [LyricLine] = []
    var sawWordSpan = false

    let pRe = try! NSRegularExpression(pattern: "<p\\b([^>]*)>(.*?)</p>",
                                       options: [.dotMatchesLineSeparators])
    let spanRe = try! NSRegularExpression(pattern: "<span\\b([^>]*)>(.*?)</span>",
                                          options: [.dotMatchesLineSeparators])
    let pMatches = pRe.matches(in: xml, range: NSRange(location: 0, length: ns.length))

    for pm in pMatches {
        let pAttrs = ns.substring(with: pm.range(at: 1))
        let body = ns.substring(with: pm.range(at: 2))
        guard let lineBegin = ttmlTime(attrValue(pAttrs, "begin") ?? "") else { continue }
        let lineEnd = ttmlTime(attrValue(pAttrs, "end") ?? "") ?? (lineBegin + 4)

        let bodyNS = body as NSString
        let spans = spanRe.matches(in: body, range: NSRange(location: 0, length: bodyNS.length))
        var chars: [Character] = []
        var starts: [Double] = []
        var cursor = 0

        if spans.isEmpty {
            let text = decodeEntities(stripTags(body)).trimmingCharacters(in: .whitespaces)
            let cs = Array(text)
            guard !cs.isEmpty else { continue }
            let span = max(0.3, lineEnd - lineBegin)
            for (i, ch) in cs.enumerated() {
                chars.append(ch)
                starts.append(lineBegin + span * Double(i) / Double(cs.count))
            }
        } else {
            sawWordSpan = true
            for sm in spans {
                if sm.range.location > cursor {
                    let gap = decodeEntities(stripTags(
                        bodyNS.substring(with: NSRange(location: cursor,
                                                       length: sm.range.location - cursor))))
                    for ch in gap { chars.append(ch); starts.append(lineBegin) }
                }
                let sAttrs = bodyNS.substring(with: sm.range(at: 1))
                let sText = decodeEntities(stripTags(bodyNS.substring(with: sm.range(at: 2))))
                let sb = ttmlTime(attrValue(sAttrs, "begin") ?? "") ?? lineBegin
                let se = ttmlTime(attrValue(sAttrs, "end") ?? "") ?? (sb + 0.2)
                let cs = Array(sText)
                for (i, ch) in cs.enumerated() {
                    chars.append(ch)
                    if cs.count > 1 {
                        starts.append(sb + (se - sb) * Double(i) / Double(cs.count))
                    } else {
                        starts.append(sb)
                    }
                }
                cursor = sm.range.location + sm.range.length
            }
            if cursor < bodyNS.length {
                let tail = decodeEntities(stripTags(bodyNS.substring(from: cursor)))
                for ch in tail { chars.append(ch); starts.append(lineEnd) }
            }
        }

        // 去掉首尾空白，同时保持与 starts 对齐
        while let f = chars.first, f == " " || f == "\t" || f == "\n" { chars.removeFirst(); starts.removeFirst() }
        while let l = chars.last, l == " " || l == "\t" || l == "\n" { chars.removeLast(); starts.removeLast() }
        guard !chars.isEmpty else { continue }

        let text = String(chars)
        out.append(LyricLine(time: lineBegin, text: text, wt: starts, endTime: lineEnd))
    }

    out.sort { $0.time < $1.time }
    return AppleLyricSet(lines: out, wordTimed: sawWordSpan)
}

// MARK: 取用

/// 从缓存块里读到 TTML 并解析。失败返回 nil。
func appleLyrics(_ entry: AppleEntry) -> AppleLyricSet? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: entry.path), options: [.mappedIfSafe]),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let arr = root["data"] as? [[String: Any]],
          let first = arr.first,
          let rel = first["relationships"] as? [String: Any],
          let syl = rel["syllable-lyrics"] as? [String: Any],
          let sdata = syl["data"] as? [[String: Any]],
          let sfirst = sdata.first,
          let sattr = sfirst["attributes"] as? [String: Any],
          let ttml = sattr["ttmlLocalizations"] as? String, !ttml.isEmpty else { return nil }
    let set = parseTTML(ttml)
    return set.lines.isEmpty ? nil : set
}
