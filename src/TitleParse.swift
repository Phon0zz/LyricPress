import Foundation

/// 一条用来搜歌词的候选。网页播放器给的标题往往是「视频标题」，
/// 里���混着站点后缀、清晰度、字幕组、UP 主自己的装饰，直接整串去搜基本是零结果。
/// 这里把它拆成若干条从可信到宽松的候选，逐条去试。
struct TitleQuery {
    var title: String
    var artist: String
    /// 来自《》「」这类引号，几乎一定是歌名本身
    var strong: Bool
    /// 拆解的把握：引号段 ≥3，`歌手 - 歌名` 拆分 1.x，专辑名/口语描述会掉到负分
    var score: Double = 0
}

enum TitleParse {

    /// 括号里出现这些词，说明这一段是清晰度/版本/字幕之类的噪音，不是歌名也不是歌手
    private static let noiseWords: [String] = [
        "mv", "m/v", "pv", "amv", "mad", "op", "ed", "ost",
        "official", "video", "music video", "audio", "lyrics", "lyric",
        "visualizer", "live", "cover", "remix", "nightcore", "instrumental", "karaoke",
        "4k", "8k", "2k", "1080p", "720p", "hdr", "60fps", "hq",
        "drum", "piano", "guitar", "bass", "acoustic", "ver", "version",
        "官方", "高清", "超清", "无损", "高音质", "完整版", "完整", "中字", "字幕",
        "双语", "中日双语", "中英字幕", "动态歌词", "歌词版", "歌词", "纯音乐",
        "伴奏", "翻唱", "现场", "现场版", "片段", "剪辑", "循环", "合辑", "纯享",
        "合集", "歌ってみた", "弾いてみた", "music", "bgm", "playlist", "歌单",
        "hi-res", "hires", "磁带", "专辑", "试听", "音乐", "歌曲", "片段", "剪辑版",
    ]

    /// 站点后缀：`_哔哩哔哩_bilibili`、` - YouTube`、` | 网易云音乐` 这类
    private static let suffixPatterns: [String] = [
        #"[_\-\u2013\u2014|｜\s]*哔哩哔哩[_\-\u2013\u2014|｜\s]*bilibili\s*$"#,
        #"[_\-\u2013\u2014|｜\s]+哔哩哔哩\s*$"#,
        #"[_\-\u2013\u2014|｜\s]+bilibili\s*$"#,
        #"[_\-\u2013\u2014|｜\s]+(YouTube\s*Music|YouTube)\s*$"#,
        #"[_\-\u2013\u2014|｜\s]+(网易云音乐|Spotify|QQ\s*音乐|酷狗音乐|酷我音乐|Apple\s*Music|TIDAL)\s*$"#,
    ]

    private static func rx(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func replace(_ s: String, _ re: NSRegularExpression?, with tpl: String) -> String {
        guard let re = re else { return s }
        let r = NSRange(location: 0, length: (s as NSString).length)
        return re.stringByReplacingMatches(in: s, range: r, withTemplate: tpl)
    }

    private static func key(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: " ", with: "")
    }

    /// 是不是噪音段（清晰度、字幕组、官方版之类）
    private static func isNoise(_ s: String) -> Bool {
        let k = key(s)
        if k.isEmpty { return true }
        for w in noiseWords {
            let ww = key(w)
            if k == ww { return true }
            // 长噪音词才允许包含判断，免得 "op" 命中 "hope"
            // 只认「整个词就是它」或「它在首尾」；含在中间的多半是真词（Musicbook 里的 music）
            if ww.count >= 4 && k.hasSuffix(ww) { return true }
        }
        return false
    }

    /// 把段里夹带的噪音词摘掉：「爱人错过 Drum Cover」→「爱人错过」
    private static func despeckle(_ s: String) -> String {
        var t = s
        for w in noiseWords {
            // 中文词没有空格边界，直接按字面删；英文词必须卡边界，否则 "mv" 会啃掉 "mvp"
            let hasCJK = w.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
            if hasCJK {
                t = t.replacingOccurrences(of: w, with: " ", options: [.caseInsensitive])
            } else {
                let pattern = "(?i)(^|[\\s\\-_/|｜(（\\[【])" +
                    NSRegularExpression.escapedPattern(for: w) +
                    "($|[\\s\\-_/|｜)）\\]】])"
                t = replace(t, rx(pattern), with: " ")
            }
        }
        t = replace(t, rx(#"\s{2,}"#), with: " ")
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " -–—_|｜()（）[]【】"))
    }

    /// 括号里抠出来的东西像不像人名。不像就丢掉，宁可少一条候选也别乱搜。
    private static func looksLikeArtist(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2, t.count <= 24 else { return false }
        if isNoise(t) { return false }
        if t.contains("：") || t.contains(":") || t.contains("/") { return false }
        return true
    }

    /// 主串按分隔符切开。返回 (title, artist) 的候选。
    private static func splitCandidate(_ s: String) -> [(String, String)] {
        let seps = ["——", "—", "–", " - ", " | ", "｜", " // ", " ~ ", " / "]
        var parts = [s]
        for sep in seps {
            parts = parts.flatMap { $0.components(separatedBy: sep) }
        }
        var out: [String] = []
        for p in parts {
            let t = despeckle(p.trimmingCharacters(in: .whitespaces))
            if t.count >= 1 && !isNoise(t) { out.append(t) }
        }
        if out.count < 2 { return [] }
        if out.count == 2 {
            // 「A - B」到底是歌名在前还是歌手在前，两边都试
            return [(out[0], out[1]), (out[1], out[0])]
        }
        // 段数多了：最长那段当歌名，其余拼成歌手
        let titleIdx = out.enumerated().max { $0.element.count < $1.element.count }!.offset
        let artist = out.enumerated().filter { $0.offset != titleIdx }.map { $0.element }.joined(separator: " ")
        return [(out[titleIdx], artist)]
    }

    /// 只做「去掉站点后缀和 #88 这类编号」，给界面显示用，不拆分。
    static func tidy(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        t = replace(t, rx(#"\s*#\d+\s*"#), with: " ")
        for p in suffixPatterns { t = replace(t, rx(p), with: "") }
        t = replace(t, rx(#"\s{2,}"#), with: " ")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " -–—_|｜"))
        return t.isEmpty ? raw : t
    }

    /// 界面上显示什么。视频标题动不动四十多个字，竖排窗口放不下，
    /// 所以太长就用拆出来的歌名（只认引号那种高可信的，猜的不算）。
    static func display(_ raw: String, artistHint: String) -> String {
        let t = tidy(raw)
        guard t.count > 26 else { return t }
        /* 只有站点痕迹明显时才敢用拆出来的结果 —— 标题本来就是
           「歌手 - 歌名」的干净串，照原样显示比猜一个顺序更安全。 */
        let videoish = raw.range(of: #"(?i)_哔哩哔哩|bilibili|youtube|【|】|《|》|「|」"#,
                                 options: .regularExpression) != nil
        guard videoish else { return t }
        let qs = queries(rawTitle: raw, artistHint: artistHint)
        guard let q = qs.first, q.score >= 1, q.title.count <= 20 else { return t }
        return q.artist.isEmpty ? q.title : "\(q.title) · \(q.artist)"
    }

    /// 引号段后面出现这些词，说明这段是专辑名而不是歌名
    private static let albumWords = ["专辑", "大碟", "试听", "磁带", "录音室", "全集",
                                     "作品集", "原声带", "album", " ep", " ep ", "lp版"]

    /// 引号里是一句口语（“重新翻开那本旧的音乐书”），那是 UP 主的描述不是歌名
    private static func isDescriptive(_ s: String) -> Bool {
        let cjk = s.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
        guard cjk >= 8 else { return false }
        return ["的", "那", "这", "了", "我们", "你", "他", "它"].contains { s.contains($0) }
    }

    /// 从引号里抠出来的每一段都记一分底分，专辑名和口语描述扣分。
    /// 分数只影响顺序，一条都不丢 —— 真没有别的候选时，专辑名也得拿去试。
    private static func quoteScore(_ inner: String, tail: String) -> Double {
        var sc = 3.0
        let t = tail.lowercased()
        if albumWords.contains(where: { t.contains($0) }) { sc -= 5 }
        if isDescriptive(inner) { sc -= 4 }
        return sc
    }

    /// 给一条原始标题，产出去搜歌词的候选（前面的更可信）
    static func queries(rawTitle: String, artistHint: String, duration: Double = 0) -> [TitleQuery] {
        var t = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }

        // 0. #88 这类编号先去掉，否则它会把后面的站点后缀堵在正则外面
        t = replace(t, rx(#"\s*#\d+\s*"#), with: " ")
        for p in suffixPatterns { t = replace(t, rx(p), with: "") }
        // 「-Music Video-」这种没有空格包着的噪音段
        t = replace(t, rx(#"(?i)[-–—]\s*(official\s*)?(music\s*video|mv|pv|lyrics?|audio|visualizer)\s*[-–—]"#), with: " ")

        var quoted: [(inner: String, score: Double)] = []
        var bracketArtists: [String] = []

        // 1. 引号里的内容：中文标题最常见的歌名位置，但也可能是专辑名或一句描述
        let quotePairs: [(String, String)] = [("《", "》"), ("「", "」"), ("『", "』"), ("“", "”"), ("\"", "\"")]
        for (open, close) in quotePairs {
            let pattern = NSRegularExpression.escapedPattern(for: open) +
                "(.*?)" + NSRegularExpression.escapedPattern(for: close)
            guard let re = rx(pattern) else { continue }
            while true {
                let ns = t as NSString
                let ms = re.matches(in: t, range: NSRange(location: 0, length: ns.length))
                guard let m = ms.first, m.numberOfRanges > 1 else { break }
                let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                /* 引号后面那一小截决定它是歌名还是专辑名：
                   《For You》磁带专辑试听 → 专辑；《起风了》- 买辣椒也用券 → 歌名 */
                let from = m.range.upperBound
                let tail = ns.substring(with: NSRange(location: from,
                                                      length: min(14, ns.length - from)))
                if inner.count >= 1, !isNoise(inner) {
                    quoted.append((inner, quoteScore(inner, tail: tail)))
                }
                t = ns.replacingCharacters(in: m.range, with: " ")
            }
        }

        // 2. 【】[]（）() 里的内容：是噪音就删，像人名就记下
        for (open, close) in [("【", "】"), ("[", "]"), ("（", "）"), ("(", ")")] {
            let pattern = NSRegularExpression.escapedPattern(for: open) +
                "(.*?)" + NSRegularExpression.escapedPattern(for: close)
            guard let re = rx(pattern) else { continue }
            while true {
                let ns = t as NSString
                let ms = re.matches(in: t, range: NSRange(location: 0, length: ns.length))
                guard let m = ms.first, m.numberOfRanges > 1 else { break }
                let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if looksLikeArtist(inner), bracketArtists.count < 2 {
                    bracketArtists.append(inner)
                }
                t = ns.replacingCharacters(in: m.range, with: " ")
            }
        }

        t = replace(t, rx(#"\s{2,}"#), with: " ")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " -–—_|｜"))
        let main = despeckle(t)

        let split = splitCandidate(main)
        var scored: [(TitleQuery, Double)] = []
        let hint = artistHint.trimmingCharacters(in: .whitespaces)
        let restArtist: String = {
            let m = main
            guard m.count >= 2, m.count <= 24, !isNoise(m) else { return "" }
            if m.contains(" - ") || m.contains(" / ") || m.contains("|") || m.contains("——") { return "" }
            return m
        }()
        let fallbackArtist = !hint.isEmpty ? hint : (bracketArtists.first ?? restArtist)

        // 引号段：分数高的排前面
        for q in quoted.sorted(by: { $0.score > $1.score }) {
            let artist = !hint.isEmpty ? hint : (bracketArtists.first ?? split.first?.1 ?? restArtist)
            scored.append((TitleQuery(title: q.inner, artist: artist, strong: q.score >= 3, score: q.score), q.score))
        }

        // 主串自己按分隔符切：`Musicbook——山下达郎`，破折号左边那半是歌名
        for (i, pair) in split.enumerated() {
            let (a, b) = pair
            var artist = b
            if !hint.isEmpty { artist = hint }
            else if !bracketArtists.isEmpty && !b.isEmpty { artist = b }
            guard a.count >= 1, !isNoise(a) else { continue }
            let sc = 1.2 - Double(i) * 0.2
            scored.append((TitleQuery(title: a, artist: artist, strong: false, score: sc), sc))
        }

        // 主串整体：只在它本来就干净时有意义，永远垫底
        if main.count >= 2, !isNoise(main) {
            scored.append((TitleQuery(title: main, artist: fallbackArtist, strong: false, score: 0.1), 0.1))
        }

        // 稳定排序：分数相同的保持原顺序（同分时先出现的更可信）
        let ordered: [TitleQuery] = scored.enumerated()
            .sorted { $0.element.1 == $1.element.1 ? $0.offset < $1.offset : $0.element.1 > $1.element.1 }
            .map { $0.element.0 }

        var seen = Set<String>()
        var uniq: [TitleQuery] = []
        for q in ordered {
            let k = q.title.lowercased() + "|" + q.artist.lowercased()
            if seen.insert(k).inserted { uniq.append(q) }
        }
        return uniq
    }
}
