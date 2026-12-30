/* ============================================================================
   LyricPress —— 贴在桌面上的同步歌词
   ----------------------------------------------------------------------------
   它做什么：读 Apple Music 正在播的那首歌，找歌词，在一扇点不到、也不抢焦点的
   窄窗里跟着唱。窗口是 NSPanel（非激活、点击穿透），内容全部是 WKWebView 里的
   一段 HTML + CSS + JS。

   一首歌是怎么走完的：
     sample()   每 0.4 秒问一次播放器（三条源选一条，见下）
     estimatedPosition  0.12 秒一帧，用「上次采样 + 已过时间」插值，暂停即冻住
     tick()     每帧把位置推给网页（setClock），网页自己决定画到哪
     fetchLyrics 先 lrclib，再网易云，最后翻 Apple Music 的本地 TTML 缓存
     parseLRC / AppleLyrics / NeteaseYRC  三种来源归一成 [LyricLine]，都带逐字时间

   三条播放源（菜单「播放源」）：
     apple    AppleScript 问 Music，位置最准，只认这一家
     system   MediaRemote（控制中心那层），理论通吃，macOS 27 上读不到
     netease  读网易云自己的 SQLite + CoreAudio 进程状态，见 NeteaseMac.swift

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
   或先跑 xattr -dr com.apple.quarantine /Applications/LyricPress.app。
   第一次运行时系统会问「LyricPress 想要控制 Music」，必须点允许，否则读不到播放状态。
   ============================================================================ */

import Cocoa
import WebKit
import CoreGraphics
import ImageIO

// MARK: - 数据结构

struct LyricLine {
    var time: Double
    var text: String
    /// 逐字起始时间（与 text 的字符一一对应）；为空表示没有逐字时间轴
    var wt: [Double] = []
    /// 这一句的结束时间（0 表示未知，退回用下一句的时间）
    var endTime: Double = 0
    /// 这一句的译文，只有网易云的 tlyric 会填。空表示没有。
    /// 注意它没有逐字时间：切到译文时整句仍用原句的 [time, endTime]，
    /// 前端按句均摊点亮，所以节奏和原句严格一致。
    var trans: String = ""
    /// 段落结构（离线分析得出，只在「聚集」排版用）：
    /// intro=唱前渐进 / verse=主歌 / chorus=副歌 / outro=结尾伴奏
    var section: String = ""
    /// 关键词染色（只在「聚集」排版用）：本句最该强调的那个词的字符区间 [kwS, kwE)，
    /// 以 text（非译文）的字符索引计。kwS<0 表示本句没有关键词。
    var kwS: Int = -1
    var kwE: Int = -1
    /// 第二套关键词区间（kwback「关键词亮相」模板用）：长度上限收紧到 2 个
    /// 中文字（英文 4 字母、日文 2 字），其余与 kwS/kwE 一致。kwS2<0 表示没有。
    var kwS2: Int = -1
    var kwE2: Int = -1
    /// 译文的关键词区间（kwback 模板切到译文时用）：对 trans 文本单独分析，
    /// 以 trans 的字符索引计，与 kwS2/kwE2 同一套 2 字上限规则。kwS2t<0 表示译文无关键词。
    var kwS2t: Int = -1
    var kwE2t: Int = -1
    /// 译文的关键词区间（空心灌入等模板切到译文时用）：对 trans 单独跑 5 字上限分析，
    /// 与 kwS/kwE 同一套规则，只是索引按 trans 计。kwS5t<0 表示译文无关键词。
    var kwS5t: Int = -1
    var kwE5t: Int = -1
}

/// 跨队列带一个值出来。信号量已经保证了先后，这里只是给 Swift 一个明确的容器。
final class ScanBox<T> {
    var value: T?
}

struct NowPlaying {
    /// 界面显示用的标题（视频标题可能被改写成「歌名 · 歌手」）
    var title: String
    /// 播放器给的原始标题。取词一律用它 —— 显示层改写过的串去搜是零结果，
    /// 也认不出「专辑名 + 歌名」这种结构（2026-11-27 实测过一轮）
    var rawTitle: String = ""
    var artist: String
    var album: String
    var duration: Double
    var position: Double

    /// 查歌词、做缓存键时用的标题
    var lookup: String { rawTitle.isEmpty ? title : rawTitle }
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

/// 「纯音乐，请欣赏」这类占位歌词：整份只有制作名单（作词：/ 作曲：/ 编曲：）加一句
/// 纯音乐提示，没有半句真词。网易云大量纯音乐条目就是这么标的（例：The Rain →
/// 作曲 : 久石譲 / 编曲 : 久石譲 / 纯音乐，请欣赏），不拦下来会被当成三句歌词上屏。
/// 判定很严：要求**每一行**都是名单或提示；只要夹着一句正常歌词就放行。
func isPlaceholderLyrics(_ lines: [LyricLine]) -> Bool {
    let texts = lines.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    guard !texts.isEmpty else { return false }
    var sawNotice = false
    for t in texts {
        if isPureMusicNotice(t) { sawNotice = true; continue }
        if isLyricCreditLine(t) { continue }
        return false
    }
    return sawNotice || texts.allSatisfy { isLyricCreditLine($0) }
}

private func isPureMusicNotice(_ raw: String) -> Bool {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return false }
    if t.contains("纯音乐") || t.contains("純音樂") || t.contains("轻音乐") || t.contains("輕音樂") {
        return true
    }
    if t.contains("没有填词") || t.contains("沒有填詞") || t.contains("没有歌词") || t.contains("沒有歌詞") {
        return true
    }
    if t.contains("无人声") || t.contains("無人聲") || t.contains("没有人声") || t.contains("非人声") {
        return true
    }
    let low = t.lowercased()
    if low.contains("instrumental") { return true }
    if t.contains("请欣赏") || t.contains("請欣賞") || t.contains("请您欣赏") || t.contains("請您欣賞") {
        let stripped = t.replacingOccurrences(of: "请您欣赏", with: "")
            .replacingOccurrences(of: "請您欣賞", with: "")
            .replacingOccurrences(of: "请欣赏", with: "")
            .replacingOccurrences(of: "請欣賞", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ，,。.!！?？~～-—"))
        return stripped.isEmpty      // 「请欣赏」光杆一句；带着正常句子的不算
    }
    return false
}

private func isLyricCreditLine(_ raw: String) -> Bool {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let idx = t.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return false }
    let rawKey = String(t[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !rawKey.isEmpty, rawKey.count <= 60 else { return false }

    // 归一：去掉所有空白（含全角空格、nbsp）与括号附注，例如
    // 「词  / 曲」→「词/曲」、「Mixer(混音师)」→「mixer」、「Audio Engineer(音频工程)」→「audioengineer」
    var compact = String(rawKey.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
    while let a = compact.firstIndex(where: { $0 == "(" || $0 == "（" }) {
        if let b = compact[a...].firstIndex(where: { $0 == ")" || $0 == "）" }) {
            compact.removeSubrange(a...b)
        } else {
            compact = String(compact[..<a]); break
        }
    }
    guard !compact.isEmpty else { return false }
    // 合并键拆开逐项判：「作词/作曲」「混音、母带」「词曲」「长笛、短笛」「键盘/合成器贝斯」…
    let parts = compact.components(separatedBy: CharacterSet(charactersIn: "/／&＆、,，·+"))
        .filter { !$0.isEmpty }
    guard !parts.isEmpty else { return false }

    // 精确名单：单字/短词只能靠精确命中（避免「曲」「鼓」误伤正常歌词）
    let exact: Set<String> = [
        "作词", "作詞", "作曲", "编曲", "編曲", "词", "詞", "曲", "词曲", "詞曲", "填词", "填詞", "歌词", "歌詞",
        "原唱", "演唱", "主唱", "翻唱", "伴奏", "音乐", "音樂", "制作人", "製作人", "制作", "製作", "监制", "監製",
        "出品", "出品人", "出品公司", "发行", "發行", "混音", "母带", "母帶", "录音", "錄音", "和声", "和聲",
        "合声", "合聲", "吉他", "贝斯", "貝斯", "贝司", "貝司", "鼓", "键盘", "鍵盤", "钢琴", "鋼琴", "弦乐", "弦樂",
        "管乐", "管樂", "长笛", "短笛", "萨克斯", "小号", "小號", "大提琴", "小提琴", "中提琴", "口琴", "打击乐", "打擊樂",
        "编配", "編配", "配器", "监棚", "監棚", "监唱", "監唱", "配唱", "统筹", "統籌", "企划", "企劃", "策划", "策劃",
        "推广", "推廣", "宣推", "营销", "營銷", "导演", "導演", "摄影", "攝影", "剪辑", "剪輯", "美术", "美術",
        "造型", "化妆", "化妝", "后期", "後期", "原著", "作者", "人声", "人聲", "对白", "對白", "采样", "採樣",
        "编程", "編程", "音序", "版权", "版權", "声明", "聲明", "协同", "協同", "协助", "協助", "原编", "原編",
        "混音师", "混音師", "母带师", "母帶師", "鼓手", "伴唱", "和音", "和唱", "女声", "男聲", "男声", "演奏",
        "乐器", "樂器", "合成器", "音频", "音頻", "编辑", "編輯", "工程师", "工程師", "宣传", "宣傳", "宣发", "宣發",
        "经纪", "經紀", "艺人经纪", "藝人經紀", "特别鸣谢", "特別鳴謝", "鸣谢", "鳴謝", "致谢", "致謝", "感谢", "感謝",
        "感恩", "封面", "视觉", "視覺", "设计", "設計", "midi", "verse", "chorus", "hook", "bridge", "intro", "outro",
        "pre-chorus", "prechorus", "interlude",
        "producer", "composer", "lyricist", "arranger", "mixing", "mix", "mixer", "mastering", "master", "mastered",
        "vocals", "vocal", "guitar", "bass", "drums", "drum", "piano", "keyboard", "keyboards", "synth", "strings",
        "recorded", "recording", "engineer", "studio", "written", "publisher", "label", "op", "sp", "music", "lyrics", "lyric",
        "arranged", "performed", "program", "programming", "produced", "composed", "written by", "composed by",
        "produced by", "arranged by", "lyrics by", "mixed by", "mastered by", "performed by", "vocals by", "music by",
        "op by", "sp by", "recording studio", "recording engineering", "audio engineer"
    ]
    if parts.allSatisfy({ exact.contains($0) }) { return true }

    // 含角色词的复合键（「母带后期处理录音室」「作词 Lyrics by」「编曲Arranged by」「版权声明」…）
    let cnRoles: [String] = [
        "作词", "作詞", "作曲", "编曲", "編曲", "填词", "填詞", "词曲", "詞曲", "歌词", "歌詞",
        "制作", "製作", "监制", "監製", "出品", "发行", "發行", "混音", "母带", "母帶", "录音", "錄音",
        "和声", "和聲", "合声", "合聲", "吉他", "贝斯", "貝斯", "贝司", "貝司", "键盘", "鍵盤", "钢琴", "鋼琴",
        "弦乐", "弦樂", "管乐", "管樂", "长笛", "短笛", "萨克斯", "小号", "小號", "大提琴", "小提琴", "中提琴",
        "口琴", "打击乐", "打擊樂", "编配", "編配", "配器", "监棚", "監棚", "监唱", "監唱", "配唱",
        "统筹", "統籌", "企划", "企劃", "策划", "策劃", "推广", "推廣", "宣推", "营销", "營銷",
        "导演", "導演", "摄影", "攝影", "剪辑", "剪輯", "美术", "美術", "造型", "化妆", "化妝", "后期", "後期",
        "原著", "出品人", "主唱", "人声", "人聲", "对白", "對白", "采样", "採樣", "编程", "編程", "音序",
        "版权", "版權", "声明", "聲明", "协同", "協同", "协助", "協助", "原编", "原編", "演唱", "伴奏",
        "音乐", "音樂", "录音室", "錄音室", "录音棚", "錄音棚", "制作人", "製作人",
        "鼓手", "伴唱", "和音", "和唱", "女声", "男声", "演奏", "乐器", "樂器", "合成器", "音频", "音頻",
        "编辑", "編輯", "工程师", "工程師", "宣传", "宣傳", "宣发", "宣發", "经纪", "經紀", "艺人", "藝人",
        "鸣谢", "鳴謝", "致谢", "致謝", "感谢", "感謝", "感恩", "封面", "视觉", "視覺", "设计", "設計",
        "录音室", "錄音室", "录音棚", "錄音棚", "母带", "母帶", "混音", "制作", "製作"
    ]
    let enRoles: [String] = [
        "producer", "composer", "lyricist", "arranger", "mix", "master", "vocal", "guitar", "bass", "drum",
        "piano", "keyboard", "synth", "strings", "record", "engineer", "studio", "written", "publisher",
        "label", "lyric", "arrang", "perform", "program", "produc", "compos", "music",
        "midi", "instrument", "management", "promotion", "publicity", "thank", "design", "visual", "cover"
    ]
    for part in parts {
        if exact.contains(part) { continue }
        if cnRoles.contains(where: { part.contains($0) }) { return true }
        if enRoles.contains(where: { part.contains($0) }) { return true }
    }
    return false
}

/// 剔除混在正文歌词里的制作名单行（作词：/ 作曲：/ 编曲：/ 混音：/ Lyrics by: ... 等整类介绍信息）。
/// 有些源会把开头几行 credits 带时间戳塞进歌词，前端会把它们当开头几句很快闪掉，
/// 还让第一句真正歌词不是 idx 0、vocalStart 提前，前奏侧标就出不来。
/// 删完若一行不剩则原样返回（纯占位歌词由更外层的 isPlaceholderLyrics 判「无歌词」）。
func stripLyricCreditLines(_ lines: [LyricLine]) -> [LyricLine] {
    let kept = lines.filter { !isLyricCreditLine($0.text) }
    return kept.isEmpty ? lines : kept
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

// MARK: - 段落结构分析（离线，只服务「聚集」排版）

/// 把一句歌词归一化成「重复比对指纹」：去标点/空格、去括号内的和声标注、转小写。
/// 副歌每遍会微调（加字、改个别字、升调加 oh~），所以判重复不能要求逐字相等，
/// 得在归一化后的串上做「足够像」的比较。
func sectionFingerprint(_ text: String) -> String {
    var s = text
    // 去掉括号里的和声/标注：(Chorus)、(和声)、(feat. xxx) 这类不该参与重复判定
    while let r = s.range(of: #"\([^)]*\)"#, options: .regularExpression) {
        s.removeSubrange(r)
    }
    // 去掉半角/全角标点、空格、空白
    let cleaned = s.unicodeScalars.filter { u in
        if CharacterSet.alphanumerics.contains(u) { return true }
        // 保留 CJK 汉字（歌词主体）
        if (0x4E00...0x9FFF).contains(u.value) { return true }
        return false
    }
    return String(String.UnicodeScalarView(cleaned)).lowercased()
}

/// 两个归一化串的相似度：用最长公共子序列比（对「加字/减字」比编辑距离更宽容）。
func sectionSimilarity(_ a: String, _ b: String) -> Double {
    if a.isEmpty || b.isEmpty { return 0 }
    if a == b { return 1 }
    let ca = Array(a), cb = Array(b)
    var dp = [Int](repeating: 0, count: cb.count + 1)
    for i in 0..<ca.count {
        var prev = 0
        for j in 0..<cb.count {
            let cur = dp[j + 1]
            dp[j + 1] = (ca[i] == cb[j]) ? prev + 1 : max(dp[j + 1], dp[j])
            prev = cur
        }
    }
    let lcs = Double(dp[cb.count])
    return 2 * lcs / Double(ca.count + cb.count)   // 对称的 Dice 系数
}

/// 离线给整首歌词每句打段落标签（只判「主歌 verse / 副歌 chorus」）：
/// 靠「文本重复出现」判副歌——同一段词唱两遍以上，多半就是 Chorus。
/// 「唱前渐进 intro」和「结尾伴奏 outro」不在这里判，因为 parseLRC 已经把
/// 空行（无词的时间戳）滤掉了，lines 里全是有词的句子；那两段由前端用
/// 「第一句词开口时间 / 最后一句词结束时间」这两个时间边界来判。
/// 全部 O(n²) 的字符串比较，n 不过百，毫秒级，算完缓存即可。
func analyzeSections(_ lines: [LyricLine]) -> [LyricLine] {
    guard !lines.isEmpty else { return lines }
    var out = lines

    let fps = out.map { sectionFingerprint($0.text) }
    let hasWord = fps.map { !$0.isEmpty }

    // 重复计数：每个有词句跟前面比，相似度够高就算「又一次出现」
    // （只有句长 ≥ 2 才参与副歌判定，单个字/叹词不误判）
    var isChorus = [Bool](repeating: false, count: out.count)
    for i in 0..<out.count where hasWord[i] && fps[i].count >= 2 {
        for j in 0..<i where hasWord[j] {
            if sectionSimilarity(fps[i], fps[j]) >= 0.8 {
                isChorus[i] = true
                isChorus[j] = true
                break
            }
        }
    }

    for i in 0..<out.count {
        out[i].section = (hasWord[i] && isChorus[i]) ? "chorus" : "verse"
    }
    return out
}

// MARK: - 关键词染色（聚集排版 · action/hollow-fill · verse）

/// 中文停用字：单字功能字/虚词/代词/叹词，永远不该被挑成关键词，分词时断开并跳过。
/// 覆盖「助词(的了着)、判断(是)、代词(我你他她它这那)、趋向(去来)、助动(不要能会)、
/// 副词(又就都也还很)、介词(把被让给向从对以于为)、连词(和或及与而则但虽因所)、
/// 量词/方位(个次些上里)、叹词(啊哦呀啦吗呢吧)」。
/// 宁可错杀也不放过：这些字做关键词的概率极低，漏杀会让整句连成一个超长「词」，
/// 反而把不该染的整句都染上色。
private let kwStopChars: Set<Character> = Set("的了着是又就都也还很吗呢吧啊哦呀啦与和或及之其而则但以于为对从向被把让给当若虽因所我你他她它这那去来不要能会个次些上里")
    .reduce(into: []) { $0.insert($1) }

/// 多字停用词：双字及以上的虚词/连词/语气词/指示代词/助动词。
/// 它们分词时能聚成词、词长分也高，但同样无实义，不该被挑成关键词。
/// （单字停用挡不住「我们/可是/因为/就是/这个」这类，这里补上。）
private let kwStopWords: Set<String> = Set([
    "我们","你们","他们","她们","它们","自己","什么","怎么","这么","那么","多么",
    "可是","但是","因为","所以","如果","虽然","然而","于是","然后","而且","或者",
    "以及","已经","正在","就是","只是","还是","不是","没有","不会","可以","应该",
    "能够","为什么","怎么样","这样","那样","那个","这个","一个","一直","一直",
    "只是","总是","还有","不要","不能","不能","出来","起来","过去","过来",
    "这是","那是","这里","那里","知道","觉得","好像","还是","也许","可能"
])

/// 英文停用词：冠词/代词/系动词/情态/介词/连词/助动词等无实义高频词。
/// 英文分词连片后这些词会占满候选，不排除就永远染到 the/it's/to/and 上。
/// 小写存储，匹配时统一 lowercased。宁可错杀：漏掉虚词比漏掉实义词更糟。
private let kwStopWordsEN: Set<String> = Set([
    "the","a","an","and","or","but","so","nor","for","yet","if","of","in","on",
    "at","to","by","with","from","into","onto","as","than","that","this","these",
    "those","it","its","he","she","they","them","their","you","your","yours","i",
    "me","my","mine","we","us","our","ours","him","his","her","hers","who","whom",
    "whose","which","what","when","where","why","how","is","am","are","was","were",
    "be","been","being","do","does","did","done","have","has","had","having","will",
    "would","shall","should","can","could","may","might","must","not","no","yes",
    "just","only","very","too","also","all","both","each","every","some","any",
    "more","most","much","many","few","less","least","such","own","same","other",
    "another","then","there","here","now","again","once","about","over","under",
    "out","up","down","off","away","back","still","even","ever","never","always",
    "s","t","m","re","ll","ve","d","don","didn","doesn","isn","aren","wasn",
    "weren","can","won","ain","it's","that's","don't","can't","i'm","you're",
    "isn't","aren't","wasn't","weren't","didn't","doesn't","won't","i've","we're",
    "they're","he's","she's","it'll","i'll","let's"
])

/// 日语格助词/系助词/副助词/终助词/接续词等平假名高频虚词。
/// 日语染色最大的坑就是这些假名助词极高频，不排除几乎必染到「は/を/に/の」。
/// 它们是纯平假名，走「平假名跳过」主策略兜底，这里再显式挡一批多字假名虚词。
private let kwStopWordsJA: Set<String> = Set([
    "は","を","が","に","へ","と","で","の","も","や","か","ね","よ","な","わ",
    "から","まで","より","ほど","だけ","ばかり","しか","こそ","でも","さえ",
    "そして","それから","しかし","けれど","だから","すると","または","あるいは",
    "つまり","なぜなら","したがって","ながら","けれども","です","ます","でした",
    "ました","でしょう","だろう","ください","して","してる","する","した","ない",
    "いる","ある","こと","もの","ため","よう","そう","こう","どう","これ","それ",
    "あれ","ここ","そこ","どこ","いつ","なに","なん","だれ","どこ","なぜ","いま",
    "まだ","もう","また","ずっと","ちょっと","とても","そして","それで"
])

/// 把一句歌词拆成「词」：英文/数字连片成一个词；中文按「连续非停用字」聚成词。
/// 返回每个词及其在原文里的字符区间 [start, end)。这是启发式分词，宁可漏不可错，
/// 对「挑一个关键词染色」够用。
private func tokenizeForKeyword(_ text: String, maxLen: Int = 5, enMaxOverride: Int? = nil, enWholeWord: Bool = false) -> [(word: String, s: Int, e: Int)] {
    let chars = Array(text)
    let enMax = enMaxOverride ?? (maxLen * 2)   // 英文字母上限 = 中文汉字上限 × 2（视觉宽度等价）；可单独指定

    var out: [(String, Int, Int)] = []
    var i = 0
    while i < chars.count {
        let c = chars[i]
        // 英文/数字连片成一个词（含撇号、连字符等词内字符）；
        // 默认超长按 enMax 断开（与中文按 maxLen 切开一致）；
        // enWholeWord=true 时英文聚成完整整词，超长整词交给打分阶段按上限跳过
        //（kwback 用：英文关键词必须是完整的「一个词」，不能是 4/10 字母碎片）。
        if c.isASCII && (c.isLetter || c.isNumber) {
            var j = i
            while j < chars.count, let cc = chars[j].unicodeScalars.first,
                  cc.isASCII, CharacterSet.alphanumerics.contains(cc),
                  (enWholeWord || (j - i) < enMax) {
                j += 1
            }
            out.append((String(chars[i..<j]), i, j))
            i = j
            continue
        }
        // 中文：连续的非停用汉字聚成一个词；遇到停用字/标点则断开。
        // 单次聚合最长 maxLen 个汉字（关键词长度上限），超过就切成多个候选，
        // 避免「整句连续汉字被聚成一个超长词」导致关键词染整句。
        if isCJK(c) {
            if kwStopChars.contains(c) { i += 1; continue }
            var j = i
            while j < chars.count, isCJK(chars[j]), !kwStopChars.contains(chars[j]),
                  (j - i) < maxLen {
                j += 1
            }
            // 日文汉字词常带一个假名词尾（如「愛してる」→「愛」+「してる」）：
            // 最多多吞一个假名，让它尽量成词，但假名词尾本身不影响实义判断。
            if j < chars.count, isHiragana(chars[j]) { j += 1 }
            out.append((String(chars[i..<j]), i, j))
            i = j
            continue
        }
        // 片假名：日语外来语/拟声词是实义词，连片成一个候选词（如 ラブ/キス/ハート）
        if isKatakana(c) {
            var j = i
            while j < chars.count, isKatakana(chars[j]) { j += 1 }
            out.append((String(chars[i..<j]), i, j))
            i = j
            continue
        }
        // 平假名：日语助词/词尾/语气词，默认不作为关键词候选，直接跳过。
        // （宁可漏不可错：平假名里助词太密，染色染到「は/を」比漏掉更难看。）
        if isHiragana(c) { i += 1; continue }
        i += 1   // 标点、空格、符号等直接跳过
    }
    return out
}

private func isCJK(_ c: Character) -> Bool {
    guard let u = c.unicodeScalars.first else { return false }
    // 基本汉字 + 扩展 A（CJK 及日文汉字、々 等符号落在这些区）
    return (0x4E00...0x9FFF).contains(u.value) || (0x3400...0x4DBF).contains(u.value)
}

/// 平假名（日语助词/词尾，默认不作为关键词候选）
private func isHiragana(_ c: Character) -> Bool {
    guard let u = c.unicodeScalars.first else { return false }
    return (0x3040...0x309F).contains(u.value)
}

/// 片假名（日语外来语/拟声词，是实义词，可作为关键词候选）
private func isKatakana(_ c: Character) -> Bool {
    guard let u = c.unicodeScalars.first else { return false }
    return (0x30A0...0x30FF).contains(u.value)
}

/// 给整首歌每句挑一个关键词（染主题色的那个词）。
/// 权重 = 0.4·位置分 + 0.3·词长分 + 0.3·频率分；全歌频次在 lines 上现算。
/// 结果写回 line.kwS/kwE（字符区间，以 text 计）。
/// `limit` 控制关键词长度上限（中/日文字数；英文默认 = limit×2 字母）。
/// `enMaxOverride` 可单独指定英文上限（kwback 用：中文仍 2 字，英文一个词最多 10 字符）。
/// 默认 5（空心灌入等模板用）；kwback 模板中文/日文用 2（按 2 字比例收紧）。
func analyzeKeywords(_ lines: [LyricLine], limit: Int = 5, enMaxOverride: Int? = nil, enWholeWord: Bool = false) -> [LyricLine] {
    guard !lines.isEmpty else { return lines }
    var out = lines
    let enLimit = enMaxOverride ?? (limit * 2)

    // 1) 全歌词频：所有句子的 text 分词后累加
    var freq: [String: Int] = [:]
    for line in lines {
        for tk in tokenizeForKeyword(line.text, maxLen: limit, enMaxOverride: enLimit, enWholeWord: enWholeWord) {
            freq[tk.word, default: 0] += 1
        }
    }
    // 2) 每句挑最高分的一个词
    for idx in 0..<out.count {
        let chars = Array(out[idx].text)
        let toks = tokenizeForKeyword(out[idx].text, maxLen: limit, enMaxOverride: enLimit, enWholeWord: enWholeWord)
        guard !toks.isEmpty else { continue }
        let n = chars.count
        var best: (score: Double, s: Int, e: Int)? = nil
        for tk in toks {
            // 多字虚词直接排除：常见但无实义，再高频也不该染成关键词。
            // 中文/英文/日语三套停用表各自挡一遍（英文统一小写后比）。
            if kwStopWords.contains(tk.word) { continue }
            let lower = tk.word.lowercased()
            if kwStopWordsEN.contains(lower) { continue }
            if kwStopWordsJA.contains(tk.word) { continue }
            let len = tk.word.count
            let isEN = tk.word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            // 关键词长度上限：中/日文（汉字/假名）最多 limit 个字，英文最多 enLimit 个字母。
            // 超过的（往往是分词把整句聚成一个超长词）直接跳过，改选下一个候选，
            // 避免「整句都染成关键词」。英文一个实义词 enLimit 字母 ≈ limit 个汉字视觉宽度。
            if isEN {
                if len > enLimit { continue }
            } else {
                if len > limit { continue }
            }
            // 英文短词降权：1~2 字母的词（in/of/go/do 之外漏网的）几乎都是虚词/缩略，
            // 即便不在停用表也几乎不可能是实义词；长词才是实义候选（hard/ingrained/love）。
            // 片假名外来语（ラブ/メロディー）与中文一样，按词长给分。
            let lenScore: Double
            if isEN {
                lenScore = len >= 6 ? 1.0 : (len >= 4 ? 0.9 : (len >= 3 ? 0.6 : 0.15))
            } else {
                lenScore = len >= 3 ? 1.0 : (len == 2 ? 0.8 : 0.3)
            }
            // 位置分：词中心离句首/句尾越近越高（歌词强调位在两头）
            let mid = Double(tk.s + tk.e) / 2.0
            let edge = min(mid, Double(n) - mid) / max(1.0, Double(n) / 2.0)  // 0=正中,1=贴边
            let posScore = 0.5 + 0.5 * edge
            // 频率分：全歌出现 3 次以上满分的主题词
            let f = Double(freq[tk.word] ?? 1)
            let freqScore = min(1.0, f / 3.0)
            let score = 0.4 * posScore + 0.3 * lenScore + 0.3 * freqScore
            if best == nil || score > best!.score {
                best = (score, tk.s, tk.e)
            }
        }
        if let b = best {
            out[idx].kwS = b.s
            out[idx].kwE = b.e
        } else {
            // 兜底：正常打分一个候选都没留下（整句被停用/长度全滤掉）时，放宽条件
            // 从分词结果里硬挑一个「最像实义词」的候选，避免整句无关键词。
            // 只排除纯空格/纯符号，保留长度≤上限的候选；取词长最长的那个。
            var fallback: (s: Int, e: Int)? = nil
            var bestLen = 0
            for tk in toks {
                let word = tk.word
                let trimmed = word.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                // 纯符号/标点跳过（没有字母/汉字/假名就不算词）
                let hasWordChar = word.unicodeScalars.contains { s in
                    CharacterSet.letters.contains(s) || CharacterSet.alphanumerics.contains(s)
                }
                guard hasWordChar else { continue }
                // 兜底仍遵守长度上限：太长的整句碎片不选
                let isEN2 = word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                let lim = isEN2 ? enLimit : limit
                if word.count > lim {
                    // 英文整词模式（kwback）：全句只剩超长整词时，兜底截取前 lim 个字符
                    if isEN2 && enWholeWord && lim > bestLen {
                        bestLen = lim
                        fallback = (tk.s, min(tk.e, tk.s + lim))
                    }
                    continue
                }
                if word.count > bestLen {
                    bestLen = word.count
                    fallback = (tk.s, tk.e)
                }
            }
            if let fb = fallback {
                out[idx].kwS = fb.s
                out[idx].kwE = fb.e
            }
        }
    }
    return out
}

/// 同时算两套关键词区间：kwS/kwE 用默认 5 字上限（空心灌入等模板），
/// kwS2/kwE2 用 2 字上限（kwback「关键词亮相」模板，三语按 2 字比例收紧）；
/// 但 kwback 的英文关键词不再受 4 字母限制：英文单独放宽为「一个词最多 10 个字符」
/// （enMaxOverride: 10），分词也按 10 字符聚成整词，不再被切成 4 字母碎片。
/// 两遍都基于同一份 lines，只差长度上限，保证词义边界一致、互不干扰。
/// 另对译文（trans）单独跑一遍 2 字分析写进 kwS2t/kwE2t，供切译文时用。
func analyzeKeywordsDual(_ lines: [LyricLine]) -> [LyricLine] {
    let src = stripLyricCreditLines(lines)
    var a = analyzeKeywords(src, limit: 5)
    let b = analyzeKeywords(src, limit: 2, enMaxOverride: 10, enWholeWord: true)
    for i in 0..<a.count {
        a[i].kwS2 = b[i].kwS
        a[i].kwE2 = b[i].kwE
    }
    // 译文关键词：把每句的 trans 当 text 建一份临时 lines 跑 2 字分析。
    // 译文没有逐字时间轴，但关键词分析只看文本，不影响，所以时间字段随便填。
    var transLines: [LyricLine] = []
    for l in src {
        if l.trans.isEmpty { transLines.append(LyricLine(time: 0, text: "")); continue }
        transLines.append(LyricLine(time: 0, text: l.trans))
    }
    let tb = analyzeKeywords(transLines, limit: 2, enMaxOverride: 10, enWholeWord: true)
    for i in 0..<a.count {
        a[i].kwS2t = tb[i].kwS
        a[i].kwE2t = tb[i].kwE
    }
    // 译文 5 字上限（空心灌入等模板切译文用）：同一份 transLines 跑 limit=5。
    let tb5 = analyzeKeywords(transLines, limit: 5)
    for i in 0..<a.count {
        a[i].kwS5t = tb5[i].kwS
        a[i].kwE5t = tb5[i].kwE
    }
    return a
}

/// 整首歌人声的起止边界：第一句词的开口时间、最后一句词的结束时间。
/// 前端拿它判「唱前渐进」和「结尾伴奏」两段。
func vocalBounds(_ lines: [LyricLine]) -> (start: Double, end: Double) {
    guard !lines.isEmpty else { return (0, 0) }
    let start = lines.first!.time
    var end = lines.last!.time
    if lines.last!.endTime > lines.last!.time { end = lines.last!.endTime }
    return (start, end)
}

// MARK: - 网络

func enc(_ s: String) -> String {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&+=?#")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
}

let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

/// 长混音阈值（秒）：时长 ≥ 30 分钟的视频（合集 / DJ 混音）里没有可追踪的曲目与歌词，
/// 不取歌词、恒推 title 态并带 longMix 标记，聚集排版前端用「电台刻度」模板接管。
let LONG_MIX_MIN: Double = 1800

// MARK: - 整专识别（时长 ≥15 分钟视频）
// 整专视频：先按标题 + 时长指纹匹配网易云专辑
//   · 抽检多数曲目有歌词 → A：逐曲按累计时长切歌、取词，前端歌词 + 专辑信息简洁层
//   · 多数曲目没歌词     → B：整专专属画面（专辑名 / 当前第几首 / 曲目清单 / 专辑进度）
//   · 搜不到专辑         → 退回普通流程：≥30 分钟走电台刻度 longmix，15–30 分钟当普通单曲

/// 整专识别的最小视频时长（秒）
let ALBUM_MIN: Double = 900
/// 专辑曲目总时长与视频时长的基础容差（秒）
let ALBUM_TOL: Double = 90
/// 标题带「整专 / album」等字样时放宽的容差（秒）
let ALBUM_TOL_KEYWORD: Double = 120
/// 判断 A/B 时最多抽检的曲目数
let ALBUM_PROBE_MAX: Int = 4
/// 抽检有词比例达到这个值就归 A（逐曲歌词），否则归 B（整专画面）
let ALBUM_A_RATIO: Double = 0.5

struct AlbumTrack {
    var no: Int
    var name: String
    var artist: String
    var dur: Double
}

struct AlbumMatch {
    var videoKey: String
    var id: Int
    var name: String
    var artist: String
    var tracks: [AlbumTrack]
    var starts: [Double]
    var total: Double
    var keyword: Bool
}

struct AlbumQueryInfo {
    var queries: [String]
    var albumHint: String
    var artistHint: String
    var keyword: Bool
}

// 整专关键词：强词（整专/全专/full album）和弱词（album/专辑）
private let albumStrongWords = ["整专", "整專", "全专", "全專", "整张专辑", "整張專輯",
                                "完整专辑", "完整專輯", "full album", "full-album", "fullalbum"]
private let albumWeakWords = ["album", "专辑", "專輯", "mixtape"]
// 视频标题里的画质/字幕/格式噪声，只清这些，不碰可能的专辑名本身
private let albumNoiseWords = ["完整版", "高清", "超清", "无损", "無損", "高音质", "高音質",
                               "动态歌词", "動態歌詞", "中文字幕", "中日字幕", "双语字幕",
                               "中字", "字幕", "纯享", "純享", "试听", "試聽", "官方mv", "官方MV",
                               "4k", "8k", "1080p", "720p", "60fps", "hi-res", "hires",
                               "flac", "wav", "mp3", "dsd", "mv"]

private func albumNorm(_ s: String) -> String {
    let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    var out = String.UnicodeScalarView()
    for u in folded.unicodeScalars where CharacterSet.alphanumerics.contains(u) { out.append(u) }
    return String(out)
}

private func albumHasKeyword(_ s: String) -> Bool {
    let low = s.lowercased()
    if albumStrongWords.contains(where: { low.contains($0) }) { return true }
    for w in albumWeakWords {
        if w.unicodeScalars.allSatisfy({ $0.isASCII }) {
            let pat = "\\b" + NSRegularExpression.escapedPattern(for: w) + "\\b"
            if low.range(of: pat, options: .regularExpression) != nil { return true }
        } else if low.contains(w) { return true }
    }
    return false
}

private func albumNoiseMatch(_ s: String) -> Bool {
    let low = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard !low.isEmpty else { return true }
    for w in albumStrongWords + albumWeakWords + albumNoiseWords {
        if w.unicodeScalars.allSatisfy({ $0.isASCII }) {
            if low == w { return true }
            let pat = "\\b" + NSRegularExpression.escapedPattern(for: w) + "\\b"
            if low.range(of: pat, options: .regularExpression) != nil { return true }
        } else if low == w { return true }
    }
    return false
}

/// 从视频标题里解析出「搜专辑用的候选串 + 专辑名提示 + 歌手提示 + 是否带整专关键词」。
func albumTitleInfo(rawTitle: String, artist: String) -> AlbumQueryInfo {
    var s = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    // B 站后缀
    for suffix in ["_哔哩哔哩_bilibili", "_bilibili", " - bilibili", "哔哩哔哩_bilibili", "_哔哩哔哩", "哔哩哔哩"] {
        if let r = s.range(of: suffix, options: [.caseInsensitive, .backwards]) {
            s.removeSubrange(r.lowerBound...)
        }
    }
    // #标签#：多半是歌手（#蛋堡#）或主题，先摘出来
    var tagHints: [String] = []
    if let re = try? NSRegularExpression(pattern: "#([^#\\n]{1,24})#") {
        let ns = s as NSString
        let ms = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        for m in ms.reversed() {
            let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty { tagHints.insert(inner, at: 0) }
            if let r = Range(m.range, in: s) { s.removeSubrange(r) }
        }
    }
    // 括号段：关键词/噪声段直接丢掉，其它内容（可能是《专辑名》）拆出来并入主串
    if let re = try? NSRegularExpression(pattern: "[\\[\\(【（〔《「]([^\\]\\)】）〕》」]{1,48})[\\]\\)】）〕》」]") {
        let ns = s as NSString
        let ms = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        var out = ""
        var cursor = 0
        for m in ms {
            let r = m.range
            out += ns.substring(with: NSRange(location: cursor, length: r.location - cursor))
            let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if albumNoiseMatch(inner) || albumHasKeyword(inner) { out += " " }
            else { out += " " + inner + " " }
            cursor = r.location + r.length
        }
        out += ns.substring(from: cursor)
        s = out
    }
    // 去掉关键词与噪声词
    var words = albumStrongWords + albumWeakWords + albumNoiseWords
    words.sort { $0.count > $1.count }
    for w in words {
        if w.unicodeScalars.allSatisfy({ $0.isASCII }) {
            if let re = try? NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: w) + "\\b", options: [.caseInsensitive]) {
                let ns = s as NSString
                s = re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
            }
        } else {
            s = s.replacingOccurrences(of: w, with: " ", options: [.caseInsensitive])
        }
    }
    s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    let trimSet = CharacterSet(charactersIn: " -–—_|/、,，.。:：~～·+&")
    s = s.trimmingCharacters(in: trimSet)
    let keyword = albumHasKeyword(rawTitle)

    let explicitArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
    var artistHint = explicitArtist
    if let t = tagHints.first(where: { !$0.isEmpty }) {
        let tn = albumNorm(t)
        // 标签若是标题的一部分（比如专辑名本身）就别再当歌手重复塞一遍
        if tn.isEmpty || !albumNorm(s).contains(tn) {
            artistHint = t
        }
    }
    var queries: [String] = []
    func addQuery(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        guard !queries.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
        queries.append(t)
    }
    guard !s.isEmpty else {
        if !explicitArtist.isEmpty { addQuery(explicitArtist) }
        return AlbumQueryInfo(queries: queries, albumHint: explicitArtist, artistHint: explicitArtist, keyword: keyword)
    }
    let hintN = albumNorm(s)
    if !artistHint.isEmpty && !hintN.contains(albumNorm(artistHint)) {
        addQuery(s + " " + artistHint)
    }
    addQuery(s)
    // 「歌手 - 专辑」「专辑 / 歌手」常见写法：拆开两边各自再试
    for sep in [" - ", " – ", " — ", " —", "／", "/", "｜", "|"] {
        if let r = s.range(of: sep) {
            let a = String(s[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let b = String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !a.isEmpty && !b.isEmpty {
                if !artistHint.isEmpty { addQuery(b + " " + artistHint); addQuery(a + " " + artistHint) }
                addQuery(b); addQuery(a)
            }
            break
        }
    }
    for t in tagHints where !t.isEmpty {
        if !hintN.contains(albumNorm(t)) { addQuery(s + " " + t); addQuery(t + " " + s) }
    }
    return AlbumQueryInfo(queries: Array(queries.prefix(6)), albumHint: s,
                          artistHint: artistHint, keyword: keyword)
}

/// 专辑名与标题提示的相似度（0~1）：完全一致 / 包含 / 词段或二元组覆盖
private func albumNameScore(_ hint: String, _ name: String) -> Double {
    let h = albumNorm(hint), n = albumNorm(name)
    if h.isEmpty || n.isEmpty { return 0 }
    if h == n { return 1 }
    if h.contains(n) || n.contains(h) { return 0.95 }
    var hit = 0, total = 0
    // 空格分词
    let words = hint.lowercased().split(whereSeparator: { " \t/|,，、·-_".contains($0) })
        .map { albumNorm(String($0)) }.filter { !$0.isEmpty }
    if words.count >= 2 {
        for w in words { total += 1; if n.contains(w) { hit += 1 } }
        if total > 0 { return min(0.85, Double(hit) / Double(total) * 0.85) }
    }
    // 中文等无空格：二元组
    let hc = Array(h)
    guard hc.count >= 3 else { return 0 }
    for i in 0..<(hc.count - 1) {
        let bg = String(hc[i...i + 1])
        total += 1
        if n.contains(bg) { hit += 1 }
    }
    return min(0.85, Double(hit) / Double(max(1, total)) * 0.85)
}

/// 在专辑队列上同步执行：搜专辑 → 拉详情 → 总时长指纹匹配。
func findAlbumMatch(videoKey: String, lookup: String, artist: String, videoDur: Double) -> AlbumMatch? {
    let info = albumTitleInfo(rawTitle: lookup, artist: artist)
    guard !info.queries.isEmpty else { return nil }
    let tol = info.keyword ? ALBUM_TOL_KEYWORD : ALBUM_TOL
    var hits: [NeAlbumHit] = []
    var seen = Set<Int>()
    for q in info.queries {
        for h in neAlbumSearch(q) where seen.insert(h.id).inserted { hits.append(h) }
        if hits.count >= 14 { break }
    }
    guard !hits.isEmpty else { return nil }
    let rawN = albumNorm(lookup)
    let artistN = albumNorm(artist)
    let hintN = albumNorm(info.albumHint)
    // 先按专辑名/歌手/关键词给候选排序，只拉前几名的详情（省请求）
    var ranked: [(hit: NeAlbumHit, score: Double)] = []
    for h in hits {
        var sc = albumNameScore(info.albumHint, h.name) * 55
        let ar = albumNorm(h.artist)
        if !ar.isEmpty && (rawN.contains(ar) || (!artistN.isEmpty && artistN.contains(ar))) { sc += 25 }
        if info.keyword { sc += 18 }
        ranked.append((h, sc))
    }
    ranked.sort { $0.score > $1.score }
    var best: (match: AlbumMatch, score: Double)?
    for (h, _) in ranked.prefix(4) {
        guard let d = neAlbumDetail(h.id) else { continue }
        let tracks = d.tracks.filter { $0.dur > 1 }.map {
            AlbumTrack(no: $0.no, name: $0.name, artist: $0.artist, dur: $0.dur)
        }
        guard tracks.count >= 2 else { continue }
        let total = tracks.reduce(0) { $0 + $1.dur }
        let diff = abs(total - videoDur)
        guard diff <= tol else { continue }
        var nameScore = max(albumNameScore(info.albumHint, d.name), albumNameScore(lookup, d.name))
        let n = albumNorm(d.name)
        if !n.isEmpty && (hintN.contains(n) || n.contains(hintN)) { nameScore = max(nameScore, 0.95) }
        let ar = albumNorm(d.artist)
        let artistHit = !ar.isEmpty && (rawN.contains(ar) || (!artistN.isEmpty && artistN.contains(ar)))
        var sc = nameScore * 55
        if artistHit { sc += 25 }
        if !info.artistHint.isEmpty {
            let ah = albumNorm(info.artistHint)
            if !ah.isEmpty && !ar.isEmpty && (ar.contains(ah) || ah.contains(ar)) { sc += 15 }
        }
        if info.keyword { sc += 18 }
        sc += 20 * (1 - diff / tol)
        // 至少要名字对得上；带整专关键词时，歌手对得上且总时长几乎一致也放行
        guard nameScore >= 0.35 || (info.keyword && artistHit && diff <= 30) else { continue }
        if best == nil || sc > best!.score {
            var starts: [Double] = []
            var run = 0.0
            for t in tracks { starts.append(run); run += t.dur }
            let m = AlbumMatch(videoKey: videoKey, id: d.id, name: d.name, artist: d.artist,
                               tracks: tracks, starts: starts, total: run, keyword: info.keyword)
            best = (m, sc)
        }
    }
    return best?.match
}

func getJSON(_ urlString: String, headers: [String: String] = [:], done: @escaping (Any?) -> Void) {
    guard let url = URL(string: urlString) else { done(nil); return }
    var req = URLRequest(url: url)
    req.timeoutInterval = 5
    req.setValue("LyricPress/1.0 (personal lyrics viewer)", forHTTPHeaderField: "User-Agent")
    for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
    URLSession.shared.dataTask(with: req) { data, _, _ in
        var obj: Any? = nil
        if let data = data { obj = try? JSONSerialization.jsonObject(with: data) }
        DispatchQueue.main.async { done(obj) }
    }.resume()
}

/// 一次解析的结果：Apple 逐字 / Apple 行 + 网易云逐字 / 仅 Apple 行 / 无
enum ResolvedLyrics {
    case apple(AppleLyricSet)
    /// unchecked：这份逐字来自网易云，没跟 Apple 的行边界对过文本，稍后要拿 lrclib 反查
    case mixed([LyricLine], unchecked: Bool)
    case lineOnly(AppleLyricSet)
    case none

    var isWordTimed: Bool {
        switch self {
        case .apple(let s): return s.wordTimed
        /* 不能一律算「有逐字」：网易云只有行级原文时也走 mixed，
           那样子孙补抓会以为已经拿到，2/5/11/22 秒那几次全白跑，
           还会把同一句话重复推四遍。 */
        case .mixed(let ls, _): return ls.contains { !$0.wt.isEmpty }
        case .lineOnly, .none: return false
        }
    }
}

// MARK: - 应用

final class AppDelegate: NSObject, NSApplicationDelegate {

    var panel: NSPanel!
    var web: WKWebView!
    var statusItem: NSStatusItem!
    /// 菜单顶部「LyricPress · ____」的后半句，点菜单第一项可改
    var tagline = "竖排歌词"
    /// 摆放位置：水平 left/center/right，垂直 top/middle/bottom
    var anchorH = "right"
    var anchorV = "middle"

    var nowPlaying: NowPlaying?
    /* 播放源。三个值：
         apple   —— 只问 Apple Music（AppleScript，位置最准，但只认这一家）
         system  —— 问系统那层「正在播放」（MediaRemote，通吃所有播放器，但接口是私有的）
         netease —— 只认网易云（读它自己的 SQLite + CoreAudio，见 NeteaseMac.swift）
       默认 Apple Music。
       原来默认是「跟随系统」，赌的是它一次通吃所有播放器；实测 macOS 27 上
       MediaRemote 对谁都不写（信息空、PID 0、isPlaying 恒 false），默认成这样
       等于首启就一片空窗。所以默认回到确定能用的那条路，跟随系统留在菜单里当实验项。 */
    var musicSource = "apple"
    /// 采样拍数（只为日志里看得出「还在动」）
    var sampleTicks = 0
    /// 菜单里「播放源」的三项，顺序与 tag 一致
    let musicSources = ["apple", "system", "netease"]
    /* 系统源连着几拍什么也没拿到。攒够数就临时回落去问 Apple Music，
       但菜单里用户选的那一项不动 —— 他要的是「能用」，不是「知道我用了哪个接口」。 */
    var systemFailStreak = 0
    /// 系统源被判「这台机器读不到」之后的安静期：这期间不去问，直接走 Apple Music
    var systemDownUntil = Date.distantPast
    /* 上一次采样还没回来。用时间戳而不是布尔：MediaRemote 的 block 万一不回，
       布尔会永久卡在 true，之后再也不采样，窗口就死在那一帧上。
       这一枚**只属于系统源**：AppleScript 那边另有一枚 appleBusyAt。
       两条源共用一枚的时候出过事 —— 系统源刚写下「才问过」，转头调 AppleScript，
       那边一比对就以为「刚问过」直接返回，回落永远不生效，窗口停在上一首不动了。 */
    var sampleBusyAt: Date?
    /// AppleScript 自己的闸门，与系统源互不相干
    var appleBusyAt: Date?
    /// 连续几拍「两条源都说没在放」。攒两拍再清屏，免得一次超时把画面抖没了
    var emptyStreak = 0
    /// 上一次成功采样是哪条源给的（system / apple）。只在切换时记一笔，
    /// 免得日志每 0.4 秒刷一行。验「跟随系统」到底通不通，就看它。
    var lastHitSource = ""
    var lines: [LyricLine] = []
    var currentIdx = -1
    var basePosition: Double = 0
    var baseAt = Date()
    var isPlaying = false
    var lastKey = ""
    var fetchedKey = ""
    var latestFetch = 0
    /// 换歌后确认「所有源都没匹配到歌词」（解析跑完仍无词）。前端只在这之后
    /// 才展示无歌词曲目侧标（DVD 弹跳），避免加载过程中闪一下。
    var lyricsMissing = false

    // MARK: 整专（≥15 分钟视频）
    let albumQueue = DispatchQueue(label: "local.xu.lyricpress.album")
    var album: AlbumMatch? = nil
    /// "" 未定 / "A" 逐曲歌词 / "B" 整专画面
    var albumMode = ""
    /// 正在后台搜专辑匹配的视频 key
    var albumProbeKey = ""
    /// 已确认搜不到专辑、退回普通流程的视频 key
    var albumFailedKey = ""
    /// 当前曲目 key（决定 A 模式何时换曲取词）
    var albumTrackKey = ""
    /// 最近一次 tick 组好的专辑 payload；push 时自动附上（含晚到的取词回调 push）
    var albumLatestInfo: [String: Any]? = nil

    var albumActiveForCurrentVideo: Bool {
        guard let al = album, let np = nowPlaying else { return false }
        return al.videoKey == np.lookup + "|" + np.artist
    }

    /// 这首歌是否处于「长混音不取词」状态。整专 A/B 优先于 ≥30 分钟规则。
    func longMixLyricBlocked() -> Bool {
        if albumActiveForCurrentVideo { return false }
        return (nowPlaying?.duration ?? 0) >= LONG_MIX_MIN
    }

    /// 换了视频就清掉上一首的整专状态
    func resetAlbumIfNeeded(_ np: NowPlaying) {
        let key = np.lookup + "|" + np.artist
        if let al = album, al.videoKey != key {
            album = nil
            albumMode = ""
            albumTrackKey = ""
            albumLatestInfo = nil
        }
        if !albumProbeKey.isEmpty && albumProbeKey != key { albumProbeKey = "" }
        if !albumFailedKey.isEmpty && albumFailedKey != key { albumFailedKey = "" }
    }

    func albumLocate(_ al: AlbumMatch, videoPos: Double, videoDur: Double) -> (idx: Int, local: Double) {
        let frac = max(0, min(1, videoPos / max(1, videoDur)))
        let albumPos = frac * max(1, al.total)
        var idx = 0
        for i in 0..<al.tracks.count where al.starts[i] <= albumPos + 0.0001 { idx = i }
        let local = max(0, min(al.tracks[idx].dur, albumPos - al.starts[idx]))
        return (idx, local)
    }

    func albumPayload(_ al: AlbumMatch, idx: Int, mode: String, tpos: Double, videoDur: Double) -> [String: Any] {
        let clamped = max(0, min(al.tracks.count - 1, idx))
        var trs: [[String: Any]] = []
        trs.reserveCapacity(al.tracks.count)
        for t in al.tracks {
            trs.append(["name": t.name, "artist": t.artist, "dur": t.dur])
        }
        return [
            "name": al.name, "artist": al.artist, "total": al.total,
            "idx": clamped, "mode": mode, "vdur": videoDur, "tpos": tpos,
            "starts": al.starts, "tracks": trs
        ]
    }

    /// 抽检专辑曲目有没有歌词：多数有 → A，否则 B。限流冷却期间先按 A（不冤判 B）。
    func albumLyrichit(_ t: AlbumTrack, albumName: String, cacheSnap: [String: String]) -> Bool {
        let key = t.name + "|" + t.artist
        if let raw = cacheSnap[key] {
            let l = parseLRC(raw)
            if l.count >= 3 && !isPlaceholderLyrics(l) { return true }
        }
        guard let p = neteaseProbe(title: t.name, artist: t.artist, duration: t.dur, tolerance: 8) else { return false }
        let lines = p.kind == "lrc" ? parseLRC(p.yrc) : parseYRC(p.yrc)
        return lines.count >= 3 && !isPlaceholderLyrics(lines)
    }

    /// 在专辑队列上同步调用
    func albumDecideMode(_ al: AlbumMatch, cacheSnap: [String: String]) -> String {
        let n = al.tracks.count
        guard n > 0 else { return "B" }
        let k = min(ALBUM_PROBE_MAX, n)
        var idxs: [Int] = []
        if k == n { idxs = Array(0..<n) }
        else {
            for i in 0..<k {
                idxs.append(Int((Double(i) * Double(n - 1) / Double(max(1, k - 1))).rounded()))
            }
        }
        var hits = 0, checked = 0
        for i in idxs {
            if neCoolingDown() { return "A" }   // 限流中拿不到证据，别误判成 B
            checked += 1
            if albumLyrichit(al.tracks[i], albumName: al.name, cacheSnap: cacheSnap) { hits += 1 }
        }
        let ratio = checked > 0 ? Double(hits) / Double(checked) : 0
        return ratio >= ALBUM_A_RATIO ? "A" : "B"
    }

    func startAlbumProbe(_ np: NowPlaying, key: String) {
        albumProbeKey = key
        albumFailedKey = ""
        album = nil
        albumMode = ""
        albumTrackKey = ""
        albumLatestInfo = nil
        let lookup = np.lookup, artist = np.artist, dur = np.duration
        let cacheSnap = cache
        albumQueue.async { [weak self] in
            guard let self = self else { return }
            let match = findAlbumMatch(videoKey: key, lookup: lookup, artist: artist, videoDur: dur)
            var mode = ""
            if let m = match { mode = self.albumDecideMode(m, cacheSnap: cacheSnap) }
            DispatchQueue.main.async {
                guard self.albumProbeKey == key, let cur = self.nowPlaying,
                      cur.lookup + "|" + cur.artist == key else { return }
                self.albumProbeKey = ""
                if let m = match {
                    self.album = m
                    self.albumMode = mode
                    self.albumTrackKey = ""
                    self.lines = []
                    self.currentIdx = -1
                    self.wordTimingActive = false
                    self.crossCheckPending = false
                    self.quickShown = false
                    self.quickKey = ""
                    self.lyricsMissing = false
                    self.lastKey = ""
                    self.rebuildMenuStates()
                    self.tick()
                } else {
                    self.albumFailedKey = key
                    self.lastKey = ""
                    self.loadLyricsIfNeeded(for: cur)
                    self.tick()
                }
            }
        }
    }

    /// 换到新曲目：清掉上一首歌词状态，交给常规取词链路（albumTrack 路径）
    func ensureAlbumTrackLyrics(for track: NowPlaying, al: AlbumMatch, idx: Int) {
        let tkey = track.lookup + "|" + track.artist
        if tkey == albumTrackKey { return }
        albumTrackKey = tkey
        lines = []
        lyricsMissing = false
        currentIdx = -1
        wordTimingActive = false
        crossCheckPending = false
        quickShown = false
        quickKey = ""
        lastKey = ""
        loadLyricsIfNeeded(for: track, albumTrack: true)
    }

    var fontSize: Double = 22
    var showNext: Bool = true
    /// 点阵屏那块黑底的宽度，占窗口宽度的百分比。只影响 dot，别的排版不看它。
    var dotWidthPct: Int = 78
    /// 点阵屏自己的字号：只认 12 的整数倍，一个点正好 2/3/4 CSS 像素。
    /// 和全局字号分开存——别的排版没有像素网格这回事，不该被这条约束牵连。
    var dotFont: Double = 24
    /// 手动对条：歌词整体时间偏移（秒）。正值 = 歌词提前（时间戳往前挪），负值 = 歌词滞后。
    /// 全局一个值，换歌保留，UserDefaults 持久化，菜单「手动对条」填写窗按 0.05 步长调。
    var lyricOffset: Double = 0
    var themeName: String = "ink"
    /// 自定义配色只存一个基色，页面上那五档（实字/暗字/光晕/频谱/高光）
    /// 全部由它按同一套衰减规则推出来，跟三套预设是同一套关系，不会配出脏色。
    var customHex: String = "#C6F4E4"
    /// 封面主题色：从当前播放封面实时提取的主色，随歌切而变。
    /// 菜单「配色→主题色」选中后，themeName 停在 "artwork"，页面上走这一套。
    var artworkHex: String = ""
    /// 封面第二主色（对撞色，两色对撞模板用）；单色封面或没取到时为 ""
    var artworkAltHex: String = ""
    /// 「主题色」菜单项的色块，封面有变化时跟着刷新
    var artworkThemeItem: NSMenuItem?
    /// 上次取过封面色的歌，避免同一首每帧重复算
    var lastArtworkKey: String = ""
    /// 「自定义…」那一项要拿它换前面的色块小图
    var customThemeItem: NSMenuItem?
    /// 「屏宽」那一项：只在点阵屏下露面，refresh 时按当前排版改 isHidden
    var dotWidthItem: NSMenuItem?
    /// 「自定义…」那一项：自己填的百分比不在预设五档里时，把当前值写进标题
    var dotWidthCustomItem: NSMenuItem?
    /// 「点阵字号」整项：只在 dot 下露面
    var dotSizeItem: NSMenuItem?
    /// 外观→字号：dot 下让位给「点阵字号」，免得两个字号同时出现在菜单里
    var fontSizeItem: NSMenuItem?
    /// 取色面板是否已经按我们的默认值配过一次（模式、透明度）
    var panelConfigured = false
    var halo: String = "ink"
    /// 排版方式 scan=逐字点亮（默认） reveal=逐词浮现
    var layoutMode: String = "scan"

    // ---- 频谱的能量从哪来 ----
    // rand：按 120 BPM 生成拍子，不碰任何权限（默认）
    // audio：Core Audio process tap 读真实响度 —— 需要「系统音频录制」授权，
    //        这一权限在 LyricPress 里唯一的用途就是画那列棍，不录音不落盘。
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
    let lyricQueue = DispatchQueue(label: "local.xu.lyricpress.lyrics")

    /// Apple 缓存里的歌词索引（lyricQueue 独占访问）
    var appleEntries: [AppleEntry] = []
    var appleIndexAt = Date.distantPast
    var appleMemo: [String: AppleLyricSet] = [:]
    var wordTimingActive = false
    /// 当前这份逐字来自网易云、没有 Apple 行边界对照过：稍后要拿 lrclib 验一遍
    var crossCheckPending = false
    var neMemo: [String: String] = [:]
    /// 和 neMemo 同键的 tlyric 原文。译文和逐字是同一个响应里拿的，分开存一份即可。
    var neTransMemo: [String: String] = [:]
    /// 和 neMemo 同键的原文格式："yrc"（逐字）或 "lrc"（行级）。解析时得分开走。
    var neKindMemo: [String: String] = [:]
    /* 歌词显示哪一份：orig / trans。只对带了译文的歌有意义，
       中文歌在贴译文那一步就被判掉了，选项是灰的。 */
    var lyricVariant = "orig"
    let lyricVariants = ["orig", "trans"]
    var variantItem: NSMenuItem?

    // MARK: 启动

    /* 换名字时的一次性搬运。
       老版本叫「词卷」，偏好存在 local.xu.cijuan 这个域里；改成 LyricPress 之后
       域跟着包标识一起变，那一份数据不会自己跟过来 —— 字号、配色、版式、窗口位置
       会全部回到默认，看起来就像「更新把设置弄丢了」。
       所以第一次启动时把老域整份抄一遍，抄完打标记，之后再也不碰。 */
    func migrateOldPreferences() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "prefsMigratedV1") else { return }
        if let old = defaults.persistentDomain(forName: "local.xu.cijuan"), !old.isEmpty {
            for (key, value) in old where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: "prefsMigratedV1")
    }

    func applicationWillTerminate(_ notification: Notification) {
        // perl 桥是子进程，不主动收掉就会变成孤儿继续跑
        mrBridge.stop()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        migrateOldPreferences()

        if let saved = UserDefaults.standard.dictionary(forKey: "lrcCache") as? [String: String] {
            cache = saved
        }
        if UserDefaults.standard.object(forKey: "fontSize") != nil {
            fontSize = UserDefaults.standard.double(forKey: "fontSize")
        }
        if UserDefaults.standard.object(forKey: "showNext") != nil {
            showNext = UserDefaults.standard.bool(forKey: "showNext")
        }
        if UserDefaults.standard.object(forKey: "dotWidth") != nil {
            dotWidthPct = UserDefaults.standard.integer(forKey: "dotWidth")
        }
        if UserDefaults.standard.object(forKey: "dotFont") != nil {
            dotFont = UserDefaults.standard.double(forKey: "dotFont")
        }
        if UserDefaults.standard.object(forKey: "lyricOffset") != nil {
            lyricOffset = UserDefaults.standard.double(forKey: "lyricOffset")
        }
        if let t = UserDefaults.standard.string(forKey: "theme") { themeName = t }
        if let c = UserDefaults.standard.string(forKey: "customColor") { customHex = c }
        if let b = UserDefaults.standard.string(forKey: "halo") { halo = b }
        if let l = UserDefaults.standard.string(forKey: "layout"), lNames.contains(l) { layoutMode = l }
        if let g = UserDefaults.standard.string(forKey: "tagline") { tagline = g }
        if let sp = UserDefaults.standard.string(forKey: "spectrum"), sNames.contains(sp) { spectrumMode = sp }
        if let ms = UserDefaults.standard.string(forKey: "musicSource"), musicSources.contains(ms) {
            musicSource = ms
        }
        if let v = UserDefaults.standard.string(forKey: "lyricVariant"), lyricVariants.contains(v) {
            lyricVariant = v
        }
        /* 一版迁移，只跑一次。
           早先默认是「跟随系统」，而 macOS 27 上那条路读不到任何播放器，首启就是空窗；
           老用户身上存着的那个 system 也一并翻回 Apple Music。
           翻完记一枚标记，之后用户自己在菜单里选什么就是什么，不再动。 */
        if !UserDefaults.standard.bool(forKey: "musicSourceV2") {
            UserDefaults.standard.set(true, forKey: "musicSourceV2")
            if musicSource == "system" {
                musicSource = "apple"
                UserDefaults.standard.set(musicSource, forKey: "musicSource")
            }
        }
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
        var w = ceil(columnWidth() * cols + gap + haloPad() * 2)
        // 聚集排版：窗口左侧多留一块透明区给「括号内副词旁注」。
        // 窗口是点击穿透的，透明区不碍事，白给的空间；只在聚集下加，切走即还原。
        if layoutMode == "assemble" {
            w += CGFloat(fontSize) * 1.6
        }
        return w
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
                guard let self = self else { return }
                self.web.evaluateJavaScript(String(format: "setLevel(%.3f);", v))
                // 顺便记一下「刚才还有声」：网易云那条路的暂停判断靠这个时刻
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
    let lNames = ["scan", "reveal", "card", "dot", "assemble"]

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

    // MARK: 系统级「正在播放」

    /* mac 上「现在谁在放」这件事，自 macOS 15.4 起 mediaremoted 只回持 MediaRemote
       entitlement 的进程。app 自己 dlopen 调 MRMediaRemoteGetNowPlayingInfo，拿到的
       永远是空字典、PID 0 —— 2026-11-27 实测：Edge 正在播视频，同一时刻我们自己问是空，
       boringNotch 走 perl 桥问就有一份完整数据。系统里唯一带这个 entitlement、
       又能被我们拉起来的进程是 /usr/bin/perl，所以这件事交给 MediaRemoteBridge 的子进程。
       它同时覆盖 Safari、Edge、Chrome、Spotify、网易云、QQ 音乐，比只问 Music.app 宽得多。 */
    let mrBridge = MediaRemoteBridge()
    var systemBridgeStarted = false
    var systemQuietSince: Date?
    var lastShownTitle = ""

    /* —— 系统源「活性回查」（2026-12-27）——
       系统 now-playing 会被后台残留的播放器会话占住。实测：切到 Edge 之后，
       MediaRemote 的活跃客户端变成 djay Pro（PID 695）留下的死会话，它一直
       回一份 13 分钟前停在曲尾的暂停快照；Apple Music 明明在放，system 源
       却只认这份快照，画面卡死在上一首，得 Cmd+Q 重开 Music 把焦点抢回来。
       所以快照自称「暂停 / 放完 / 已越尾」时不再当真：先冻住当前画面，
       每秒回查一次 Apple Music，在放就跟它；它也没在放才退回快照暂停态。 */
    enum SysFallback { case off, snapshotPaused, applePaused, appleLive }
    var sysFallback = SysFallback.off
    var sysFallbackProbing = false
    var sysFallbackLastAt = Date.distantPast
    var sysFallbackToken = 0
    var sysFallbackAnnounced = false

    func sampleSystem() {
        if !systemBridgeStarted {
            systemBridgeStarted = true
            mrBridge.start()
        }

        if let s = mrBridge.latest, !s.title.isEmpty {
            let now = Date()
            /* 只有「在放 且 没越过曲尾」的快照才直接采信。
               暂停/放完/僵尸快照先冻住当前画面（别把词甩到别的歌上），
               马上回查 Apple Music：它若在放就跟它走。 */
            if s.playing && !s.isStale(now: now) {
                systemQuietSince = nil
                systemFailStreak = 0
                if sysFallback != .off || sysFallbackProbing || sysFallbackAnnounced {
                    sysFallback = .off
                    sysFallbackProbing = false
                    sysFallbackAnnounced = false
                    sysFallbackToken &+= 1
                }
                noteSource("system")
                applySystemSnapshot(s, playing: true)
                return
            }

            systemQuietSince = nil
            systemFailStreak = 0
            if sysFallback == .off {
                freezePosition()
                if !sysFallbackAnnounced {
                    sysFallbackAnnounced = true
                }
            }

            if !sysFallbackProbing && now.timeIntervalSince(sysFallbackLastAt) >= 1.0 {
                sysFallbackProbing = true
                sysFallbackLastAt = now
                sysFallbackToken &+= 1
                let token = sysFallbackToken
                queryAppleMusic { [weak self] state in
                    guard let self = self, token == self.sysFallbackToken,
                          self.musicSource == "system" else { return }
                    self.sysFallbackProbing = false
                    // 在途期间系统帧可能已经恢复实时：实时优先，别让旧回查盖掉
                    if let cur = self.mrBridge.latest, !cur.title.isEmpty,
                       cur.playing, !cur.isStale() { return }
                    switch state {
                    case .playing(let np):
                        if self.sysFallback != .appleLive {
                        }
                        self.sysFallback = .appleLive
                        self.sysFallbackAnnounced = false
                        self.noteSource("apple")
                        self.applyNowPlaying(np, playing: true)
                    case .paused(let np):
                        self.sysFallbackAnnounced = false
                        /* 快照来自别的播放器且只是暂停：尊重系统快照的暂停态；
                           快照是 Music 自己、或刚才就是 Apple Music 在唱：用 Music 的暂停态。 */
                        let snapIsMusic = (self.mrBridge.latest?.bundleId ?? "") == "com.apple.Music"
                        if snapIsMusic || self.sysFallback == .appleLive || self.sysFallback == .applePaused {
                            self.sysFallback = .applePaused
                            self.noteSource("apple")
                            self.holdApple(np)
                        } else if let cur = self.mrBridge.latest, !cur.title.isEmpty {
                            self.sysFallback = .snapshotPaused
                            self.applySystemSnapshot(cur, playing: false)
                        } else {
                            self.sysFallback = .snapshotPaused
                            self.noteEmpty()
                        }
                    case .none:
                        self.sysFallbackAnnounced = false
                        self.sysFallback = .snapshotPaused
                        if let cur = self.mrBridge.latest, !cur.title.isEmpty {
                            self.applySystemSnapshot(cur, playing: false)
                        } else {
                            self.noteEmpty()
                        }
                    case .busy:
                        break
                    }
                }
            }
            return
        }

        /* 桥没数据：可能确实没在放，也可能 perl 刚起、或者它这会儿真挂了。
           给 6 秒宽限，超过就把这一拍交给 Apple Music —— 只是回落，桥不关，
           桥那边一有东西照样立刻接上。 */
        if sysFallback != .off || sysFallbackProbing || sysFallbackAnnounced {
            sysFallback = .off
            sysFallbackProbing = false
            sysFallbackAnnounced = false
            sysFallbackToken &+= 1
        }
        if systemQuietSince == nil { systemQuietSince = Date() }
        if let since = systemQuietSince, Date().timeIntervalSince(since) > 6 {
            systemFailStreak += 1
            sampleAppleScript()
        } else {
            noteEmpty()
        }
    }

    /// 把一份系统快照落到状态上：日志 + 封面主题色 + nowPlaying
    @discardableResult
    func applySystemSnapshot(_ s: MediaRemoteBridge.Snapshot, playing: Bool) -> NowPlaying {
        let np = NowPlaying(title: TitleParse.display(s.title, artistHint: s.artist),
                            rawTitle: s.title,
                            artist: s.artist,
                            album: s.album,
                            duration: s.duration,
                            position: s.positionNow())
        if np.title != lastShownTitle {
            lastShownTitle = np.title
        }
        // 封面主题色：换歌了才重新取（同一首每 0.4 秒的帧里封面 base64 不变，别反复算）
        if !s.artworkData.isEmpty && np.lookup != lastArtworkKey,
           let pal = artworkColors(fromBase64: s.artworkData) {
            lastArtworkKey = np.lookup
            artworkHex = pal.primary
            artworkAltHex = pal.secondary ?? ""
            if themeName == "artwork" { pushArtworkColor() }
            if let it = artworkThemeItem { it.image = swatchImage(pal.primary) }
        }
        applyNowPlaying(np, playing: playing)
        return np
    }

    /// 一次成功采样落到状态上。两条源共用这一段，
    /// 免得 AppleScript 和系统接口各写一份、日子久了两边行为慢慢长歪。
    func applyNowPlaying(_ np: NowPlaying, playing: Bool) {
        nowPlaying = np
        resetAlbumIfNeeded(np)
        basePosition = np.position
        baseAt = Date()
        isPlaying = playing
        guard playing else { return }
        loadLyricsIfNeeded(for: np)
    }

    /// 冻在当前位置，不往回跳。暂停、以及「播放器不见了」都走这里。
    func freezePosition() {
        guard isPlaying else { return }
        basePosition = estimatedPosition
        baseAt = Date()
        isPlaying = false
    }

    // MARK: 采样播放器

    // AppleScript 放到后台队列，等授权弹窗时不会把界面顶住
    let appleQueue = DispatchQueue(label: "local.xu.lyricpress.applescript")
    /* 这段 AppleScript 只编译一次，之后反复执行同一个实例。
       以前是每 0.4 秒 new 一个 NSAppleScript：编译脚本本身要几毫秒，
       而真正贵的是那一次 Apple Event 往返。实测 CPU 从每次 10.4ms 降到 5.3ms，
       省掉的正是「每次都重新编译」。 */
    private var musicScript: NSAppleScript?

    func sample() {
        sampleTicks += 1
        switch musicSource {
        case "system":  sampleSystem()
        case "netease": sampleNetease()
        default:        sampleAppleScript()
        }
    }

    /// Apple Music 一次查询的结论
    enum AppleQueryResult {
        case playing(NowPlaying)
        case paused(NowPlaying)   // 有曲目、暂停（带曲目信息，位置是暂停处）
        case none                 // 没跑 / 没曲目 / stopped / 读不到
        case busy                 // 上一次查询还没回来，这一拍跳过
    }

    /// 问一次 Apple Music。异步在 appleQueue 上执行，done 一律回主线程。
    func queryAppleMusic(_ done: @escaping (AppleQueryResult) -> Void) {
        /* Music 没在跑就别发 Apple Event。问一次系统进程表是本地操作，
           比一次跨进程往返便宜几个数量级；关掉音乐以后这一项开销归零。 */
        let musicRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.apple.Music"
        }
        guard musicRunning else { done(.none); return }
        appleQueue.async { [weak self] in
            guard let self = self else { return }
            /* 上一次还没回来就跳过这一拍。Music 忙的时候一次往返能到几百毫秒，
               不挡的话请求会在队列里越积越多，越积越滞后。
               这枚闸门只归这条路管 —— 系统源有一枚自己的，两边互不挡。 */
            if let busy = self.appleBusyAt, Date().timeIntervalSince(busy) < 4 {
                DispatchQueue.main.async { done(.busy) }
                return
            }
            self.appleBusyAt = Date()
            defer { self.appleBusyAt = nil }
            /* 第一段先说清「在放 / 暂停 / 没有」，再跟着台数据。
               暂停也把曲目信息带回来：系统源的 now-playing 被别的残留会话占住时，
               靠它分清「Music 在放」还是「Music 只是暂停」。
               player state 取成字符串再比：`st is playing` 里那个 st 会被 AppleScript
               当成 set 的缩写拆错（报「预期的是表示式，但找到的是 st」），
               变量名和写法都得绕开这几个坑。 */
            let source = """
            if application "Music" is running then
                tell application "Music"
                    set pstate to (player state as string)
                    if pstate is "playing" or pstate is "paused" then
                        try
                            set t to name of current track
                            set ar to artist of current track
                            set al to album of current track
                            set d to (duration of current track * 1000) as integer
                            set p to (player position * 1000) as integer
                        on error
                            return "none"
                        end try
                        if pstate is "playing" then
                            return "play" & tab & t & tab & ar & tab & al & tab & (d as string) & tab & (p as string)
                        else
                            return "pause" & tab & t & tab & ar & tab & al & tab & (d as string) & tab & (p as string)
                        end if
                    end if
                end tell
            end if
            return "none"
            """
            if self.musicScript == nil { self.musicScript = NSAppleScript(source: source) }
            guard let script = self.musicScript else {
                DispatchQueue.main.async { done(.none) }
                return
            }
            var err: NSDictionary?
            let result = script.executeAndReturnError(&err)
            let raw = result.stringValue ?? ""
            let code = (err?["NSAppleScriptErrorNumber"] as? Int) ?? 0
            DispatchQueue.main.async {
                if code == -1743 { self.showAuthHint(); done(.busy); return }
                let parts = raw.components(separatedBy: "\t")
                guard parts.count >= 6, (parts[0] == "play" || parts[0] == "pause"),
                      !parts[1].isEmpty else {
                    done(.none)
                    return
                }
                let np = NowPlaying(
                    title: parts[1],
                    artist: parts[2],
                    album: parts[3],
                    duration: (Double(parts[4]) ?? 0) / 1000.0,
                    position: (Double(parts[5]) ?? 0) / 1000.0
                )
                done(parts[0] == "play" ? .playing(np) : .paused(np))
            }
        }
    }

    /// 暂停也要把词拿出来：停在某一句总比只有歌名强，接着播时就地对上
    func holdApple(_ np: NowPlaying) {
        let isNewSong = nowPlaying?.lookup != np.lookup || nowPlaying?.artist != np.artist
        applyNowPlaying(np, playing: false)
        if isNewSong { loadLyricsIfNeeded(for: np) }
    }

    func sampleAppleScript() {
        queryAppleMusic { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .playing(let np):
                self.emptyStreak = 0
                self.noteSource("apple")
                self.applyNowPlaying(np, playing: true)
            case .paused(let np):
                self.emptyStreak = 0
                self.noteSource("apple")
                self.holdApple(np)
            case .none:
                self.noteEmpty()
            case .busy:
                break
            }
        }
    }
    // MARK: 采样网易云

    /* 网易云 Mac 版对外不给任何实时进度：辅助功能接口是空壳（一问就 -25208），
       运行日志加密，数据库里只有 historyTracks 一条「这一首从几时几秒开始放」。
       所以位置就一个算法：现在减起播时刻；暂停那一段从墙钟里扣掉，画面就冻在原地。
       不做跳变检测、不做跨行修正 —— 它给不了那个精度，硬凑只会更抖。 */

    var neSongID = ""
    var neStartedAt: Double = -1
    /// 暂停累计时长。墙钟一直在走，暂停这段要减掉，否则恢复时词会跳到后面
    var neOffset: Double = 0
    var nePausedAt: Date? = nil
    /// 上一拍它是不是在放（只为了日志里分出「开播」和「停下」）
    var nePlaying = false
    let neQueue = DispatchQueue(label: "local.xu.lyricpress.netease")
    /// 这一拍已经问过库了（查询本身很快，纯粹防止 0.4 秒一拍排太多）
    var neBusyAt: Date?

    func sampleNetease() {
        if let busy = neBusyAt, Date().timeIntervalSince(busy) < 0.3 { return }
        neBusyAt = Date()
        neQueue.async { [weak self] in
            guard let self = self else { return }
            // 库和 CoreAudio 都是本地读，放在后台是不让一次 SQLite 抖动卡住渲染
            let snap = NeteaseMac.latest()
            let playing = NeteaseMac.isPlayingAudio()
            DispatchQueue.main.async { self.handleNetease(snap, playing: playing) }
        }
    }

    func handleNetease(_ snap: NeSnapshot?, playing: Bool) {
        guard let snap = snap else {
            // 库里一条记录都没有：没播过歌，或者这个版本不写这个库
            if NeteaseMac.isRunning() { freezePosition() } else { noteEmpty() }
            return
        }
        let now = Date()

        // 换歌，或者它自己改了起播时刻（点从头开始、拖了进度条）：账重开
        if snap.songID != neSongID || abs(snap.startedAt - neStartedAt) > 0.5 {
            neSongID = snap.songID
            neStartedAt = snap.startedAt
            neOffset = 0
            nePausedAt = nil
        }

        // 暂停那一段的墙钟不算播放时间
        if playing {
            if let p = nePausedAt { neOffset += now.timeIntervalSince(p); nePausedAt = nil }
        } else if nePausedAt == nil {
            nePausedAt = now
        }
        var paused = neOffset
        if let p = nePausedAt { paused += now.timeIntervalSince(p) }

        var pos = max(0, now.timeIntervalSince1970 - snap.startedAt - paused)
        if snap.duration > 0 { pos = min(pos, snap.duration) }

        nePlaying = playing
        if playing {
            applyNetease(snap, pos: pos)
        } else {
            holdNetease(snap, pos)
        }
    }

    /// 真的把这歌唱出来（与 Apple Music 那条路落到同一个入口）
    func applyNetease(_ snap: NeSnapshot, pos: Double) {
        emptyStreak = 0
        noteSource("netease")
        applyNowPlaying(NowPlaying(title: snap.title,
                                   artist: snap.artist,
                                   album: snap.album,
                                   duration: snap.duration,
                                   position: pos), playing: true)
    }

    /// 按住画面：位置停在 pos、播放态记为 false，歌名歌词照常显示（暂停的样子）
    func holdNetease(_ snap: NeSnapshot, _ pos: Double) {
        let np = NowPlaying(title: snap.title,
                            artist: snap.artist,
                            album: snap.album,
                            duration: snap.duration,
                            position: pos)
        let isNewSong = nowPlaying?.lookup != np.lookup || nowPlaying?.artist != np.artist
        applyNowPlaying(np, playing: false)
        // 暂停也要把词拿出来：停在某一句总比只有歌名强，接着播时就地对上
        if isNewSong { loadLyricsIfNeeded(for: np) }
    }
    /// 两条源都说「没有在放的」。
    /// 攒两拍再清屏：一次 Apple Event 超时不该把画面抖掉；但真没歌了就该空着，
    /// 而不是一直挂着上一首 —— 那是最容易让人以为「放错歌了」的状态。
    func noteEmpty() {
        emptyStreak += 1
        if emptyStreak >= 2 { clearNowPlaying() } else { freezePosition() }
    }

    /// 清空窗口。歌没了、播放器关了、两条源都读不到，都走这里。
    func clearNowPlaying() {
        guard nowPlaying != nil || !lines.isEmpty else { return }
        nowPlaying = nil
        lines = []
        lyricsMissing = false
        album = nil
        albumMode = ""
        albumProbeKey = ""
        albumFailedKey = ""
        albumTrackKey = ""
        albumLatestInfo = nil
        currentIdx = -1
        wordTimingActive = false
        quickShown = false
        quickKey = ""
        lastKey = ""
        fetchedKey = ""
        isPlaying = false
        basePosition = 0
        push(cur: "", next: "", kind: "idle")
        rebuildMenuStates()
    }

    /// 只在换了数据源时记一笔。
    func noteSource(_ s: String) {
        guard lastHitSource != s else { return }
        lastHitSource = s
    }

    var authHintShown = false
    func showAuthHint() {
        guard !authHintShown else { return }
        authHintShown = true
        let alert = NSAlert()
        alert.messageText = "需要授权读取 Apple Music"
        alert.informativeText = "系统拒绝了自动化权限。请到「系统设置 → 隐私与安全性 → 自动化」里，允许「LyricPress」控制「音乐」。"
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
        /* 只跟频谱套装走：用户选了「真实音频」才起那条 tap。
           判网易云的播放/暂停不再碰它 —— 那条路要系统音频录制授权，
           为一句歌词去要录屏权限不值得，改用 CoreAudio 那条不要权限的。 */
        let needTap = (spectrumMode == "audio")
        if needTap, !spectrum.running, Date().timeIntervalSince(lastTapTry) > 2 {
            lastTapTry = Date()
            _ = spectrum.start()
        } else if !needTap, spectrum.running {
            spectrum.stop()
        }
        let want = (spectrumMode == "audio" && spectrum.running) ? "audio" : "rand"
        if want != energySent {
            energySent = want
            web.evaluateJavaScript("setEnergy('\(want)');")
        }
    }

    /// 这一句该显示原文还是译文。没有译文就永远回原文 ——
    /// 中文歌、没查到翻译的歌都不受这个开关影响。
    func shown(_ l: LyricLine) -> String {
        (lyricVariant == "trans" && !l.trans.isEmpty) ? l.trans : l.text
    }

    func tick() {
        syncEnergy()
        guard let baseNP = nowPlaying else { return }
        var np = baseNP
        var pos = estimatedPosition
        let vkey = baseNP.lookup + "|" + baseNP.artist
        let playingJS = isPlaying ? "true" : "false"
        var isAlbumView = false

        if let al = album, al.videoKey == vkey {
            // —— 整专模式：按整段视频进度映射到专辑曲序 ——
            let loc = albumLocate(al, videoPos: pos, videoDur: baseNP.duration)
            let tr = al.tracks[loc.idx]
            albumLatestInfo = albumPayload(al, idx: loc.idx, mode: albumMode,
                                           tpos: loc.local, videoDur: baseNP.duration)
            if albumMode == "A" {
                // A：逐曲歌词 —— 时钟切到「当前曲目内位置」，歌词时间轴才对得上
                np = NowPlaying(title: tr.name, rawTitle: tr.name, artist: tr.artist,
                                album: al.name, duration: tr.dur, position: loc.local)
                pos = loc.local
                web.evaluateJavaScript("setClock(\(pos), \(playingJS));")
                ensureAlbumTrackLyrics(for: np, al: al, idx: loc.idx)
                isAlbumView = true
            } else {
                // B：整专画面（无歌词）—— 时钟仍走整段视频位置，前端按曲序自行映射
                web.evaluateJavaScript("setClock(\(pos), \(playingJS));")
                let tkey = tr.name + "|" + tr.artist
                if albumTrackKey != tkey {
                    albumTrackKey = tkey
                    push(cur: tr.name, next: tr.artist, kind: "title", dur: tr.dur,
                         title: tr.name, artist: tr.artist)
                }
                return
            }
        } else {
            // 时钟每拍都推，不分有没有歌词：纯音乐那个频谱要靠它分清「在放」还是「暂停」
            web.evaluateJavaScript("setClock(\(pos), \(playingJS));")
            if albumProbeKey == vkey {
                // 整专探测中：先安静停着（不弹 DVD、不进电台；dur=0 避免被前端当长混音）
                push(cur: baseNP.title, next: baseNP.artist, kind: "title", dur: 0)
                return
            }
        }
        /* 超长视频（≥30 分钟）：合集 / 混音，没有可跟踪的曲目进度与歌词。
           不走歌词，恒推 title 态 + longMix，前端聚集排版用「电台刻度」模板接管。 */
        if !isAlbumView && np.duration >= LONG_MIX_MIN {
            push(cur: np.title, next: np.artist, kind: "title", dur: np.duration, longMix: true)
            return
        }
        if lines.isEmpty {
            push(cur: np.title, next: np.artist, kind: "title", dur: np.duration,
                 noLyrics: lyricsMissing)
            return
        }
        var idx = 0
        let matchedPos = pos + lyricOffset   // 手动对条：整体时间偏移，正值歌词提前、负值滞后
        for (i, line) in lines.enumerated() {
            if line.time <= matchedPos + 0.05 { idx = i } else { break }
        }
        if idx != currentIdx {
            currentIdx = idx
            let line = lines[idx]
            /* 切到译文时只换字、不换时间窗：t0/t1 仍取原句，
               译文自己的时间戳差几十毫秒，用了反而和原句错开。
               wt 一并清空 —— 译文没有逐字时间，交给前端按整句均摊，
               于是点亮的节奏和原句严格一致。 */
            let trans = (lyricVariant == "trans" && !line.trans.isEmpty)
            let cur = shown(line)
            let prev = idx > 0 ? shown(lines[idx - 1]) : ""
            let next = idx + 1 < lines.count ? shown(lines[idx + 1]) : ""
            let next2 = idx + 2 < lines.count ? shown(lines[idx + 2]) : ""
            let fallback = idx + 1 < lines.count ? lines[idx + 1].time : line.time + 8
            let t1 = line.endTime > line.time ? line.endTime : fallback
            let nextT0 = idx + 1 < lines.count ? lines[idx + 1].time : t1 + 1
            let vb = vocalBounds(lines)
            push(prev: prev, cur: cur, next: next, next2: next2,
                 kind: "lyrics", idx: idx, t0: line.time, t1: t1,
                 nextT0: nextT0, wt: trans ? [] : line.wt, dur: np.duration,
                 section: line.section, vocalStart: vb.start, vocalEnd: vb.end,
                 kwS: trans ? line.kwS5t : line.kwS, kwE: trans ? line.kwE5t : line.kwE,
                 kwS2: trans ? line.kwS2t : line.kwS2, kwE2: trans ? line.kwE2t : line.kwE2,
                 title: np.title, artist: np.artist)
        }

    }

    /* ---- 简繁混排 ----
       预告信的字是从不同纸上剪下来的，所以一句里简繁混着才像那么回事。
       转换交给系统的 ICU（Hans-Hant），它是**按词**判断的，不是逐字换算：
       头发→頭髮（不是頭發）、皇后→皇后（不是皇後）、干杯→乾杯。
       然后再逐位掷硬币决定这一位显示简体还是繁体——随机发生在呈现层，
       所以「頭髮」不会因为随机被拆成「頭發」。
       · 比例 4:6，简体四成、繁体六成（tradPercent 一个数就能翻过来）
       · 同一句里两个相同的字可以一个简一个繁：种子带位置，不带字本身
       · 种子还带句序，所以同一句每次渲染都是同一个混法，不会每 0.4 秒换一张脸
       · 字数变了就整句放弃（极少数生僻字会），宁可不错位——时间轴是按字下标算的 */
    private static let tradPercent = 60;

    /* ICU 的多音字判断已经够好（46 条常见用法只错 4 条），
       但「干」这一处错得很显眼：干了、干活、干部 该是「幹」，它一律给「乾」。
       歌词里「干了这杯」太常见，所以补一条最小规则，只在「干」后面跟这些字时改回「幹」。
       「干净、干杯、干燥」这些是「乾」，不在表里，不受影响。 */
    private static let ganDo: Set<Character> = ["了","活","部","啥","什","嘛","吗","掉","过"]

    private func trad(_ s: String) -> String {
        let m = NSMutableString(string: s) as CFMutableString
        CFStringTransform(m, nil, "Hans-Hant" as CFString, false)
        return m as String
    }
    private func scriptSeed(_ key: String, _ i: Int) -> UInt32 {
        var h: UInt32 = 2166136261
        for u in key.utf16 { h = (h ^ UInt32(u)) &* 16777619 }
        h = (h ^ UInt32(truncatingIfNeeded: i)) &* 16777619
        h ^= h >> 13
        return h &* 2654435761
    }
    private func mixedScript(_ text: String, key: String) -> String {
        guard !text.isEmpty else { return text }
        let conv = trad(text)
        let a = Array(text)
        var b = Array(conv)
        guard a.count == b.count else { return text }     // 字数一变，时间轴就错，整句放弃
        if a.count > 1 {
            for i in 0..<(a.count-1) where a[i] == "干" && Self.ganDo.contains(a[i+1]) {
                b[i] = "幹"
            }
        }
        var out = ""
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = a[i], c = b[i]
            if c == o { out.append(o); continue }          // 这个字没有繁体形
            /* 单独转和整句转结果不一样，说明它得靠上下文定（「头发」的发），
               这种字不掷硬币，统一用整句的结果，保住「髮」。 */
            if trad(String(o)) != String(c) { out.append(c); continue }
            out.append(scriptSeed(key, i) % 100 < Self.tradPercent ? c : o)
        }
        return out
    }

    /// 页面需要「上一句/当前/下一句/再下一句」四条，vier 列常驻才能做出整条滚动的效果
    func push(prev: String = "", cur: String, next: String, next2: String = "",
              kind: String, idx: Int = -1,
              t0: Double = 0, t1: Double = 0, nextT0: Double = 0, wt: [Double] = [],
              dur: Double = 0, section: String = "",
              vocalStart: Double = 0, vocalEnd: Double = 0,
              kwS: Int = -1, kwE: Int = -1,
              kwS2: Int = -1, kwE2: Int = -1,
              title: String = "", artist: String = "",
              noLyrics: Bool = false, longMix: Bool = false) {
        // 简繁混排只做歌词，歌名和作者不动（纯音乐那一列是进度条，混起来反而难认）
        var prev = prev, cur = cur, next = next, next2 = next2
        if kind == "lyrics" {
            prev  = mixedScript(prev,  key: "\(idx-1)#\(prev)")
            cur   = mixedScript(cur,   key: "\(idx)#\(cur)")
            next  = mixedScript(next,  key: "\(idx+1)#\(next)")
            next2 = mixedScript(next2, key: "\(idx+2)#\(next2)")
        }
        let payload: [String: Any] = [
            "prev": prev, "cur": cur, "next": next, "next2": next2,
            "kind": kind, "idx": idx,
            "t0": t0, "t1": t1, "nextT0": nextT0, "wt": wt,
            // 纯音乐的歌名纸片靠它算「多久掉一张」：掉几张就是放到哪儿了
            "dur": dur,
            // 段落结构（聚集排版用）：intro/verse/chorus/outro
            "section": section,
            // 人声起止边界：唱前渐进(intro) / 结尾伴奏(outro) 由前端按时间判
            "vocalStart": vocalStart, "vocalEnd": vocalEnd,
            // 关键词染色（聚集·空心灌入模板用）：本句关键词字符区间 [kwS, kwE)
            "kwS": kwS, "kwE": kwE,
            // 第二套关键词区间（聚集·关键词亮相 kwback 模板用）：2 字上限
            "kwS2": kwS2, "kwE2": kwE2,
            // 曲目信息（前奏「曲目侧标」模板 flow 用）：歌名 / 歌手
            "title": title, "artist": artist,
            // 确认没匹配到歌词（无歌词曲目侧标·DVD 弹跳模板用）：只在解析彻底失败后为 true
            "noLyrics": noLyrics,
            // 超长视频（≥30 分钟）· 电台刻度模板：不走歌词，整段只显示刻度与曲目侧标
            "longMix": longMix
        ]
        // 整专（A/B）模式：任何 push（含晚到的取词回调）都自动带上专辑信息；
        // 整专里没有歌词的曲目不弹 DVD、也不落回电台——由专辑层接管。
        if albumActiveForCurrentVideo, let info = albumLatestInfo {
            var merged = payload
            merged["album"] = info
            if kind != "lyrics" { merged["noLyrics"] = false; merged["longMix"] = false }
            guard let data = try? JSONSerialization.data(withJSONObject: merged),
                  let json = String(data: data, encoding: .utf8) else { return }
            web.evaluateJavaScript("render(\(json));")
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("render(\(json));")
    }

    func applyStyle() {
        /* 双排只属于「逐字点亮」：别的排版各自一列，切过去时按关闭处理。
           这里不改 showNext 本身 —— 那是用户对 scan 的偏好，
           换排版再换回来时该原样还在。 */
        let dual = showNext && layoutMode == "scan"
        // 先把自定义色推过去，再切主题：第一次切到 custom 时页面就已有色可用
        let js = "setCustomColor('\(customHex)'); setFont(\(Int(fontSize))); setTheme('\(themeName)'); setColumns(\(dual)); setHalo('\(halo)'); setDotWidth(\(String(format: "%.3f", Double(dotWidthPct) / 100))); setDotFont(\(Int(dotFont))); setLayout('\(layoutMode)');"
        web.evaluateJavaScript(js)
        panel.setFrame(targetFrame(), display: true)
    }

    /// 把封面主色推给页面。themeName == "artwork" 时才由这里主动推；
    /// 页面侧用独立变量接住，不污染 --c1/--c2（点阵屏、预告信那两套独立色不受影响）。
    func pushArtworkColor() {
        guard !artworkHex.isEmpty else { return }
        web.evaluateJavaScript("setArtworkColor('\(artworkHex)', '\(artworkAltHex)');")
    }

    // MARK: 歌词抓取

    func loadLyricsIfNeeded(for np: NowPlaying, albumTrack: Bool = false) {
        let key = np.lookup + "|" + np.artist
        if !albumTrack {
            // 整专模式激活中：视频本身不取词，当前曲目由 tick 的 albumTick 负责
            if albumActiveForCurrentVideo { return }
            if layoutMode == "assemble", np.duration >= ALBUM_MIN, albumFailedKey != key {
                // 正在搜专辑：先不动
                if albumProbeKey == key { return }
                // 还没匹配过这张专辑：起一次后台探测，不直接走单曲 / 长混音
                if !(album != nil && album!.videoKey == key) {
                    lastKey = key
                    lines = []
                    lyricsMissing = false
                    currentIdx = -1
                    wordTimingActive = false
                    crossCheckPending = false
                    quickShown = false
                    quickKey = ""
                    startAlbumProbe(np, key: key)
                    return
                }
            }
        }
        // 每 0.4 秒都会走到这里，同名同歌手直接返回；日志等确认换歌了再记
        if key == lastKey { return }
        // 长混音（≥30 分钟）：不搜歌词，等 tick 推 longMix 的 title 态
        if !albumTrack && np.duration >= LONG_MIX_MIN {
            lastKey = key
            lines = []
            lyricsMissing = false
            currentIdx = -1
            wordTimingActive = false
            crossCheckPending = false
            quickShown = false
            quickKey = ""
            return
        }
        lastKey = key
        lines = []
        lyricsMissing = false
        currentIdx = -1
        wordTimingActive = false
        crossCheckPending = false
        quickShown = false
        quickKey = ""

        // 抢跑：本地缓存里有这首的整行歌词就先上屏，别让前奏干等着
        if let cached = cache[key] {
            let lrc = parseLRC(cached)
            // 占位歌词（纯音乐请欣赏）不抢跑：走正规路径由 treatPlaceholderAsNoLyrics 推 title
            if lrc.count >= 3, !isPlaceholderLyrics(lrc) {
                quickShown = true
                quickKey = key
                // 和正规路径一样跑一遍段落 + 关键词分析，否则这句的 kwS/kwE 全 -1，
                // 前端「空心灌入」就没有关键词可染。
                lines = analyzeSections(analyzeKeywordsDual(lrc))
                currentIdx = -1
                wordTimingActive = lrc.contains { !$0.wt.isEmpty }
                tick()
            }
        }

        // 开播瞬间 Music 往往还没把歌词缓存写完，隔一会儿回来补几次
        for delay in [2.0, 5.0, 11.0, 22.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.upgradeWordTiming(np: np, key: key)
            }
        }
        // 网易云那份逐字如果没被验证过，隔几秒拿 Apple / lrclib 反查一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
            self?.verifyNetease(np: np, key: key)
        }

        // 先问 Apple 自己的 TTML，没有再问网易云的逐字
        lyricQueue.async { [weak self] in
            guard let self = self else { return }
            let picked = self.resolveLyrics(np)
            DispatchQueue.main.async {
                guard self.lastKey == key else { return }
                self.applyResolved(picked, np: np, key: key)
            }
        }
    }

    /* 网页播放器给的是「视频标题」：站点后缀、清晰度、字幕组、UP 主的装饰全在里面，
       整串丢进搜索是零结果。这里先把它拆成几条候选（引号里的歌名、`歌手 - 歌名` 两个方向、
       去噪后的主串），逐条去试，原串永远留在最后兜底。
       只拆得出一种写法时说明标题本来就很干净，直接用原串 —— 免得把
       "AC/DC - Back in Black" 这种真带连字符的歌名越拆越远。 */
    func searchQueries(for np: NowPlaying) -> [TitleQuery] {
        let direct = TitleQuery(title: np.lookup, artist: np.artist, strong: false)
        let qs = TitleParse.queries(rawTitle: np.lookup, artistHint: np.artist)
        guard qs.count >= 2 else { return [direct] }
        var out = qs
        if !out.contains(where: { $0.title == np.lookup && $0.artist == np.artist }) {
            out.append(direct)
        }
        return out
    }

    /// 在歌词队列上解析出最好的一份
    func resolveLyrics(_ np: NowPlaying) -> ResolvedLyrics {
        let key = np.lookup + "|" + np.artist
        /* 网易云源不翻 Apple 的缓存：那首歌本来就不在 Apple Music 里，
           扫一遍目录（上百个文件逐个读进来做 JSON 解析）纯属白等，
           遇上 IO 慢的时候整条解析队列都会堵在这儿。直接问网易云。 */
        let apple = (musicSource == "netease") ? nil : appleSet(for: np)
        if let apple = apple, apple.wordTimed { return .apple(apple) }

        /* 有 Apple 的行边界就当参照物：网易云那份先过文本比对，
           重合率太低说明搜到的是同名的另一首歌，直接丢掉。 */
        let yrc = neteaseCachedYRC(for: np, reference: apple?.lines)
        /* 合并只在拿到逐字时才做：行级那份没有字级时间，塞进 mergeWordTiming 只会空转。 */
        if let yrc = yrc, let apple = apple, neKindMemo[key] != "lrc",
           let merged = mergeWordTiming(appleLines: apple.lines, yrcRaw: yrc) {
            return .mixed(withTrans(merged, key: key), unchecked: false)
        }
        if apple == nil, let yrc = yrc {
            let base = (neKindMemo[key] == "lrc") ? parseLRC(yrc) : parseYRC(yrc)
            let lines = withTrans(base, key: key)
            /* 没有 Apple 的文本可对照，这份就只能先信着用；标记成 unchecked，
               5 秒 / 11 秒时再拿 lrclib 反查一遍，串了就换掉。 */
            if lines.count >= 3 { return .mixed(lines, unchecked: true) }
        }
        if let apple = apple { return .lineOnly(apple) }
        return .none
    }

    /// 给歌词贴上译文。中文歌直接不贴——中文歌不需要翻译，
    /// 菜单里那项也跟着灰掉，免得点了没反应还以为坏了。
    func withTrans(_ lines: [LyricLine], key: String) -> [LyricLine] {
        guard let t = neTransMemo[key], !t.isEmpty else { return lines }
        if isMostlyChinese(lines) {
            return lines
        }
        let out = attachTranslation(lines, tlyric: t)
        return out
    }

    /// 网易云的 YRC 原文（带内存缓存）
    /// reference 非空时顺手做一次文本比对：对不上就当这门没有结果
    func neteaseCachedYRC(for np: NowPlaying, reference: [LyricLine]? = nil) -> String? {
        let key = np.lookup + "|" + np.artist
        let raw: String
        if let memo = neMemo[key] {
            raw = memo
        } else {
            var got = ""
            var weak = ""
            var gotTrans = ""
            var weakTrans = ""
            var gotKind = "yrc"
            var weakKind = "yrc"
            let tol: Double = 20   // 时长差 > 20 秒一律判无命中，撞名歌靠这一刀筛掉
            /* 一条条候选去试，但**不是**遇到第一个有结果的就算数。
               搜「For You」（专辑名）能搜出一堆别的歌，弱命中先到不代表它是对的；
               谁给出「歌名完全一致 + 歌手对得上」的证据谁赢，全都没这证据时
               才退回第一个弱命中。候选之间停一下 —— 网易云对密集请求会短暂返回空。 */
            for (i, q) in searchQueries(for: np).enumerated() {
                if i >= 4 { break }
                if i > 0 { Thread.sleep(forTimeInterval: 0.2) }
                guard let p = neteaseProbe(title: q.title, artist: q.artist,
                                           duration: np.duration, tolerance: tol) else {
                    continue
                }
                if p.strong {
                    got = p.yrc
                    gotTrans = p.tlyric
                    gotKind = p.kind
                    break
                }
                if weak.isEmpty {
                    weak = p.yrc
                    weakTrans = p.tlyric
                    weakKind = p.kind
                }
            }
            if got.isEmpty, !weak.isEmpty {
                got = weak
                gotTrans = weakTrans
                gotKind = weakKind
            }
            raw = got
            if neMemo.count > 60 {
                neMemo.removeAll(); neTransMemo.removeAll(); neKindMemo.removeAll()
            }
            neMemo[key] = raw
            neTransMemo[key] = gotTrans
            neKindMemo[key] = gotKind
        }
        guard !raw.isEmpty else { return nil }

        if let ref = reference, ref.count >= 3 {
            let mine = (neKindMemo[key] == "lrc" ? parseLRC(raw) : parseYRC(raw)).map { $0.text }
            let ov = textOverlap(mine, ref.map { $0.text })
            if ov < 0.55 {
                neMemo[key] = ""
                neTransMemo[key] = ""
                neKindMemo[key] = ""
                return nil
            }
        }
        return raw
    }

    func applyResolved(_ r: ResolvedLyrics, np: NowPlaying, key: String) {
        if np.duration >= LONG_MIX_MIN { return }
        switch r {
        case .apple(let set):
            applyApple(set)
        case .mixed(let lines, let unchecked):
            /* word 按实际有没有逐字来定，不能一律 true：
               网易云的「只有行级原文」那条路也走 mixed，标成有逐字的话，
               后面 2/5/11/22 秒的补抓会以为自己已经拿到了，永远不去升级。 */
            applyLines(lines, word: lines.contains { !$0.wt.isEmpty },
                       source: unchecked ? "netease" : "mixed")
            crossCheckPending = unchecked
        case .lineOnly(let set):
            loadFromNetwork(np: np, key: key, appleLine: set)
        case .none:
            loadFromNetwork(np: np, key: key, appleLine: nil)
        }
    }

    /// 换上一份歌词，并记录它是否带逐字
    func applyLines(_ ls: [LyricLine], word: Bool, source: String) {
        if longMixLyricBlocked() { return }
        if treatPlaceholderAsNoLyrics(ls, source) { return }
        lines = analyzeSections(analyzeKeywordsDual(ls))
        currentIdx = -1
        wordTimingActive = word
        crossCheckPending = false
        rebuildMenuStates()   // 「歌词显示」能不能点，取决于这份有没有译文
        tick()
    }

    /// 扫缓存带超时。系统隐私授权弹窗期间，目录 open 会一直不返回
    /// （2026-11-25 实测卡了 90 秒），放在歌词队列上等于整条取词链死掉。
    /// 扔到全局队列去等，超时就当这轮没有 Apple 歌词，网易云和 lrclib 照常走。
    func scanAppleTimed(_ seconds: Double = 3.0) -> [AppleEntry]? {
        let box = ScanBox<[AppleEntry]>()
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.value = scanAppleIndex()
            sem.signal()
        }
        if sem.wait(timeout: .now() + seconds) == .timedOut {
            return nil
        }
        return box.value
    }

    /// 只在 appleQueue 上调用
    func appleSet(for np: NowPlaying, force: Bool = false) -> AppleLyricSet? {
        let key = np.lookup + "|" + np.artist
        if force { appleMemo.removeValue(forKey: key) }
        if let memo = appleMemo[key] { return memo }
        if appleEntries.isEmpty || Date().timeIntervalSince(appleIndexAt) > 60 {
            if let scanned = scanAppleTimed() {
                appleEntries = scanned
                appleIndexAt = Date()
            } else {
                // 超时就别每首歌都再等一遍，十分钟后再说
                appleIndexAt = Date().addingTimeInterval(600)
            }
        }
        if let set = tryApple(np, key: key) { return set }

        // 不再原地等 Music 写缓存：开播瞬间十有八九还没写完，阻塞在这里
        // 只会让前奏空着。交给 2/5/11/22 秒的补抓兜底。
        return nil
    }

    private func tryApple(_ np: NowPlaying, key: String) -> AppleLyricSet? {
        guard let entry = pickAppleEntry(appleEntries,
                                         title: np.lookup,
                                         artist: np.artist,
                                         duration: np.duration),
              let set = appleLyrics(entry) else { return nil }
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

            /* 强制重扫是为了捡刚落地的新缓存；但如果上次扫描本身就超时了
               （entries 还是空的），每 3 秒再等一遍 3 秒毫无意义。 */
            if !self.appleEntries.isEmpty { self.appleIndexAt = .distantPast }
            self.appleMemo.removeValue(forKey: np.lookup + "|" + np.artist)
            let picked = self.resolveLyrics(np)
            guard picked.isWordTimed else { return }
            DispatchQueue.main.async {
                guard self.lastKey == key, !self.wordTimingActive else { return }
                self.applyResolved(picked, np: np, key: key)
            }
        }
    }

    /// 网易云那份逐字上屏前没被验证过：过几秒拿 Apple / lrclib 的文本当裁判。
    /// 对不上就整份换掉 —— 宁可只有整行时间，也别让人对着另一首歌的词唱。
    func verifyNetease(np: NowPlaying, key: String) {
        guard lastKey == key, crossCheckPending else { return }
        let mine = lines.map { $0.text }          // 主线程取快照，别在队列上碰 lines
        guard mine.count >= 3 else { return }

        lyricQueue.async { [weak self] in
            guard let self = self, self.lastKey == key, self.crossCheckPending else { return }

            // 裁判优先 Apple：本地就有，而且文本比网易云干净（用现成索引，别为这一步再扫一遍）
            if let apple = self.appleSet(for: np), apple.lines.count >= 3 {
                let ov = textOverlap(mine, apple.lines.map { $0.text })
                DispatchQueue.main.async {
                    guard self.lastKey == key else { return }
                    self.crossCheckPending = false
                    guard ov < 0.55 else { return }
                    self.neMemo[np.lookup + "|" + np.artist] = ""
                    self.neTransMemo[np.lookup + "|" + np.artist] = ""
                    self.neKindMemo[np.lookup + "|" + np.artist] = ""
                    self.applyApple(apple)
                }
                return
            }

            guard let raw = lrclibRaw(np), !raw.isEmpty else { return }
            let ref = parseLRC(raw)
            guard ref.count >= 3 else { return }
            let ov = textOverlap(mine, ref.map { $0.text })
            DispatchQueue.main.async {
                guard self.lastKey == key else { return }
                self.crossCheckPending = false
                guard ov < 0.55 else { return }
                self.neMemo[np.lookup + "|" + np.artist] = ""
                self.neTransMemo[np.lookup + "|" + np.artist] = ""
                self.neKindMemo[np.lookup + "|" + np.artist] = ""
                self.cache[key] = raw
                self.applyLines(ref, word: ref.contains { !$0.wt.isEmpty }, source: "lrclib-fix")
            }
        }
    }

    /// 把占位歌词按「没有歌词」处理：清空 lines、置 lyricsMissing，推 title（前端弹 DVD 侧标）。
    /// 返回 true 表示这份歌词是占位、已接管。
    @discardableResult
    func treatPlaceholderAsNoLyrics(_ ls: [LyricLine], _ src: String) -> Bool {
        guard isPlaceholderLyrics(ls) else { return false }
        lines = []
        lyricsMissing = true
        currentIdx = -1
        wordTimingActive = false
        crossCheckPending = false
        rebuildMenuStates()
        tick()
        return true
    }

    func applyApple(_ set: AppleLyricSet) {
        if longMixLyricBlocked() { return }
        if treatPlaceholderAsNoLyrics(set.lines, "apple") { return }
        lines = analyzeSections(analyzeKeywordsDual(set.lines))
        currentIdx = -1
        wordTimingActive = set.wordTimed
        crossCheckPending = false
        rebuildMenuStates()
        tick()
    }

    func loadFromNetwork(np: NowPlaying, key: String, appleLine: AppleLyricSet?) {
        if np.duration >= LONG_MIX_MIN { return }
        if let cached = cache[key] {
            let lrc = parseLRC(cached)
            if !lrc.isEmpty {
                // 抢跑已经把同一份摆上去了，又没拿到更准的行边界，就别重建
                if quickShown, quickKey == key, appleLine == nil {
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
                /* 网易云正处限流冷却中：这轮失败不代表这首歌没歌词。
                   先不判「无歌词」（别让 Edge 有词的视频全弹 DVD），等冷却结束自动重来一次。 */
                if neCoolingDown() {
                    let wait = neCooldownRemaining() + 0.6
                    self.lyricsMissing = false
                    self.push(cur: np.title, next: np.artist, kind: "title", dur: np.duration,
                              noLyrics: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                        guard let self = self, self.lastKey == key, self.lines.isEmpty else { return }
                        // 整专 A 的曲目：nowPlaying 是视频（时长 ≥30 分钟），按当前曲目 np 重试
                        let isAlbumTrack = self.albumActiveForCurrentVideo && self.albumTrackKey == key
                        if isAlbumTrack {
                            self.lastKey = ""
                            self.fetchedKey = ""
                            self.loadLyricsIfNeeded(for: np, albumTrack: true)
                            return
                        }
                        guard let cur = self.nowPlaying, cur.lookup == np.lookup,
                              cur.duration < LONG_MIX_MIN else { return }
                        self.lastKey = ""
                        self.fetchedKey = ""
                        self.loadLyricsIfNeeded(for: cur)
                    }
                    return
                }
                // 网络也没抓到，就别把已经抢跑出来的歌词顶成歌名
                if !self.quickShown {
                    self.lyricsMissing = true
                    self.push(cur: np.title, next: np.artist, kind: "title", dur: np.duration,
                              noLyrics: true)
                }
                return
            }
            self.adopt(lrc: lrc, raw: raw, key: key, appleLine: appleLine, np: np)
        }
    }

    /// 选更细的那一份：有逐字就用逐字，没有就用 Apple 的行边界
    func adopt(lrc: [LyricLine], raw: String?, key: String,
               appleLine: AppleLyricSet?, np: NowPlaying) {
        if isPlaceholderLyrics(lrc) {
            // 占位歌词不算歌词：有 Apple 行级就交回它，否则按无词处理（前端弹 DVD 侧标）
            if let appleLine = appleLine { applyApple(appleLine) }
            else { treatPlaceholderAsNoLyrics(lrc, "adopt") }
            return
        }
        let wordSynced = lrc.contains { !$0.wt.isEmpty }
        if wordSynced || appleLine == nil {
            guard !lrc.isEmpty else {
                if let appleLine = appleLine { applyApple(appleLine) }
                return
            }
            lines = analyzeSections(analyzeKeywordsDual(lrc))
            crossCheckPending = false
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

    /// lrclib 的同步歌词原文（同步 GET，只在歌词队列上调用）
    /// 用来给网易云那份当裁判，也用来在网易云搜错歌时顶上去。
    func lrclibRaw(_ np: NowPlaying, maxDiff: Double = 8) -> String? {
        let url = "https://lrclib.net/api/search?track_name=\(enc(np.lookup))&artist_name=\(enc(np.artist))&album_name=\(enc(np.album))"
        guard let data = neGet(url, timeout: 4, headers: ["User-Agent": browserUA]),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var best: (String, Double)?
        for item in arr {
            guard let synced = item["syncedLyrics"] as? String, !synced.isEmpty else { continue }
            let dur = (item["duration"] as? Double) ?? 0
            let diff = (dur > 0 && np.duration > 0) ? abs(dur - np.duration) : 99
            if diff > maxDiff { continue }
            if best == nil || diff < best!.1 { best = (synced, diff) }
        }
        return best?.0
    }

    func fetchLyrics(_ np: NowPlaying, done: @escaping (String?) -> Void) {
        // 视频源：一条条候选去试，别拿整串标题去撞
        let qs = searchQueries(for: np)
        tryLrclib(qs, at: 0, np: np, done: done)
    }

    /// lrclib 逐个候选试。视频标题的时长是视频长度（带片头片尾），
    /// 比歌曲本身长出一两分钟很常见，门槛得比 Apple Music 那条路宽。
    func tryLrclib(_ qs: [TitleQuery], at i: Int, np: NowPlaying,
                   done: @escaping (String?) -> Void) {
        guard i < qs.count else {
            fetchFromNetEase(np, done: done)
            return
        }
        let q = qs[i]
        var url = "https://lrclib.net/api/search?track_name=\(enc(q.title))"
        if !q.artist.isEmpty { url += "&artist_name=\(enc(q.artist))" }
        if !np.album.isEmpty { url += "&album_name=\(enc(np.album))" }

        let limit = 20.0   // 时长差 > 20 秒一律判无命中
        getJSON(url) { obj in
            var best: (String, Double)? = nil
            if let arr = obj as? [[String: Any]] {
                for item in arr {
                    guard let synced = item["syncedLyrics"] as? String, !synced.isEmpty else { continue }
                    let dur = (item["duration"] as? Double) ?? 0
                    let diff = np.duration > 0 && dur > 0 ? abs(dur - np.duration) : 0
                    if diff > limit { continue }
                    if best == nil || diff < best!.1 { best = (synced, diff) }
                }
            }
            if let best = best {
                done(best.0)
                return
            }
            self.tryLrclib(qs, at: i + 1, np: np, done: done)
        }
    }

    func fetchFromNetEase(_ np: NowPlaying, done: @escaping (String?) -> Void) {
        tryNetEaseLine(searchQueries(for: np), at: 0, np: np, done: done)
    }

    /// 网易云行级兜底，同样按候选逐条试
    func tryNetEaseLine(_ qs: [TitleQuery], at i: Int, np: NowPlaying,
                        done: @escaping (String?) -> Void) {
        guard i < qs.count, !neCoolingDown() else { done(nil); return }
        let q = qs[i]
        // `/api/search/get/web` 被网易云严格限流（405 操作频繁），用 `/api/search/get`
        let searchURL = "https://music.163.com/api/search/get?s=\(enc(q.title + " " + q.artist))&type=1&limit=10&offset=0"
        let headers = ["Referer": "https://music.163.com/", "User-Agent": browserUA]
        getJSON(searchURL, headers: headers) { obj in
            if let dict = obj as? [String: Any], let code = dict["code"] as? Int,
               code == 405 || code == -462 {
                neTripCooldown(60)
                done(nil)
                return
            }
            /* 以前直接取 songs.first —— 搜「同名歌」时第一条十有八九是别人唱的。
               现在跟逐字那条路走同一套门槛：歌手、时长、版本都得对得上。 */
            guard let dict = obj as? [String: Any],
                  let result = dict["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else {
                self.tryNetEaseLine(qs, at: i + 1, np: np, done: done)
                return
            }
            var cands: [NeSong] = []
            for s in songs {
                guard let id = s["id"] as? Int, let name = s["name"] as? String else { continue }
                let artists = ((s["artists"] as? [[String: Any]]) ?? [])
                    .compactMap { $0["name"] as? String }.joined(separator: "/")
                cands.append(NeSong(id: id, title: name, artists: artists,
                                    duration: Double((s["duration"] as? Int) ?? 0) / 1000.0))
            }
            let tol: Double = 20   // 时长差 > 20 秒一律判无命中
            guard let song = nePick(cands, title: q.title, artist: q.artist,
                                    duration: np.duration, tolerance: tol) else {
                self.tryNetEaseLine(qs, at: i + 1, np: np, done: done)
                return
            }
            let sid = song.id
            let lyricURL = "https://music.163.com/api/song/lyric?id=\(sid)&lv=1&kv=1&tv=-1"
            getJSON(lyricURL, headers: headers) { obj2 in
                guard let d = obj2 as? [String: Any],
                      let lrc = d["lrc"] as? [String: Any],
                      let text = lrc["lyric"] as? String, !text.isEmpty else {
                    self.tryNetEaseLine(qs, at: i + 1, np: np, done: done)
                    return
                }
                done(text)
            }
        }
    }

    // MARK: 菜单栏

    /// 菜单栏图标：镂空八角星。
    /// 八角星 = 轴对齐正方形 ∪ 旋转 45° 正方形的并集外轮廓，16 个顶点交替落在两个半径上。
    /// 用 template 交给系统着色，深色菜单栏自动显示为白色，浅色为黑色。
    func statusIcon(pt: CGFloat = 20, radius: CGFloat = 7.65, lineWidth: CGFloat = 2.1) -> NSImage {
        let img = NSImage(size: NSSize(width: pt, height: pt))
        let k = CGFloat(1.0823922 / 1.4142136)   // 奇数顶点半径 = 偶数顶点半径 × k
        for scale in 1...3 {
            let px = Int(pt) * scale
            guard let ctx = CGContext(
                data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.scaleBy(x: CGFloat(px) / pt, y: CGFloat(px) / pt)
            let path = CGMutablePath()
            for i in 0..<16 {
                let ang = CGFloat(i) * .pi / 8
                let r = i % 2 == 0 ? radius : radius * k
                let p = CGPoint(x: pt / 2 + r * cos(ang), y: pt / 2 + r * sin(ang))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.setLineWidth(lineWidth)
            ctx.setLineJoin(.miter)
            ctx.setMiterLimit(4)
            ctx.addPath(path)
            ctx.strokePath()
            if let cg = ctx.makeImage() {
                let rep = NSBitmapImageRep(cgImage: cg)
                rep.size = NSSize(width: pt, height: pt)
                img.addRepresentation(rep)
            }
        }
        img.isTemplate = true
        return img
    }

    /// 菜单顶部那行文字：前缀固定，副标题留空就只显示 LyricPress
    func menuTitle() -> String {
        let t = tagline.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "LyricPress" : "LyricPress · \(t)"
    }

    @objc func editTagline() {
        /* 菜单项点下去时菜单正在收起，同一拍弹窗会被菜单的 tracking 吃掉，
           挪到下一个 runloop 拍子里再弹。 */
        DispatchQueue.main.async { [weak self] in self?.presentTaglineEditor() }
    }

    func presentTaglineEditor() {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "菜单标题"
        alert.informativeText = "「LyricPress ·」后面那句话。留空就只显示 LyricPress。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = tagline
        field.placeholderString = "竖排歌词"
        field.font = NSFont.systemFont(ofSize: 13)
        field.usesSingleLineMode = true
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        // runModal 会自己跑 runloop，这一拍在窗口就位后执行，文本框直接可输入
        DispatchQueue.main.async { field.selectText(nil) }

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        tagline = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(tagline, forKey: "tagline")
        let title = menuTitle()
        statusItem.menu?.item(at: 0)?.title = title
        statusItem.button?.toolTip = title
    }

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = statusIcon()
            button.imagePosition = .imageOnly
            button.title = ""
            button.toolTip = menuTitle()
        }
        let menu = NSMenu()
        /* 第一项是可点的：点它改写后面那半句，前面 LyricPress 固定。
           原来这一项是纯标题（action 为 nil），灰色不可点。 */
        let headItem = NSMenuItem(title: menuTitle(), action: #selector(editTagline), keyEquivalent: "")
        headItem.target = self
        headItem.toolTip = "点一下可改写「·」后面那句话"
        menu.addItem(headItem)
        menu.addItem(.separator())

        /* 排版方式排在最前：换歌换心情最常动的就是它，不该藏在第三层。 */
        let layItem = NSMenuItem(title: "排版方式", action: nil, keyEquivalent: "")
        let layMenu = NSMenu()
        for (idx, pair) in [("逐字点亮", "scan"), ("逐词浮现", "reveal"), ("预告信", "card"), ("点阵屏", "dot"), ("聚集", "assemble")].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(setLayoutMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = idx
            item.state = (layoutMode == pair.1) ? .on : .off
            layMenu.addItem(item)
        }
        layItem.submenu = layMenu
        menu.addItem(layItem)

        /* 双排（把下一句也摆出来）只有「逐字点亮」用得上：它本来就是三列轮转。
           另外三种排版各自只有一列，这一项在它们下面不出现，也不生效。
           常驻菜单对象、只切换 isHidden —— 状态栏菜单是一次性搭好的，
           为此重建整个菜单不划算，而且会丢掉菜单项上的自定义色块小图。 */
        let colsItem = NSMenuItem(title: "双排显示", action: #selector(toggleColumns(_:)), keyEquivalent: "")
        colsItem.target = self
        colsItem.state = showNext ? .on : .off
        colsItem.isHidden = (layoutMode != "scan")
        menu.addItem(colsItem)

        /* 屏宽：点阵屏那块黑底占窗口宽度的比例。同样是 dot 专属，
           换到别的排版就藏起来 —— 那几种没有「屏」这个物件，留着这一项无处可指。
           给几档常用的，再留一个自定义入口，省得每次为几个像素改代码。 */
        let dwItem = NSMenuItem(title: "屏宽", action: nil, keyEquivalent: "")
        dwItem.toolTip = "点阵屏黑色底板的宽度，占窗口宽度的比例"
        let dwMenu = NSMenu()
        for pct in [62, 70, 78, 86, 94] {
            let item = NSMenuItem(title: "\(pct)%", action: #selector(setDotWidth(_:)), keyEquivalent: "")
            item.target = self
            item.tag = pct
            item.state = (dotWidthPct == pct) ? .on : .off
            dwMenu.addItem(item)
        }
        dwMenu.addItem(.separator())
        let dwCustom = NSMenuItem(title: "自定义…", action: #selector(customDotWidth(_:)), keyEquivalent: "")
        dwCustom.target = self
        dwMenu.addItem(dwCustom)
        dotWidthCustomItem = dwCustom
        dwItem.submenu = dwMenu
        dwItem.isHidden = (layoutMode != "dot")
        dotWidthItem = dwItem
        menu.addItem(dwItem)

        /* 点阵字号：只给 12 的倍数。字号除以 12 就是一颗点的边长（2/3/4 像素），
           除不尽的字号会把点做成亚像素，扫描线跟字永远差半格 —— 所以这里不给自由值。
           它在时「外观→字号」藏起来：一块小屏上放两个字号只会互相打架。 */
        let dfItem = NSMenuItem(title: "点阵字号", action: nil, keyEquivalent: "")
        dfItem.toolTip = "点阵屏的字号，只给 12 的倍数：一个点正好 2/3/4 像素"
        let dfMenu = NSMenu()
        for size in [24.0, 36.0, 48.0] {
            let item = NSMenuItem(title: "\(Int(size)) pt（点 \(Int(size) / 12) px）", action: #selector(setDotFont(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(size)
            item.state = (Int(dotFont) == Int(size)) ? .on : .off
            dfMenu.addItem(item)
        }
        dfItem.submenu = dfMenu
        dfItem.isHidden = (layoutMode != "dot")
        dotSizeItem = dfItem
        menu.addItem(dfItem)

        /* 外观：字号、配色、字晕。
           这几档都是「看着像什么」，收进一层，根菜单就只剩几件事。 */
        let lookItem = NSMenuItem(title: "外观", action: nil, keyEquivalent: "")
        let lookMenu = NSMenu()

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
        /* 点阵屏下让位：那一套排版认 12 的倍数，用「点阵字号」那一项 */
        sizeItem.isHidden = (layoutMode == "dot")
        fontSizeItem = sizeItem
        lookMenu.addItem(sizeItem)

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

        // 主题色：从当前播放封面实时取主色，随歌切而变。和自定义并列，不碰那两套独立色。
        let artItem = NSMenuItem(title: "主题色", action: #selector(setArtworkTheme(_:)), keyEquivalent: "")
        artItem.target = self
        artItem.tag = 4
        artItem.state = (themeName == "artwork") ? .on : .off
        artItem.image = artworkHex.isEmpty ? swatchImage("#888888") : swatchImage(artworkHex)
        tcMenu.addItem(artItem)
        artworkThemeItem = artItem

        lookMenu.addItem(tcItem)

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
        lookMenu.addItem(haloItem)

        lookItem.submenu = lookMenu
        menu.addItem(lookItem)

        /* 播放源。三项：
             Apple Music —— 只问它一家，位置最准，但换别的播放器听歌时窗口就不动了
             跟随系统   —— 问系统那层「正在播放」，理论上网易云、QQ 音乐、Spotify 都通吃
             网易云     —— 只认网易云，读它自己的播放记录（位置靠起播时刻推，见 sampleNetease）
           默认 Apple Music：跟随系统那条路在 macOS 27 上读不到任何东西，
           留在这里是给系统接口恢复后用的，选它也不会崩 —— 读不到就自动回落 Apple Music。 */
        let srcItem = NSMenuItem(title: "播放源", action: nil, keyEquivalent: "")
        let srcMenu = NSMenu()
        for (idx, pair) in [("Apple Music", "apple"), ("跟随系统", "system"), ("网易云音乐", "netease")].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(setMusicSource(_:)), keyEquivalent: "")
            item.target = self
            item.tag = idx
            item.state = (musicSource == pair.1) ? .on : .off
            srcMenu.addItem(item)
        }
        srcItem.submenu = srcMenu
        menu.addItem(srcItem)

        /* 歌词显示：原文 / 译文。
           译文只有一个来源 —— 网易云的 tlyric，所以 Apple Music 那些歌、
           以及中文歌，这一项都是灰的（中文歌在贴译文那一步就被判掉了）。 */
        let varItem = NSMenuItem(title: "歌词显示", action: nil, keyEquivalent: "")
        let varMenu = NSMenu()
        for (idx, pair) in [("原文", "orig"), ("译文", "trans")].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(setLyricVariant(_:)), keyEquivalent: "")
            item.target = self
            item.tag = idx
            item.state = (lyricVariant == pair.1) ? .on : .off
            varMenu.addItem(item)
        }
        varItem.submenu = varMenu
        menu.addItem(varItem)
        variantItem = varItem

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

        /* 手动对条：歌词与声音对不上时，手动加一个固定时间偏移。
           正值让歌词提前（时间戳往前挪），负值让歌词滞后。全局生效、换歌保留。 */
        let syncItem = NSMenuItem(title: "手动对条", action: #selector(customLyricOffset(_:)), keyEquivalent: "")
        syncItem.target = self
        syncItem.toolTip = "歌词与声音对不上时手动调整同步（秒，正值提前 / 负值滞后）"
        menu.addItem(syncItem)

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

    /// 点阵屏字号：12 的倍数才留得住像素网格，传进来的值先吸附到最近的 12 的倍数
    @objc func setDotFont(_ sender: NSMenuItem) {
        dotFont = max(12, (Double(sender.tag) / 12).rounded() * 12)
        UserDefaults.standard.set(dotFont, forKey: "dotFont")
        rebuildMenuStates()
        applyStyle()
    }

    @objc func setTheme(_ sender: NSMenuItem) {        themeName = ["ink", "paper", "jade"][sender.tag]
        UserDefaults.standard.set(themeName, forKey: "theme")
        dismissColorPanel()
        rebuildMenuStates()
        applyStyle()
    }

    /// 点「主题色」：切到封面取色这套。封面还没算出来时先用当前缓存的
    /// artworkHex（一般是上一次取到的），真没有就先落回墨色，等封面一到再顶上来。
    @objc func setArtworkTheme(_ sender: NSMenuItem) {
        themeName = "artwork"
        UserDefaults.standard.set(themeName, forKey: "theme")
        dismissColorPanel()
        rebuildMenuStates()
        applyStyle()
        pushArtworkColor()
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
        // 整专模板只在聚集排版；切走就清掉整专状态，回到普通取词流程
        if layoutMode != "assemble" {
            album = nil
            albumMode = ""
            albumProbeKey = ""
            albumFailedKey = ""
            albumTrackKey = ""
            albumLatestInfo = nil
            lastKey = ""
            if let np = nowPlaying { loadLyricsIfNeeded(for: np) }
        } else if let np = nowPlaying, np.duration >= ALBUM_MIN {
            // 刚从别的排版切回聚集：长视频没试过整专的话，现在起一次探测
            let k = np.lookup + "|" + np.artist
            if album == nil, albumProbeKey != k, albumFailedKey != k {
                lastKey = ""
                loadLyricsIfNeeded(for: np)
            }
        }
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
            "真实音频频谱要读正在播放的声音。这个权限在 LyricPress 里只用来算一个响度值、" +
            "画桌面上那列棍：不录音、不保存、不外传。读不到的时候，频谱会自动退回" +
            "生成的那套拍子，不会空着。\n\n" +
            "做法：在「系统设置 › 隐私与安全性 › 屏幕与系统音频录制」里勾上LyricPress，" +
            "然后退出并重新打开LyricPress。"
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

    /// 屏宽改完一路走到这里：存值、勾选、重排一次版式
    func applyDotWidth(_ pct: Int) {
        dotWidthPct = pct
        UserDefaults.standard.set(dotWidthPct, forKey: "dotWidth")
        rebuildMenuStates()
        applyStyle()
    }

    @objc func setDotWidth(_ sender: NSMenuItem) {
        applyDotWidth(sender.tag)
    }

    @objc func customDotWidth(_ sender: NSMenuItem) {
        /* 菜单项点下去时菜单正在收起，同一拍弹窗会被 tracking 吃掉，
           和改标题那句一样，挪到下一个 runloop 拍子。 */
        DispatchQueue.main.async { [weak self] in self?.presentDotWidthEditor() }
    }

    func presentDotWidthEditor() {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "屏宽"
        alert.informativeText = "点阵屏黑色底板的宽度，占窗口宽度的百分比（不设上下限）。"
        alert.addButton(withTitle: "应用")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 96, height: 24))
        field.stringValue = "\(dotWidthPct)"
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.usesSingleLineMode = true
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        DispatchQueue.main.async { field.selectText(nil) }

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let raw = field.stringValue.trimmingCharacters(in: .whitespaces)
        applyDotWidth(Int(raw) ?? dotWidthPct)
    }

    @objc func customLyricOffset(_ sender: NSMenuItem) {
        /* 同甩镜距离：菜单收起同拍弹窗会被 tracking 吃掉，挪到下一拍。 */
        DispatchQueue.main.async { [weak self] in self?.presentLyricOffsetEditor() }
    }

    func presentLyricOffsetEditor() {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "手动对条"
        alert.informativeText = "歌词与声音对不上的偏移量（秒，步长 0.05）。\n正值 = 歌词提前，负值 = 歌词滞后，0 = 归零。"
        alert.addButton(withTitle: "应用")
        alert.addButton(withTitle: "取消")

        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 28))
        let label = NSTextField(labelWithString: "偏移(秒)")
        label.frame = NSRect(x: 0, y: 4, width: 64, height: 20)
        let field = NSTextField(frame: NSRect(x: 68, y: 2, width: 192, height: 24))
        field.stringValue = String(format: "%.2f", lyricOffset)
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.usesSingleLineMode = true
        box.addSubview(label)
        box.addSubview(field)
        alert.accessoryView = box
        alert.window.initialFirstResponder = field
        DispatchQueue.main.async { field.selectText(nil) }

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let rv = field.stringValue.trimmingCharacters(in: .whitespaces)
        if let v = Double(rv) {
            applyLyricOffset((v * 20).rounded() / 20)   // 落到 0.05 一档
        }
    }

    func applyLyricOffset(_ v: Double) {
        lyricOffset = v
        UserDefaults.standard.set(lyricOffset, forKey: "lyricOffset")
    }

    @objc func refetch() {
        guard let np = nowPlaying else { return }
        cache.removeValue(forKey: lastKey)
        UserDefaults.standard.set(cache, forKey: "lrcCache")
        /* 内存里的三份备忘也得清，否则「重新搜索」只是把同一批错结果再摆一遍 */
        neMemo.removeAll()
        neTransMemo.removeAll()
        neKindMemo.removeAll()
        appleMemo.removeAll()
        appleIndexAt = .distantPast
        lastKey = ""
        fetchedKey = ""
        if albumActiveForCurrentVideo {
            // 整专 A：重新取当前曲目的词（曲目不变则强制清掉重来）
            albumTrackKey = ""
            tick()
            return
        }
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
        mrBridge.stop()
        NSApp.terminate(nil)
    }

    @objc func setMusicSource(_ sender: NSMenuItem) {
        guard sender.tag < musicSources.count else { return }
        musicSource = musicSources[sender.tag]
        UserDefaults.standard.set(musicSource, forKey: "musicSource")
        /* 离开系统源就把 perl 桥收掉：一个常驻子进程，不用的时候没必要留着。
           回来时 sampleSystem 会自己重新拉起。 */
        if musicSource != "system" {
            mrBridge.stop()
            systemBridgeStarted = false
            systemQuietSince = nil
        }
        /* 换了源，上一首的位置和歌词都不再作数：
           失败计数、安静期、「上一次还没回来」的标记一起清掉，下一拍从头对齐。
           画面也一并清空 —— 三条源对「当前歌」的认知本来就可能不一样，
           留着上一首的词等新源回话，只会让人以为放错歌了。 */
        systemFailStreak = 0
        systemDownUntil = .distantPast
        sysFallback = .off
        sysFallbackProbing = false
        sysFallbackAnnounced = false
        sysFallbackLastAt = .distantPast
        sysFallbackToken &+= 1
        sampleBusyAt = nil
        appleBusyAt = nil
        neBusyAt = nil
        neSongID = ""
        neStartedAt = -1
        neOffset = 0
        nePausedAt = nil
        nePlaying = false
        emptyStreak = 0
        fetchedKey = ""
        clearNowPlaying()
        rebuildMenuStates()
        sample()
    }

    /// 原文 / 译文。两份都在内存里，切了立刻生效，不重新联网。
    /// 把 currentIdx 打到 -1 是为了让 tick 认为「换了一句」，强制重推一次 ——
    /// 否则要等下一句才会换过来。
    @objc func setLyricVariant(_ sender: NSMenuItem) {
        guard sender.tag < lyricVariants.count else { return }
        lyricVariant = lyricVariants[sender.tag]
        UserDefaults.standard.set(lyricVariant, forKey: "lyricVariant")
        currentIdx = -1
        rebuildMenuStates()
        tick()
    }

    func rebuildMenuStates() {
        guard let menu = statusItem.menu else { return }
        customThemeItem?.image = swatchImage(customHex)
        /* 菜单从「全平铺」变成「排版 + 外观（字号/配色/字晕）」以后，
           勾选状态不能再靠「父项标题」在根层匹配 —— 那四档现在埋在第二层。
           改成按 action 认人：一个动作唯一对应一组勾选项，层级怎么挪都不会漏。 */
        let themeNames = ["ink", "paper", "jade", "custom"]
        func refresh(_ m: NSMenu) {
            for item in m.items {
                if item.isSeparatorItem { continue }
                let act = item.action
                if act == #selector(toggleColumns(_:)) {
                    item.state = showNext ? .on : .off
                    /* 只对「逐字点亮」露面。切成别的排版时它藏起来：
                       那几种本来就只有一列，留着这一项会让人以为是缺陷。 */
                    item.isHidden = (layoutMode != "scan")
                } else if act == #selector(setDotWidth(_:)) {
                    item.state = (item.tag == dotWidthPct) ? .on : .off
                } else if act == #selector(setSize(_:)) {
                    item.state = (item.tag == Int(fontSize)) ? .on : .off
                } else if act == #selector(setDotFont(_:)) {
                    item.state = (item.tag == Int(dotFont)) ? .on : .off
                } else if act == #selector(setTheme(_:)) {
                    item.state = (item.tag < themeNames.count && themeNames[item.tag] == themeName) ? .on : .off
                } else if act == #selector(setArtworkTheme(_:)) {
                    item.state = (themeName == "artwork") ? .on : .off
                    item.image = artworkHex.isEmpty ? swatchImage("#888888") : swatchImage(artworkHex)
                } else if act == #selector(setHalo(_:)) {
                    item.state = (item.tag < hNames.count && hNames[item.tag] == halo) ? .on : .off
                } else if act == #selector(setLayoutMode(_:)) {
                    item.state = (item.tag < lNames.count && lNames[item.tag] == layoutMode) ? .on : .off
                } else if act == #selector(setMusicSource(_:)) {
                    item.state = (item.tag < musicSources.count && musicSources[item.tag] == musicSource) ? .on : .off
                } else if act == #selector(setLyricVariant(_:)) {
                    item.state = (item.tag < lyricVariants.count && lyricVariants[item.tag] == lyricVariant) ? .on : .off
                } else if act == #selector(setSpectrumMode(_:)) {
                    item.state = (item.tag < sNames.count && sNames[item.tag] == spectrumMode) ? .on : .off
                } else if act == #selector(setAnchorH(_:)) {
                    item.state = (item.tag < hNames.count && hNames[item.tag] == anchorH) ? .on : .off
                } else if act == #selector(setAnchorV(_:)) {
                    item.state = (item.tag < vNames.count && vNames[item.tag] == anchorV) ? .on : .off
                }
                if let sub = item.submenu { refresh(sub) }
            }
        }
        /* 屏宽整项跟着排版走：它没有 action（只是个子菜单的壳），
           没法在遍历里按 action 认，只能拿引用单独改。 */
        dotWidthItem?.isHidden = (layoutMode != "dot")
        /* 「歌词显示」只在这份歌词确实带译文时可点：
           中文歌、Apple Music 的歌都没有译文，点了也只会原地不动，
           灰着比让人以为坏了要好。 */
        variantItem?.isEnabled = lines.contains { !$0.trans.isEmpty }
        /* 点阵字号同理，同时把「外观→字号」换下去：一块小屏不该有两个字号 */
        dotSizeItem?.isHidden = (layoutMode != "dot")
        fontSizeItem?.isHidden = (layoutMode == "dot")
        /* 自己填的百分比不落在预设里时，菜单上没有任何一项打勾，
           把当前值挂到「自定义…」后面，省得看不出此刻是多少。 */
        let presets = [62, 70, 78, 86, 94]
        dotWidthCustomItem?.title = presets.contains(dotWidthPct) ? "自定义…" : "自定义…（\(dotWidthPct)%）"
        refresh(menu)
    }

    // MARK: HTML

    /* 页面本体搬到了 src/verse.html（打包时放进 Resources）。
       抽出来是为了 Windows 版能读同一份 —— 一份真相，改字体池、改排版只改一处，
       两个平台不会各长各的。读不到就退一张空页，总比白屏强。 */
    lazy var html: String = {
        guard let path = Bundle.main.path(forResource: "verse", ofType: "html"),
              let s = try? String(contentsOfFile: path, encoding: .utf8) else {
            return "<!doctype html><html><head><meta charset=\"utf-8\"></head>"
                 + "<body style=\"background:transparent\"></body></html>"
        }
        return s
    }()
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

/// 封面取色结果：主题色（primary）+ 对撞色（secondary，可为 nil）。
struct ArtworkColors {
    let primary: String
    let secondary: String?
}

/// 从封面 base64 里提取「最显眼」的主色 + 第二主色（对撞色）。
/// 做法：解出图片 → 缩到 32×32 → 逐像素按色相分桶（Hue 24 档），
/// 过灰 / 过白的像素（饱和度或亮度不够）直接弃掉，避免封面大块黑底 / 白底把色带脏。
/// 主色：每个色相桶累加「占比权重 × 离中心越近越重」，取加权和最大的那桶平均色。
/// 对撞色：排除主色 ±3 桶（±45°）的邻近色相后，剩余桶里加权和最大的一簇（中心 ±1 桶）
/// 的加权平均色；权重不到主簇 12% 视为单色封面（secondary=nil），太暗则保色相提亮。
func artworkColors(fromBase64 b64: String) -> ArtworkColors? {
    guard !b64.isEmpty,
          let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
          let img = CGImageSourceCreateWithData(data as CFData, nil),
          let cg = CGImageSourceCreateImageAtIndex(img, 0, nil) else {
        return nil
    }

    // 缩到 32×32，够抓主色又便宜
    let side = 32
    let ctx = CGContext(data: nil, width: side, height: side,
                        bitsPerComponent: 8, bytesPerRow: side * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
    guard let buf = ctx.data else { return nil }
    let px = buf.bindMemory(to: UInt8.self, capacity: side * side * 4)

    let HBUCKETS = 24
    var hueSum: [Double] = [Double](repeating: 0, count: HBUCKETS)
    var hueCnt: [Double] = [Double](repeating: 0, count: HBUCKETS)
    var hueR: [Double] = [Double](repeating: 0, count: HBUCKETS)
    var hueG: [Double] = [Double](repeating: 0, count: HBUCKETS)
    var hueB: [Double] = [Double](repeating: 0, count: HBUCKETS)

    let cx = Double(side - 1) / 2, cy = Double(side - 1) / 2
    for y in 0..<side {
        for x in 0..<side {
            let i = (y * side + x) * 4
            let r = Double(px[i]) / 255, g = Double(px[i+1]) / 255, b = Double(px[i+2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b)
            let lum = (mx + mn) / 2
            let sat = mx == mn ? 0 : (mx - mn) / (1 - abs(2 * lum - 1))
            // 弃掉近白（亮且低饱和）和近黑（太暗看不出色）的像素
            if lum > 0.92 || lum < 0.10 || sat < 0.15 { continue }

            // 色相 0~1
            var hue = 0.0
            let d = mx - mn
            if d > 0 {
                if mx == r { hue = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
                else if mx == g { hue = (b - r) / d + 2 }
                else { hue = (r - g) / d + 4 }
                hue /= 6
                if hue < 0 { hue += 1 }
            }
            let bucket = min(HBUCKETS - 1, Int(hue * Double(HBUCKETS)))

            // 离中心越近权重越高（0.5 ~ 1.0），占比接近时中心那簇胜出
            let dx = (Double(x) - cx) / cx, dy = (Double(y) - cy) / cy
            let dist = sqrt(dx*dx + dy*dy)
            let w = sat * (1.0 - 0.5 * dist)

            hueSum[bucket] += w
            hueCnt[bucket] += 1
            hueR[bucket] += r * w
            hueG[bucket] += g * w
            hueB[bucket] += b * w
        }
    }

    var best = -1, bestW = -1.0
    for k in 0..<HBUCKETS {
        if hueCnt[k] > 0 && hueSum[k] > bestW { bestW = hueSum[k]; best = k }
    }
    guard best >= 0, hueCnt[best] > 0, hueSum[best] > 0 else { return nil }

    let rr = hueR[best] / hueSum[best]
    let gg = hueG[best] / hueSum[best]
    let bb = hueB[best] / hueSum[best]
    func toHex(_ v: Double) -> String {
        String(format: "%02X", Int(round(min(1, max(0, v)) * 255)))
    }
    func hex(_ c: (Double, Double, Double)) -> String {
        "#" + toHex(c.0) + toHex(c.1) + toHex(c.2)
    }
    let primary = (rr, gg, bb)

    // —— 第二主色（对撞色）——
    // 与主色桶环形距离 ≤3 桶（45°）的视为同一色相，直接排除，避免把主色的邻桶当第二色；
    // 剩余的桶里取权重最大的桶当簇心，再把它左右各 1 桶并进来一起平均（同一色容易裂在相邻桶）。
    func hDist(_ a: Int, _ b: Int) -> Int { let d = abs(a - b); return min(d, HBUCKETS - d) }
    var c2 = -1, c2w = -1.0
    for k in 0..<HBUCKETS where hueCnt[k] > 0 && hDist(k, best) > 3 {
        if hueSum[k] > c2w { c2w = hueSum[k]; c2 = k }
    }
    var altRGB: (Double, Double, Double)? = nil
    if c2 >= 0 {
        var w = 0.0, r = 0.0, g = 0.0, b = 0.0
        for off in -1...1 {
            let k = (c2 + off + HBUCKETS) % HBUCKETS
            if hueCnt[k] == 0 || hDist(k, best) <= 3 { continue }
            w += hueSum[k]; r += hueR[k]; g += hueG[k]; b += hueB[k]
        }
        // 门槛：第二簇权重不到主簇 12% → 当作单色封面，不硬凑
        if w > 0 && w >= hueSum[best] * 0.12 {
            var c = (r / w, g / w, b / w)
            // 对撞色太暗在深底上看不见：保色相、往白混一点，把亮度抬到 0.30 以上
            let lum = 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2
            if lum < 0.30 {
                let k = min(1.0, (0.30 - lum) / max(0.001, 1.0 - lum))
                c = (c.0 + (1 - c.0) * k, c.1 + (1 - c.1) * k, c.2 + (1 - c.2) * k)
            }
            altRGB = c
        }
    }
    return ArtworkColors(primary: hex(primary), secondary: altRGB.map { hex($0) })
}

// MARK: - 入口

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
