# LyricPress · 聚集排版「伪随机模板系统」设计文档

> 长期项目。目标：通过「多套模板 + 编排规则」给聚集（assemble）排版带来受控的
> 多样性 —— 每句歌词在字体/颜色/排列/动效上有微差，但整体审美底盘统一，不散架。
> 本文档是地基，后续所有模板和编排的改动都以这里为基准对照，不再从零聊起。

---

## 一、核心概念：伪随机 ≠ 真随机

「伪随机」的本质是**受控的多样性**，不是骰子。它 = **模板库** × **编排规则**。

- **模板库**：一批可复用的「动作/视觉」单元，每个单元是一套完整的表现。
- **编排规则**：决定「什么时候用哪套」。这是「伪」字的精髓 —— 有一套逻辑的排列，
  而不是无脑随机。规则可以让「同一句永远同一套」（可回退、确定性），
  也可以「相邻两句不撞、按段落限池」等。

两层分开设计，各自独立演进。

---

## 二、一个模板 = 多个维度，目前只落到「动作」

模板是一个多维组合，但当前阶段只做「动作」这一个维度，其余维度后续补：

```
模板 = {
  动作  ← 进行中：词从哪来、怎么动、落位带什么手势
  视觉  ← 挂起中：字体 / 字号 / 字距 / 字晕 / 颜色策略（全白 vs 关键词染色）/ 空心字
}
```

> 「视觉」维度的具体条目（字体、字号、颜色、排列）来自早前讨论，已挂起，未实现。

### 已完成的动作模板

| 名称 | 段落方向 | 状态 |
|------|---------|------|
| 基础（base） | verse 右→左 · chorus 左→右 · intro 下→上 · outro 收拢淡出 | ✅ 已落地（`asmDir` + `asmPaint`） |

> 这是第 1 套，也是「动作类」里最朴素的一个，命名「基础」。后续模板按各自
> 动作特征命名（如下落、缩放、弹跳等）。

---

## 二·五、模板命名约定（已确认）

格式：**`<维度>/<核心名> · <段落>`**，三个部分各司其职：

- **维度前缀**：`action`（动作，词怎么动）/ `visual`（视觉，字怎么呈现）/
  `motion`（编排，怎么轮换）。当前只做 `action`。
- **核心名**：kebab-case 英文，直白描述动效（`hollow-fill`、`slide-in`、
  `drop-in`、`zoom-focus`）。
- **段落后缀**：`intro` / `verse` / `chorus` / `outro` / `any`（通用，不分段）。
  一个模板适合挂进哪个段落，就在名字末尾标注；将来按后缀即可被对应段落调用。

> 例：`action/hollow-fill · verse` = 动作维度 · 空心灌入 · 适合正歌。
> 段落归属同时由「模板池」承载（见第三节），名字里的后缀是「适合挂哪个池」的
> 显式标注，两者一致。

### 已完成的动作模板

| 名称 | 段落方向 | 状态 |
|------|---------|------|
| `action/base · any`（基础） | verse 右→左 · chorus 左→右 · intro 下→上 · outro 收拢淡出 | ✅ 已落地（`asmDir` + `asmPaint`） |
| `action/hollow-fill · verse`（空心灌入） | 词不飞，空心静置列位，唱到逐字灌实（汉字上→下、英/符左→右） | ✅ 已入池（`verse` 池），调试锁定已解除（`asmDebugLock=null`） |
| `action/kw-backdrop · chorus`（关键词亮相） | 复用关键词系统挑词，抽成放大加粗的关键色背景常驻本句后方；正文仍按 base 从上到下平飞入场 | 🚧 开发中，调试锁定中（`asmDebugLock='kwback'`） |
| `action/keyword-wallpaper · verse/chorus`（关键词壁纸 kwwall） | 流式竖排整句，句尾整句推镜放大（纵向狠拉）→ 主题色方块 → 按字/字母开洞露字；播放进度逐词左右倾斜 | ⏸️ 暂时移出随机池（`verse`/`chorus` 池均不含 `kwwall`，代码保留；调试可临时锁定 `asmDebugLock='kwwall'`） |

> 「基础」是通用模板（`· any`）；「空心灌入」适合正歌（`· verse`），
> 将来正歌部分按 `verse` 后缀即可调用它。

### 关键词染色（空心灌入模板的「视觉」子特性）

空心灌入模板里，每句歌词挑 **1 个实义词**染成封面主题色 `--awc1`，其余字保持白色。
这是「整句白 + 一个关键词特化」的强调手法，**三语通用**（中文 / 英文 / 日语）：

- **分词策略（`tokenizeForKeyword`）**：
  - 中文：连续非停用汉字聚词；单字停用表 `kwStopChars` 断开并跳过。
  - 英文：字母/数字连片成词；停用词表 `kwStopWordsEN` 排除虚词。
  - 日语：汉字聚词（可吞 1 个假名词尾，如「愛してる」→「愛」）；片假名连片成候选
    （外来语/拟声是实义词，如 ラブ/キス）；平假名一律跳过（助词太密，宁漏不错）。
- **权重打分（`analyzeKeywords`）**：`0.4·位置分 + 0.3·词长分 + 0.3·频率分`。
  英文单独按词长给分（1~2 字母≈虚词低分，≥4 字母实义高分）；中文/片假名按
  「≥3 字 1.0 / 2 字 0.8 / 1 字 0.3」。
- **三套停用表**：`kwStopChars`（中文单字）+ `kwStopWords`（中文多字）+
  `kwStopWordsEN`（英文虚词，小写匹配）+ `kwStopWordsJA`（日语假名助词，兜底）。
- **长度上限（2026-12 定，后续模板复用）**：关键词最多 **5 个中文字**（英文等价
  10 字母）。两层控制：① 分词阶段中文连续汉字聚合上限 5 字，超长自动切成多个候选；
  ② 选词阶段中/日文 >5 字、英文 >10 字母的候选直接跳过。避免「整句都被染成关键词」。
- **目标**：虚词永不染色、实义词尽量挑中；启发式分词，宁可漏不可错。

---

## 三、编排规则：按段落限池（已确认）

**模板池按段落区分**：`intro / verse / chorus / outro` 各自拥有一个模板池，
该段落的每一句从自己的池子里抽取。

```
intro   → [ 基础(下方升起), … ]
verse   → [ 基础(右入), … ]
chorus  → [ 基础(左入), … ]
outro   → [ 收拢淡出, … ]
```

- 当前每个池子里只有 **1 个模板**（就是「基础」，方向随段落变），
  所以暂时看不出「随机」—— 等第二个模板落地，池子才开始有得选。
- **副歌更张扬、主歌更克制**：池子的设计原则。副歌池放动效强的模板，
  主歌池放收着的。

### 尚未决定的（后续再定）

- **模板选择由谁决定**：句级种子预生成（Swift 侧按句哈希/种子） / 运行时随机 /
  人工标注 —— 暂未定，等下一个模板做好时由用户拍板。
- **约束/叠加规则**：相邻句是否不撞模板、一句内是否可叠多个模板 —— 暂未定。

### 新模板开发流程（长期约定，已确认）

1. **做新模板时锁定它**：先让该模板一直显示、不参与随机池，方便单独调。
2. **调到满意后入池**：再把它放进对应段落的模板池，与已有模板一起随机轮换。

> 也就是说，随机池只在「模板已经打磨好」之后才加入；开发期永远是「单模板锁定」状态。

---

## 四、舞台结构（聚集排版的空间布局）

聚集排版有一个「正文列 + 左侧预留区」的舞台结构，是后续所有模板的**画布**：

- **正文竖排列**：贴窗口右缘，唱词主体，落位在此。
- **左侧透明预留区**：窗口在聚集时额外向左加宽 `fontSize * 1.6`（约 35px）的透明区。
  因为窗口是点击穿透、透明的（NSPanel，`ignoresMouseEvents`），这块空间「白给、不碍事」。

> 这块预留区现在是「括号内副词旁注」的家（竖排小字贴正文列左缘）。
> **未来模板的发挥空间就在这**：旁注的横/竖排、关键词强调词的抽取放大、
> 副歌/情绪标记、空心字进度、频谱背景光……都可以往这块空地上摆。
> 设计模板时，把「正文列 + 左侧预留区」当成一个整体舞台，而不是只有一条字列。

## 五、实现落点（当前代码结构）

- 前端：`src/verse.html`，聚集相关代码集中在 `asm*` 函数族：
  - `asmDir()`       —— 段落 → 入场方向（动作模板的第 1 套「基础」就在这里）
  - `asmBuild()`     —— 建词/旁注、算起点与目标位
  - `asmEase()`      —— 落位缓动（已改单调 easeOut，无回弹）
  - `asmPaint()`     —— 每帧绘制
  - `asmSection()`   —— 当前播放位置 → 段落
- Swift 侧：`src/main.swift` 负责推送歌词状态（含 `section` 字段，由 `analyzeSections`
  离线判定 intro/verse/chorus/outro）；`windowWidth()` 在 `layoutMode == "assemble"`
  时给窗口左侧加预留区。

### 未来接入点（预留，不现在做）

1. **动作模板扩展**：在 `asmDir`/`asmBuild` 处按「当前段落的池子」分发到不同动作函数。
2. **视觉模板扩展**：新增一套独立的样式/类，与动作模板正交叠加。
3. **编排选择**：在 Swift 侧（若走句级种子）或前端（若走运行时随机）加一层
   「段落 → 模板」的选择逻辑。

---

## 六、硬性边界（长期不变）

- **每个新模板都从零开始，不继承任何旧模板的效果**。做新模板时不要「基于上一个模板
  改」，也不要让上一套的字号参差 / 随机散落 / 光晕 / 羽化 / 下推补丁等效果漏过来。
  新模板的默认态必须是**干净的直线简单句子**：竖排列位（英文/符号侧躺 90°），
  统一字号 `var(--fs)`，纯色无光晕，无任何随机偏移。要什么效果再单独加。
- **词位直接复用 `layoutChars` 量的 `tops`，不要手动二次下推**。`tops` 是在竖排流
  （`.col` 的 `writing-mode: vertical-rl`）里测的，英文词/符号已被浏览器自动侧躺，
  其纵向跨度（= 词宽）**已经算进后续词的 `top`**。任何模板若再叠加「英文词长度下推量」
  （如曾经的 `kwCardPush`），都会双重计算、把后面的词「拉长」。正常排列 = 直接
  `base + tops[i]`，一行都不用加。
- **只改聚集（assemble）这一个排版**。scan / reveal / card / dot 四个排版一律不动。
- **括号内副词 = 旁注**：抽离正文，放正文列左侧独立成竖排小字（窄窗友好），不参与平飞。
- **封面取色**：`--awc1 / --awc2 / --awglow` 由 Swift 取封面主色写入，独立于全局 `--c1/--c2`。
- **英/符号侧躺**：竖排语境下英文整词与成对标点（含半角括号）侧躺 90°。
- **窗口窄、轻量小占用**：点击穿透 + 透明，是本产品的核心定位。旁注等额外内容
  只占用透明预留区，不为了它们放大「歌词本体」的视觉占位。

---

## 七、模板 `flow`：曲目侧标 + 流式跳字（2026-12 落地）

片头特化模板，内部不分段落；出现在哪个池由 `ASM_POOL` 控制（现挂 `intro` / `outro`，
每首歌第一句 `idx===0` 优先从 `intro` 池挑，池空回退 `ASM_FIRST='kwcard'`）。

- **曲目侧标（前奏）**：独立层 `#asmPrelude`（z-index 9，不碰 `#asm` 正文容器）。
  `p < vocalStart` 期间显示：歌名竖排大字（1.3×`--fs`，走正文列位，贴右缘 pad），
  歌手竖排小字（0.62×，弱化色 `--awc2`，贴在歌名左侧）。字体：英文
  `Avenir Next Condensed`（900 Heavy）、中文 `Lantinghei SC`（900→Heavy）。
  - 触发条件：`vocalStart >= 1.5s`、`nowPos() < vocalStart`、歌名非空。
  - 歌名侧标中文字体：曾试过 `Lantinghei SC Heavy` + `-webkit-text-stroke:.1em`（每边 1.1px @22px），
    视觉偏粗偏大，已回退到原样：四处 `.pre-title` 仍用
    `"Avenir Next Condensed","Lantinghei SC","PingFang SC","Helvetica Neue",sans-serif`，
    `font-weight:900`、无描边。歌手小字 `.pre-artist` 未动。
  - **歌词加载中的前奏不空白**：`lines` 还在解析/请求时 Swift 推的是 `kind:'title'`（非整专、
    非电台刻度、`noLyrics=false`）。旧逻辑在聚集排版下这条分支什么都不显示（`asmWipe` 清掉上一首），
    前奏（尤其缓存未命中、resolve 要 0–4 秒时）就空着。现在 title 分支记 `loadSplash`：
    `preludeShowTitle(s.cur, s.next)` 用真实时间（`clock:'perf'`）先把同一套 `#asmPrelude`
    曲目侧标立起来（`buildTrackStrip` + 逐字落位），由主循环 `preludeAnimate` 驱动；
    歌词到达后 `asmBuildFlow → preludeBuild` 发现同一首歌（title/artist 一致）**原地接管**：
    `clock` 换成 `'pos'`、`p0` 按已播入场进度折算（不重播）、`endsAt=vocalStart` 补上开口前淡出，
    不再 `preludeClear` 重建。歌词确实没匹配到（`noLyrics=true`）仍走无歌词 DVD 弹跳；
    整专/电台刻度/空闲/纯音乐照旧收掉前奏层。
  - 入场：歌名逐字自上而下落位（`PRELUDE_STAG=50ms` 错开、`PRELUDE_RISE=0.38s` easeOut、
    起点上偏 `PRELUDE_DROP=0.55em`），歌手随后淡入（`PRELUDE_ART_FADE=0.45s`）；
    总时长封顶 `PRELUDE_ENTRY_MAX=2s`（长歌名自动压缩错开间隔）。
  - 收尾：`vocalStart-0.9s` 起整体淡出，`0.6s` 淡完即移除。
  - 歌名过长：先按可用高度等比缩字号（下限 0.62×），仍放不下则截断补「…」；歌手同理。
  - 数据：Swift `push` 新增 `title` / `artist` 字段（`np.title` / `np.artist`）。
- **歌词（流式跳字）**：整句放进 `.flowline` 流式竖排容器（浏览器自动排版，英文/符号
  自动侧躺），水平居中于正文列中心线；开口前 `opacity:0`，`p >= vocalStart` 整句直接
  出现；唱到哪个词（`p >= starts[tk.a]`）直接加 `.fl-lit` 跳亮，**无 transition、无入场
  动画**。未唱到 opacity 0.26，唱到 1。
- **常量**：`PRELUDE_*` 见 verse.html 聚集区；换句走甩镜（`asmShouldWhip` 已含 `flow`，
  `.flowline` 已加入 clone / 冻结字体 / egg 层选择器）。

---

## 八、系统源「正在播放」的活性判定（2026-12-27）

系统的 now-playing 会被后台残留的播放器会话占住（实测切 Edge 后落到 djay Pro 的死会话，
一直回 13 分钟前停在曲尾的暂停快照）。system 源因此只直接采信
`playing && !isStale` 的快照；其余先 `freezePosition()` 冻住画面，再每秒回查 Apple Music：
在放就跟 Apple Music，它也没在放才退回快照暂停态。`isStale` = 自称在放但
`elapsed + age × rate > duration + 2s`（MediaRemote 正常播放时 elapsed/timestamp
也只在起播/seek 时更新，不能单凭时间戳旧判死）。

---

## 九、无歌词 · 曲目侧标（DVD 弹跳，2026-12-27）

重新解析后**确认没匹配到歌词**（全部源失败）时的专属表现，只用于聚集排版。
与片头共用同一份侧标造法 `buildTrackStrip()`（歌名 1.3×、歌手 0.62×、长名缩字号截断）。

- **独立层** `#asmNoLyric`（z-index 7，`position:fixed; inset:0`，0.28s 淡入淡出）。
- **触发**：`render()` 收到 `kind==='title'` 且 Swift 传 `noLyrics: true`；加载中
  （`noLyrics:false`）不显示、界面为空。歌词到达 / idle / 换排版立即淡出收掉。
- **清场**：从歌词切到无歌词或空闲时，`asmWipe()` 立刻清掉 `#asm`、`#asmDissolve`、
  `#asmEggLayer` 的上一句（不播甩镜、不触发彩蛋），修掉「切到无词歌还卡着上一句」。
- **DVD 弹跳**：整块（歌名+歌手）在窗口四边内（各内缩 `--pad`）斜向恒速移动，撞边
  镜像反射；按真实时间（rAF）推进，不跟歌曲时钟。分轴速度按可弹范围自适应
  （横向穿过约 `NL_CROSS_X=2.6s`、纵向 `NL_CROSS_Y=3.0s`），再乘 debug 速度倍数
  `nlSpeed`（菜单「标题速度」）。
- **出场衔接 / 无级缩放**：起点固定在前奏侧标的右上角位置（`x=maxX,y=minY`，左上向右下弹），
  入场 1.1s 内从 1.0（前奏侧标原尺寸）cubic easeOut 连续缩到 `nlScale`（默认 0.8），
  不跳变；弹跳边界每帧按当前缩放后的宽高重算，`.pre-strip` 的 `transform-origin:0 0`。
  缩放倍率由 debug 菜单「标题缩放」调，拖动后当前正在弹的标题下一帧即按新倍率走。
- **歌手**：绝对定位贴在歌名左侧（不占弹跳盒，摘掉时歌名不跳位）；淡入 0.4s →
  停留 1.5s → 淡出 0.9s 后从 DOM 摘掉，只剩歌名继续弹。弹跳左边界在歌手存在时
  预留其宽度，摘掉后收回。
- **外发光**：歌名主题色（`var(--awc1, var(--c1))`）两层 `text-shadow`，半径/不透明度
  由真实音频电平 `audioLevel` 驱动：起音快（`audioLevel > pulse` 时系数 0.32）、回落慢（0.10），
  像接在放大器上；`audioAlive()` 掉线时缓回固定轻光（pulse→0.16）。
  半径 `g1=(0.07+0.40*lv)*gs`、`g2=(0.20+0.90*lv)*gs`（em），不透明度 `a1=30%+60%*lv`、
  `a2=14%+54%*lv`；`gs = nlGlowScale` 是整体光晕大小倍率，由 Swift Debug 菜单
  「外观→DVD光晕大小」（`setNlGlow`，百分比 `nlGlowPct`，默认 100 = 1.0 倍，0 = 关光晕，
  UserDefaults 持久化，可见）实时调节，下一帧生效。
- **数据**：Swift `push` 新增 `noLyrics: Bool` 字段；`lyricsMissing` 在换歌时清零，只在
  `fetchLyrics` 彻底失败（`lrc.isEmpty && appleLine == nil`）时置 true 并以
  `kind:"title", noLyrics:true` 推送。
- **占位歌词也算无词**：网易云不少纯音乐条目只给「作曲 : xxx / 编曲 : xxx / 纯音乐，请欣赏」
  这种占位文本（如 The Rain 就是 3 行）。`isPlaceholderLyrics()` 要求**每一行**都是制作名单
  （作词/作曲/编曲/… 冒号行，或英文 Producer 等）或纯音乐提示（含纯音乐/轻音乐/没有填词/
  无人声/Instrumental/光杆「请欣赏」）；夹任何一句正常歌词就放行。命中后 `treatPlaceholderAsNoLyrics()`
  清空 lines、置 `lyricsMissing=true` 并 `tick()` 推出 `title + noLyrics:true`，走同一套
  DVD 侧标；抢跑缓存也跳过占位歌词，避免闪一行「纯音乐，请欣赏」再切走。
- **混排的制作名单行整体剔除**：部分源把开头（或结尾）的 credits 当带时间戳歌词塞进来
  （`[00:00] 作词 : xxx / [00:01] 作曲 : xxx / 编曲 / 制作人 / 混音 / 母带 / 录音 / 和声 / 吉他 /
  发行 / 出品 / 监制 / Lyrics by / Producer ...`），前端会把它们当开头几句很快闪掉，且让第一句
  真正歌词不是 idx 0、`vocalStart` 提前，前奏侧标出不来。`stripLyricCreditLines()` 在
  `analyzeKeywordsDual()` 入口统一过滤：`isLyricCreditLine()` 识别「冒号行」的整类介绍信息——
  归一化去空白/括号附注、拆 `作词/作曲`、`混音、母带`、`词 / 曲` 等合并键，先精确匹配单字/短词
  （词/曲/鼓/OP/SP），再用中英文角色子串覆盖复合标签
  （`母带后期处理录音室`、`作词 Lyrics by`、`Mixer(混音师)`、`Cover Painted by` 等），
  并把 `Verse:`/`Chorus:`/`Hook:` 之类分段演唱者标注一并视为介绍信息。
  只删名单行，保留歌词里正常带冒号的句子（如「姜: …」「A：…」「10:30 的飞机」）；删空则原样返回，
  纯占位歌词仍由 `isPlaceholderLyrics` 判无歌词。过滤后第一句真歌词成为 idx 0、`vocalStart`
  取其时间，前面按正常前奏走曲目侧标/唱前渐进。

---

## 十、调试参数固化清单（2026-12-27）

手感调定后「固化」：数值写进 Swift 默认值（`main.swift` 属性初值），对应菜单项
`isHidden = true` 收进「保留代码以便恢复」，菜单只留日常项。UserDefaults 里若存过
同键旧值仍以存值为准（本次固化值与现存值一致）。

| 菜单项 | 键 | 固化值 | 说明 |
|------|----|-------|------|
| 边框羽化 | `edgeFade` | 8% | 聚集排版画面四周渐隐宽度（占短边） |
| 甩镜距离 | `whipGapX / whipGapY` | 150 / 600 | 普通换句甩镜两句错开距离（占短边） |
| 甩镜缓动 | （代码内 `ease`，非 Swift 键） | `cubic-bezier(.42,0,.58,1)` | 通用甩镜/跨模板转场两条容器同向平推的缓动（2027-01-01 由 `.35,0,.85,1` 改对称 ease-in-out：起缓—中快—落缓） |
| 彩蛋距离 | `eggGapX / eggGapY` | 35% / 已不用 | 彩蛋留屏统一位移长度（占短边，方向归一化后各方向等长；`eggGapY` 不再参与） |
| 彩蛋概率 | `eggP` | 30% | 每句换句抽彩蛋近距离甩镜的概率（无冷却） |
| 标题速度 | `titleSpeedPct` | 37% | 无歌词 DVD 弹跳速度倍数 |
| 标题缩放 | `titleScalePct` | 80% | 无歌词 DVD 弹跳最终缩放（入场 100%→80%） |
| DVD光晕大小 | `nlGlowPct` | 100% | 无歌词 DVD 弹跳标题外发光大小倍率（debug 可见，0=关） |
| anim 光圈 | `animGlow` | 20（0.2em） | anim 模板词周柔光大小 |
| 推镜倍率 | `kwwZoomPct` | 1000（10 倍） | kwwall 推镜整句放大倍率 |
| 推镜纵向拉伸 | `kwwStretchPct` | 7000（70 倍） | kwwall 推镜纵向额外拉伸 |
| 方块横向/纵向加宽 | `kwwPadXPx / kwwPadYPx` | 12 / 12 px | kwwall 方块到位时每边外扩 |
| 词倾斜幅度 | `kwwTipDeg` | 10° | kwwall 逐词倾斜幅度（左右交替） |
| 词倾斜时长 | `kwwTipMs` | 200 ms | kwwall 词倾出/回正各自时长 |
| 彩蛋改色概率 | `eggRecolorP` | 40% | 彩蛋留屏旧句改染第二主色概率（2026-12-28 固化） |
| 半调关键词倍率 | `htKwScalePct` | 160% | halftone 关键词放大倍率（100 = 与正文同大；2026-12-28 固化） |
| DVD光晕大小 | `nlGlowPct` | 100% | 无歌词 DVD 弹跳标题外发光大小倍率（2026-12-28 固化） |

> 恢复办法：删掉对应 `isHidden = true` 与 `refresh()` 里的恒隐藏行即可。

---

## 十一、长混音（≥30 分钟视频）· 电台刻度（2026-12-27）

超长视频多是合集 / DJ 混音：没有可追踪的单曲进度与歌词。**时长 ≥ 30 分钟**
（`LONG_MIX_MIN = 1800`）即认定为长混音，改用「电台刻度」模板（只在聚集排版）。

- **Swift 判定与接管**：`tick()` 里 `np.duration >= 1800` 时恒推
  `kind:"title", dur, longMix:true`（`push` 新增 `longMix` 字段），不再推歌词；
  `loadLyricsIfNeeded` 直接跳过取词，晚到的解析结果在 `applyResolved` /
  `loadFromNetwork` / `applyLines` / `applyApple` 处丢弃。Edge 首拍 `dur` 可能为 0，
  等系统补上真实时长后自然切入（期间按普通 title 加载态处理，不显示刻度）。
- **独立层** `#asmLongMix`（`z-index:8`，0.5s 淡入淡出），`render()` 在
  `kind==='title' && layoutMode==='assemble' && (longMix===true || dur>=1800)` 时显示；
  歌词 / idle / 其他排版 / 换到短曲立即淡出清空。切换时 `asmWipe()` 清上一句。
- **曲目侧标**：复用 `buildTrackStrip()`，固定在右上 `--pad`（同片头位置，不弹跳）；
  歌名逐字自上而下落位（同片头曲线），歌手淡入后常驻在歌名左侧（0.62× 弱化色）。
  歌名主题色发光由真实音频电平驱动（`--nl-g1/g2`、`--nl-a1/a2`，0.18 指数平滑）。
- **电台刻度（翻面）**：贴在侧标左侧、与歌名元素 `titleEl` 恰好同高（`dialTop = titleRect.top`、
  `dialH = titleRect.height`），竖线在右、刻度线向左伸，标签在刻度线左侧右对齐；整段时长均分。
  大格步长从 `[1,2,5,10,15,20,30,60]` 分钟里取「大格数 ≤9」的最小档，细格 = 大格/5。
  标签只标各主刻度与总长（不标 0，避免压到左上读数；离顶/底太近的中间标签跳过；
  刻度尺矮时自动隔 `stride` 个大格标一次；≥1h 显示 `H:MM:SS`）。刻度线/标签比初版小一号
  （主刻度 `0.40fs`、细刻度 `0.18fs`、标签 `0.36fs`）。
- **经过主刻度全显 → 慢淡**：`longMixTick` 用 `mark = floor(pos / major)` 跟踪指针所在主刻度格；
  **不暂停且格号变大**（自然播放跨过、或向前拖到后面）→ `wake = age`，刻度层立刻全显（opacity 1），
  停 `LM_FADE_HOLD=1.2s` 后用 `LM_FADE_TIME=10s` easeOut 淡回 `LM_FADE_FLOOR=0.12` 底影；
  入场 `wake=0` 也算一次。往回拖只更新格号不闪；暂停时不触发；窗口重建保留 `wake` 不闪。
  触发器是主刻度（带标签那格；40 分钟片 = 每 5 分钟一次），细刻度不触发。
  读数/指针/信号格不随刻度渐隐。不接鼠标。
- **指针**：`nowPos()/dur` 映射到刻度高度，每帧走 `nowPos()`（Swift 每 0.12s 推
  `setClock`、页面插值），暂停即冻结；圆点在右贴竖线，主题色横线向左渐隐拖出，光晕随音频电平。
- **读数与信号格**：留在左上 `pad` 处，「已播 / 总长」小号等宽数字（秒级更新，暂停时已播变淡）；
  旁边 4 根信号格随真实电平分档跳动（`audioAlive()` 掉线时缓慢起伏，暂停压低）。
- **窗口/时长变化**：`longMixTick` 检测尺寸变化或时长变化时重建刻度（保留已入场状态）。
- 常量：`LONG_MIX_MIN`、`LM_MAJORS`、`LM_ENTRY_STAG`、`LM_FADE_OUT`、`LM_FADE_HOLD`、
  `LM_FADE_TIME`、`LM_FADE_FLOOR` 位于 verse.html 聚集区。
- **鼠标经过（已弃用）**：不做鼠标唤起；面板保持 `ignoresMouseEvents = true` 点击穿透。

---

## 十二、取词链路限流修复（2026-12-27 20:0x）

**现象**：Edge 播放的有词视频全部落进无歌词 DVD 模式。

**根因**：`NeteaseYRC.swift` 的搜索走 `https://music.163.com/api/search/get/web`，
该端点对密集请求单独严格限流，返回 HTTP 200 + `{"code":405,"msg":"操作频繁，请稍候再试"}`；
`neSearch` 只当「无结果」处理，Apple 缓存扫描又常 3s 超时、lrclib 对 B 站视频标题无结果，
最终 `fetchLyrics` 返回 nil → `loadFromNetwork` 置 `lyricsMissing = true` 推
`noLyrics:true` → 前端 `#asmNoLyric` DVD 弹跳。曲目本身在网易云都有。

**修复**：
- 搜索端点改为 `https://music.163.com/api/search/get`（与 `/web` 同结构同字段，实测不受该限流）；
  `tryNetEaseLine` 兜底同样改端点，并识别 `code 405 / -462` 触发冷却。
- `NeteaseYRC.swift` 新增网易云请求闸门：`neCooldownRemaining/neCoolingDown/neTripCooldown`，
  所有 `music.163.com` 请求经 `neGet` 串行、最小间隔 0.45s；响应 `code 405 / -462` 自动冷却 60s，
  冷却期内直接返回 nil（不再越打越封）。
- `loadFromNetwork` 失败时若正处于网易云冷却：不判无歌词、不推 `noLyrics`（title 态无 DVD），
  等冷却结束 +0.6s 自动重置 `lastKey/fetchedKey` 后重跑 `loadLyricsIfNeeded`。

---

## 十三、整专视频（≥15 分钟）· A 歌词 / B 专辑画面（2026-12-27）

时长 ≥ 15 分钟（`ALBUM_MIN = 900`）的视频，在聚集排版先按「标题 + 总时长指纹」去网易云匹配整张专辑：
总时长（Σ曲长）与视频时长误差 ≤ `ALBUM_TOL = 90s`（标题带「整专 / album」等关键词放宽到
`ALBUM_TOL_KEYWORD = 120s`，并在候选排序里加分）；匹配失败：≥30 分钟退回电台刻度 longmix，
15–30 分钟按普通单曲流程走。**只作用于聚集排版**，切到别的排版自动清掉整专状态。

- **标题解析与权重**（`albumTitleInfo`，全局函数）：
  - 去掉 B 站后缀、`#标签#`（`#蛋堡#` 当歌手提示）、括号段；括号里是关键词/噪声（完整版/4K/字幕/Album…）
    丢弃，否则内容并入主串；去掉整专/album 等关键词与画质/字幕噪声词。
  - 关键词：强词 `整专/整專/全专/全專/完整专辑/full album…`，弱词 `album/专辑/專輯/mixtape`（ASCII 按词边界）。
  - 生成候选查询：`专辑名 + 歌手`、去噪主串、`歌手 - 专辑` 两边拆开、标签组合，最多 6 条。
- **匹配**（`findAlbumMatch`，专辑队列同步执行）：`neAlbumSearch`（`type=10`，`/api/search/get`）→
  按专辑名相似度 + 歌手命中 + 关键词加分排序，只拉前 4 个候选的 `neAlbumDetail`（`/api/album/{id}`，
  曲目 `duration` 毫秒 → 秒），用 `Σdur` 与视频时长差做指纹；要求名字对得上（或带整专关键词时
  歌手命中且差 ≤30s）。
- **A/B 判定**（`albumDecideMode`）：抽检 `ALBUM_PROBE_MAX = 4` 首（均匀分布；≤4 首全查），
  用 `neteaseProbe` 是否有 ≥3 行非占位歌词；命中比例 ≥ `ALBUM_A_RATIO = 0.5` → **A**，否则 **B**。
  网易云限流冷却期间直接先按 A（不误判 B）。抽检在专辑队列，需几秒；期间 tick 推
  `kind:title, dur:0` 安静等待（不弹 DVD、不进电台）。
- **逐曲映射**：`albumLocate` 按 `videoPos / videoDur × 专辑总时长` 线性缩放（吸收开场/结尾剪辑与总时长差），
  落进曲序得到当前曲目与曲内位置。未处理曲间静音的逐首漂移（总时长指纹只能均摊）。
- **A 模式**：时钟改为「曲内位置」，合成 `NowPlaying(歌名/歌手/专辑/曲长/曲内位置)` 走常规取词
  （缓存、Apple、网易云、lrclib 全部照旧）；换曲由 `albumTrackKey` 触发 `ensureAlbumTrackLyrics`。
  无词曲目 `push` 不弹 DVD（`push` 自动附 `album` 并压掉 noLyrics/longMix）。
- **B 模式**：时钟仍是整段视频位置；tick 只推一次（换曲时），画面由前端 `albumTick` 按 `album`
  的 `starts/total/vdur` 自行映射曲序（高亮、指针、右侧侧标切换）。
- **UI 层 `#asmAlbum`**（z-index 6，0.45s 淡入淡出，A 歌词层叠在上面）：
  - 头部左上：专辑名（主题色）、专辑歌手、`第 N / M 首`。
  - 曲目清单左侧竖排：行高按曲长比例（下限 `0.68fs`，溢出整体缩），编号 + 歌名截断；
    当前行主题色高亮 + 淡色渐变底，已过 `.28` / 未到 `.40` 透明度。A 模式整列弱化到 `0.62`。
  - B 额外：最左细轨 + 随曲序/曲内比例下滑的圆点指针（电平发光）；右侧复用 `buildTrackStrip`
    显示当前曲目大侧标（不显示歌手列，宽留给清单），切曲逐字落位，主题色发光跟真实音频电平。
  - A 模式：右侧让给歌词 `.flowline`，只保留左侧专辑头部 + 弱化清单，列表宽度给歌词列留 `1.55fs`。
- **推送协议**：`push` 在整专激活时自动给 payload 加 `album: { name, artist, total, idx, mode, vdur,
  tpos, starts, tracks:[{name, artist, dur}] }`；`render` 收到 `s.album` 即由 `albumShow` 接管。
  曲目晚到的取词回调同样自动带上（`albumLatestInfo`）。
- **左侧信息/曲目进度渐隐 + 换曲全显**（比照电台刻度节奏）：`albumApplyFade` 按
  `wakeAt` 计时：全显 → 停 `ALBUM_FADE_HOLD=1.2s` → `ALBUM_FADE_TIME=10s` easeOut 淡到
  `ALBUM_FADE_FLOOR=0.12`；乘积写在头部（A 基值 0.72）、清单（A 基值 0.62）、指针与竖轨上。
  触发：入场（`wakeAt` 初始 = 显示时刻）与**当前曲目变化**（`albumSetCurrent` 重置 `wakeAt`，
  B 模式 tick 映射到新曲也走同一入口；A 模式由 payload 的 idx 更新触发）。右侧曲目标题不渐隐。
  窗口重建保留 `wakeAt`。
- 常量：Swift `ALBUM_MIN / ALBUM_TOL / ALBUM_TOL_KEYWORD / ALBUM_PROBE_MAX / ALBUM_A_RATIO`；
  前端 `ALBUM_FADE_OUT / ALBUM_FADE_HOLD / ALBUM_FADE_TIME / ALBUM_FADE_FLOOR`。

---

## 十四、关键词壁纸 kwwall（2026-12-27 定版；2026-12-28 暂时移出随机池）

新聚集歌词模板 `kwwall`：每句仍是 `flow` 那套流式竖排（`.flowline / .fl`、同
Avenir Next Condensed / 兰亭黑字体、同列位居中、同格式）。**已定版，但暂时移出随机池**：
`kwwall` 已从 `ASM_POOL.verse` 与 `ASM_POOL.chorus` 移除（代码完整保留，需要时加回池数组
或用 `asmDebugLock='kwwall'` 调试）；`asmDebugLock = null`；不强制连续两句（两连锁定
`kwwLock` 已删除）；相邻同模板句之间不走甩镜/彩蛋；进入/离开 kwwall 的跨模板切换都走普通甩镜（见下）。
**不做逐字点亮**：每句字一律全显（CSS `body[data-asm-template="kwwall"] #asm
.flowline .fl{opacity:1}`），播放进度改由下面的「逐词倾斜」表现。

- **推镜期间隐藏原句**：推镜一开始（`k>0`，`kwwTick`/`kwwFinish` 写 `body[data-kww-zoom="1"]`），
  正文当前句 `#asm .flowline` 被 CSS `opacity:0 !important` 隐藏——画面上只剩窗口里放大、
  往中心移动的那一份（到位方块阶段也保持隐藏）；直到下一句重建正文（`asmBuildKwwall`）
  或清理（`kwwClearAll` / `asmWipe`）时 `kwwSetZoom(false)` 恢复显示。
- **每句提前「推镜进入」**：下一句出现（`nextT0`）前 `KWW_GROW_BEFORE=0.6s` 开始，到位时刻
  正是下一句出现（`gs=nextT0-0.6`、`ge=nextT0`，`gs` 不足当前句 `t0+0.10` 时压到 `t0+0.10`）。
  速度曲线 `kwwGrowEase(k)` 为 6 节点 PCHIP 单调三次：0–0.1s 约 1.2%、0.2s 7.8%、0.3s 18.4%、
  0.4s 34.7%、0.6s 100%（前慢后快，末 0.2s 冲进中心）。
  - 裁切窗口 `.kww-wall.zoom`（透明背景）从**当前句排版框**移到**下一句实测流式框**
    （`kwwMeasureNext`，同位置、同样大、不留边）；窗口四边即「限制到下一句大小」。
  - 窗口内 `.kww-zoom-line` = **整句歌词**（克隆当前句 `.fl`，清掉词上倾斜 transform，
    同字体/字距/主题色全显）；`kwwZoomApply` 每帧写
    `translate3d(mx,my,0) scale(sx,sy) translate3d(-px,-py,0)`：
    - 锚点 `kwC` = 关键词**墨迹**锚点（`kwwInkAnchor`：离屏 canvas 3× 取关键词 span 墨迹，
      先找离框中心最近墨迹距离 `dmin`，在 `dmin+0.8px` 内取最下方点——如 `o` 取下半实心弧，
      再取该点 R≈5px 邻域墨迹重心；失败回退框中心）；
    - 横向 `sx=1+(KWW_ZOOM_SCALE-1)e`（`KWW_ZOOM_SCALE=10`）；
    - 纵向 `sy=1+(max(KWW_ZOOM_SCALE,minSY)*KWW_ZOOM_STRETCH-1)e`，其中
      `minSY=max(arrive.h/(2*pyTop), arrive.h/(2*pyBot))*1.04`、`KWW_ZOOM_STRETCH=70`，
      即纵向在「上下盖满下一句框」基础上再狠拉 70 倍，非等比向屏幕上下拉长，便于填满更长的下一句；
    - 锚点从原位 `kwC` 平移到窗口中心 `(rect.w/2, rect.h/2)`。
  - 推镜中方块外扩：`KWW_PAD_X=12`、`KWW_PAD_Y=12`（px，每边），按 `smoothstep` 随进度
    缓慢向外加宽，到位时最大；露字开洞时同步收回（`kwwClearWall` 里 `p=pad*(1-e)`）。
  - 到位（`kwwFinish`）去掉 `.zoom` 切为方块：`.kww-zoom-line` 隐藏，背景 `--awc1`
    主题色实心方块、**直角无圆角无光晕**，显示 `.kww-glyph` 关键词巨型字水印
    （反色 `--kww-ink`、`--kww-glyph-op=.14`、字号 `kwwGlyphFont(target)`）。
- **关键词选择**：优先 `kwS2/kwE2`，其次 `kwS/kwE`；都没有时挑整句垂直中心最近的
  非符号词字（正则仅字母/数字/CJK/假名/谚文）。
- **下一句承接 · 固定 → 按字/字母拆块开洞**：方块到位后原地固定；下一句到来时把长好的
  grow 转正为 `kwwHost`（同一句重渲染保留正在收的块；跳句/首句清掉）。**字不改色**：
  正文仍是主题色 `--awc1`、每句全显，方块与字同色。`kwwClearWall` 先把整块按「字/字母」
  竖切成一段段无缝纯色块 `.kww-tile`（`kwwCharRects` 逐字量：中文单字用 span rect，
  英文整词用 Range 逐字母量；每段 = 该字 + 相邻字间空隙一半，首段贴上沿、末段贴下沿；
  每段克隆 `.kww-glyph` 保持水印连续）。然后每段以该字墨迹锚点（`kwwCharAnchor`，
  离屏 canvas 取字笔画实心点，避开 `o` 空心）为圆心，用径向 mask 从字内向外**开洞**
  （`KWW_CLEAR_DUR=0.45s`，easeInOutQuad；洞内透明露出下方同色字），同时收回外扩量；
  各块同时收完即移除。`kwwClearAll` 一并清 `kwwHost.tiles`。
- **高斯柔边（只在外侧加、内侧不保留）**：方块（推镜窗口 / 固定方块 / 各 `.kww-tile`）的
  元素框在外轮廓四边向外扩 `KWW_EDGE_BAND=2.5σ`（σ=`KWW_EDGE_BLUR=2.5px`，带=6.25px），
  在这圈外扩带里用高斯 CDF 9 停点线性渐变从外缘 alpha 0 升到逻辑边界 alpha 1，
  逻辑方块内部保持实心不被侵蚀（推镜窗口内容按外扩带偏移对齐，`w.cur` 记录逻辑框）；
  开洞则是洞内（`r≤Rh`）全透明，柔化带只占洞外侧一圈 `[Rh, Rh+B]`（σ=`KWW_CLEAR_BLUR=4px`），
  `Rh` 随进度从 `-B` 走到 `Rmax`。多层 mask 以 `mask-composite: intersect`（旧 WebKit
  `source-in`）相交；块内仍纯色，不做渐变填充。
- **跨模板转场（走普通甩镜）**：进入 kwwall 与离开 kwwall（非 kwwall→kwwall）都按
  `asmWhipBetween` 走通用甩镜（`asmShouldWhip()` 不再对 kwwall 特判），旧句克隆 + 新句
  滑入。离开 kwwall 时旧句是 `.flowline`，克隆进消散层后模板已切走、通用 CSS 会把 `.fl`
  压到 0.26 淡影，所以甩镜 clone 循环特判 `asmPrevTemplate==='kwwall'`：把克隆里每个
  `.fl` 的内联 `opacity` 强制 `1`、`transform-origin` 保持 `50% 10%`（旧句全显、倾斜枢轴
  不变），方块/推镜墙由 `kwwClearAll` 在 `asmBuild` 开头清掉。kwwall→kwwall 不走甩镜，
  保持推镜→方块→开洞。
- **播放进度 · 逐词倾斜**：每句歌词按词（跳过空格）记录词序、倾斜方向（每句第 1 个词向右 `+`，
  之后左右交替）、开口时间 `t0` 与下一个词开口时间 `tNext`（末词用句尾 `t1`）。`asmPaint`
  按播放位置驱动：绕词块**顶部附近** `transform-origin: 50% 10%` 旋转（像挂墙上的长方形，
  下端左右甩）；唱到即倾出到 `KWW_TIP_DEG=10°`，下一个词开口时前一个词同步回正（一正一歪
  交叉）；下一个词来得很晚时，从倾出起算最多 `KWW_TIP_MAX=1.0s` 内也回正。倾出/回正各
  `KWW_TIP_DUR=0.2s`，smoothstep 缓动；纯位置函数，暂停、回拖自动对位；回正后清 transform。
  到达推镜窗口的克隆句会清掉倾斜 transform，歪词不带进推镜。
- **相邻重复句原地重播**：`asmBuildKwwall` 末尾判断 `kwwNextText === kwwCurText`（非空）时
  不预造下一句壁纸（不推镜、不出方块、不开洞）；下一句到达时画面原位重建同一句，按新句
  自己的时间戳把逐词倾斜再播一遍；直到下一句不同才恢复正常推镜换句。
- **层与清理**：推镜窗口/方块/字块都挂 `#asmKwwall`（fixed inset0、**z9，高于正文 z7**），
  不随 `asmRoot` 换句清空；`asmWipe` / 切模板 / 非歌词时 `kwwClearAll()` 连 host 一起清掉。
- **颜色**：壁纸块 = 主题色 `--awc1`；`kwwUpdateInk()` 算反色 `--kww-ink`（亮度 >0.62 用
  `#14120f`，否则 `#fbf7ef`）只给 `.kww-glyph` 水印用。
- **常量 / 已固化调试值**：`KWW_GROW_BEFORE=0.6`、`KWW_ZOOM_SCALE=10`（推镜倍率 10 倍）、
  `KWW_ZOOM_STRETCH=70`（纵向拉伸 70 倍）、`KWW_PAD_X/KWW_PAD_Y=12px`、`KWW_CLEAR_DUR=0.45s`、
  `KWW_EDGE_BLUR=2.5px`、`KWW_CLEAR_BLUR=4px`、`KWW_TIP_DEG=10`、`KWW_TIP_DUR=0.2s`、
  `KWW_TIP_MAX=1.0s`。Swift 侧 `kwwZoomPct=1000`、`kwwStretchPct=7000`、`kwwPadXPx/kwwPadYPx=12`、
  `kwwTipDeg=10`、`kwwTipMs=200`；对应外观菜单项（推镜倍率 / 推镜纵向拉伸 / 方块横向加宽 /
  方块纵向加宽 / 词倾斜幅度 / 词倾斜时长）均已 `isHidden = true`，代码保留可恢复。

## 十五、甩卡片 flingcard（2026-12-28，复制自 kwwall，试入随机池）

将关键词壁纸 `kwwall` 整套复制成独立新模板，内部标识 `flingcard`、中文备注「甩卡片」，
用于在不动 `kwwall` 的前提下重新打磨它的换句/转场表现。

- **完全独立的一套**：HTML 持久层 `#asmFlingcard`（z9）；CSS 类 `.flc-wall / .flc-zoom-line /
  .flc-tile / .flc-glyph`、变量 `--flc-ink / --flc-glyph-op`；常量 `FLC_*`；状态
  `flcHost / flcGrow / flcCurIdx / flcCurText / flcNextText`；函数 `flcUpdateInk / flcSetZoom /
  flcClearAll / flcCharRects / flcGaussBand / flcHoleMask / flcCharAnchor / flcClearWall /
  flcPickKeyword / flcMeasureNext / flcGlyphFont / flcApplyRect / flcInkAnchor / flcMakeWall /
  flcGrowEase / flcZoomApply / flcFinish / flcTick / asmBuildFlingcard`。推镜隐藏属性用
  `data-flc-zoom`（`body[data-asmtemplate="flingcard"]` 对应规则）。
- **接入点**：`asmBuild` 开头的 `kwwClearAll/flcClearAll` 互清、`asmBuild` 分派
  `asmBuildFlingcard`、`asmTick` 的 `flcTick(p)`、`asmPaint` 逐词倾斜（kwwall/flingcard 共用
  分支，按模板取各自 `*_TIP_DEG/DUR/MAX`）、`render` 同步 `flcCurIdx/Text/NextText`、甩镜
  clone 全显判断覆盖 `flingcard`、`asmWipe` 清理、相邻重复句原地重播。
- **状态**：试入随机池——`ASM_POOL.verse` 与 `ASM_POOL.chorus` 末尾均已加入 `'flingcard'`，
  `asmDebugLock = null`（随机抽，普通模板最多连续两句由 `sameRun` 限制）；未强制两连。
  Swift 外观调试菜单暂仍只连 `KWW_*`（kwwall），甩卡片先用 `FLC_*` 默认值。

### 15.1 已撤销的中间测试（2026-12-28）：复用通用甩镜（`FLC_WHIP` 已删，见 15.2）

为在调试模式下（`asmDebugLock='flingcard'`，所有句都是 flingcard）观察甩镜与本模板的组合，
新增开关 `const FLC_WHIP=true`：

- `asmShouldWhip()` 末尾追加 `(asmTemplate==='flingcard' && FLC_WHIP)`，flingcard 句间切换
  （含相邻重复句）改走通用甩镜：旧句 `.flowline` 克隆进消散层、新句 `asmRoot` 滑入；
  克隆沿用 `asmPrevTemplate==='flingcard'` 的 `.fl` 强制 `opacity:1` + `transform-origin:50% 10%`。
- `asmBuildFlingcard` 在 `FLC_WHIP` 下：开头 `flcClearAll()` 清持久层、跳过 `flcHost/flcGrow`
  承接（`else if` 前插 `if(FLC_WHIP){}`）、跳过下一句壁纸预造（`nextTarget=null`）。
  即推镜/方块/开洞整套暂时不走，只保留流式竖排 + 逐词倾斜进度。
- 改回 `FLC_WHIP=false` 即恢复模板自带的推镜→方块→开洞换句。

### 15.2 方案A试做后废弃（2026-12-28）：整层平移甩卡片

> 已废弃：整层 `#asmFlingcard` 平移会把字块 mask 一起带走，洞与静止新字错位，「融化出字」消失，
> 且大色块横扫屏幕。由 15.3 路线1替代（外壳与字块分离）。保留记录如下：

- **撤销 15.1 的 `FLC_WHIP` 旁路**：`asmShouldWhip()` 不再对 flingcard 返回 true，
  同模板 flingcard→flingcard 恢复原「推镜 0.6s → 方块 → 逐字开洞 0.45s」；通用甩镜仍负责
  进入/离开 flingcard 的跨模板换句（`asmWhipBetween` + 克隆 `.fl` 全显补丁）。
- **新增「卡片甩出」**：常量 `FLC_CARD_FLING_DUR=0.32`、状态 `flcFlingTimer`，函数
  `flcResetFling / flcFlingCard`。`flcClearWall` 切好字块后调用 `flcFlingCard()`：
  把 `#asmFlingcard` 整个层（字块 + 巨型字水印）按通用甩镜同款随机 8 方向与
  `whipGapX/Y * min(VW,VH)` 位移，`translate(0,0) → (sx,sy)`，0.32s
  `cubic-bezier(.35,0,.85,1)`；新句留在 `#asm` 原位不动，开洞照常推进，被甩开的卡片
  逐步露出新句。`max(FLC_CLEAR_DUR, FLC_CARD_FLING_DUR)*1000+80` ms 后把层 transform/
  transition/will-change 复位；`flcClearAll` 先 `flcResetFling()`，避免提前换句时残留偏移。
- 此时旧句原文本已在推镜阶段隐藏（由方块/字块承载），所以「甩镜的旧内容」是卡片而非原句；
  新句不做位移（方案A观感：成卡 → 卡片甩走 + 原位开洞 → 新句落定）。


### 15.3 路线1落地（2026-12-28）：外壳甩出 + 字块原位融化（flingcard 重构）

主题「甩动」，把卡片拆成外壳与字块两层，互不干扰：

- **字块层保持原位锚字开洞**：`flcClearWall` 仍按字/字母切 `.flc-tile`、以字墨迹点为圆心
  0.45s 开洞、pad 收回；不做任何整体位移，所以融化出字与新句逐字严格对齐。
- **外壳层甩动**：到达时推镜到位的 `.flc-wall`（纯色底板 + 巨型字水印 + 外缘柔边）
  不再在 `flcClearWall` 开头移除，而是保留为 `shell`，`appendChild` 移到字块上方：
  - 常量 `FLC_SHELL_DUR=0.36`（0.36s 甩出）、`FLC_SHELL_DEG=20`（20°）、
    `FLC_SHELL_PIVOT='50% 0%'`（顶部中央枢轴，像挂牌被拨一下）；
  - 每次随机向左/右（`sdir=±1`）；在 `flcClearWall` 的 rAF 内按 `easeOutCubic` 旋转到
    `sdir*20°`，不透明度在时长的 0.72 倍内 smoothstep 淡到 0 即移除；字块开洞继续到
    0.45s 结束并清 shell。
  - 效果：外壳像挂卡被甩开、边甩边淡出，露出下面正在由字心向外融化开洞的字块，
    两种观感同时存在且不冲突；即使随机池里每句都触发，也不再影响原地换字。
- 上一版方案A的 `FLC_CARD_FLING_DUR / flcFlingTimer / flcResetFling / flcFlingCard`
  及 `flcClearWall` 里的整层位移调用已全部删除。
- 跨模板进出仍走通用甩镜（`asmWhipBetween`，旧句 `.fl` 全显补丁不变）。

### 15.4 暂时关闭高斯模糊（2026-12-28 00:xx，仅 flingcard）

为观察硬边效果，暂时把 flingcard 的两处高斯柔边清零（可随时恢复）：

- `FLC_EDGE_BLUR=0`（原 2.5）→ `FLC_EDGE_BAND=0`、新增 `FLC_EDGE_ON=(FLC_EDGE_BLUR>0)`；
  `FLC_EDGE_ON=false` 时 `flcMakeWall` 不给 `.flc-wall` 挂四边外轮廓 mask，`flcClearWall`
  的字块 mask 只挂 `flcHoleMask`，元素框也不外扩 E（逻辑框 = 元素框）。
- `FLC_CLEAR_BLUR=0`（原 4.0）→ `flcHoleMask` 走硬边分支：`Rh=Rmax*e`，
  `radial-gradient(circle, transparent Rh, black Rh+0.4px)`（0.4px 仅作抗锯齿；e=0 返回全实心
  gradient）。
- kwwall（`KWW_*`）未改。恢复：把两个常量填回 2.5 / 4.0，其余分支自动回到高斯柔边。

### 15.5 调试模式：关闭卡片，只留竖排 + 逐词摇晃（2026-12-28 00:xx）

- `asmDebugLock='flingcard'` 回调试模式（所有句强制 flingcard；池子仍保留 `'flingcard'`，解锁即回随机）。
- 新增 `const FLC_CARD=false`：关闭整张卡片（推镜 → 方块 → 逐字开洞）。`asmBuildFlingcard`
  开头 `flcClearAll() + flcSetZoom(false)`，跳过 `flcHost/flcGrow` 承接，`nextTarget=null`
  （不预造下一句壁纸），`flcTick` 无对象不动作；同模板换句直接重建正文（不甩镜、不硬切特效）。
- 保留：流式竖排整句全显、逐词左右交替倾斜摇晃（`asmPaint` 的 flingcard 分支与卡片无关）。
- 恢复：`FLC_CARD=true`。

### 15.6 词背卡片：词后同尺寸实心卡片，甩动最高点甩出露字（2026-12-28 00:xx）

按「甩卡片」主题，从整块大卡片改为**逐词卡片**（`FLC_CARD=false` 关闭推镜/方块/开洞）：

- **每个词一块同尺寸卡片**：`asmBuildFlingcard` 给每个非空格词（`.fl`）末尾插一个
  `<div class="flc-wcard">`；CSS `position:absolute; inset:0; z-index:2; border-radius:0;
  background:var(--awc1,var(--c1,#fff))`，尺寸 = 词盒（中文单字 25.3×24.4@22px），
  颜色与字同为主题色，盖住字 → 初始整句是一列实心长方形卡片。
- **最高点甩出**：`asmPaint` 的 flingcard 分支（只在 `FLC_WCARD` 且非 kwwall 时）在词倾斜
  峰值 `peakAt = min(t0 + TIP_DUR, fallAt)` 开始驱动卡片：`fu=(p-peakAt)/FLC_WCARD_FLY_DUR`，
  `fe = 1-(1-fu)^3`；`translate(dir*FLC_WCARD_FLY_DIST*fe, -FLC_WCARD_FLY_RISE*fe) rotate(dir*FLC_WCARD_FLY_ROT*fe)`，
  前 12% 保持不透明、之后 smoothstep 淡出（`fu>=1` 时 opacity 0 保持隐藏）。方向沿该词倾斜方向
  （每句首词向右、左右交替）。卡片随 `.fl` 一起倾斜；纯位置函数，回拖到峰值前卡片复位。
- 常量（已定版固化）：`FLC_WCARD=true`、`FLC_WCARD_FLY_DUR=1.2`（1200ms；Swift `flcWcardFlyMs=1200`，
  「外观→卡片甩出速度」菜单项已 `isHidden=true` 保留代码，`setFlcWcardFly(秒)` 仍可即时重算）、
  `FLC_WCARD_FLY_DIST=84`、`FLC_WCARD_FLY_RISE=16`、`FLC_WCARD_FLY_ROT=50`。
- **方向与摆动一致**：摆动 `rotate(dir*TIP_DEG)` 在顶部枢轴 50% 10% 下把词身带向 -dir 一侧，
  所以卡片位移取 `-dir * DIST`（向右摆的词卡片向左甩，等），自转仍顺摆动角方向 `dir * ROT`。
  Swift 属性 `flcWcardFlyMs`（默认 300，UserDefaults `flcWcardFlyMs`）→ `applyStyle` 注入
  `setFlcWcardFly(...)`。
- 保留：流式竖排全显、逐词倾斜摇晃（`transform-origin:50% 10%`）；推镜/大卡片/开洞仍关闭
  （`FLC_CARD=false`）。已定版：`asmDebugLock=null`，`flingcard` 在主歌/副歌随机池（两句连用受 sameRun 限制）；
  Swift 调试项「卡片甩出速度」隐藏，固化 1200ms。
- **卡片镂空正文（`FLC_WCARD_HOLLOW=true`）**：`flcCardHollowMask(w)` 用 3× canvas 生成
  「白底卡片 → destination-out 同字形」的 PNG mask，作为 `.flc-wcard` 的 `-webkit-mask-image/mask-image`
  （`mask-size:100% 100%`）。词盖在卡片下时洞透出同色正文=实心块；卡片甩离后洞透背景=空心字。
- **中文加粗（苹方 SC 600 + 每边 1.1px @22px，`FLC_CN_STROKE=1.1`）**：不靠 CSS 描边，而是
  `flcCardHollowMask` 内先画一张透明底白色字形 canvas（`fillText` + `strokeText`，
  `lineWidth = 2*FLC_CN_STROKE*(fpx/22)`，与 22px 基准等比缩放），再派生两份：
  ① 正文副本 `.flc-gcopy`（absolute inset:0，`background:currentColor`，用同一张字形 canvas 作
  mask；原 `.fl.flc-cn` 字体设 `-webkit-text-fill-color:transparent` 占位隐藏）；② 卡片镂空 mask
  （白底 destination-out 掉同一张字形 canvas）。两份同源逐像素一致，避免 canvas 与 DOM 字体
  栅格差异造成的「留边/暗缝」。仅汉字 `.flc-cn`（`tk.k==='c'`），英文/标点保持原样。
- **镂空只在甩出时挂上**：卡片静止时（`fu<=0`）不挂 mask，是纯实心整块（静止也挖洞会在洞边产生
  半透明合缝）；`asmPaint` 检测到 `fu>0` 才把 `w.cardMask` 挂到 `.flc-wcard`，回拖到 `fu<=0`
  清掉 mask 与位移，恢复实心。
- **甩镜离开时的方块拉长修复（2026-12-28）**：flingcard 跨模板换句走通用甩镜时，旧句
  `.flowline` 被 clone 到 `#asmDissolve`（或彩蛋 `#asmEggLayer`）。正文里的
  `position:relative` 只写在 `#asm .flowline .fl` 作用域，clone 后 `.fl` 退成
  `position:static`；词内的 `.flc-wcard` / `.flc-gcopy`（`position:absolute;inset:0`）
  改以整句 `.flowline` 为包含块，瞬间被拉成整句大小（实测词 25×24、卡片变 25×98）。
  修复：`#asmDissolve .flowline .fl, #asmEggLayer .flowline .fl` 补 `position:relative`
  （与正文一致），并补 `color:var(--awc1,var(--c1,#fff))` 与 `.flc-cn` 的
  `-webkit-text-fill-color:transparent`（克隆体中文同样走 `.flc-gcopy`，不叠双重字形）。

## 十六、尾奏落款（outro，2026-12-28）

最后一句有效歌词唱完（`p > vocalEnd`）之后，**若尾奏（`songDur - vocalEnd`）超过 5 秒**，
把前奏同一套曲目侧标请回来当落款——一首歌以歌名开场、以歌名收场。

- **数据**：Swift 歌词分支 `push` 补传 `dur: np.duration`（此前 `s.dur` 在 lyrics 态恒 0）；
  前端 `songDur` 全局由 render 存下。`vocalEnd` 为有效歌词边界（credits 行已被
  `analyzeKeywordsDual → stripLyricCreditLines` 从 lines 剔掉）。
- **门槛（`outroTitleEligible()`）**：`vocalEnd>0 && songDur>0 && (songDur-vocalEnd)>OUTRO_TITLE_MIN(5) && 歌名非空`。
  尾奏 ≤5 秒 / 时长未知 / 无歌名 → 不落款，只走收束淡出。
- **复用前奏侧标**：`#asmPrelude` 层 + `buildTrackStrip`（歌名大字逐字落位、歌手小字淡入），
  同位置（窗口右上）、同字体、同颜色 `--awc1/--awc2`。状态仍存 `asmPrelude`（前奏与尾奏时间不重叠），
  加标记 `isOutro=true`；`clock='pos'`、`p0 = vocalEnd + OUTRO_TITLE_DELAY(0.9)`；
  淡出沿用 prelude 的 `endsAt=songDur`（歌尾前 `PRELUDE_OUT_LEAD(0.9)` 起淡 `PRELUDE_OUT_DUR(0.6)`，
  淡完 `preludeClear`）。换句 / 切歌 / asmWipe 的 `preludeClear` 照常清掉。
  拖动回退到 `due` 之前时，已在演的尾奏侧标清掉，再越过 `due` 重新入场。
- **最后一句让位（`asmPaint` 的 outOp）**：
  - 有落款：最后一句在 `OUTRO_FADE_TITLE(1.2s)` 内直接退到 0（比原来 3 秒淡到 8% 快），
    0.9 秒时歌名侧标开始入场，交接重叠约 0.3 秒；
  - 无落款：照旧 `OUTRO_WINDOW(3s)` 淡到 8% 残影，`OUTRO_SINK_AT(3s)` 后再用
    `OUTRO_SINK_DUR(1.5s)` 沉到 0（收束，不再让 8% 残影挂到尾奏结束）。
- **接入点**：`render` 存 `songDur`；`asmPaint` 开头 `if(sec==='outro') outroTitleTick(p)`；
  函数 `outroTitleEligible / outroTitleTick` 放在 `preludeBuild` 之后。
- **已知边界**：kwwall（当前不在随机池）若被锁在最后一句，句尾仍会按 `nextT0=t1+1` 推镜成
  色块且等不到下一句开洞——属另一个待修项；flingcard 因 `FLC_CARD=false` 不受影响。

## 十七、hollowline 甩镜残留只留实心（2026-12-28）

- **现象**：中空灌入（hollowline）走甩镜换句、旧句被彩蛋留屏（`#asmEggLayer`）时，
  每个字显示成两份并排——外层 `.hl` 的描边空心字 + 内层 `.hl-fill` 的实心字。
- **根因**：旧句 clone 到消散层 / 彩蛋层后脱离 `#asm` 作用域，`#asm .hollowline-line .hl*`
  的选择器全失效：`.hl-fill` 丢掉 `position:absolute;left:0;top:0` 与 `-webkit-text-stroke:0`
  退成普通 inline 文字排在 `.hl` 后面，且继承外层描边，于是「两套字」。
  同时消散层没有 `.hollowline-line` 的基础样式，容器掉回 static，旧句不在列位。
- **修复（CSS，`#asmEggLayer .kwcard-line…` 块之后）**：残留层（`#asmDissolve` / `#asmEggLayer`）内
  - `.hollowline-line` 补 `position:absolute;left:0;top:0` 与基础字体（消散层同补）；
  - `.hl` 只留 `display:inline-block` 占位，描边/字色全透明（不再显影外层）；
  - `.hl-fill` 补回绝对叠放、`-webkit-text-stroke:0`、`transform:translateY(var(--dy,-0.2em))`，
    去掉渐变 clip 改成纯色实心：默认白、`.hl-pre` 黑、`.hl-kw` `var(--awc1,var(--c1,#fff))`；
    不再受 `--fill` 进度影响（灌满后的实心态）。
- **验证**：彩蛋留屏实测（hollowline→hollowline 同模板甩镜、eggP=1）旧句单列实心显示，
  不再两套字；普通甩镜中旧句从列位正常滑出；带关键词句分段色正常。

## 十八、两色对撞 duotone（2026-12-28，开发中·调试锁定）

**颜色维度第一个模板**：把封面取色从「一个主题色」扩成「主题色 + 第二主色（对撞色）」，
正文同屏两色。当前 `asmDebugLock='duotone'` 锁定调试，尚未进随机池。

- **双色取色（Swift `artworkColors(fromBase64:)`，取代原 `dominantColor`）**：
  沿用原采样（32×32、弃灰白黑、色相 24 桶、权重=饱和度×离中心距离）。
  - 主色：原规则不变（加权和最大桶的加权平均色）。
  - 第二色：排除主色桶 ±3 桶（±45°）的邻近色相后，剩余桶里取权重最大桶为簇心，
    并入其 ±1 桶一起加权平均；簇权重 < 主簇 12% 判为单色封面（secondary=nil）。
    亮度 < 0.30 时保色相往白混，抬到 0.30（深底可见）。
  - `artworkHex2`（新增，可空）随 `setArtworkColor(hex, altHex)` 推到前端；
    日志 `artwork color <主> alt=<次|->`。前端 `--awc3` = 第二色（回退：主色暗版 t.c2），
    `_kwRGB2` 缓存第二色 RGB。`--awc2` 语义不变（主色 42% 暗版）。
- **模板 v1（verse.html）**：正文词按出现顺序奇偶交替分给主题色 / 第二色（`el.style.color` 内联，
  压过 `.pend` 默认暗色）；入场/落位/未唱→唱到沿用 base 通用流程（从上往下落 + pend 态）；
  同模板换句走甩镜（`asmShouldWhip` 加入 duotone）；副歌 `.hot` 的 text-shadow 在 duotone 下关掉，
  免得两色被同一层主题色光晕染混。单色封面自动退化为同色系两档。
- **取色实测（合成封面）**：70% 红 + 30% 青 → `#ED5157 / #30ABA0`；单色 → secondary nil；
  红 + 橙（色相差 <45°）→ nil；3% 青 → nil；30% 深蓝 → `#424D65`（已提亮）；
  红+青+蓝 → 取权重更大的青。
- **离屏验证**：`setArtworkColor('#E63946','#2A9D8F')` + duotone 渲染，8 词颜色红/青交替、
  未唱 0.18 → 已唱 1，同模板换句甩镜正常；构建安装后 `/Applications/LyricPress.app` 含新代码。
- **待改**：颜色分配规则（奇偶交替只是起点）、关键词是否换另一色、光晕/描边、两色比例与节奏。

### 十八·补：duotone 独立重建（2026-12-28）

原 v1 搭在 base 通用流程（asmBuild 通用 loop 里按词序特判 + asmPaint 通用分支特判 + 挂 `.pend`），
属于「复制默认模板再改」；已整体拆成独立模板，不再触碰任何通用流程：

- **独立 build**：`asmBuildDuotone(baseX, base, metaIdx)`（在 `asmBuild` 的模板分派列表里，提前 return）。
  建自己的竖排流式容器 `.duo-line` + 每词一个 `.duo-ch`（英文词 `.duo-wd`、空格 `.duo-sp`），
  列位沿用 flow 的口径（贴字列中心线、整句垂直居中）；两色（主题色 / 第二主色，单色封面退化为
  `--awc2`）按词序奇偶交替内联 color；初始 opacity 0.18 待命。
- **独立 paint**：`asmPaintDuotone(p)`（`asmPaint` 开头分派后直接 return，不进通用循环）。
  只做两件事：逐词按 `starts[tk.a]` 从 0.18 经 easeOut 到 1（`DUO_LIT_DUR=0.16`，纯位置驱动）；
  尾奏淡出公式与公共逻辑一致（含 `outroTitleTick` 落款）。
- **入场全部交给甩镜**：`asmShouldWhip` 已登记 duotone；build 不写 transform、不挂 `.pend`、
  不读 `sx/sy`。旧句甩镜经 `asmClear` 的 clone 选择器新增 `.duo-line`，clone 时固化
  `writing-mode`（clone 列表加入 duo-line）；消散层 / 彩蛋层各有一块 `.duo-line / .duo-ch`
  残留样式（`#asmDissolve`、`#asmEggLayer`）。
- **样式独立**：`#asm .duo-line` 块自带字体/字号/字距；删掉 v1 对 `.hot` 的跨模板覆盖。
- **离屏验证**：待命 8 词 0.18 两色交替（红/青）；p=102.9 全亮 1；同模板换句甩镜
  （disKids=1、writing-mode=vertical-rl、新句 9 词）；彩蛋留屏（eggKids=1、竖排保持、40% 透明）；
  跨模板切 base（旧 .duo-line 在消散层竖排正常）；JS/Swift 语法校验通过，`./build.sh` 已安装。
- **待定**：双色作为其它模板的彩蛋（概率触发）方案未定，取色层暂保持全局双色入口。

### 十八·补2：彩蛋留屏旧句染第二色（方案 B，2026-12-28）

双色在其他模板的落点：**不换句换色、不整屏双色**（方案 A/C 不做），只在彩蛋留屏时
把那一句旧句整句染成封面第二主色。duotone 自己两色按词交替，留屏时不染（保持原样）。
其它模板的正文照旧只用封面主色，只有彩蛋留屏的旧句呈第二色，与正文主色形成新旧对照。

- **触发点**：`asmWhipAnimate` 的 `mode==='egg'` 分支，把旧句克隆从消散层搬进
  `#asmEggLayer` 时，逐个顶层元素调用 `recolorEggSentence(el)`；留屏旧句的模板名在
  `asmWhipAnimate` 开头就快照成 `eggPrevTpl`（避免回调期间换句把全局 `asmPrevTemplate` 改掉），
  `duotone` 跳过。普通甩镜/模板专属消散（消散层直接 remove）不染。
- **染色方式**：`recolorEggSentence` 遍历克隆子树，对 13 个内联颜色属性
  （color / textShadow / webkitTextStroke / webkitTextFillColor / backgroundColor /
  backgroundImage / boxShadow / 四边 borderColor / outlineColor）里的 `rgb()/rgba()`
  逐个找出 `altColorOf(r,g,b)` 换算；并在顶层克隆元素上覆写 `--awc1 / --awc2 / --awglow`
  为第二色版（mkPalette(_kwRGB2)），盖住残留层 CSS 里 `var(--awc1)` 的规则
  （如 hollowline 关键词实心的 `var(--awc1) !important`）。
- **映射规则（`altColorOf`）**：把颜色相对封面主色 `_kwRGB` 的 HSL 关系原样搬到第二主色
  `_kwRGB2` 上——色相偏移 dh 平移（`h_S + (h_c - h_P)`）、饱和度/亮度按 主色→第二色 的
  倍率缩放（`s_S*(s_c/s_P)`、`l_S*(l_c/l_P)`）；因此 anim 的整套派生色（±30°、亮/暗档、
  次要色）会精确对应到第二色用 `mkAnimPalette` 生成的同一套色。白/黑/灰（s<0.08）、
  近透明黑、极暗色（l<0.10）保持不动；单色封面（`_kwRGB2=null`）不染、行为同旧版。
  注意：本文件原有的 `hsl2rgb` 有 120° 通道错位、与 `rgb2hsl` 不互逆，映射单独用标准
  HSL 换算 `stdHsl2rgb`，避免映射后偏色。
- **离屏验证（合成色 `#E63946` 主 / `#2A9D8F` 次，固定甩镜方向让旧句落屏内）**：
  base/kwback/hollow/hollowline/kwcard/kwglow/glitch/flow/kwwall/flingcard 旧句全部 →
  `rgba(42,157,143,…)`（白/黑保留）；anim 旧句色变为 `(42,157,143)` 主题 +
  `(111,148,51)(148,88,51)(201,183,54)(113,103,30)` ≈ 第二色调色板；duotone 旧句保持
  红/青两色按词交替；单色封面不染无报错；throw 阶段旧句带第二色甩出、消散层清空；
  随机池 12 句压力测试 `__err=[]`。预览 `previews/egg_altcolor_preview.png`。
  `./build.sh` 已安装（`/Applications/LyricPress.app/Contents/Resources/verse.html` 含新代码）。
- **备注**：当前 `asmDebugLock='duotone'` 锁定中，duotone 留屏不染，所以锁定时看不到变化；
  回到随机池（或锁 base 等）后彩蛋留屏才见第二色。

### 十八·补3：彩蛋改色独立概率 + 调试菜单（2026-12-28）

- **独立概率**：新增 `eggRecolorP`（前端比例，默认 `0.50`；Swift `eggRecolorP` 百分比默认 50）。
  彩蛋改色不再「触发彩蛋必改」：`asmWhipAnimate` 的 `egg` 分支在搬旧句进 `#asmEggLayer` 时
  单独抽一次 `Math.random()<eggRecolorP`，整句同一次判定（`const recolorEgg`）；
  命中才调 `recolorEggSentence(el)`，未命中旧句保持原配色；duotone 仍跳过（它自己两色按词交替）。
  与 `eggP`（彩蛋触发概率）相互独立：`eggP` 决定是否触发彩蛋留屏，`eggRecolorP` 决定留屏后是否染第二色。
- **调试菜单**：Swift「外观」菜单新增可见项「彩蛋改色概率」（`eggRecolorProbItem`，
  `customEggRecolorP` / `presentEggRecolorPEditor` / `applyEggRecolorP`），填百分比、不设上下限，
  UserDefaults 键 `eggRecolorP`，`applyStyle` 推 `setEggRecolorP(...)`。原「彩蛋概率」项保持隐藏不变。
- **当前模板**：`asmDebugLock='duotone'` 保持，duotone 仍按词红/青交替，不受本次影响。
- **离屏验证**：`eggRecolorP=0` 留屏旧句保持主色 `rgba(230,57,70,…)`；`=1` 变为第二色
  `rgba(42,157,143,…)`；`__err=[]`；JS/Swift 校验通过；`./build.sh` 已安装，
  `/Applications/LyricPress.app` 资源与二进制均含新代码/菜单。

### 十八·补4：duotone 单色封面补对比色（2026-12-28）

- **背景**：当前在播《小步舞曲》（陈绮贞）封面取色 primary `#4C6A9C`、secondary=nil（单色封面）。
  原实现 `_kwRGB2=null` 时 duoB 退回 `--awc2`（主色同色相暗版），两色退化成同色系明暗差，
  视觉上像整句一个颜色，逐词交替看不出来。
- **改法（仅 duotone 模板内，不动全局取色/其他模板）**：`asmBuildDuotone` 中 `_kwRGB2` 为空时，
  用主色 `a` 推导对比色：`rgb2hsl(a)` 取 HSL，色相 +180°、饱和与明度不变，
  经 `stdHsl2rgb` 转回 RGB 作为 `duoB`；`_kwRGB2` 存在时仍用封面第二主色，逻辑不变。
  例：`#4C6A9C` → 互补 `(156,126,76)`（琥珀/棕）；红青双色封面保持 `#E63946 / #2A9D8F`。
- **验证**：离屏单色封面 `setArtworkColor('#4C6A9C')` + duotone：8 字颜色
  `rgba(76,106,156,.97)` / `rgba(156,126,76,.97)` 逐字交替、`__err=[]`；双色封面输出不变；
  JS/Swift 校验通过，`./build.sh` 已安装。预览 `previews/duotone_contrast_fallback.png`。

### 十八·补5：duotone 空格不参与奇偶计数（2026-12-28）

- **问题**：英文 token 序列是 `词 / 空格 / 词 / 空格…`，原 `asmBuildDuotone` 对所有 token 统一 `idx++`，
  结果单词全落偶数位拿主色、交替色全分给不可见的空格，相邻英文词看起来完全同色（复现
  `my yearning heart was stolen by you`：7 个词全为 `rgba(244,218,204,.97)`，空格拿互补浅蓝）。
- **改法（仅 duotone 建句循环）**：`tk.k==='sp'` 的空格固定用 `duoA` 且不递增 `idx`；
  只有可见词/字才 `idx++` 并奇偶交替。中文（按单字 token）原有交替不变。
- **验证**：英文 `my` 奶油 / `yearning` 浅蓝 / `heart` 奶油 … 逐词交替；中文红青逐字交替；`__err=[]`；
  JS 校验通过，`./build.sh` 已安装。预览 `previews/duotone_word_parity_en.png`。

### 十八·补6：duotone 播放进度改为「撞色章」（2026-12-28）

- **需求**：原进度只是逐词透明度 0.18 → 1 的点亮。改为方案 B「撞色章」：
  未唱 = 各自颜色的幽灵描边字（不占底色），唱到 = 该词瞬间压上一块自己颜色的实心色章、
  文字反色，带一次短促盖章回弹（scale 1.26 → 0.95 → 1，0.24s）。
- **实现（仅 duotone 模板）**：
  - `asmBuildDuotone` 不再写 `opacity`；每词内联四个颜色变量：
    `--dc` 章底色（本色实心）、`--dg` 幽灵字填充（alpha .33）、`--ds` 细描边（alpha .62，0.55px）、
    `--di` 章上墨色。墨色按底色相对亮度自动二选一（L>0.5 深墨 `rgb(18,18,18)`，否则白墨）。
    空格 `--dc` 等也写入但 CSS 对 `.duo-sp` 清零描边/内边距、不显影。
  - 色章留缝：`.duo-ch` 内边距 `.04em .12em`、纵向 margin `.05em 0`（相邻色章间距约 2.2px），
    border-radius `.10em`；`duo-wd` 保持整词一块章。奇偶色序、空格不占 index 仍沿用十八·补5。
  - `asmPaintDuotone` 只做 `p>=starts[tk.a]` 时切换 `.duo-lit`（空格跳过），
    盖章回弹由 CSS `@keyframes duoStamp` 负责；回拖进度自动收回幽灵态。移除 `DUO_LIT_DUR`。
  - 甩镜克隆进 `#asmDissolve` / `#asmEggLayer` 时补齐 `.duo-ch` 与 `.duo-ch.duo-lit` 样式，
    色章状态随 class 保留，残留层 `animation:none` 不重播回弹。彩蛋改色仍跳过 duotone。
- **验证**：离屏（红/青双色、浅色单色 `#F4DACC`）幽灵态/半唱/全唱、回拖 9.2→14.6、甩镜克隆、彩蛋留屏、
  连播 8 句压力 `__err=[]`；JS 校验通过；`./build.sh` 已安装。实机截图英文句已盖章（奶油/浅蓝章 + 深墨字），
  未唱词呈淡色幽灵字。预览 `previews/duotone_stamp_zh.png`、`previews/duotone_stamp_en.png`。

### 十八·补7：duotone 加入副歌随机池（2026-12-28）

- `ASM_POOL.chorus` 追加 `'duotone'`（副歌池共 9 个模板）；`verse` 池不含它。
- `asmDebugLock` 从 `'duotone'` 改回 `null`，回到按段落随机池抽取；需要再单独调试时可临时改回锁定名。
- `asmShouldWhip()` 原本已包含 duotone（同模板换句也走甩镜），无需改动；
  跨模板进出 duotone 时旧句 `.duo-ch` / `.duo-ch.duo-lit` 样式由消散层/彩蛋层规则保持。
- **验证**：离屏随机池分布 900 次副歌抽取各模板均匀（duotone 109 次），副歌连播 12 句无报错、
  过渡正常；verse 池 300 次无 duotone；JS 校验通过，`./build.sh` 已安装。

## 十九、错版重影 offsetghost（2026-12-28，新模板·已入主歌池）

- **命名**：`action/offset-ghost · verse`（内部标识 `offsetghost`）。
- **概念**：未唱的词显示成两套水平错开的色影——主色本体在左、封面第二主色影子在右，
  像印刷套印不准；唱到该词时两套色影对称收拢重合（带一次约 -22% 的小回弹），
  收成一颗干净的主色实心字。进度 = 整句由「错位双影」逐词「套准成清晰字」。
- **实现（从零新建，不动其他模板/排版）**：
  - 调试期锁定：`asmDebugLock='offsetghost'`（现已解除）；开发时临时硬锁模板用。
  - `asmBuildOffsetGhost`：独立竖排流式容器 `.og-line`（列位同正文列：贴窗口右缘字列中心线、
    整句垂直居中），每词 `.og-ch`（英文词 `.og-wd`、空格 `.og-sp`）。颜色：主色取 `_kwRGB`
    （回退 `--awc1`），第二色取 `_kwRGB2`，单色封面时用主色 HSL 色相 +180° 推互补色（仅本模板）。
    未唱态内联：`color=主色`、`transform: translateX(-half)`、`text-shadow: split 0 0 第二色`、
    `opacity .82`；`OG_SPLIT=0.12`（em，总错开距离 ≈ 2.64px @22px）。
  - `asmPaintOffsetGhost`：按 `p - starts[tk.a]` 在 `OG_SNAP=0.22s` 内逐帧算收拢因子
    `f=(1-k)^2*cos(k*π*1.7)`（1→0 并小幅越中线回弹）：本体 `translateX(-half*f)`、
    影子偏移 `split*f`（两套对称收拢）；`opacity` 在前 35% 由 .82→1；`k>=1` 清成
    `transform:none; text-shadow:none; opacity:1`；`k<=0` 还原错位双影（回拖自动重新错开）。
    含与公共一致的尾奏淡出 + 尾奏落款；入场/旧句甩出全交给甩镜（已加入 `asmShouldWhip`）。
  - 甩镜克隆：`asmClear` 克隆选择器与 writing-mode 固化列表已加 `.og-line`；
    `#asmDissolve` / `#asmEggLayer` 补 `.og-line` / `.og-ch` / `.og-sp` 基础样式（色影由 clone 内联保留）。
  - 彩蛋改色：`eggPrevTpl` 判断跳过 `duotone` 与 `offsetghost`（两者自带双色，不整句染第二色）。
- **验证**：离屏中文红/青、英文浅色单色封面 `#F4DACC` 的未唱（双影）/收拢中（含回弹反向）/
  全唱（主色实心）、回拖 9.4 复原双影、14.8→9.2→14.8、跨模板甩镜克隆（8 词 7 稳 1 影、vertical-rl）、
  彩蛋留屏（8 词状态保留、未被改色）、连续 8 句压力 `__err=[]`；JS 校验通过；
  `./build.sh` 已安装，实机日文句「静かに静かに心に降る」双影正常。
  预览 `previews/offsetghost_unsung.png`、`offsetghost_snap.png`、`offsetghost_en.png`。

### 十九·补1：offsetghost 改为「色散对焦」（2026-12-28）

- **需求**：让 offsetghost 真正用上双色，但不要奇偶交替换色；选定「色散对焦」方案。
- **改法（只动 offsetghost 的 build / paint 与三个常量；布局、列位、甩镜、彩蛋、尾奏不动）**：
  - 常量：`OG_SPLIT` 改为 `OG_SPREAD=0.10`（未唱时主色片 / 第二色片相对白芯的单侧偏移，em）；
    新增 `OG_RIM=0.045`（定焦后主色字外一圈第二色细边宽度，em，22px 字号约 1px）；`OG_SNAP=0.22` 不变。
  - **未唱（失焦）**：白芯 = 主色往白混 78%（`coreW = a + (255-a)*0.78`）居中不偏移；
    `text-shadow: -spread 0 0 主色, +spread 0 0 第二色`（0 模糊）做左右两片色散；`opacity .82`。
    不再用 `transform` 偏移本体（移除了旧的 -half / textShadow 双影写法）。
  - **对焦中（0<k<1）**：`f=(1-k)^2*cos(k*π*1.7)`（允许越过中线一次约 -22% 回弹）；
    两片影偏移 `∓spread*f` 收向白芯；白芯在最后 60% 用 smoothstep 从白芯染回主色；
    `opacity` 在前 35% 由 .82 升到 1。逐帧由播放位置驱动（暂停冻住、回拖复原）。
  - **定焦（k>=1）**：`color=主色` 实心；`text-shadow` = 四向 `rim`（±rim 0 / 0 ±rim）第二色细边，
    即主色实心字外一圈约 1px 的第二色边；`opacity 1`。
  - **回拖**：`k<=0` 自动回到白芯 + 左右色散两片；单色封面仍按主色 HSL +180° 推互补色（仅本模板）；
    彩蛋改色仍跳过 offsetghost（自带双色）。
- **验证**：离屏中文红/青与英文浅色单色封面 `#F4DACC` 的未唱（白芯粉 + 红左青右两片）/
  对焦中（已唱词主色+青细边、当前词淡芯、未唱词色散）/ 全唱（主色实心+青细边）；
  14.8→9.2→14.8 回拖复原；跨模板甩镜克隆（8 词 7 稳 1 影、vertical-rl）；彩蛋留屏状态保留；
  连续 8 句压力 `__err=[]`；JS 校验通过；`./build.sh` 已安装。
  预览 `previews/offsetghost_disperse_unsung.png`、`offsetghost_disperse_focus.png`、`offsetghost_disperse_en.png`。

### 十九·补2：offsetghost 关键词用第二主色（反向色版，2026-12-28）

- **需求**：方案 A —— 让第二主题色只落在每句关键词上：关键词整组色版反向，其余词保持不变。
- **实现（只动 asmBuildOffsetGhost 的逐词配色 + CSS 注释；paint 不变）**：
  - 关键词判定沿用 `kwS/kwE`：`isKw=(kwS>=0 && tk.b>kwS && tk.a<kwE)`（token 字符区间相交）。
  - 普通词：本体=主色、另一色=第二主色；未唱白芯=主色往白混 78%，text-shadow 左主色/右第二色；
    定焦 = 主色实心 + 第二色四向细边（rim 约 1px）。
  - 关键词：**反转**——本体=第二主色、另一色=主色；未唱白芯=第二主色混白 78%，左片第二色/右片主色；
    定焦 = 第二色实心 + 主色四向细边。英文整词沿用同一反转（整词一个 token 全部反向）。
  - 无关键词（`kwS<0` 或区间无效）整句按普通词处理；单色封面仍用主色 HSL +180° 推互补色（仅本模板）；
    彩蛋改色仍跳过 offsetghost，甩镜/回拖/尾奏逻辑不变。
- **验证**：离屏红色 `#E63946`/青 `#2A9D8F`、中文 kwS=1 kwE=3 未唱（风/掠白芯偏青、青影左红影右）与
  全唱（风/掠青实心+红细边，其余红实心+青细边）；无关键词场景全部主色；英文 `#F4DACC` kw=yearning
  反向（浅蓝实心+奶油细边）；回拖 14.8→9.2 复原关键词色散（2 kw + 6 普通）；跨模板甩镜克隆
  （8 词 2 kw 反向、7 稳 1 影、vertical-rl）；彩蛋留屏保留反向色；8 句压力 `__err=[]`；
  JS 校验通过；`./build.sh` 已安装。预览 `previews/offsetghost_kw_unsung.png`、
  `offsetghost_kw_full.png`、`offsetghost_kw_en.png`。

### 十九·补3：offsetghost 入主歌随机池（2026-12-28）

- **需求**：调试完成，把「错版重影」正式加入主歌随机池。
- **改动**：`asmDebugLock=null`（解除硬锁）；`ASM_POOL.verse` 追加 `'offsetghost'`
   （主歌 6 个：base/hollowline/kwback/kwcard/flingcard/offsetghost），副歌池不变。
- **验证**：JS 校验通过、`swiftc -typecheck` 通过、`./build.sh` 已安装；
  offsetghost 的甩镜、彩蛋跳过、关键词反转色版等逻辑不变。

## 二十、滚轮停字 odometer（2026-12-28，新模板·调试锁定）

- **命名**：`action/odometer · chorus`（内部标识 `odometer`）。草案名「方案 A · 滚轮停字」。
- **概念**：每个词是一个竖向滚轮窗口，里面竖叠三格（上一词 / 本词 / 下一词，取本句真实相邻词）。
  未唱：滚轮停在中途错位（本词向下滑出半格、上缘露出上一词一截）+ 模糊，颜色是封面第二主色；
  唱到：滚轮「咔」地滚到对准本词、中后段轻微过冲再回正，模糊归零，染回主色实心。
  整句进度 = 一排半滑模糊的滚轮逐个停稳。关键词两色反向（未唱主色、停稳第二主色）。
- **实现（从零新建，不动其他模板/排版）**：
  - 调试锁定：`asmDebugLock='odometer'`；尚未入 `ASM_POOL`（按约定调好后入副歌池）。
  - CSS：`.od-line` 竖排流式容器（列位同正文列：贴右缘字列中心线、垂直居中；`.od-line` 同一组规则
    同时覆盖 `#asm` / `#asmDissolve` / `#asmEggLayer`）。`.od-ch` 窗口 `overflow:hidden`，宽统一
    `1.25em`（容得下侧躺英文词的字厚）、高按词长；`.od-reel` 绝对定位 + `writing-mode:horizontal-tb`
    （关键：否则竖排里块流会横排，三格不竖叠），`.od-cell` 用 flex 居中；英文格 `.od-cw .od-glyph`
    `rotate(90deg)` 侧躺。
  - `asmBuildOdometer`：取主色 `_kwRGB`、第二主色 `_kwRGB2`（单色封面用主色 HSL+180° 推互补色）；
    canvas `measureText` 量英文侧躺词纵向长度（中文单字固定 `ceil(fs*1.15)` px 一格）；空格为
    `.od-sp` 占位（略过相邻词，高 .65em）；每词存 `odSt / odBaseY / odSlip / odU / odL`。
  - `asmPaintOdometer`：按 `starts[tk.a]` 逐帧驱动（暂停冻住、回拖复原）。`k=(p-sD)/OD_ROLL`：
    `k<=0` 错位态（`translateY=-prevH+OD_SLIP*fs`、`blur(OD_BLUR)`、第二色、opacity .82）；
    `k>=1` 停稳态（`translateY=-prevH`、无模糊、主色、opacity 1）；中间 `dy=slip*(1-k)^1.4*cos(kπ1.45)`
    （过冲约 -1.7px 再回正），模糊按 `(1-k)^2.2` 衰减，颜色在 k 25%~75% smoothstep 从第二色染到主色，
    opacity 前 40% 升到 1。关键词 `isKw=(kwS>=0 && tk.b>kwS && tk.a<kwE)` 两色反向（未唱主色、停稳第二色）。
  - 常量：`OD_ROLL=0.34`（停稳时长 s）、`OD_SLIP=0.30`（错位 em）、`OD_BLUR=1.2`（模糊 px）。
  - 集成：`asmShouldWhip` 加 `odometer`（入场/甩出全交给甩镜）；`asmClear` 克隆选择器与
    writing-mode 固化列表加 `.od-line`；彩蛋改色跳过 `odometer`（自带两色）；`asmPaint` 分派独立绘制。
  - 尾奏淡出 + `outroTitleTick` 同 duo/offsetghost。
- **验证**：离屏 `#E63946`/`#2A9D8F` 中文 8 字：未唱全为青（第二色）错位 `-19.4px`+blur1.2+op.82；
  全唱全为红（主色）`-26px` 无模糊；中途（p=11.5）前 2 字已停稳、第 3 字过冲 `-27px`、后 5 字未唱；
  关键词 kwS=1 kwE=3 未唱「风/掠」红、其余青，全唱「风/掠」青、其余红；英文
  `my yearning heart was stolen by you` 单色 `#F4DACC` 推出互补浅蓝，关键词 yearning 反向，
  7 词滚轮竖排对齐、侧躺词无裁切；回拖 14.8→9.5 全部复原错位态（8/8 odSt=0）；
  跨模板甩镜（odometer→base）克隆 `.od-line` 8 词、vertical-rl、状态色/位移原样保留；
  彩蛋留屏（eggP=1、eggRecolorP=1）落进 egg 层且保留红/青原色（未改染）；8 句中英混合压力
  `__err=[]`、单行不残留。JS 校验通过、`swiftc -typecheck` 通过、`./build.sh` 已安装。
  预览 `previews/odometer_zh_unsung.png`、`odometer_zh_mid.png`、`odometer_zh_full.png`、
  `odometer_kw_unsung.png`、`odometer_kw_full.png`、`odometer_en_unsung.png`、`odometer_en_full.png`。

### 二十·补1：odometer 改为水平右→左滑入、未唱隐藏、不虚化（2026-12-28）

- **需求**：进入方向改成从右往左；进入的部分不要虚化，直接隐藏。
- **改法（只动 odometer 的 CSS / build / paint / 常量）**：
  - 结构简化：窗口 `.od-ch` 里只放本词一格（取消上一词/下一词三格滚轮与 canvas 邻词测量）。
  - 未唱态：整词 `translateX(+OD_SLIDE*fs)` 藏在窗口右侧外（`overflow:hidden` 裁掉），
    窗口内看不到任何东西；无 blur、无残片。
  - 唱到：`OD_ROLL` 秒内从右往左滑入列位，`dx = x0*(1-k)^2*cos(kπ*1.15)`（中后段越位约 -2.5px
    再回正）；滑动中超窗部分由窗口硬裁，全程清晰（去掉 `filter:blur`、不再写 opacity）。
  - 双色：普通词滑入时第二主色 → 停稳主色；关键词反向（滑入主色 → 停稳第二主色）；
    颜色在 k 25%~75% smoothstep 过渡；单色封面仍按主色 HSL+180° 推互补色。
  - 常量：`OD_ROLL=0.34`（时长 s）、`OD_SLIDE=1.35`（未唱藏到窗口右侧外的水平偏移 em）；
    删除 `OD_SLIP` / `OD_BLUR`。
  - 集成不变：甩镜、消融克隆、彩蛋跳过改色、尾奏淡出、列位与占位宽高都不变（隐藏态不跳）。
- **验证**：中文未唱 8/8 全 `translateX(29.7px)`（窗口空白）；p=11.30 时前两字已停稳红字、
  第 3 字从右滑入中 `translateX(18.63px)` 左半截清晰可见（无 blur）、其余全藏；p=11.47 第 3 字
  越位 `translateX(-2.57px)` 色 `rgb(209,68,78)`；全唱 8/8 `translateX(0)` 主色红。关键词两色
  反向（全唱 风/掠 青、其余红；末态截图与改前一致）。英文单色 `#F4DACC` 未唱全藏、全唱 7 词
  对齐侧躺（`yearning` 反向浅蓝）。回拖 14.8→9.5 全部复原隐藏态（bad=[]、odSt 全 0）；
  跨模板甩镜克隆、彩蛋留屏（保留原色、opacity 0.4）、8 句压力 `__err=[]` 均通过；
  JS 校验通过、`swiftc -typecheck` 通过、`./build.sh` 已安装。
  预览更新 `previews/odometer_*.png`（新增 `odometer_zh_entry.png`、`odometer_kw_entry.png`）。

### 二十·补2：odometer 入主歌随机池（2026-12-28）

- **需求**：模板调试完成，加入主歌随机池。
- **改动**：`asmDebugLock=null`（解除硬锁）；`ASM_POOL.verse` 追加 `'odometer'`
   （主歌 7 个：base/hollowline/kwback/kwcard/flingcard/offsetghost/odometer），副歌池不变。
- **验证**：JS 校验通过、`./build.sh` 已安装；滑入/隐藏/关键词反向/甩镜/彩蛋逻辑不变。

## 二十一、半调网点 halftone（2026-12-28，新模板·调试锁定）

- **命名**：`action/halftone · chorus`（内部标识 `halftone`）。草案名「方案 A · 半调网点」。
- **概念**：整句字由半调网点构成，像孔版/报纸打样。每个词叠两层同字：底层「粗网点打样」、
  上层「墨层叠印」。未唱 = 底层粗网点（点距 `HT_COARSE` em）+ 未印实色，看起来没印实；
  唱到 = `HT_DENS` 秒内墨层叠上来、网点点距从粗一路收紧到细（`HT_COARSE → HT_FINE`），
  收满 = 实心字。整句是一排字从粗网点打样逐个印实。
  双色：普通词未唱第二主色 → 停稳主色；关键词两色反向（未唱主色 → 停稳第二主色）；
  单色封面按主色 HSL+180° 推互补色。
- **实现（从零新建，不动其他模板/排版）**：
  - 调试锁定：`asmDebugLock='halftone'`；尚未入 `ASM_POOL`（按约定调好后入副歌池）。
  - CSS：`.ht-line` 竖排流式容器（列位同正文列：贴右缘字列中心线、垂直居中；同一组规则
    同时覆盖 `#asm` / `#asmDissolve` / `#asmEggLayer`）。`.ht-ch` 内叠 `.ht-base` / `.ht-ink`
    两层 `.ht-t`；两层 `color / -webkit-text-fill-color: transparent` +
    `-webkit-background-clip: text`，把网点裁进字形。`.ht-ink` 绝对定位叠在底层上，
    初始 `opacity:0`。`.ht-sp` 占位（竖排空格，px 宽高内联）。
  - `asmBuildHalftone`：取主色 `_kwRGB`、第二主色 `_kwRGB2`（单色封面用主色 HSL+180° 推互补色）；
    点阵 `radial-gradient(circle at 50% 50%, 色 0 54%, transparent 55%)` 平铺，点距 =
    `fs*HT_COARSE`；每词存 `htSt / baseL / inkL / htInk / htBg / htCoarse / htFine`。
  - `asmPaintHalftone`：按 `starts[tk.a]` 逐帧驱动（暂停冻住、回拖复原）。
    `k=(p-sD)/HT_DENS`：`k<=0` 粗网点态（底 op1、墨 op0、墨层恢复网点底）；
    `k>=1` 实心态（底 op0、墨 op1、`backgroundImage:none` + `backgroundColor:停稳色`，
    仍靠 `background-clip:text` 只留字形）；中间：底层前 34% 融掉、墨层 4%~36% 淡入，
    墨层点距 `HT_COARSE + (HT_FINE-HT_COARSE)*k^0.85` 收紧。
  - 常量：`HT_DENS=0.46`（印实时长 s）、`HT_COARSE=0.21`（未唱粗网点间距 em）、
    `HT_FINE=0.085`（叠印末段细网点间距 em）。
  - 集成：`asmShouldWhip` 加 `halftone`；`asmClear` 克隆选择器与 writing-mode 固化列表加
    `.ht-line`；彩蛋改色跳过 `halftone`（自带两色）；`asmBuild` / `asmPaint` 分派独立函数；
    尾奏淡出 + `outroTitleTick` 同 duo/offsetghost/odometer。
- **验证**：离屏 `#E63946`/`#2A9D8F` 中文 8 字：未唱 8/8 底 `opacity:1`（第二色粗网点
  `4.62px` 平铺）、墨层 `opacity:0`；`p=11.0` 第 1 字已实心红、第 2 字红网点收紧中
  （点距约 `2.6px`）、其余青粗网点；`p=15.0` 8/8 实心红（底 0、墨 1、纯色红）。
  关键词 kwS=1/kwE=3：未唱「风/掠」红粗网点、其余青粗网点；全唱「风/掠」青实心、其余红实心。
  英文 `my yearning heart was stolen by you` 单色 `#F4DACC` 推出互补浅蓝，7 词侧躺竖排，
  关键词 yearning 反向，`p=15.5` 全实心无裁切。回拖 15.0→9.5 8/8 复原粗网点态
  （底 op1、墨 op0、网点底恢复）；跨模板甩镜（halftone→base）克隆 `.ht-line` 8 词、
  vertical-rl、实心层 `background-color`/`background-clip:text` 原样保留；彩蛋留屏
  （eggP=1、eggRecolorP=1）落进 egg 层、整句 op0.4 且原两色保留未改染；8 句中英混合压力
  `__err=[]`、单行不残留。JS 校验通过、`swiftc -typecheck` 通过、`./build.sh` 已安装。
  预览 `previews/halftone_zh_unsung.png`、`halftone_zh_mid.png`、`halftone_zh_full.png`、
  `halftone_kw_unsung.png`、`halftone_kw_full.png`、`halftone_en_unsung.png`、`halftone_en_full.png`。

### 二十一·补1：halftone 关键词单独放大 + 调试倍率菜单（2026-12-28）

- **需求**：把 halftone 关键词单独放大一些；倍率由用户在调试菜单里自己调。
- **前端**：
  - CSS：`#asm .ht-line .ht-ch.ht-kw{font-size:calc(var(--fs,22px) * var(--htkw,1.4))}`；
    甩镜/彩蛋克隆层同样补 `#asmDissolve/#asmEggLayer .ht-line .ht-ch.ht-kw` 同款字号规则，
    保证甩出时关键词不缩回正文大小。关键词 token 加类 `ht-kw`（判定仍为 kwS/kwE 字符区间）。
  - 全局 `let htKwScale=1.4`；`setHtKwScale(v)` 写根变量 `--htkw`，若当前是 halftone
    则调 `htRecenterLine()` 按新宽高重算整句列位（水平贴右缘字列中心、垂直居中），即时生效。
  - 放大只改字号，不改网点半径/点距（同一印刷网屏，大字只是落更多点）；关键词反向配色不变。
- **Swift**：
  - 新增 `htKwScalePct: Int = 140`（UserDefaults 键 `htKwScalePct`），「外观」菜单可见项
    「半调关键词倍率」（`htKwScaleItem`），`customHtKwScalePct` / `presentHtKwScaleEditor` /
    `applyHtKwScalePct`（下限 10% 防字号消失）；`applyStyle` 推 `setHtKwScale(pct/100)`。
- **验证**：默认 1.4×：关键词字号 30.8px（正文 22px）、宽 35.4（正文 25.3）、中心线仍对齐
  列位中心（1388.95 两侧一致）；中文未唱/全唱、英文 `yearning` 整词放大且列位居中；
  菜单等效调用 `setHtKwScale(1.8)` 实时生效（关键词 39.6px、整句高 213.1→231.2 重居中）；
  甩镜克隆层关键词保持 30.8px；JS 校验、`swiftc -typecheck`、`./build.sh` 通过。
  预览更新 `previews/halftone_kw_unsung.png`、`halftone_kw_full.png`、`halftone_en_unsung.png`。

### 二十一·补2：halftone 入主歌+副歌随机池、调试项全部固化（2026-12-28）

- **需求**：固化之前的 debug；把 halftone 加入主歌、副歌随机池；跑起 app。
- **固化（按第十节规范：值写进 Swift 初值、菜单项 `isHidden = true`，代码保留）**：
  - `eggRecolorP` 50 → 40（用户调定的存值）、`htKwScalePct` 140 → 160（同上）、
    `nlGlowPct` 100（维持）。「彩蛋改色概率」「半调关键词倍率」「DVD光晕大小」三项菜单隐藏，
    `refresh()` 里恒隐藏；`applyStyle` 照旧推送这三个值。至此「外观」菜单不再有可见 debug 项。
- **入池**：`ASM_POOL.verse` 与 `ASM_POOL.chorus` 各追加 `'halftone'`
  （主歌 8 个：base/hollowline/kwback/kwcard/flingcard/offsetghost/odometer/halftone；
   副歌 10 个：base/kwback/anim/glitch/kwcard/kwglow/hollowline/flingcard/duotone/halftone）；
  `asmDebugLock=null`。halftone 的甩镜、彩蛋跳过改色、关键词放大 `--htkw` 等逻辑不变。
- **验证**：JS 校验、`swiftc -typecheck`、`./build.sh` 通过并已启动 `/Applications/LyricPress.app`。

### 二十一·补3：取消霓虹灯（kwglow）强制三连（2026-12-28）

- **需求**：取消随机池里 kwglow 抽到就固定连三句的逻辑。
- **改动**：`pickAsmTemplate` 删除 `kwGlowLock` 锁定（抽中 kwglow 时置 2 再补两句、以及锁定分支强制 kwglow）；
  同时去掉「连续两句相同强制换」规则里对 kwglow 的豁免。现在 kwglow 与其他模板一致：
  按副歌池正常随机，最多连续两句，第三句由规则强制换掉。副歌池仍含 `kwglow`。
- **验证**：JS 校验、`./build.sh` 通过；安装包内无 `kwGlowLock` 残留，app 已重新启动。

## 二十二、DVD 无歌词歌名双色（前 2/3 主题色，后 1/3 第二主题色）（2026-12-28）

- **需求**：DVD 弹跳模式（无歌词曲目侧标）的歌名做成双色：前 2/3 字主色，后 1/3 字第二主题色。
- **改动（只动 `#asmNoLyric` 层）**：
  - `noLyricShow`：`buildTrackStrip` 后按最终字符数（含截断省略号）取
    `splitC = max(1, round(n * 2/3))`，下标 `splitC..n-1` 的 `.pre-ch` 内联 `color` 写第二主题色
    （`_kwRGB2`，封面第二主色；单色封面按主色 HSL +180° 推互补色，与 duotone/offsetghost/odometer/halftone 一致）。
    前 `splitC` 字沿用 `--awc1` 主题色。
  - CSS：把 `#asmNoLyric .pre-title` 的 `text-shadow` 外发光挪/复制到逐字 `.pre-ch` 上
    （`currentColor` 解析为每个字自己的颜色），后 1/3 字的光晕跟着变第二主题色，主色字仍主色光晕。
  - 歌手小字（`.pre-artist`）、弹跳、缩放、光晕随音频电平、入场逐字落位均不变。
- **验证**：离屏 `#E63946`/`#2A9D8F` 标题「夜风掠过霓虹街角」(8 字)：前 5 字
  `rgba(230,57,70,.97)`、后 3 字 `rgb(42,157,143)` 且各自 `text-shadow` 取自身颜色；
  单色 `#F4DACC` 英文歌名推出互补 `rgb(204,230,244)` 落在后 1/3 段（17 字符切点 11）。
  JS 校验、`./build.sh` 通过，app 已重启；预览 `previews/dvd_title_duotone.png`。

## 二十三、翻牌立起 flipup（2026-12-28，新模板·调试锁定）

- **命名**：`action/flipup · chorus`（内部标识 `flipup`）。草案名「方案 B · 翻牌立起」。
- **概念**：每个词是一块绕底边翻动的立牌。未唱 = 字牌向后仰倒 `FU_TILT` 度（约 -78°），
  正面几乎看不到、牌面压暗到 `FU_DIM`，只剩底边第二主题色短条当「厚边」一线亮边；
  唱到 = `FU_FLIP` 秒内翻正立起（easeOutBack 过冲回弹，中段越过垂直面约 4~5° 再回正），
  字色染成停稳色实心，底边第二色短条留下当字底短投影。
  两色 = 封面主题色 + 第二主色；单色封面按主色 HSL+180° 推互补色。
  普通词未唱第二主色 → 停稳主色；关键词两色反向（未唱主色 → 停稳第二主色）。
- **实现（从零新建，不动其他模板/排版）**：
  - 调试锁定：`asmDebugLock='flipup'`；尚未入 `ASM_POOL`（按约定调好后入副歌池）。
  - CSS：`.fu-line` 竖排流式容器（列位同正文列：贴右缘字列中心线、垂直居中；同一组规则
    覆盖 `#asm` / `#asmDissolve` / `#asmEggLayer`）。`.fu-ch` 内 `.fu-card`（绕底边
    `transform-origin:50% 100%` 的可翻字牌，`z-index:1`）+ `.fu-edge`（底边第二色短条，
    `width:0.86em;height:0.11em;z-index:0`）。`.fu-sp` 空格占位。
  - `asmBuildFlipUp`：取主色 `_kwRGB` / 第二主色 `_kwRGB2`（单色封面 HSL+180°）；每词
    内联未唱初态：`card.style.transform='perspective(fs*FU_PERSP) rotateX(FU_TILT)'`、
    `card.style.color=未唱色`、`card.style.opacity=FU_DIM`、`edge.style.background=第二色`；
    存 `fuSt / fuU / fuL / fuPersp`；列位同 halftone/offsetghost。
  - `asmPaintFlipUp`：按 `starts[tk.a]` 逐帧驱动（暂停冻住、回拖复原）。`k<=0` 后仰态；
    `k>=1` 立正（rotateX(0)、停稳色、opacity 1、edge opacity .85）；中间 easeOutBack
    `e=1+c3*(k-1)^3+c1*(k-1)^2`（`c1=FU_OVER`）、`ang=FU_TILT*(1-e)`，字色在 k 25%~75%
    smoothstep 过渡，牌面透明度 / 厚边透明度同步收。
  - 常量：`FU_FLIP=0.38`（翻正时长 s）、`FU_TILT=-78`（后仰角°）、`FU_DIM=0.50`
    （未唱牌面淡显比例）、`FU_OVER=1.45`（回弹过冲）、`FU_PERSP=5.5`（透距 / 字号）。
  - 集成：`asmShouldWhip` 加 `flipup`；`asmClear` 克隆选择器与 writing-mode 固化列表加 `.fu-line`；
    彩蛋改色跳过 `flipup`（自带两色）；`asmBuild` / `asmPaint` 分派独立函数；尾奏淡出 +
    `outroTitleTick` 同 duo/offsetghost/odometer/halftone。
- **验证**：离屏 `#E63946`/`#2A9D8F` 中文 8 字：未唱 8/8 `rotateX(-78deg)`、牌面
  `rgb(42,157,143)` opacity .5、厚边 `rgb(42,157,143)` op .95；`p=10.9` 第 1 字已立正红、
  第 2 字过冲 `rotateX(4.37deg)` 红、后 6 字后仰；`p=14.8` 8/8 立正 `rotateX(0deg)` 红字
  + 字底青短条；关键词 kwS=1/kwE=3 未唱「风/掠」红、其余青，全唱「风/掠」青、其余红；
  英文 `my yearning heart was stolen by you` 单色 `#F4DACC` 推出互补色、7 词侧躺对齐、
  yearning 反向；回拖 14.8→9.5 8/8 复原后仰态（bad=[]）；跨模板甩镜（flipup→base）克隆
  `.fu-line` 8 词、vertical-rl、字牌 `inline-block`/底边枢轴/transform/颜色/厚边原样保留；
  彩蛋留屏（eggP=1、eggRecolorP=1）落进 egg 层 op0.4、保留原两色未改染；8 句中英混合压力
  `__err=[]`、单行不残留。JS 校验、`swiftc -typecheck`、`./build.sh` 通过并已安装重启。
  预览 `previews/flipup_zh_unsung.png`、`flipup_zh_mid.png`、`flipup_zh_full.png`、
  `flipup_kw_full.png`、`flipup_en_unsung.png`、`flipup_en_full.png`。

## 二十四、翻板下落 flipdown（2026-12-28，新模板·调试锁定）

- **命名**：`action/flipdown · chorus`（内部标识 `flipdown`）。从零新建，`asmDebugLock='flipdown'`，
  尚未入 `ASM_POOL`。和 flipup 是镜像：翻转轴在词的顶边（`transform-origin:50% 0%`），
  无任何铰链条/厚边，只有字在翻。
- **概念**：像展开一卷纸。每个词的牌面未唱时绕顶边后仰 `FD_TILT=-90°` 躺平（朝上，
  正面完全看不到字），并且整张牌上移一格叠在上一词的位置；唱到后 `FD_FLIP` 秒内
  从上一词那一格翻落并下滑到自己的格子（位移 smoothstep 同步），前 `FD_FALL` 段
  加速下坠，越过垂直面过冲到 `FD_OVER=5°` 后阻尼回弹归零（一次轻回弹）。
  于是竖列从上到下依次翻落展开，后面的词依次从上一词的位置翻下来。
- **两色**：封面主题色 `_kwRGB` + 第二主色 `_kwRGB2`（单色封面 HSL+180° 推互补）。
  普通词未唱第二色 → 停稳主色；关键词两色反向（未唱主色 → 停稳第二色）。
  字色在 k 25%~75% smoothstep 过渡，牌面 opacity 从 `FD_DIM` 升到 1。
- **实现**：
  - CSS：`.fd-line` 竖排流式容器（列位同正文列：贴右缘字列中心线、垂直居中，
    同一组规则覆盖 `#asm` / `#asmDissolve` / `#asmEggLayer`）；`.fd-ch` 内只有
    `.fd-card`（`position:relative;display:inline-block;transform-origin:50% 0%`），
    无 edge/hinge 节点；`.fd-sp` 空格占位。
  - `asmBuildFlipDown`：先无 transform 建好全部词，量出相邻词牌面 top 差值作
    `fdPitch`（整张牌要从上一词下滑到自己格子的距离）；再内联未唱初态
    `perspective(fs*FD_PERSP) translateY(-fdPitch) rotateX(FD_TILT)`、
    未唱色、`opacity=FD_DIM`。列位同 halftone/flipup。
  - `asmPaintFlipDown`：按 `starts[tk.a]` 逐帧驱动（暂停冻住、回拖复原）。
    `k<=0` 未唱态；`k>=1` 落定（`rotateX(0)`、无位移、停稳色、opacity 1）；
    中间：`k<FD_FALL` 时 `ang=FD_TILT+(|FD_TILT|+FD_OVER)*(k/FD_FALL)^2.2`，
    之后 `ks=(k-FD_FALL)/(1-FD_FALL)`、`ang=FD_OVER*(1-ks)^2*cos(ks*π)`；
    位移 `ty=-fdPitch*(1-smoothstep(k))`；颜色 smoothstep、opacity 同步。
  - 常量：`FD_FLIP=0.42`、`FD_TILT=-90`、`FD_OVER=5`、`FD_FALL=0.78`、
    `FD_DIM=0.55`、`FD_PERSP=5.5`。
  - 集成：`asmShouldWhip` 加 `flipdown`；`asmClear` 克隆选择器 / writing-mode 固化列表加
    `.fd-line`；彩蛋改色跳过 `flipdown`；`asmBuild` / `asmPaint` 分派独立函数；
    尾奏淡出 + `outroTitleTick` 同 flipup。
- **验证**：中文 8 字 `#E63946`/`#2A9D8F`：未唱 8/8 `rotateX(-90deg)` 无任何可见字形
  （快照空白）、除首词外均带 `translateY(-24.38px)`、关键词「风/掠」未唱红其余青；
  `p=10.9` 第 1 字落定红、第 2 字 `rotateX(-25deg)` 半翻；`p=10.96` 第 2 字过冲
  `rotateX(4.1deg)`；`p=11.4` 第 3 字开始从第 2 字位置翻落；全唱 8/8 `rotateX(0)`，
  普通词红、关键词「风/掠」青；英文 `my yearning heart was stolen by you` 7 词侧躺，
  各自 pitch 按词宽计算；单色 `#F4DACC` 互补色推导；回拖 14.8→9.5 复原（bad=[]）；
  跨模板甩镜（flipdown→base）克隆 `.fd-line` 8 字、vertical-rl、`inline-block`、
  顶边枢轴、transform/颜色保留；彩蛋留屏保留两色；8 句中英混合压力 `__err=[]`。
  JS 校验、`swiftc -typecheck`、`./build.sh` 通过并安装重启。
  预览 `previews/flipdown_zh_unsung.png`、`flipdown_zh_mid.png`、`flipdown_zh_cascade.png`、
  `flipdown_zh_full.png`、`flipdown_kw_full.png`、`flipdown_en_unsung.png`、`flipdown_en_full.png`。

### 二十四·补1：去掉下滑位移，逐词绕上一词底边/自身顶轴原地翻落

- **反馈**：初版整张牌「上移一格再同步下滑」看起来像字从上往下滑，不是想要的翻板。
- **改动**：`asmBuildFlipDown` 删除 `fdPitch` 测量与全部 `translateY`，未唱初态直接
  `perspective(fs*FD_PERSP) rotateX(FD_TILT)`；`asmPaintFlipDown` 的 `ty/tk` 位移删除，
  只写 `rotateX(ang)`。现在每张牌的顶轴就落在上一词的最下边（竖列里牌面首尾相接），
  第 1 词绕自己顶边翻下，第 2 词从第 1 词最下方那条轴翻下，依次接续，不滑动、不叠压上一词。
  `asmBuildFlipDown` 也不再需要先量尺寸再设初态。
- **验证**：中文 `p=10.9` 第 2 字在原位 `rotateX(-25.36deg)`（无 translate）；`p=10.96`
  过冲 `rotateX(4.1deg)`；`p=11.4` 第 3 字「掠」贴在第 2 字「风」正下方以顶边为轴
  `rotateX(-72.96deg)` 翻出；未唱 8/8 `rotateX(-90deg)` 无位移；全唱 8/8 `rotateX(0)`；
  回拖 14.8→9.5 复原（bad=[]，已按无位移规则校验）；8 句压力 `__err=[]`；预览已覆盖
  `previews/flipdown_zh_mid.png`、`flipdown_zh_cascade.png`、`flipdown_zh_full.png`。
  待重新 `./build.sh` 安装重启。

### 二十四·补2：负形卡片 + 空心字

- **需求**：字改成「负形的卡片空心字」。
- **改动（只动 flipdown 自己的 `.fd-card`）**：
  - 每词变成一块实心色牌：`.fd-card` 加 `padding:.11em .14em;border-radius:.12em;line-height:1.02;`
    `font-weight:800`；字改成空心：`-webkit-text-fill-color:transparent` +
    `-webkit-text-stroke:.028em currentColor`（`currentColor` 即对面色描边）。
    卡片沿竖列紧挨（实测中文牌高 29.2px、相邻 top 差 29.2px，无空隙），顶轴仍落在上一词底边。
  - 颜色语义：`card.style.backgroundColor` = 牌底色（未唱色→停稳色），`card.style.color` =
    空心描边色（对面色：停稳色→未唱色）；普通词未唱牌底第二色+描边主色 → 落定牌底主色+描边第二色；
    关键词整组反向。`asmPaintFlipDown` 中段同时插值 backgroundColor 与描边色。
  - 甩镜/彩蛋克隆层 CSS 同步加 padding、圆角、透明字芯与描边；克隆内联底色/描边色随 clone 保留。
- **验证**：中文 8 字 `#E63946`/`#2A9D8F`：全唱 8 张红牌 + 青色空心字；关键词 kwS=1/kwE=3
  牌底/描边整组反向（「风/掠」青牌红空心字）；中途 `p=10.9` 第 2 张牌 `rotateX(-25.36deg)`
  处于牌底/描边插值色；`p=10.96` 过冲 `4.1deg`；`p=11.4` 第 3 张牌贴第 2 张下方翻落；
  英文 7 词各自成红牌 + 青空心字；单色封面推导互补色不变；回拖 14.8→9.5 8/8 复原（bad=[]）；
  甩镜 clone 保持竖排/顶轴/底色/描边/transform；彩蛋层保留原牌底色与描边色；
  8 句中英混合压力 `__err=[]`。JS 校验、`swiftc -typecheck`、`./build.sh` 通过并安装重启。
  预览 `previews/flipdown_zh_full.png`、`flipdown_kw_full.png`、`flipdown_zh_mid.png`、
  `flipdown_zh_cascade.png`、`flipdown_en_full.png` 已更新。

### 二十四·补3：字芯完全透明（蒙版挖空）+ 卡片省略空格

- **需求**：字中间完全做透明（负形卡片中空字）；卡片式排布省略空格。参考甩卡片
  `flcCardHollowMask` 的离屏 canvas 做法。
- **改动**：
  - **省略空格**：`asmBuildFlipDown` 中 `if(tk.k==='sp') continue;`，不再创建 `.fd-sp`
    占位（`.fd-sp` CSS 同步删除）；中英混排牌与牌紧挨（英文 7 词卡片高度首尾相接，
    如 my 272.5+34.8 → yearning 307.3）。
  - **牌面镂空 mask**：每个 `.fd-card` 在未旋转状态量出尺寸，`fdBuildMasks(card)`
    用离屏 canvas（S=3）：白底整块铺满 → `destination-out` 擦掉字形（中文按
    `.fd-txt` 隐藏字样的 computed 字体/字号/字重绘制，单字居中；英文整词绕牌面中心
    顺时针转 90°；多字 token 用 Range 逐字定位）→ PNG data URL 挂
    `-webkit-mask-image/mask-image`，`mask-repeat:no-repeat; mask-size:100% 100%`。
    于是字形处是**完全透明洞**，直接透出底下画面（不再只是牌底色）。
  - **外侧描边圈**：`.fd-rim`（absolute inset 0，`background:currentColor`）叠同样
    的 canvas 描边 mask：`strokeText`（`lineWidth=2*FD_RIM*fs*S`，round join）后
    `destination-out` 擦掉字形内部，只剩轮廓外侧半圈。新增常量 `FD_RIM=0.018`（em，
    22px 时约 0.4px；设 0 则隐藏 rim、纯镂空）。字芯不被描边填住，完全透明。
  - 牌底色/描边色仍由 `asmPaintFlipDown` 写 `card.style.backgroundColor` 与
    `card.style.color`（rim 走 currentColor），翻落中段插值、回拖复原逻辑不变；
    `.fd-txt` 只留 `visibility:hidden` 撑尺寸。克隆层 CSS 同步补 `.fd-txt/.fd-rim/
    mask-repeat/size`；内联 mask data URL 随 clone 保留。
- **验证**：中文全唱：8 张红牌 + 青色 rim + 字形内透出条纹/渐变背景（字芯完全透明）；
  关键词「风/掠」整牌反向（青牌红 rim）；`p=10.9` 第 2 牌 `rotateX(-25.36deg)` 翻动中
  镂空/rim 随 3D 变换正常；`p=10.96` 过冲；`p=11.4` 第 3 牌贴第 2 牌下方 `-72.96deg`；
  英文 7 词 90° 侧躺镂空、卡片首尾紧挨（无空格缝）；单色 `#F4DACC` 牌底/rim 取
  互补色；未唱 8/8 `rotateX(-90deg)` 不可见；回拖 14.8→9.5 `bad=[]`；甩镜 clone
  保留竖排/顶轴/底色/color 与两套 mask（`maskRepeat:no-repeat`、`maskSize:100% 100%`）；
  彩蛋层保留牌底/rim 与 mask；8 句中英混合压力 `__err=[]`。JS 校验通过；
  `./build.sh` 安装重启。预览（带彩色衬底显示透底）：
  `previews/flipdown_zh_full.png`、`flipdown_kw_full.png`、`flipdown_zh_mid.png`、
  `flipdown_zh_cascade.png`、`flipdown_en_full.png`、`flipdown_zh_unsung.png`、
  `flipdown_en_unsung.png`。

### 二十四·补4：flipdown 入副歌随机池

- **改动**：`asmDebugLock` 置 `null`（解锁），`ASM_POOL.chorus` 追加 `flipdown`，与其它模板同受
  「最多连续两句」与甩镜/彩蛋规则约束；不入主歌池（动作向卡片模板，与 flipup 一致）。
- **验证**：`asmDebugLock=null` 连跑 60 句副歌模拟，抽到 `flipdown` 且顺利渲染
  （`.fd-line`、`.fd-ch`、牌面 mask 均在），全池 12 种模板均有出现，`__err=[]`；
  JS 校验、`./build.sh` 通过并安装重启。

### 二十五、随机池调整：主歌/副歌移除 base（2026-12-28）

- **需求**：主歌、副歌随机池去除 `base`。
- **改动**：`ASM_POOL.verse` 去掉 `base`（剩 7 个：hollowline/kwback/kwcard/flingcard/
  offsetghost/odometer/halftone）；`ASM_POOL.chorus` 去掉 `base`（剩 10 个：
  kwback/anim/glitch/kwcard/kwglow/hollowline/flingcard/duotone/halftone/flipdown）。
  `any` 兜底池保留 `base`；`base` 代码与调试锁仍可手动指定。
- **验证**：`asmDebugLock=null` 模拟 40 句主歌 + 40 句副歌，base 计数 0/0，`__err=[]`；
  JS 校验、`./build.sh` 通过并安装重启。

### 二十三·补1：flipup 入主歌随机池

- **需求**：翻牌立起 flipup 加入主歌随机池。
- **改动**：`ASM_POOL.verse` 追加 `flipup`（主歌池现 8 个：hollowline/kwback/kwcard/flingcard/
  offsetghost/odometer/halftone/flipup）；`asmDebugLock` 保持 `null`。不入副歌池。
- **验证**：不重复歌词模拟 80 句主歌（避免 echoLine 锁死同一模板），各模板分布均匀：
  flipup 16、halftone 14、hollowline 12、kwback 11、odometer 7、offsetghost 7、kwcard 6、
  flingcard 6、flow 1（首句 intro）；抽到 flipup 时 `.fu-line`/`.fu-ch` 正常渲染，
  唱完 `rotateX(0deg)`，`__err=[]`。JS 校验、`./build.sh` 通过并安装重启。

### 十五·补：kwback 英文关键词放宽为「一个词最多 10 字符」（2026-12-29）

- **需求**：kwback（关键词亮相）的第二套关键词 `kwS2/kwE2` 英文部分不再只限制 4 个字符，
  改为最多 10 个字符的一个完整英文词。
- **改动（`main.swift`）**：
  - `tokenizeForKeyword` 增加 `enWholeWord` 参数：为 true 时英文整词聚合，不再按
    `enMax` 切碎（kwback 用；默认行为不变）。
  - `analyzeKeywords` 增加 `enWholeWord` 参数并透传；`analyzeKeywordsDual` 中 kwS2/kwE2
    （正文）与 kwS2t/kwE2t（译文）改为 `limit: 2, enMaxOverride: 10, enWholeWord: true`：
    中文/日文仍 2 字上限，英文一个整词最多 10 字符。
  - 打分阶段超长英文整词直接跳过（改选其它词）；若全句只有超长英文词，兜底截取前
    10 个字符，保证仍有 kwback 背景大字。`kwS/kwE`（5 字上限）与其它模板不受影响。
- **验证**（独立 Swift 测试）：
  - `my yearning heart was stolen by you` → kwback=heart（5 字符完整词；旧版是
    hear 4 字符碎片）；`we fly tonight` → tonight（7）；`the unforgettable symphony`
    → symphony（8，跳过超长 unforgettable）；`unbelievable` 单超长词兜底 unbelievab（10）；
    `love is all around` → around（6）；中文「夜风掠过霓虹街角」→ 掠过（2 字，不变）；
    日文「この 愛してる メロディー」→ 愛し（2 字，不变）。
  - `swiftc -typecheck`、`./build.sh` 通过并安装重启。

### 二十三·补2：flipup 移出随机池（2026-12-29）

- **需求**：flipup 移出随机池。
- **改动**：`ASM_POOL.verse` 去掉 `flipup`（主歌池回到 7 个：hollowline/kwback/kwcard/
  flingcard/offsetghost/odometer/halftone）；代码保留，调试锁 `asmDebugLock='flipup'` 仍可手动指定。
- **验证**：不重复歌词模拟 60 句主歌，flipup 计数 0，`__err=[]`；JS 校验、
  `./build.sh` 通过并安装重启。

### 三·补：随机池改「洗牌袋」伪随机（2026-12-29）

- **问题**：纯独立均匀随机下，某些模板可能连续很多句甚至整首都抽不到（真随机坏运气）。
- **方案（洗牌袋 / bag sampling）**：新增 `asmBag` 存本轮尚未抽到的模板。`pickAsmTemplate`
  中先按原规则过滤候选池（`asmDebugProb` 强制、`sameRun>=2` 时排除当前模板）；
  然后 `asmBag` 剔除不在候选池里的项，袋空则把候选池 Fisher-Yates 洗牌装满新的一轮，
  再从袋尾不放回地抽一个（`asmBag.pop()`）。
  - 结果：一轮（池大小句）内每个模板**恰好出现一次**，顺序仍随机不可预测；
    跨轮边界允许同模板连二，但原「最多连续两句、第三句强制换」仍生效（`sameRun` 逻辑未动）。
  - 池子配置变化（如增删模板）时袋自动过滤；`intro/outro` 只有 `flow` 时自然退化。
- **验证**（各 2000 次抽取统计）：
  - 主歌池 7 个：每个出现 285~286 次；同模板两次出现的间隔 1~13 句（最坏 2N-1 内必再出现）；
    `maxRun=2`（无三连）。
  - 副歌池 10 个：每个出现 199~201 次；间隔 2~19 句；`maxRun=2`。
  - 40 句主副歌渲染模拟：各模板正常出现（含 flipdown/duotone/anim），`__err=[]`；
    JS 校验、`./build.sh` 通过并安装重启。

### 彩蛋优化：方向可行化统一位移 · 连续轨迹 · 留屏微漂渐淡（2026-12-29）

- **1）统一位移长度 + 方向可行性**（`verse.html` 的 `asmClear` 彩蛋判定）
  - 彩蛋留屏位移改为「单位方向 × `eggGapX`（35% 短边）」，横/纵/对角线位移长度一致
    （原分轴 横 35% / 纵 12%，纵向只挪 12% 使旧句与新句大面积叠字）。`eggGapY` 不再参与，仅保留兼容 `setEggGap`。
  - 选方向时先量旧句 bbox：`asmRoot` 里与 clone 同一批元素的 union rect（此刻旧句还在原位），
    算「原位可见面积 a0」（只计屏内部分，避免长列被误伤）；再对 8 个方向试算位移后可见面积 / a0，
    **只保留 ≥0.30 的方向**再随机，全不达标则取最大者。整句被挪出屏（看不到残影）的方向因此被排除；
    1440×900 下右缘列模板（base）可行方向集中在 ← / ↓ / ↙，居中模板仍多方向可选。
- **2）连续彩蛋沿用方向（形成连续轨迹）**
  - 新增状态 `asmLastPhase`（上次换句的彩蛋阶段 normal/egg/throw）与 `asmEggDir`（上次彩蛋方向单位向量）。
  - 抽中彩蛋时若 `prevPhase==='throw'`（紧接着上一次彩蛋），沿用 `asmEggDir`；否则重新选向并记录。
  - `throw` 甩出残影时也用 `asmEggDir` 方向 × `whipGap`（残影沿同方向继续甩出、新句从反方向滑入），
    `asmClear` 的非甩镜分支与 `asmWipe` 都会重置 `asmLastPhase`/`asmEggDir`，打断连续链。
- **3）留屏后景感：慢漂 + 渐淡**
  - 常量：`EGG_OP=0.40`（初始透明）→ `EGG_OP_END=0.26`（终态）；`EGG_DRIFT=0.05`（沿留屏方向继续漂 5% 短边）；
    `EGG_DRIFT_S=2.6`（秒）。落位后双 rAF 起 transition（带 `parentNode===asmEggLayer` 校验，下一句 throw 会提前截断）。
  - `throw` 搬回消散层时清掉内联 transition、**不再强制 `opacity=1`**，残影保持当前淡度随消散层甩出，不再「闪亮一下」。
- **验证**（`/tmp/eggopt` 脚本，snapjs3 1440×900）：连续 4 句 正常→egg→throw→egg（`eggP=1`，`asmDebugLock='base'`）10 次：
  egg 位移向量长度均 315（=0.35×900）；`egg2` 方向与 `egg1` 完全一致 10/10；throw 方向同 egg 方向；
  落位 0.7s 时 computed opacity 0.383~0.384（从 0.40 向 0.26 过渡中，非瞬跳）；方向仅 ← / ↙ / ↓（屏内可行）；`__err=[]`。
  JS 校验、`swiftc -typecheck *.swift`、`./build.sh` 通过并安装重启。

### 彩蛋留屏：kwback 关键词竖排修复（2026-12-29）

- **现象**：kwback 的 `.kwback` 背景大字在普通换句里正常竖排，但命中甩镜彩蛋被留进 `#asmEggLayer`
  后变成横版。
- **原因**：`.kwback` 的 `writing-mode:vertical-rl`、`text-orientation`、`transform-origin:top center`、
  `kwback-breathe` 呼吸动画都挂在 `#asm .kwback,#asmDissolve .kwback` 作用域下；`#asmEggLayer .kwback`
  只有定位和 `transform-origin:50% 50%`。搬进 egg 层后竖排塌成横排，`scale(1,1.6)` 的缩放锚点也从
  顶边变中心（会额外往上顶）。clone 循环里固化 writing-mode 的类名清单也漏了 `kwback`。
- **改动**：
  - `#asmEggLayer .kwback` 补 `writing-mode:vertical-rl;text-orientation:mixed`、`transform-origin:50% 0%`、
    `animation:kwback-breathe 3.2s ease-in-out infinite`（留屏期间继续呼吸起伏）。
  - clone 循环的竖排固化条件加入 `kwback`（computed writingMode/textOrientation 内联，消散层/egg 层都带上）。
  只影响 kwback，不改其他模板。
- **验证**（/tmp/eggkw，snapjs3 1440×900）：锁 kwback 渲染「夜风」→ 切 base + `eggP=1` 抽中彩蛋：
  egg 层 `.kwback` computed `writing-mode:vertical-rl`、`text-orientation:mixed`、`transform-origin:19.8px 0px`
  （top center）、`animation:kwback-breathe`、rect 40×113（竖长）；0.6s 后 opacity 0.295（0.40→0.26 过渡中）、
  沿方向漂移；下一句 throw 搬回消散层仍 vertical-rl，甩完移除；`__err=[]`。截图确认竖排粉红「夜风」位于右侧留屏。
  node --check、./build.sh 通过并安装。

## 二十六、胶片跳帧 filmgate（2026-12-29，新模板·调试锁定）

- **命名**：`action/film-gate · chorus`（内部标识 `filmgate`）。从零新建，`asmDebugLock='filmgate'`，
  尚未入 `ASM_POOL`。
- **概念**：整句字列像老放映机的片门——逐帧过片时整列有轻微、不规则的片门帧抖（±0.2~0.65px
  的亚像素台阶微跳）和放映灯明暗不匀的光强闪烁（台阶式硬切，幅度压到 0.86~0.94）；每个词
  未唱时是「未曝光的潜影」（本色压暗到 0.26），唱到瞬间先过曝闪一下暖白光晕、再衰减掉，
  同时本色由暗提回全长落定为实心字。关键词用第二主色，普通词用主题色。
- **两色**：`_kwRGB`（主题色 a）+ `_kwRGB2`（第二主色 b）；单色封面按主色 HSL+180° 推互补。
  普通词本色 = a，关键词本色 = b（关键词区间 `kwS..kwE`，同 flipdown / halftone）。
  过曝闪层统一暖白 `#fff8ea`（`text-shadow: 0 0 .26em rgba(255,248,234,.95), 0 0 .62em rgba(255,196,120,.55)`）。
- **实现**：
  - CSS：`.fg-line` 竖排流式容器（列位同正文列：贴右缘字列中心线、垂直居中；PingFang SC 正文，
    英文 `.fg-ch.fg-wd` 走 Futura Bold 侧躺）；内层 `.fg-reel` 统一挂两个 CSS 动画——
    `fg-weave .9s steps(1,end)` 走 `translate` 独立属性做片门帧抖，`fg-flick 2.9s steps(1,end)`
    走 `opacity` 做光强闪烁（不规则关键帧台阶，无渐变）。帧抖/闪烁不挂在 `.fg-line` 上，
    避免覆盖彩蛋留屏写给容器的透明度；clone 进消散层/彩蛋层仍保持动画。
    每个非空格 token = `.fg-ch`，内叠两层同字：`.fg-t.fg-base` 本色层 / `.fg-t.fg-hot`
    过曝闪层（绝对叠放，默认透明）。空格用 `.fg-sp` 占位（inline-block，宽 1.15em/高 0.62em，
    同 halftone）。消散层/彩蛋层同步一套 `.fg-line` 基础样式（竖排、字体、两层定位、`.fg-sp`）。
  - `asmBuildFilmGate`：建 `.fg-line > .fg-reel`，逐 token 建 `.fg-ch`（两层同字），本色层
    写内联 `color`（关键词 b / 普通词 a）与 `opacity=FG_DIM`、闪层 `opacity=0`；列位同正文
    （`stage` 右缘列中心线 + 整句垂直居中）。
  - `asmPaintFilmGate`：按 `starts[tk.a]` 逐帧驱动（暂停冻住、回拖复原）：`k<=0` 潜影；
    `k>=1` 落定；中段本色层 `opacity = FG_DIM + (1-FG_DIM)*(1-(1-min(1,k/0.35))^2)`
    （前 35% 先快后慢提到全长），闪层 `opacity = (1-k)^1.8`（起手最亮快速衰减）。尾奏淡出 +
    `outroTitleTick` 同 flipdown。
  - 常量：`FG_FLASH=0.34`（闪亮总时长秒）、`FG_DIM=0`（未唱本色层不透明度；微调后改为 0 = 未唱完全隐藏，唱到才从 0 闪亮提起）。
  - 集成：`asmShouldWhip` 加 `filmgate`（换句走甩镜）；`asmClear` 彩蛋方向 bbox 与克隆选择器
    加 `.fg-line`；竖排固化列表加 `fg-line`；彩蛋改色跳过列表加 `filmgate`；
    `asmBuild` / `asmPaint` 分派独立函数。
- **验证**（/tmp/fg1，snapjs3 1440×900）：
  - 中文 8 字 `#E63946`/`#2A9D8F` kwS=1,kwE=3：未唱 8/8 `opacity .26` 闪层 0，关键词「风掠」
    本色 `rgb(42,157,143)` 其余 `rgb(230,57,70)`；p=10.1 首词本色 .981/闪层 .534；p=10.795
    第二词本色 1（已落定）第三词闪层 .287；p=14.875 全 8 字 op 1 闪层 0；回拖 9.5 全部复原 .26/0。
  - 英文 `my yearning heart was stolen by you`：7 词 Futura 700 侧躺、6 个空格占位（25×14），
    列高 484px 垂直居中（top 215），实时 1/0 落定。
  - 动画采样 3.3s（61 次）：`.fg-reel` opacity 出现 0.86/0.87/0.93/1 台阶，translate 出现
    9 种偏移（±0.2~0.65px）——帧抖与闪烁都在动。
  - 跨模板 + 彩蛋（`eggP=1`，filmgate → base）：egg 层 `.fg-line` 保留 vertical-rl、动画
    `fg-flick, fg-weave`、8 字、正常本色层；容器 computed opacity .36→.30 漂移渐淡中，
    rect 25×190 位于屏内；throw 时搬回消散层仍 vertical-rl、动画在、opacity .26，甩完移除；
    `__err=[]`。
  - 临时把 `filmgate` 推入 `ASM_POOL.chorus` 跑 48 句混合中英 + eggP=.3/eggRecolorP=.5（调试锁
    null）：抽到 filmgate 4 次、其余池模板正常轮转，`__err=[]`。
  - 预览：`previews/filmgate_zh_unsung.png`、`filmgate_zh_flash.png`、`filmgate_zh_full.png`、
    `filmgate_kw_full.png`、`filmgate_en_unsung.png`、`filmgate_en_full.png`。
    JS 校验、`swiftc -typecheck *.swift`、`./build.sh` 通过并安装重启。
- **微调（2026-12-29）**：未唱词由「潜影压暗 0.26」改为完全隐藏（`FG_DIM=0`）；未唱 base/hot 均 0，唱到前 35% 本色由 0 升至 1、闪层照旧衰减。重生成 `filmgate_*_unsung.png`（未唱时列为空）。

### 二十六·补1：filmgate 两个彩蛋——漏光扫条（句内）+ 字体拖尾残影（甩走时）（2026-12-29）

- **漏光扫条（句内彩蛋，B 方案）**
  - 抽签：`asmBuildFilmGate` 每句独立抽 `FG_LEAK_P=0.25`；命中时在**句子后段**（token 序后 35%
    起随机挑一个词）的开口时刻 +0.05s 起扫（`fgLeak={el,t0}`）。放后段是因为未唱的词 `FG_DIM=0`
    完全隐藏，扑在空列上看不见；后段大多数词已唱出，光带才有字可扫。
  - 画面：`.fg-leak` 绝对定位 overlay 挂在 `.fg-line` 里（不占排版），一条暖橙红渐变光带
    （`mix-blend-mode:screen` + `blur(5px)` + 左右 mask 羽化，宽 = 列宽+1.6em、高 50%），
    在 `FG_LEAK_DUR=0.30s` 内自上而下扫过整列；`asmPaintFilmGate` 按播放位置驱动
    `top`（-58%→100%，smoothstep）与 `opacity`（`sin(πk)^0.7×0.92`，中段最亮两端收），
    暂停冻住、回拖复原。光带经过的字被 screen 提亮泛暖。
  - 克隆：`asmClear` 克隆旧句时把 `.fg-leak` 从 `.fg-line` 克隆里剔掉（否则彩蛋留屏/拖尾
    会定格一条挂着的亮带）；`asmClear` 开头 `fgLeak=null`，换句/离开 filmgate 后不残留引用。
- **字体拖尾残影（甩走彩蛋，D 方案改写）**
  - 触发：`asmWhipAnimate` 里 `mode!=='egg'`（normal 甩走 / throw 接回彩蛋残影甩走，egg 留屏不算）
    且 `Math.random()<FG_TRAIL_P=0.35`，且 `prev` 里含 `.fg-line`（filmgate 正文或 throw 回来的
    filmgate 残影）时调 `asmSpawnFgTrail(prev, sh, dur)`。
  - 画面：新建持久层 `#asmTrailLayer`（fixed，z-index 6 = 与 egg 层同档、DOM 在其后、低于正文 7
    与消散层 8，边缘淡出 mask 同消散层）。沿甩走单位方向，在旧句稳态原位身后
    **绝对像素间距** `step=1.1×fs` 留 3 层定格克隆（`fg-leak` 剔除、`.fg-reel` 抖动/闪烁动画
    停掉定格当前帧、去掉 inline opacity），曝光延迟 60/140/230ms 依次出现，初始不透明度
    0.46/0.30/0.18、模糊 0.4/0.9/1.5px、`brightness(1.12) saturate(1.05)`；
    `fg-trail-fade` 关键帧（0→7% 到峰值→100% 归 0）在 `FG_TRAIL_FADE=0.55s` 内淡尽，
    同时沿方向再漂 `0.8×step`。
  - 关键修正：位移不能用 `sh` 的比例——`whipGap` 是 1.5~5 倍短边，按比例摆会整片落在屏外
    （实测 f=0.3 时 ghost 在 1852px 屏外），改为与字号挂钩的近身像素间距后残影落在屏内。
  - 清场：`asmClear` / `asmWipe` 开头 `asmClearTrail()` 清掉上一句未散尽的残影与定时器；
    生成/移除定时器记在 `asmTrailTimers`。`asmClear` 还在每次换句清 `fgLeak` 引用。
- **验证**（/tmp/fg3，snapjs3 1440×900）：
  - 漏光：强制命中（Math.random=0.1）8 字句，`fgLeak.t0=13.18`（后段词）、0.30s 窗口；
    `p=13.075` op 0 → `p=13.325`（半程）op 0.92、top 21%（光带 rect 60×95 在列中段扫过
    「掠过霓」）→ `p=13.575` op 0 → 回拖 `13.325` 再次 op 0.92；`__err=[]`。
  - 拖尾：film gate 旧句 → base 新句强制抽中（Math.random=0.01），甩后 348ms：3 层 ghost
    rect 在 1335/1314/1295（列原位左侧 25/50/75px，间距 ≈24px），各 8 字、vertical-rl、
    字体正确、`.fg-reel` animation none，opacity 0.16/0.17/0.14；约 1.6s 后 n=0 清空。
  - throw：film gate 彩蛋留屏 → base → throw 接回残影甩走（强制抽中）：3 层 8 字 ghost（rect
    1376,756/777/796 沿下方向排开），egg 层清空，`__err=[]`。
  - 彩蛋留屏（egg 模式）：旧句克隆 `.fg-leak` 数 0、trailN 0、egg `.fg-line` opacity 0.397
    正常过渡；60 句混模板压力 `__err=[]`；实时随机 12 句（eggP=0.35）`__err=[]`，结尾
    拖尾层/蛋层均空。
  - 预览：`previews/filmgate_leak.png`、`previews/filmgate_trail.png`。

### 二十六·补2：filmgate 触发概率 debug（2026-12-29）

- **背景**：filmgate 此前用 `asmDebugLock='filmgate'` 硬锁（每句都是 filmgate），无法试它在真实轮换里的
  出现频率，也无法调两个彩蛋的触发密度。本次解除硬锁（`asmDebugLock=null`），改由三个概率调试项控制。
- **JS（verse.html）**：`asmDebugProb` 语义改为「filmgate 概率」——`pickAsmTemplate` 里
  `asmDebugProb>0 && Math.random()<asmDebugProb` → `tpl='filmgate'`，未命中则照常走段落洗牌袋
  （filmgate 不在池里、不占袋子名额；`sameRun` 计数照常更新）。`FG_LEAK_P` / `FG_TRAIL_P` 由 `const`
  改 `let`，新增 setter `setFgProb(v)` / `setFgLeakP(v)` / `setFgTrailP(v)`（比例，0–1+，负值夹 0）。
- **Swift（main.swift）**：属性 `fgProbPct=0` / `fgLeakPct=25` / `fgTrailPct=35`（UserDefaults 同名键持久化）；
  「外观」菜单新增可见调试项「胶片跳帧概率」「漏光扫条概率」「拖尾残影概率」（弹窗填百分比），
  `applyStyle()` 追加 `setFgProb / setFgLeakP / setFgTrailP`。`fgProbPct` 夹在 0–100。
- **验证**（/tmp/fgp1，snapjs3 离屏，2000/1000/200 次 `pickAsmTemplate('verse')`）：
  p=0.30 → filmgate 0.296，其余 7 个池模板各 ≈0.101（0.7 均分）；p=0 → filmgate 0、7 模板各 ≈0.143；
  p=1.0 → 1.000；setter 后 `FG_LEAK_P=0.6`、`FG_TRAIL_P=0.8`、`asmDebugLock=null`，`__err=[]`；
  node --check、swiftc -typecheck、./build.sh 通过并安装 /Applications/LyricPress.app。
- **调试模式（2026-12-29 22:05 绪要求「进新模板的调试模式」）**：`asmDebugLock='filmgate'` 重新上锁——
  每句都是 filmgate（绕过随机池与胶片跳帧概率；概率项此时不生效，漏光/拖尾概率仍生效）。
  要做池内概率测试时把 `asmDebugLock` 改回 null。
- **固化（2026-12-29 22:10 绪调定后）**：三概率按测试值固化——`fgProbPct=10`（JS `asmDebugProb=0.10`）、
  `fgLeakPct=10`（`FG_LEAK_P=0.10`）、`fgTrailPct=50`（`FG_TRAIL_P=0.50`）；Swift 三个菜单项重新 `isHidden`（创建处 + refresh 恒隐藏），
  tooltip/弹窗文案改「已固化 10 / 10 / 50」；setter 与弹窗代码保留以便恢复。`asmDebugLock` 仍为 `'filmgate'`（调试模式）。

### 二十六·补3：关键词「烧白」（2026-12-29，方案 2）

- **画面**：普通词唱到仍是「暖白闪一下 → 落回主色」；**关键词**唱到时不同——整字先烧成暖白实心（`#fff8ea`
  + 加大光晕，`.fg-hot.fg-burn`：`text-shadow 0 0 .34em 暖白 / 0 0 .90em 暖橙 / 0 0 1.70em 火橙`），
  停留 `FG_BURN_HOLD=0.30s`，再用 `FG_BURN_FADE=0.50s` 从暖白渐褪（smoothstep）到第二主色（本色层同步立住）。
  唱到后 `FG_BURN_RISE=0.08s` 内升白（base 从 `FG_DIM` 同步升到 1）。唱到那一拍整列灯闪加重一档：
  `.fg-line` 挂 `fg-flare`，由 `.fg-reel` 追加第三段动画 `fg-flare .42s steps(1,end) 1`（`filter: brightness`
  1.26→1.06→1.18→1.04→1.10→1，硬切台阶；与 `fg-flick` 的 opacity、`fg-weave` 的 translate 不冲突，
  规则里把三段 animation 写全）。窗口 `FG_BURN_FLARE=0.42s`，离开窗口即摘 class，回到普通闪烁。
- **实现**：`asmBuildFilmGate` 给关键词 hot 层加 `fg-burn` 类，push 加 `kwSt`；模块变量 `fgLineEl` / `fgFlareOn`
  （build 赋值，`asmClear` 清空），避免每帧 toggle 重启灯闪动画。`asmPaintFilmGate` 按 `w.isKw` 分流：
  状态机 0 未唱 / 1 升白 / 2 纯白停留 / 3 渐褪 / 4 落定，稳定态只写一次、过渡态每帧写；时间全部由
  播放位置 p 驱动（暂停冻住、回拖复原），`fgBurning` 由关键词窗口判定后统一开关 `fg-flare`。
  克隆层（`#asmTrailLayer/#asmDissolve/#asmEggLayer .fg-line .fg-hot.fg-burn`）同步加大光晕；
  `fg-flare` 只写在 `#asm .fg-line` 作用域内，克隆出去不带着灯闪。
- **验证**（/tmp/fgkw，snapjs3 1440×900，「夜风掠过霓虹街角」kwS=1/kwE=3，starts[1]=10.625）：
  未唱 0/0；t=+0.04 升白 0.5/0.5；+0.15~+0.30 停留 1/1 且 `fg-flare` 在、reel `filter=brightness(1.26) contrast(1.05)`、
  `animationName=fg-flick, fg-weave, fg-flare`；+0.50 渐褪 hot 0.855（flare 已摘、filter none）；+0.70 hot 0.295；
  +1.00 落定 1/0；回拖到 +0.20 复原 1/1 + flare，回拖到 -0.2 复原 0/0 无 flare；普通词数值不变；
  12 句混模板随机压力（含 filmgate/彩蛋）`__err=[]`。
  预览：`previews/filmgate_kwburn_hold.png`、`filmgate_kwburn_fade.png`、`filmgate_kwburn_done.png`。
  node --check、swiftc -typecheck、`./build.sh` 通过并安装。

### 二十六·补4：整句闲置抖动幅度可调（2026-12-29，默认调到 60%）

- **问题**：`fg-weave` 原始幅度 ±0.2~0.65px（9 档 steps 硬切）在这句上看着偏大，绪要「稍微调小一些 或者给数值自己调」。
- **改法**：`fg-weave` 每档 `translate` 的 px 值全部改写成 `calc(<原值> * var(--fgw,1))`；新增 `:root{--fgw:.6}`，
  `--fgw` 定义在根上，所以 `#asmDissolve / #asmEggLayer / #asmTrailLayer` 的克隆 `.fg-reel` 一处生效。
  JS 新增 `FG_WEAVE_AMP=0.60` 与 `setFgWeaveAmp(v)`（比例，`Math.max(0, v)`，写 `document.documentElement` 的 `--fgw`）。
  时间线 / 闪烁（fg-flick）/ 关键词灯闪（fg-flare）都不动。
- **Swift**：`fgWeavePct=60`（UserDefaults `fgWeavePct`），「外观」菜单新增**可见**调试项「胶片抖动幅度」，
  `applyStyle` 下发 `setFgWeaveAmp(...)`；`rebuildMenuStates` 不隐藏它（调定后再固化 + 隐藏）。
- **验证**（/tmp/fgweave，离屏 1440×900，filmgate 锁定，pause 动画按关键帧采样 `getComputedStyle(reel).translate`）：
  默认 `--fgw=.6` → 最大位移 0.39px（.24/-.36 等）；amp=1 → 0.65px（与原值逐档一致 .4/-.6 …）；amp=0 → 全 0；amp=.6 复原 0.39。
  `animationName` 仍为 `['fg-flick','fg-weave']`。`__err` 无报错（未取，node --check / swiftc 通过）。
  `./build.sh` 已安装；源码与安装包 verse.html sha256 一致 `a36b950a…`；二进制含「胶片抖动幅度」。

### 二十六·补5：固化调试值 + 入主歌随机池（2026-12-29，film gate 完结）

- **固化（按绪在调试时调的数值）**：`fgWeavePct=50`（JS `FG_WEAVE_AMP=0.50`、CSS `:root{--fgw:.5}`，最大位移 0.325px）；
  `fgProbPct=0`（JS `asmDebugProb=0`，入池后不再额外强制）；`fgLeakPct=10`、`fgTrailPct=50` 不变。
  Swift 四个菜单项全部 `isHidden`（创建 + refresh 恒隐藏），弹窗/setter 保留；旧 UserDefaults 键
  `fgProbPct/fgLeakPct/fgTrailPct/fgWeavePct` 已删，避免盖过新默认值（如 key 存在，代码仍会读）。
- **入池**：`ASM_POOL.verse` 变为 8 项 `['hollowline','kwback','kwcard','flingcard','offsetghost','odometer','halftone','filmgate']`
  （洗牌袋，主歌每轮 8 句各一次 → filmgate ≈ 12.5%；副歌池未加，仍 10 项）；`asmDebugLock=null`。
- **验证**（/tmp/fgpool）：`pickAsmTemplate('verse')` 3000 次 → 8 项各 375（filmgate 0.125）；副歌 2000 次 filmgate=0；
  2000 次主歌连三检查 `maxRun=2`、triples=0；实际渲染 filmgate `--fgw=.5`、`fg-weave` 最大位移 0.325px；
  16 句主歌随机混排（含彩蛋 35%）模板 tpl = flow + 7 个主歌模板 + filmgate×2，`__err=[]`；node --check / swiftc / `./build.sh` 通过。
  源码与安装包 verse.html sha256 一致 `d705e2ac…`。

### 二十六·补6：入副歌随机池（2026-12-29）

- `ASM_POOL.chorus` 末尾追加 `'filmgate'` → 11 项（洗牌袋每轮各一次，≈ 9.09%）；主歌 8 项不变。
- 验证（/tmp/fgpool）：副歌 3300 次 → 11 项各 300、filmgate 0.0909；3000 次连抽 `maxRun=2`、triples=0；
  主歌 2000 次 filmgate 250（0.125）、8 项齐全。node --check、`./build.sh` 通过，源/安装包 sha256 一致 `c06a425e…`。

## 二十七、压缩弹开 squashpop（2026-12-31，新模板·已定稿）

- **定位**：主歌用，突出「词的显现方式」，只用 2D 平面运动（不做 3D 翻转/透视，那是 flipup/flipdown 的地盘）。
  备选比较过：切片合拢（硬边条纹错位→对齐）、压缩弹开（squash & pop）、字距收拢（tracking collapse，太安静）、描边勾线（成本高且贴 hollowline）、噪点凝聚（中文笔画会糊）。
  选了**压缩弹开**：纯缩放形变、起落跟拍最贴、开销最低。
- **结构**：竖排流式容器 `.sp-line`（列位同正文列：贴右缘字列中心线、垂直居中；括号旁注不进正文）；
  每个非空格 token 一个 `.sp-ch`，内含 `.sp-glyph`（字形，缩放弹开）；空格 `.sp-sp` 占位。
- **动作**（由 `asmPaintSquashPop(p)` 逐帧按播放位置算，暂停冻住、回拖复原；入场交给甩镜）：
  未唱 = 字形 `opacity:0` + 压扁态 `scale(1+(1-SP_FLAT)·SP_X, SP_FLAT)`；
  唱到 = `SP_POP` 秒内前 `SP_FADE` 进度淡入，同时阻尼弹簧
  `s(k)=1-(1-SP_FLAT)·e^(-SP_DAMP·k)·cos(SP_OMEGA·k)`；`scaleX=1+(1-s)·SP_X` 反向补偿；
  停稳 = 普通词主色 / 关键词第二主色（两色反向，同 flipdown / halftone）；单色封面按 HSL+180° 推互补色。
- **方向变更记录**：初版「未唱 = 字格中心一枚胶囊横条待命（`.sp-bar`）」，绪实机看后认为横线不如图形凭空出现，
  改为**未唱完全不可见、唱到凭空冒出并弹开**：整套 `.sp-bar`（CSS / 构建 / 绘制 / clone 样式）删除，
  `SP_FLAT` 0.08→0.04（从一点弹出而不是一条线），新增 `SP_FADE=0.10`（≈0.05s 淡入）。
- **常量**：`SP_POP=0.52`、`SP_FLAT=0.04`、`SP_X=0.16`、`SP_DAMP=5.5`、`SP_OMEGA=9.2`、`SP_FADE=0.10`（常量区 `FD_RIM` 后）。
- **接入点**：`asmShouldWhip()`、`asmClear` 两处选择器、writing-mode 固化列表、彩蛋改色跳过（同 filmgate）、
  `asmBuild` / `asmPaint` 分派、`asmWhip` clone 列表；CSS 主块 + `#asmDissolve / #asmEggLayer` clone 基础样式。
- **验证**：无头 Edge 1440×900 逐帧采样：未唱 `scaleY .04 / op 0`；`+0.01s op .096`；`+0.04s op .385`；
  `+0.10s op .962`；过冲 `scaleY 1.146`；回压 `.9775`；停稳 `1`；回拖复原；8 句混排 `err=[]`；克隆保留竖排双色；`node --check` 通过。
- **状态**：已定稿。`ASM_DEV_LOCK` 已删；`ASM_POOL.chorus` 12 项（追加 `squashpop`，主歌池不加）；余震概率 `const SP_SHOCK_P=0.18` 固化。预览 `previews/squashpop_*.png`（未进 git）。

## 二十八、甩镜彩蛋方向 8 向 → 6 向（2026-12-31）

- **问题**：彩蛋留屏的旧句按 8 向（含纯上/下 `[0,-1]` `[0,1]`）挪开时，竖排字列纵向挪开后仍在同一列，残影与下一句字列大面积重合。
- **改动**：`asmWhip` 方向可行性候选 `cands` 改为 `DIRS.filter(dd=>dd[0]!==0).map(...)`，彩蛋只留左右 + 四对角 6 向；
  普通甩镜仍 8 向；可见面积 ≥30% 的门槛与兜底（全不过就取可见面积最大者）不变；连续彩蛋沿用上次方向不变。
- **验证**：固定种子 300 次换句（normal 142 / egg 79 / throw 79），79 次彩蛋方向中纯上下 0 次；`err=[]`。

### 二十七·补1：彩蛋「余震」（整列拨弦波，2026-12-31）

- **方向**：从压缩弹开母题延伸的句内彩蛋——整句停稳后若抽中，整列像被拨了一下的弹簧，自末字向首字传一道衰减压缩波；不加 DOM/滤镜，只在停稳态逐帧改字形 `scaleY`。
- **常量**：`SP_SHOCK_P=0.18`（`let`，概率）、`SP_SHOCK_DELAY=0.10`、`SP_SHOCK_STAGGER=0.045`、`SP_SHOCK_AMP=0.12`、`SP_SHOCK_DECAY=4.2`、`SP_SHOCK_OMEGA=20`、`SP_SHOCK_DUR=0.62`。
- **触发/波形**：`asmBuildSquashPop` 末尾每句抽一次 `spShockOn`；`asmPaintSquashPop` 停稳态按 `tau=p-(shockBase+DELAY+(n-1-i)*stag)` 算 `s=1-A·e^(-λτ)·sin(ωτ)`，横向 `sx=1+(1-s)·SP_X`；波谷 0.914 → 峰 1.045 → 谷 0.977 → 峰 1.012 → 0.62s 回 1。`shockBase=max(sD+SP_POP)`；`avail=nextT0-0.02-(shockBase+DELAY)-DUR`，不足 0.05s 本句不演，否则压小 `stag=min(STAGGER, avail/(n-1))` 保证播完。
- **调试（已固化删除）**：JS `setSpShockP(v)`、Swift 菜单「外观→压缩弹开余震概率」（`spShockPct`）均已从正式代码清除；概率写死 `const SP_SHOCK_P=0.18`。
- **验证**：逐帧采样 dip 0.9137 / peak 1.0445 传波顺序正确、回拖重放一致；概率 0 无波；句尾不够自动跳过；120 次命中 22（0.183）；`err=[]`、`node --check`、`swiftc -typecheck`、`./build.sh` 通过。

## 二十九、长体先立 stretch（2027-01-01，新模板·调试锁定；最终版：句首长体列 + 短句压短 + 英文按词计）

- **定位**：只靠**字体排版**把句首做明显（不用颜色动画、不用光效）。方向演变：关键词留在句内拉伸 + 字距 → 关键词摘出独立列 → **不读关键词标记，按句子长度取句首约 1/4 当长体列**（绪定稿：「单纯根据句子长度选取句子前几个字拉长」）。
- **与现有模板的区分**：kwback / kwglow 的 `scaleY` 是背景字/发光字；halftone 的 1.6× 属网点体系；本套是「剩余正文列 + 左侧句首长体列」的纯字体版面，无网点无光效。
- **结构**：正文列 `.st-line`（竖排流式容器，列位同正文列：贴右缘字列中心线、垂直居中）只排前缀之外的剩余正文（每个非空格 token = `.st-ch > .st-glyph`，空格 `.st-sp`；括号旁注不进正文；紧邻被摘出前缀的空格省掉）。前缀独立列 `.st-lead`（`position:absolute; display:flex; flex-direction:column`）紧贴正文列左侧、间隔 `ST_GAP=0.12em`。
- **前缀选择**：单位数 `target = max(1, round(总单位数/4))`；**中文一字 = 1 单位、英文一整词 = 1 单位（按单词，不按字母）**，标点不计且留在正文，空格不进单位。按顺序取句首连续 token 直到取够 target 个词/字（英文整词入列不拆词）。无关键词标记依赖（`kwS/kwE` 不再读）。
- **逐字格**：中文一字一格；英文整词按字母拆开逐字母一格竖堆（`Array.from`）。英文 glyph 加 `.st-en` → `font-family:"Impact","Avenir Next Condensed",...; font-weight:400`（Impact 极粗压缩体，Mac/Win 双系统自带，零新增字体 / 不改 win-fonts.css）。
- **长体高度**：列高目标 = 正文列高 `lh`，`n` = 前缀逐字格数（中文 1 字 1 格、英文 1 字母 1 格）；每格 `cellH = min(fs*ST_STRETCH_MAX, max(fs, lh/n))`（`lh=0` 无正文时回退 `fs*ST_STRETCH=1.9`）。**短句时前缀装不下 1.9× 长体则按 `lh/n` 压短（不再保底 1.9），前缀列高 = 正文列高**；最低压到自然字号 1×（首词字母数多于正文格数时停在 1× 并居中，避免压成碎点）；超过 `ST_STRETCH_MAX=3.4` 封顶防条码。字形 `scale(ST_NARROW=0.92, sy=cellH/fs)`，`sy` 可小于 1.9 直至 1。列高与正文列不等时（封顶或 1× 下限）整列相对正文列垂直居中。
- **无收起**：前缀列入场起 `opacity:1`、第二主色，整句期间保持拉长，唱到不动作（取消原 `ST_SETTLE_DUR` 收紧；没有关键词后若唱到即收会看不到拉长效果）。
- **普通词**：未唱 `opacity:0` 且 `.st-ch` 在列右侧偏移 `D=fs*ST_SLIDE`；唱到后从右侧向左滑入回正（阻尼弹簧 `x(τ)=D·e^(-λτ)·cos(ωτ)`，`λ=ST_SLIDE_DAMP=16`、`ω=ST_SLIDE_FREQ=21`，过零后向左轻微过冲 ≈ -11% D≈3px 再回正），同步 `ST_FADE=0.16s` 线性淡入；`|x|<0.05px` 吸附 0；暂停冻住、回拖复原。
- **副歌括号旁注**：仅 `curSection==='chorus'` 且句子含括号内容时生成 `.st-bgnote`：整串去括号 → 竖排、同正文字体（700）、字距 0、主色、字号 `--fs`，作**背景淡字**垫在两列后方（`z-index:1`）；常态 `opacity=ST_NOTE_OP=0.14`；整块按「长体列 + 正文列」两列合并包围盒宽/高分别 `scale` 拉伸/压短填满（布局坐标 `lineBox/leadBox`）；唱到括号首字时轻微发亮一下：`op=OP+(PEAK-OP)·min(1,t/ATTACK)·exp(-max(0,t-ATTACK)/DECAY)`（0.14→0.30→回落 0.14），paint 逐帧驱动（暂停冻住、回拖复原）。非副歌/无括号不生成。
- **字色**：正文主色 / 前缀第二主色（两色反向；单色封面 HSL+180° 推互补）。
- **常量**：`ST_STRETCH=1.9`（仅 `lh=0` 回退）、`ST_NARROW=0.92`、`ST_STRETCH_MAX=3.4`、`ST_FADE=0.16`、`ST_GAP=0.12`、`ST_SLIDE=1.25`、`ST_SLIDE_DAMP=16`、`ST_SLIDE_FREQ=21`、`ST_NOTE_OP=0.14`、`ST_NOTE_PEAK=0.30`、`ST_NOTE_ATTACK=0.08`、`ST_NOTE_DECAY=0.28`（`SP_SHOCK_DUR` 行之后）；已删除 `ST_TRACK / ST_TRACK_DUR / ST_SETTLE_DUR`。
- **接入点**：CSS 块（`.st-line` 系列 + `.st-lead` 系列 + `.st-en`）+ `#asmDissolve/#asmEggLayer` 克隆样式；`asmBuildStretch / asmPaintStretch`；`asmShouldWhip`；`asmClear` 两处选择器 `.st-line, .st-lead, .st-bgnote`；writing-mode 固化列表加 `.st-lead / .st-bgnote`；彩蛋改色跳过 `eggPrevTpl!=='stretch'`；build/paint 分派；入池前临时用过 `ASM_DEV_LOCK='stretch'`，定稿时已删。
- **验证**（无头 Edge 1440×900）：副歌括号淡字 `oh yeah` 背景 rect 47×143 = 两列并集（左起长体列左、右至正文列右、同顶同高），常态 op 0.14、z 1；verse 不生成；发亮 -0.5s→+1.2s：0.14 / 0.22(+0.04) / 0.30(+0.08 峰) / 0.26 / 0.218 / 0.184 / 0.157 / 0.143，回拖复原；彩蛋克隆保留 `.st-bgnote`；滑入逐帧（首正文词 starts=11.25）：`27.5px op0` → +0.02s `18.23px op0.125` → +0.065 `1.89px` → +0.10 `-2.8px` → +0.131 `-3.13px op0.819`（过冲峰）→ +0.18 `-1.24px op1` → +0.40 `0px`；回拖复原；8 字句（带 kw 标记确认忽略）前缀「夜风」2 字列 22×143=正文高、各 `scale(0.92,3.2408)`；10 字句前缀「我把手」3 字=正文高 166；2 字句「心动」前缀「心」压短到 24px=`scale(0.92,1.08)` 与「动」齐平；`we dance in neon lights`（5 词→1）前缀 `we` Impact 2 格封顶 3.4× 列 150 vs 正文 209 居中；`dancing in the neon lights tonight`（6 词→2）前缀 `dancing in` 9 字母格压短 `sy=1.1812` 列 234=正文 234；`dancing in`（2 词→1）前缀 `dancing` 停在 1×（22px/格）相对正文 `in` 18 居中；`雨停了` 前缀 `雨` `sy=2.1605` 48=48；`I love you` 前缀 `I` 封顶 75 vs 85；`in the night` 前缀 `in` 92=92；时间推进前缀 transform 不变；彩蛋克隆保留 `.st-line` + `.st-lead`（`eggLine=1`）；`err=[]`；`node --check`、`./build.sh` 通过。
- **状态**：已定稿（2027-01-01）。`ASM_DEV_LOCK` 及调试锁分支已删；`ASM_POOL.verse` 追加 `stretch`（主歌池 9 项），绪随后确认也加副歌 → `ASM_POOL.chorus` 追加 `stretch`（副歌池 13 项）。入池抽样验证（主歌 27 句：首轮 9 句恰为 9 个池内模板各一次、`stretch` 3 次、无池外模板；副歌 40 句：`stretch` 3 次、13 个池内模板全覆盖、无 `base`；主歌命中时 `.st-line/.st-lead` 正常，副歌命中时 `.st-bgnote` 文本 `oh yeah`、op 0.14、z 1、vertical-rl；`err=[]`）。
- **彩蛋**：评估三个模板专属句内彩蛋方向（A 松绷：唱到前缀时长体列整列 `scaleY` 松一下再阻尼回弹；B 套印错位：停稳后长体列相对正文列竖直错开再滑回；C 抽格：抽走一格活字、余格平分列高再落回）后绪认为效果都不好，**不做专属彩蛋**；跨模板甩镜留屏彩蛋照常生效（克隆保留两色原色、在改色跳过列表）。
- **副歌括号旁注**：`.st-bgnote` 只在 `curSection==='chorus'` 生成；`stretch` 已入副歌池，副歌随机到它时生效。
- 预览 `stretch-preview/prefix-*.png`、`font-compare.png`（工作区，未进 git）。


## 三十、斜楔劈列 wedge（2027-01-01，新模板·构成主义方向·已定稿·副歌随机池）

- **灵感与定位**：绪提出学《赛博朋克：边缘行者》第一季 OP 的「构成主义版面 + 踩点鼓点」。现有池子里没有硬边几何 / 平涂色块 / 粗黑体这条路；它与 stretch（软弹簧、慢呼吸）正好站在两端——硬、切、一格一格。
- **雏形选择**：三个候选（色板条带 / **斜楔劈列** / 剪影闪帧）里选斜楔劈列；绪追加两个手感——进度要「卡顿感」、唱得长的词要「往复感」，长音往复定为**锯齿慢锯**（边唱边锯出来）。
- **数据前提**：前端没有鼓点/音频能量，踩点只能踩每字的开口时间 `starts`（字头≈演唱拍点）；时值 `d = 下一个唱字的开口 − 本字开口`（下一个唱字含被跳过的括号旁注），句末用 `t1`。
- **画面结构**：
  - `.wd-line` 粗黑体竖排一列（中文 `Hiragino Sans W8` ↔ Win 字体包替身 Noto Sans SC 800；英文 `.wd-en` Impact 400 侧躺），字色主色 `a`，列位同正文列（贴右缘中心线、垂直居中），括号旁注不进正文。
  - `.wd-slab` 第二主色剪影条：盖住未唱部分（z-index 11 > 字列 10），上缘是一条固定斜率的斜线（`WD_SKEW=-9°`，右高左低；`skewY` 实现），向左伸出 `WD_PADL=0.60em` 进左侧预留区当刀刃、向右 `WD_PADR=0.24em`。字一直在剪影条下方，刀线退到哪露到哪——**字本身没有逐字动画**，每帧只写剪影条一个 transform（`translate(slabX, ty) skewY(θ)`，`ty = yc − cutX·tanθ`，缓存不变不写）。
  - 刀线在字列中心的位置 `yc` 在相邻字边界（两字上下沿中点，利用竖排零缝正好是边界）之间移动；句首全盖、句尾全露；无字级时间数据时不放剪影条。
- **节奏一：短字＝棘轮一刀**（卡顿感来源）：字头前 `pre=min(WD_PRE=0.035, 0.3d)` 秒预抽（刀线上提 `WD_LIFT=0.09em`，下一个字的起点就是上一个的 `to−lift`，衔接无缝）→ 字头 `WD_HIT=0.11s` 内 easeOut、前 45% 冲到位 → 过冲 `ov=min(0.22×字程, WD_OVER=0.20em)` → 平滑回锁 → 到下一字头前完全静止。整句读感 = 冲一下、卡住、再冲一下。
- **节奏二：长字＝锯齿慢锯**（往复感）：判定 `d > max(WD_LONG_MIN=0.55, 句内中位×WD_LONG_MULT=1.6)` **或** `d ≥ WD_LONG_ABS=1.2s`。整字时值扣 pre 后分 `N=max(2, round(span/WD_SAW_P=0.40))` 轮（2.4s→6 轮 ≈0.39s/轮）；每轮 `f<0.36` 下劈（进度只在此段 easeOut 推进，刀线锯齿同时从 −0.3A 劈到 +0.7A）→ `0.36~0.50` 停 → `0.50~0.86` 慢回抽回 −0.3A → 停；摆幅 `A=WD_SAW_AMP=0.34em` 独立于字高，首尾 4%/8% 包络收掉接前后锁位，末轮结束正好锯到字底。**坑**：最初把回抽幅度定义为「单轮净行程的 30%」→ 24px 字分 6 轮后每轮只有 ~2px、回抽 0.6px 肉眼不可见；改为绝对摆幅（em）叠加在当前进度上才看得出「来回」。
- **常量**（`ST_GAP` 行之后）：`WD_SKEW=-9`、`WD_PADL=0.60`、`WD_PADR=0.24`、`WD_HIT=0.11`、`WD_OVER=0.20`、`WD_PRE=0.035`、`WD_LIFT=0.09`、`WD_LONG_MULT=1.6`、`WD_LONG_MIN=0.55`、`WD_LONG_ABS=1.2`、`WD_SAW_P=0.40`、`WD_SAW_AMP=0.34`、`WD_SAW_CUT=0.36`、`WD_SAW_HOLD=0.50`、`WD_SAW_BACK=0.86`。
- **接入点**：CSS 主块（stretch 之后、filmgate 之前）含 `.wd-line/.wd-ch/.wd-glyph/.wd-glyph.wd-en/.wd-sp/.wd-slab` 与 `#asmDissolve/#asmEggLayer` 克隆样式；`asmBuildWedge/asmPaintWedge`；`asmShouldWhip` 加 wedge；`asmClear` bbox 加 `.wd-line`、克隆加 `.wd-line, .wd-slab`、writing-mode 固化加 `wd-line`；彩蛋改色跳过加 wedge；build/paint 分派；重新加回 `ASM_DEV_LOCK='wedge'` 调试锁（未入池）。
- **验证**（无头 Edge 1440×900；「夜风掠过霓虹街角」starts 10/12.4/13.1/13.6/14.0/14.5/15.0/15.4，t1=16）：长音「夜」d=2.4→N=6，yc 10.00 `358.3`→10.13 `367.7`→10.20 停→10.35 `360.3`→10.55 `372.1`→10.75 `364.6`→10.95 `376.4`（每轮净进≈2.4px、摆幅≈7px）；短字「风」12.40 `382.0`→12.45 `410.4`（峰=406+4.4）→12.53 锁 `406.0`；副歌括号 8 字、末字按「(」开口计时不再误判长音；单字「雨」2s→L5；英文 `dance tonight` Impact 侧躺 dance 3.5s→L9 / tonight 2.5s→L6；回拖 22.2→26.5→22.2 复原 `517.9/540.7/517.9`；彩蛋留屏保留 `.wd-line/.wd-slab`（含底色与 transform）；多场景 `err=[]`；`node --check`、`./build.sh` 通过。
- **状态**：`ASM_DEV_LOCK='wedge'` 调试锁定，未入池；预览 `wedge-preview/01-covered.png ~ 10-chorus-cut.png`（工作区，未进 git）。待绪实机看手感，可调 `WD_SKEW/WD_PADL/WD_HIT/WD_OVER/WD_LONG_ABS/WD_SAW_P/WD_SAW_AMP` 等。

### 三十·补一、改版「甲」：前摇开槽 + 慢吐字（2027-01-01，替换初版「字在条下被劈露」）

- **讨论路径**：结合空心字体 → 绪提「从顶往下锯、未锯到实心、锯到在色带内空心、交接无级」→ 又提「锯子先伸出去、然后慢慢吐出词」→ 试做甲：**未吐 = 槽带里的空心模子，吐字 = 刀口退开后露出实心并从刀口挤出**。初版的短字棘轮 / 长字锯齿慢锯节奏原样保留，只换「未吐/已吐」的视觉状态。
- **两层字 + 槽带**：实心层 `.wd-line`（z10，主色 a）+ 空心模子层 `.wd-line.wd-mold`（z12，同字同字体透明填充 + `-webkit-text-stroke: WD_STROKE=0.05em 主色 a`，逐字 rect 与实心层零偏差，克隆/甩镜同时保留）；槽带 `.wd-slab`（z11，第二主色 b）包进裁框 `.wd-saw`（overflow hidden，上下沿包住整列），色带只出现在句子这一截里；刀口 = 槽带上缘（仍 `WD_SKEW=-9°`、左伸 `WD_PADL=0.60em` 刀刃）。未吐出的字被槽带盖住实心、只剩模子描边 = 色块上的空心字；刀口退开后实心露出。
- **时序坑（关键）**：Swift 换句判定 `line.time <= matchedPos + 0.05`，新句只在 `t0−0.05s` 才推到前端；在 `t0` 之前放 0.4s 的「刀口先扫到列底再弹回」前摇在真机看不到（headless 直接 render 单句才看得到）。因此入场「先伸出去」改为**探刀** `.wd-probe`：主色 a 斜条（与槽带同宽同斜角，高 `WD_PROBE_H=0.50em`，在裁框内、槽带之上模子层之下），`ps = t0 − WD_PRE_LEAD(0.05)` 起算，`WD_PROBE=0.34s` 内下探（占 `WD_PROBE_DOWN=0.55`，easeOutCubic 到 `wdProbeEnd = 末字底 − 0.10fs`）再 smoothstep 回位，窗口外 `display:none` 不写样式；吐字仍严格踩字头。
- **吐出挤出（两层 glyph 同做 `scaleY`，`transform-origin:50% 0`，缓存不变不写）**：字头前 `sq` 秒（前一字的预抽窗口；首字用 `WD_PRE`）内 1 → `WD_EXT=0.60` 连续预压（smoothstep，消除咬入瞬间 1→0.6 的跳变）；切开中（短字 `hit` 内 / 长字 `sawSpan` 内）按刀口位置 `e=(yc−top)/(bot−top)`（clamp 0~1.2）从 `WD_EXT` 撑满到 1，过冲 ≤1.08 由刀口棘轮过冲直接带出；锯齿往复时字形同步轻微伸缩。收尾条件：短字 `eta≥hit` / 长字 `eta≥sawSpan` 即复位，避免末段预抽时被拉缩。
- **末字边界**：末字 `to = 字底 + edgeDrop + 2`（`edgeDrop=|	an|·cutX`，让刀口连同左端刀刃一起退过字底，句末槽带归零、不残留色块）。
- **新增常量**（`WD_SKEW` 之前）：`WD_PRE_LEAD=0.05`、`WD_PROBE=0.34`、`WD_PROBE_DOWN=0.55`、`WD_PROBE_H=0.50`、`WD_EXT=0.60`、`WD_STROKE=0.05`。
- **接入点变更**：克隆选择器 `.wd-slab` → `.wd-saw`（探刀在裁框里随裁框一起 clone）；CSS 加 `.wd-line.wd-mold`（z12、glyph 透明填充，克隆层同步）、`.wd-glyph{transform-origin:50% 0%}`、`.wd-saw`、`.wd-probe`（display none）；`asmBuildWedge` 建两条 line + 裁框 + 槽带 + 探刀；`asmPaintWedge` 去掉 t0 前刀口前摇分支（`cur<0 → yc=wdTop0`），加探刀与挤出循环。
- **验证**（1440×900）：实心/模子各 8 字、逐字 rect 差 `[0,0,0,0]`、z 10/12/11、裁框 41×186 overflow hidden；探刀 9.94 隐藏 → 9.96 `385.3` → 10.00 `466.0` → 10.12 `535.7`（底 535.8）→ 10.20 `470.3` → 10.28 `360.5` → 10.30 隐藏；「夜」挤出 9.98 `0.843` → 10.00 `0.600` → 10.14 `0.705` → 11.00 `0.857` → 12.39 复位；「风」预压 `0.679` → 切开 `0.818` → 过冲 `1.080` → 锁 `406.0`；英文 `dance tonight` 两层 Impact 对齐 0、11.0 `0.759`；副歌括号 8 字正确；2 字/单字/11 字无 wt 正常；回拖状态完全复原；彩蛋克隆保留 `.wd-line`×2 / `.wd-mold` / `.wd-saw`(overflow hidden z11) / `.wd-slab`（底色+transform）/ 模子描边；`err=[]`；`node --check`、`./build.sh` 通过。
- **状态（2027-01-01）**：`ASM_DEV_LOCK='wedge'` 调试锁定、未入池；预览 `wedge-preview-jia/`（工作区，未进 git）。待绪实机看手感：可调 `WD_PROBE / WD_PROBE_DOWN / WD_PROBE_H / WD_EXT / WD_STROKE` 等。

### 三十·补二、锯子改「两块四边形」+ 字不做形变（2027-01-01，替换宽槽带 + 挤出字形）

- **问题与决策**：绪认为宽槽带像一块平涂色板、锯子本身简陋；左翼/刀脊/齿等细节方案被否，绪直接给出结构：**两个四边形**——槽带收窄到与字列左右只多 2pt，另一个右侧与带子左缘对齐、向左伸出、上沿始终比刀口低一截；颜色用**白/黑**（构成主义三色），层永远在锯子下方，按主题色明暗定（浅色系用白）。另：字跟着锯头上下颠「喧宾夺主」→ 去掉字形形变。
- **结构**：`.wd-slab` 变刚体容器（每帧只写它一个 transform），子元素 `.wd-wing`（先 append、压在下面）+ `.wd-band`（第二主色 b、压在上面）。几何：`side=fs·WD_SIDE=0.12em`（fs22→2.65px≈2pt）、`bandW=lw+2·side`、`wingW=fs·WD_WING=0.46em`（12.1px；元素宽 = wingW+2，右缘多伸 2px 藏进带子下免斜边亚像素缝）、`WD_STEP=0.26em`（翼上沿比刀口恒定低 5.7px）；`wrapX=bandX-wingW`、`wrapW=wingW+bandW`、`cutX` 以裁框左缘为原点；斜率不变 `WD_SKEW=-9°`。末字退让 `edgeDrop=|tan|·bandW/2` 重算；`wrapTop` 仍按 `edgeRise=|tan|·(wrapW-cutX)` 留头。
- **左翼颜色**：`WD_LUM=0.5`，取**主色 a** 的 sRGB 相对亮度（线性化后 0.2126/0.7152/0.0722 加权）：≥0.5 → `#FFFFFF`（浅色系用白），否则 `#000000`。三色限色 = 主色字 + 第二色带 + 黑白印版。
- **探刀**：收窄到槽带同宽，`left=wingW`、宽 `bandW`；因自有局部坐标中心变为 `bandW/2`，新增 `wdProbeCx=bandW/2` 用于 `pty=pt−wrapTop−wdProbeCx·tan`，与刀口对齐。
- **去字形形变**：删除 paint 中整段 glyph `scaleY`（预抽预压、按刀口位置 `e` 撑满、过冲）与 `WD_EXT` 常量；`wdItems/timed` 去掉 glyph/mglyph/st/top/bot 字段；`.wd-glyph` 的 `transform-origin` 留着但不再用。字只靠刀口退开由「空心描边」变「实心」。
- **验证**（1440×900）：bandW 27.3（lw 22，side 2.65）、wingW 12.1、rig 子序 wing→band；主色 #E63946→黑翼、#FFD166→白翼；逐字 rect 对齐差 0；长音/短字过冲全程 glyph transform 为空；探刀宽=bandW；回拖复原；彩蛋克隆保留 wing/band 底色与定位、rig transform、saw overflow/z11、模子描边；`err=[]`；`node --check`、`./build.sh` 通过。预览 `wedge-preview-quads/01-band-wing-black.png ~ 07-light-white-wing.png`。
- **状态**：仍 `ASM_DEV_LOCK='wedge'` 调试锁定、未入池。

### 三十·补三、收尾两拍：停靠 + 收刀（2027-01-01，替换「框底齐列底吃掉」）

- **问题**：原裁框底 = `末字字底+2`，末字一吐完槽带/左翼就整块滑出框外，收尾没有落定拍，也看不出「下到哪里」。绪在 A 底座留尾 / B 整把坠出屏外 / C 刀走垫留 里定 **A+C 结合**：先停靠（双色底座压住字脚），再收刀（槽带尾巴滑出裁框，只留黑白翼垫块）。
- **几何**：`wrapBot = 末字字底 + fs·WD_TAIL`（`WD_TAIL=1.50em`≈33px）。整句期间槽带+左翼下缘都齐在这条地线；句首开槽时字列下就已垫出一截。`wdProbeEnd = wrapBot − fs·WD_PROBE_H − 2`（探刀探到槽底再弹回）。末字 `to` 不变（`字底+edgeDrop+2`），底座高 = 终态翼垫 + 停在字脚下的槽带尾巴。
- **节奏**（纯 p 函数）：`lockT = s + (long ? sawSpan : hit)`（落定时刻，存入 `wdItems`）→ 驻留 `WD_DWELL=0.09s` → `u=clamp((p−lockT−DWELL)/WD_EXIT)`，`exitAdv=(wrapBot+edgeRise−to)·u²`（`WD_EXIT=0.17s`，ease-in 加速出框），`yc=to+exitAdv`。左翼留在刚体里反向补位 `translate(0, −exitAdv)`（局部 y 平移在 skewY 下仍是纯竖直），屏幕上停在落定位置不动，被 `wrapBot` 裁出约 `WD_TAIL−0.62em` 高的垫块；全程仍只有一个刚体 transform + 翼一个反补 transform（都缓存字符串，只在变时写）。回拖到驻留前自动复原（`exitAdv=0`、翼回 `translate(0px,0px)`）。
- **克隆层**：`.wd-saw` 整棵 clone，翼的内联反补 transform 自动带过去（跨模板甩镜/彩蛋留屏都保留）。
- **验证**（1440×900，同示例句）：saw 底 571；停靠 15.52~15.60 `slab 191.81 / wing 0 / wingT 549.7`；退场 15.64→15.80 wing −1.72/−6.87/−18.13/−31 且 wingT 恒 549.7；16.3 终态 slab 222.81 / wing −31；回拖 16.3→15.62 wing −0.43；浅色主色白翼白垫、长末字、单字、副歌、探刀均正常；克隆层 wing `translate(0px,-31px)`、band 底色、slab transform、模子描边保留；`err=[]`；`node --check`。预览 `wedge-preview-quads/08-hybrid-end-strip.png`、`09-hybrid-states.png`。
- **状态**：2027-01-01 定稿——实机确认收尾参数合适；删 `ASM_DEV_LOCK='wedge'` 与 `pickAsmTemplate` 调试锁分支，`ASM_POOL.chorus` 追加 `'wedge'`（14 项），主歌池不含；不做专属彩蛋（通用留屏彩蛋照常可用、改色跳过保留）。抽样：副歌 56 句=4 轮×14 模板、每轮恰 1 次 wedge；主歌 27 句=9 模板各 3 次无 wedge。甩镜（whip）表现另议。

---

## 三十一、重复句专用处理「定格回声 · 同模板原地重播」（2027-01-01）

- **问题**：相邻两句歌词原文完全相同（副歌复读常见）此前没有统一处理：hollow 模板自带一份白色描边回声字；kwwall / flingcard 走特殊分支保持同一模板原地重播；其余模板照常随机抽模板，同一句可能抽到完全不同版式，重复读不出来。另外 kwwall / flingcard 分支判的是 `asmPrevTemplate`（Tₙ₋₂）而不是 `asmTemplate`（Tₙ₋₁），存在「粘模板」误判；强制重播也不更新洗牌袋 / `lastAsmTemplate / sameRun`。
- **方案选择**：A 定格回声重播（选中）/ B 换新模板 + 只留旧句残影 / C 专属复读模板。选 A：同一版式再来一次最直接表达「同一句话又说了一遍」，且零模板适配（回声垫只克隆上一句成品）；B 读感弱且与彩蛋留屏抢层；C 需整套新模板且倒数第二句被强制切走。
- **判定**：`echoLine = curText!=='' && curText===lastCurText && idx>=0 && prevIdx>=0 && idx!==prevIdx`（排除切排版/同句重渲染 re-render 造成的假重复）。
- **分流**（render 的 assemble 分支，每句都会先 `asmEchoMode=false`）：
  - `kwwall` / `flingcard`：保持原特例（判 `asmTemplate`，修复旧判 `asmPrevTemplate` 的错位）——同模板原地重播，不叠回声层；
  - 其余模板：`setAsmTemplate(上一句模板)`（不重抽、`asmPrevTemplate` 对齐、`asmWhipBetween=false`），`sameRun/lastAsmTemplate` 照常记账，`asmEchoMode=true` → 不走甩镜、不抽彩蛋。
- **新层**：`#asmEchoLayer`（fixed inset:0 z-index:6，低于正文 #asm(7)），每组回声包一个 `.asm-echo-grp`（absolute inset:0，整体 transform + opacity）。CSS 侧把原有含 `#asmEggLayer` 的克隆选择器全部加平行别名 `#asmEchoLayer`（与彩蛋留屏同套模板克隆基础样式）；`hollow` 专属 `.echo`（CSS + asmBuild 段）删除，统一走回声层。
- **回声生成**（`asmEchoPush`，asmClear 的 echo 分支调用）：
  - 克隆选择器与甩镜同套（`.aw, .note, .kwback, .kwcard-line, .kwcard-card, .hollowline-line, .flowline, .duo-line, .og-line, .od-line, .ht-line, .fu-line, .fd-line, .fg-line, .sp-line, .st-line, .st-lead, .st-bgnote, .wd-line, .wd-saw`）；剔除 `fg-leak` 与 glitch 临时分身 `.gdup`；流式竖排容器/旁注/关键词大字内联固化 writing-mode；克隆内所有元素 `animation:none; transition:none`（静止的上一版印张）。
  - 起步与滑出：组先以当前主列位 `(0,0)`、opacity 1 挂在层上（与旧句位置对齐，避免瞬间跳位），下一帧起 `ECHO_SLIDE=0.32s cubic-bezier(.25,.6,.3,1)` 滑到 `(-ECHO_DX, +ECHO_DY)` 并淡到 `ECHO_OP`。`ECHO_DX=1.15em`、`ECHO_DY=0.85em`（fs22 → -25.3px / +18.7px）。
  - 阶梯叠（三连及以上）：旧一级组再滑到 `(-2·DX, +2·DY)` 并淡到 `ECHO_OP_OLD=0.10`；最多 `ECHO_MAX=2` 组，超出移除最老；新的 push 会清掉不在册的淡出残留。
- **清场**：任何非回声换句（asmClear 开头，早于甩镜/模板消散/硬切分支）`asmEchoClear(false)`：0.22s 淡出、260ms 后移除；`asmWipe` 立即清空并复位 `asmEchoMode`。回声句换句时 `asmClear` 还会清 egg 层、复位 `asmEggActive/asmEggMode/asmEggDir/asmLastPhase`、清空 `asmDissolveRoot`、清 `asmWhipTimer`。
- **常量**：`ECHO_OP=0.25`、`ECHO_OP_OLD=0.10`、`ECHO_DX=1.15`、`ECHO_DY=0.85`、`ECHO_SLIDE=0.32`、`ECHO_MAX=2`。
- **验证**（无头 Edge 1440×900）：池内 15 个模板（除 kwwall/flingcard）逐一回声——1 组、op 0.25、位移 (-25.3,18.7)，克隆元素列表正确，`err=[]`；独立页面克隆归位（opacity 1 / translate 0）与原句终态像素对比差异 0.00%~0.51%（抗锯齿为主，kwglow 0；duotone 经 computed 对比仅容器默认色与恒等 transform 差异）；三连/四连 组上限 2、旧组 op 0.10 (-50.6,37.4)；不同句（hollow 模板消散 / wedge 同模板甩镜）回声均清掉且甩镜正常；kwwall 特例保持、`n-2=kwwall / n-1=hollow / n 重复 hollow` 走 hollow 回声（修复粘模板）；彩蛋残留态进回声被清理；切 reveal→assemble 清场；`node --check`、`./build.sh` 通过。
- **状态**：已实现并实机待确认；非重复句路径、甩镜缓动（`.42,0,.58,1`）与随机池不受影响。
- **迭代（2027-01-01 晚）：回声改走「旧墨回墨」（A）**——绪先觉回声偏亮（重播模板把热光/过曝又演一遍），后定「echoline 也去做 A」：除 `ECHO_FREEZE_SKIP=['keepedit','stairs','cardlift','stretch','kwwall','flingcard']` 外，回声不再重播模板；`asmClear` 的 echo 分支先 `asmEchoInkCapture()` 抓本句可见 token 的开口时刻与纵向位置（扫叶文本节点按文字/位置匹配回 token），成功后置 `asmEchoFrozen=true`：**上一句成品 DOM 原样留在 `#asm` 当实墨层**（`asmBuild` 早退不重建、`asmPaint` 走 `asmPaintEchoInk`），`asmEchoPush(true)` 把成品克隆留在原位（translate(0,0)、`ECHO_INK_OP=0.36`）当旧墨底；每帧按 token 开口时刻推一条自上而下的墨线，`#asm` 写 `mask-image: linear-gradient(to bottom, #000 front, transparent front+ECHO_INK_EDGE)`，只显露墨线以上的实墨，以下透出旧墨。旧级回声组只左沉一格淡到 0.10。三连仍阶梯叠。详见 §33 的「回声·旧墨回墨」条。

---

## 三十二、卡片抬字 cardlift（2027-01-01，新模板·已定稿入副歌池）

- **定位与来源**：绪「查看 kwcard 的卡片实现方式，新建一个模板，让每个字按唱到的顺序像那样被卡片送上来」。沿用 kwcard 的卡片语言（主题色实心长方形、卡片覆盖→退开露字），但从「关键词一张卡」扩展为**每个字一张卡**：中文一字一张、英文整词一张，按唱到的顺序由卡片扫入字格。
- **方向迭代（2027-01-01 晚）**：初版是垂直方向（卡片从字格下方升入、自下而上擦除）；绪要求「不要从上往下，和 kwcard 一样从左出现，但这个模板从右边滑出」→ 改为纯 `clip-path` 横向扫动：入场右边界往右退（从左扫入，与 kwcard 扫色同向），离场左边界往右收（向右扫出），卡片不再做位移。
- **结构**：每个非空格 token 一张卡，括号 token 不进正文，空格 `.cl-ch.cl-sp` 用 nbsp 占位不建卡。
- **双排（2027-01-01 第 2 步）**：整句按非空格 token 数拆成左右两列（`leftN=round(total*2/3)`，total≥2 时左右各至少 1 个），左列 `.cl-line.cl-col-l` 排前 2/3 词、右列 `.cl-line.cl-col-r` 排后 1/3 词；两列各自竖排流式；左列在整块顶部起排，**右列底部对齐**（右列 y = topY + blockH − rh，两列底边齐平）；整块水平/垂直居中。列间缝隙 = 两侧卡片留边（`2×0.18em`）`+ CL_GAP=0.12em`，即卡片外沿紧贴（实测缝隙 2.7px）。空格跟随前一个非空格所在列，列首/列尾空格裁掉；右列无词时不建右列。
  - 每 token = `.cl-ch`（`position:relative`）：
    - `.cl-glyph` 底字：最终主题色 `a`；默认 `opacity:0`，卡片到位那一帧起显形。底字与卡片同色，被卡片盖住时天然隐形，无闪色。
    - `.cl-mask` 字格小窗：absolute 四边外扩（横 ±0.18em、纵 ±0.08em），`overflow:hidden`——卡片只在各自字格小窗里出现。
    - `.cl-card` 卡片：absolute 填满小窗，`box-sizing:border-box; padding:0.08em 0.18em`（= 小窗留边，内容盒正好 = 字格）；背景 `a`；内含 `.cl-ink` 反色墨字（与底字同字体/字号/字距/行高，排版逐像素对准底字，实测 rect 差 0）。
  - 墨色：按 `a` 的 sRGB 相对亮度二选一（线性化后 `L>0.5` 用 `rgb(18,18,18)` 深墨、否则 `rgb(255,255,255)` 白墨，同 duotone 章上墨）。
- **时序**（`asmPaintCardlift` 按播放位置 `p` 逐帧算，暂停冻住、回拖复原；`s0=starts[tk.a]`；卡片全程不位移，只用 `clip-path`）：
  1. 唱到前（`t≤0`）：`clip-path: inset(0 100% 0 0)`（`CL_HIDE`）、底字 `opacity 0` → 整格不可见。
  2. 扫入（`0<t<CL_RISE`）：`e=1−(1−k)³`（cubic easeOut），`clip-path: inset(0 (1−e)·100% 0 0)`——右边界往右退，卡片从左扫入，把反色墨字带出来；底字仍隐藏。
  3. 落位（`CL_RISE≤t<CL_RISE+CL_HOLD`）：`clip-path: inset(0 0 0 0)`（`CL_FULL`），底字显形（被卡片盖住，不可见）。
  4. 离场（`…≤t<…+CL_EXIT`）：`clip-path: inset(0 0 0 e·100%)`（`e=k²`，easeInQuad）——左边界往右收，卡片向右扫出；墨字随卡片被裁掉，底下同色的主题色底字从左往右露出。
  5. 扫尽（`t≥…`）：`clip-path: inset(0 0 0 100%)`（`CL_GONE`），只留主题色字。
  - 为何不用位移：垂直初版曾用 `translate` 滑出，墨字移动与底字露出形成双影，故改用 `clip-path` 原地擦除；横向沿用同一思路，也避免了亚像素漏线（原垂直方案的 `CL_OFF=2px` 已随之删除）。
- **样式作用域**：`.cl-*` 为全局类（不以 `#asm` 限定），甩镜/回声/彩蛋把 `.cl-line` 整棵克隆到 `#asmDissolve/#asmEggLayer/#asmEchoLayer` 后同套样式继续生效；内联的 `transform/clipPath/opacity/color/backgroundColor` 随 cloneNode 保留。
- **专属彩蛋「回洗」（2027-01-01 第 4 步）**：整句最后一张卡扫出完毕（`max(s0)+t3`，`t3=CL_RISE+CL_HOLD+CL_EXIT`）后停 `CL_EGG_DELAY=0.10s`；若本句抽中（每句在 build 时抽一次 `clEggOn`，不按字抽），全部卡片按读序（左列上→下、再右列上→下 = `asmWords` 顺序）用压缩时长重演三拍：扫入 `CL_EGG_RISE=0.13s`（cubic easeOut，右边界往右退）、落位 `CL_EGG_HOLD=0.04s`、扫出 `CL_EGG_EXIT=0.15s`（easeInQuad，左边界往右收），相邻字起扫错开 `CL_EGG_STAG=0.03s`。重演时该字从前态回 `CL_HIDE` + 底字藏（短暂消隐）、卡片带墨字扫入、扫出露底字——像被重新印了一遍。字距自适应：`avail=nextT0-0.02-(lastEnd+DELAY)-per`，`avail<0.05` 本句不演，否则 `stag=min(CL_EGG_STAG, avail/(n-1))`。纯按 `p` 计算：暂停冻住、回拖复原；回洗在 `nextT0` 前完成，不与甩镜冲突。
- **常量**（glitch 常量区之后）：`CL_RISE=0.20`（扫入秒）、`CL_HOLD=0.08`（落位停一拍秒）、`CL_EXIT=0.24`（扫出秒）、`CL_HIDE/CL_FULL/CL_GONE` 三个 `clip-path` 终态串、`CL_PADX=0.18`（卡片横向留边 em，须与 CSS `.cl-mask/.cl-card` 同步）、`CL_GAP=0.12`（双排列间卡片外沿缝隙 em）、彩蛋 `CL_EGG_P=0.18`（`const`，每句触发概率，定稿已固化写死）、`CL_EGG_DELAY=0.10`、`CL_EGG_RISE=0.13`、`CL_EGG_HOLD=0.04`、`CL_EGG_EXIT=0.15`、`CL_EGG_STAG=0.03`。
- **接入点**：CSS 主块（flingcard 之后、点阵屏之前）；`asmBuildCardlift / asmPaintCardlift`（`asmBuildKwcard` 之后）；`asmBuild`、`asmPaint` 分派；`baseX` 居中名单加 `cardlift`；`asmShouldWhip()` 加 `cardlift`（无专属消散，走通用甩镜）；`asmClear` 三处克隆选择器加 `.cl-line`（egg bbox/甩镜克隆/回声克隆）、两处 writing-mode 固化 classList 加 `cl-line`；彩蛋改色跳过加 `eggPrevTpl!=='cardlift'`。
- **验证**（无头 Edge 1440×900）：中英混排（`I love you 霓虹街角`）各 token 墨字与底字 rect 差 0；8 字句横向逐帧 `clip inset(0 100% 0 0) → inset(0 42.19% 0 0) → inset(0 12.5% 0 0) → inset(0 0 0 0) → inset(0 0 0 25%) → inset(0 0 0 84.03%) → inset(0 0 0 100%)`，回拖复原；双排 8 字左 5/右 3（卡片缝隙 2.7px、整块中心 x=720、右列 y 438.1 vs 左列 390.6 且底边同 509.4）、11 字带标点左 7/右 3、26 字左 17/右 9（底差 0）、英文左 5/右 2（底差 0）；单字只建左列、2 字左 1 右 1；回声/彩蛋克隆各 2 条 `.cl-line`；`err=[]`、`node --check` 通过。
- **调试锁（调试期用过，定稿已删）**：`ASM_DEV_LOCK` 及 `pickAsmTemplate` 开头分支已移除；定稿后 `ASM_POOL.chorus` 末尾入池（14→15 项），`ASM_POOL.verse` 不含。
- **回洗验证**：`CL_EGG_P=1` 8 字句逐帧（起洗 16.02，字距 0.03）：16.05 首字 `inset(0 45.52% 0 0)/gl0` → 16.16 首字满窗、第 5 字 60.58% → 16.24 首字扫出 11.11%、第 8 字 78.65% → 16.55 全终态；读序左列先右列后；回拖复原；`P=0` 无重演；`nextT0=15.95` 不演；`nextT0=16.45` 字距自动压到 0.0129 仍完整；回洗中换句无残留、回声正常；`err=[]`、`node --check`、`./build.sh` 重装一致。预览 `cardlift-preview/20-egg-rewash-frames.png`。
- **定稿入池验证**：无锁；副歌 60 句 4 轮各模板各 4 次、每轮 15 个各不相同；主歌 27 句 9 模板各 3 次、无 cardlift；真实 render 30 句 15 模板各 2 次、cardlift 两列 9 卡终态正常；idx=0 恢复 `flow`；`err=[]`、`node --check`、`./build.sh` 重装一致。
- **状态**：已定稿并入副歌池（随 v1.1.24 发布）；预览 `工作区/cardlift-preview/01~20`。

---

## 三十三、保留编辑 keepedit（2027-01-01，新模板·规则触发·不进随机池·已定稿）

- **定位与来源**：绪「现在缺少一个『近似相邻歌词排版』的方式」，以 Tyler, The Creator《EARFQUAKE》为例——相邻两句大部分重复、只换/增/删个别词。单做一个模板：歌词走到第一句时从甩镜进入，模板内连续处理所有相似句（run），直到下一句不相似才甩镜走。**完全相同的句子仍走 `echoLine`（定格回声）**，不进本模板的差异编辑。
- **绪定的规则**：第一句唱完后保留它与第二句相同的部分，第二句不改动相同部分、直接在它前/后添加字成为第二句，**落点原位保留**；中间不同则分开相同部分、新词**从右侧插入**（让位是刻意设计，要有打开/收缩适配下一句的词）；重复部分被唱到做**播放进度**（初版提亮→后改为「旧墨回墨」A）；删除也做（**合拢**）；run 内部**不甩镜**，结束才自然甩走；模板内重复部分本身就是关键词，**不做关键词特化**。
- **触发（规则，不抽签）**：`render()` 的 assemble 分支，`pickAsmTemplate` 之前两条：
  - 续演：`asmTemplate==='keepedit' && asmPrevText && curText && kpSim(asmPrevText, curText)>=KP_SIM` → 保持本模板（`sameRun` 照常记账）。
  - 起点：`curText && s.next && kpSim(curText, s.next)>=KP_SIM` → 强制 `setAsmTemplate('keepedit')`。若上一句也是 keepedit 但与本句不相似（run 断后又起新 run），把 `asmPrevTemplate` 置哨兵 `'__kpbreak'`，强制跨模板甩镜并让 build 当全新句。
  - `asmClear` 里 `asmWhipBetween=(asmPrevTemplate!==asmTemplate)`：跨模板进/出走既有甩镜；`keepedit` **不进 `asmShouldWhip()`** → run 内重建不甩镜。`asmPrevText=lastCurText` 在 `render()` 开头、`lastCurText=curText` 之前取值。
- **token 分组（`kpGroupChars`）**：内容单元 = 中文一字 / 英文整词（`tokenize` 非空格 token）；纯标点正则 `^[，。、！？；：…—,.!?;:'"“”‘’()（）【】\[\]《》~～\-]$` 的 token 并入相邻单元：**紧贴前词（无空格）收进前词尾巴**（`complication,`、`Oh,`、`'Cause` 的前引号），**被空格隔开的留给后一个词当前缀**（`fault (Girl)` 的左括号不粘到 `fault` 上），句首悬空标点攒成 lead 贴第一个词。标点不单独参与 diff（否则仅共享括号会被误判相似、锚点落在括号上）。
- **相似度与对齐**：`kpNorm` 小写（英文大小写不敏感）；`kpAlign` 先裁公共前缀、再裁公共后缀，中段 DP LCS（`Uint16Array`），返回 `[prevIdx, curIdx]` 对（按 cur 递增）；`kpSim = pairs.length / min(句A token 数, 句B token 数)`；阈值 `KP_SIM=0.6`。
- **版面**（`asmBuildKeepedit(baseX, base, metaIdx)`；`baseX=VW/2`，`baseX` 居中名单已加 `keepedit`）：竖排列；token 间距 `KP_GAP=0.06×fs`；原文词间空格不建空格块，折算为竖向间隔 `KP_SPACE=0.34×fs`（存 `gb`，`stepAfter(ci)=h+S+下一 token 的 gb`）。每 token 一个 `.kp-tok`（内含 `.kp-in` 作缩放/发光载体），英文词加 `kp-wd`（Futura 侧躺）、括号词加 `kp-meta`（0.72em、`.kp-in opacity .55`）。
- **续演（对齐成功，`asmPrevTemplate==='keepedit' && prevSnap.text===asmPrevText` 且对齐率 ≥ `KP_SIM`）**：
  - 保留 token 沿用上句快照 `w/h/gb/x/y`（不重新量），`x` 钉原坐标；anchor = 第一个保留 token，`ys[anchor]=prevSnap.y`，向上 `ys[ci]=r1(ys[ci+1]−stepAfter(ci))`、向下 `ys[ci]=r1(ys[ci−1]+stepAfter(ci−1))`；锚点钉原位，整列不重新居中；新增 token `x=r1(baseX−w/2)`。
  - 间隙 `bounds=[(-1,-1)].concat(pairs, [[prevToks.length, curToks.length]])`（末界是 prev 在前、cur 在后）；`mid=(g>0 && g<bounds.length-2)`——**只有夹在两个保留对之间的间隙**推动后续保留词让位/合拢；`hIns = curSpan−direct`、`hDel = prevSpan−direct`（`curSpan/prevSpan` 左右保留词间整段跨度、`direct = items[cC].h+S+items[cN].gb` 为两端保留词直接步进，两句一致）。
  - 时间窗：有插入 `tEnd=首个新词.t`、`tStart=max(t0, tEnd−KP_OPEN)`（提前量不跨句）；纯删除 `tStart=t0`、`tEnd=tStart+KP_CLOSE`。
  - 退场旧词：对本间隙 `del` 在上一句原位建 `.kp-old`（推入 `kpOld`）；有补位新词时旧词留到新词开滑那刻 `tEnd` 才淡出 `KP_CLOSE`（替换槽不空窗），纯删除则句首直接退。
  - 快照 `kpSnap={text, items:[{s,k,meta,gb,x,y,w,h}]}`；**保留词 y 记本句唱完的最终显示位** `r1(prevY + Σ_{mid && leftRank<rank}(hIns−hDel))`，下一句才零漂移。
- **全新句（run 起点/无可用快照）**：`r1` 0.1px 格逐步累进 `yy=r1(yy+prev.h+S+it.gb)`、`topY=clamp((VH−blockH)/2)`、`it.y=r1(it.y+topY)`；所有 token `role:'ins'`，按各自 `starts/t0` 的 `wt` 从右入场（复用与续演同一套 paint）。整列垂直/水平居中。
- **绘制**（`asmPaintKeepedit(p)`，全部是播放位置 `p` 的纯函数，暂停冻住、回拖复原）：
  1. 保留词 `y = prevY + Σ_{mid && leftRank<rank}(hIns·o − hDel·d)`；打开 `o=1−(1−k)³`（easeOutCubic）、收拢 `d=k²(3−2k)`（smoothstep），`k=clamp((p−tStart)/(tEnd−tStart))`，`op=1`。
  2. 新词 `dt=p−it.t`：`dt≤0` → `op 0`、`tx=VW−it.x+40`（屏幕右外）；`0<dt<KP_SLIDE`（0.22s）→ easeOutCubic 滑入、前 0.35 时长线性淡入；之后 `op 1, tx 0`。
  3. **唱到回墨（A，原「唱到提亮」已删）**：保留词在新句开始时底色退成「旧墨」淡色（建元素时 `.kp-in` 行内 `color-mix(in srgb, var(--awc1, var(--c1, #fff)) 40%, transparent)`，`KP_INK_DIM=0.40`），并在 `.kp-in` 内叠一层同字 `.kp-lit` 实墨层（初始 `clip-path: inset(0 0 100% 0)`）；到开口时刻 `it.t` 起自上而下扫出实墨：`k=clamp((p−ink0)/(ink1−ink0))`，`clip-path: inset(0 0 ((1−k)·100)% 0)`；`ink1=ink0+clamp(下一词.t−ink0, KP_INK_MIN=0.14, KP_INK_MAX=0.45)`（末词封顶 `t1`）。不加光、不缩放、不改版面；新词仍是 wt 从右滑入（实墨）。
  4. 旧词 `k=clamp((p−tStart)/(tEnd−tStart))`、`d=k²(3−2k)`，`opacity=1−d`、`.kp-in` `scale(1−0.12d)`。
  5. 尾奏淡出复用 cardlift 的 `outroTitleTick` / `outroTitleEligible` / `OUTRO_*`，最后 `asmRoot.style.opacity=outOp`。
- **清理**：`asmWipe` 复位 `asmPrevText=''; kpSnap=null; kpItems=[]; kpGaps=[]; kpOld=[];`（切排版/切主题重建快照作废）。`asmClear` 正常换句时旧 `.kp-tok/.kp-old` 随 `asmRoot` 清空；跨模板甩镜/回声克隆选择器已含 `.kp-tok`（`asmClear` 两处）与 `.kp-in`（`freezeAsmFonts` 的 `SEL`）。
- **常量**：`KP_SIM=0.6`、`KP_OPEN=0.16`、`KP_SLIDE=0.22`、`KP_CLOSE=0.22`、`KP_INK_DIM=0.40`、`KP_INK_MIN=0.14`、`KP_INK_MAX=0.45`、`KP_GAP=0.06`、`KP_SPACE=0.34`；状态 `let kpSnap=null, kpItems=[], kpGaps=[], kpOld=[];`、`let asmPrevText=''`（`lastCurText` 附近）；CSS `.kp-in{position:relative}`、`.kp-lit{position:absolute;left:0;top:0;white-space:nowrap;color:var(--awc1,var(--c1,#fff));pointer-events:none}`。
- **回声·旧墨回墨（A，通用模板，2027-01-01 晚）**：`echoLine` 对 `ECHO_FREEZE_SKIP=['keepedit','stairs','cardlift','stretch','kwwall','flingcard']` 之外的模板不再重播——`asmClear` echo 分支：`const ink=(skip? null : asmEchoInkCapture()); const freeze=!!(ink&&ink.anchors.length)`；freeze 时 `asmEchoPush(true)` 把上一句克隆留在原位（translate(0,0)、`ECHO_INK_OP=0.36`）当旧墨底，**不清空 `#asm`**（上一句成品原样当实墨层），置 `asmEchoFrozen=true; asmEchoInk=ink` 并先 `asmPaintEchoInk(nowPos())` 防闪；`asmBuild` 见 `asmEchoFrozen` 早退，`asmPaint` 首行转 `asmPaintEchoInk`；`asmClear` 开头/`asmWipe` 复位 `asmEchoFrozen/asmEchoInk` 并清 `#asm` 的 `mask-image`；`asmClear` 尾 `asmRoot.opacity` 重置跳过 frozen。
  - `asmEchoInkCapture()`：当前句（=上一句）非空格/非括号 token + `starts`；扫 `#asm` 叶文本元素（有直接非空文本节点，排 `.note`/`.gdup`），按文字匹配回 token；同 token 多层按 rect 重叠（ix/iy 均 > 40% 较小边）归并，乱序/模具层先找未占位同名 token，再按纵向最近兜底；每 token 取 rect 的 `top/bot`（视口坐标），按 `t` 排序存 `anchors`。
  - `asmPaintEchoInk(p)`：前沿 `front`：`p≤an[0].t` 在 `an[0].top−1.5`（全隐）；相邻锚点间线性 `top_i → top_{i+1}`；末词 `dLast=clamp(t1−t_last,0.12,0.55)` 走 `top→bot`；`mask-image=linear-gradient(to bottom, #000 front, transparent front+ECHO_INK_EDGE=1.5px)` 写到 `#asm`（`maskImage` + `webkitMaskImage`，字符串未变不重写）。纯 `p` 函数，暂停/回拖可逆。
  - skip 名单模板（含 keepedit 用自身回墨）走旧 `asmEchoPush()` 左沉重播路径。三连回声：旧幽灵组左沉一格、op 0.10。
- **接入点**：CSS 主块在 `.cl-line .cl-ink{display:block;}` 之后（全局类 `.kp-*`，甩镜/回声克隆后直接生效）；核心块插在 `// —— hollowline（整齐空心灌入）` 之前；`asmBuild` / `asmPaint` 分派各一行；`render()` 开头 `asmPrevText=lastCurText` 与两条模板分支；`asmWipe` 复位；`baseX` 居中名单加 `keepedit`；两处克隆选择器加 `.kp-tok`、`freezeAsmFonts SEL` 加 `.kp-tok, .kp-in`。
- **不进池、无调试锁**：`ASM_POOL.verse/chorus` 均未加，`asmShouldWhip()` 未加；`echoLine` 命中优先于本模板。触发完全靠相邻句相似度规则（绪会挑相邻句相近的歌实机试）；如需强制预览可在控制台临时改池子，不建议写进源码。
- **验证**（无头 Edge 1440×900，主色 `#E63946`）：首词替换保留 5 词逐位不变、`Oh,` 右入；中间插入 `real, for` `hIns=106.2`、前缀不动后缀让位；中间替换 `confrontation,→complication,` `hIns=165/hDel=175.1`、旧词与新词交叠无空窗；中间删除 `side` `hDel=56.4`、`information` 合拢；回声 `Don't leave, it's my fault (Girl)` 同句回声 + 删括号续演 + 再回声（坐标逐位一致、echo 组 1）；wedge→keepedit 进入甩镜、退出甩镜消散层带 7 个 `.kp-tok`；哨兵 `__kpbreak` 新 run 正常；中文插入 `轻` `hIns=24.2`；回墨 A：`you` wt 15.5926、`make` wt 16.185/ink1 16.635，t=15.55 保留词 `.kp-in` 底色 40% 旧墨、`.kp-lit` `inset(0 0 100% 0)`，t=16.3 `you` clip 清空、`make` `inset(0 0 74.49% 0)`，t=16.9/19.0 全实墨；`.kp-in` 与 `.kp-lit` rect 差 dx/dy/dw/dh=0；无 scale/textShadow；回声 A（keepedit 重复句 6 词全 ret）14.55→18.4 逐词扫完；通用模板 16 个逐一 echo 冻结 `frozen=true`、锚点 8、`#asm` 子节点数不变、旧墨组 `(0,0)` op 0.36、mask 推进（wedge 386.2→454.4px）；skip（cardlift/stretch/keepedit）仍旧重播；重复词句锚点 6、括号句 5、全同字 4；三连组 `[(0,0,0.36),(-25.3,18.7,0.10)]`；换句后 mask/冻结清干净；10 句链式压力测试落位单调、终态全可见、保留词坐标差 0~0.3px（0.1px 格舍入）；`err=[]`、`node --check`、`./build.sh` 重装一致。
- **状态**：已定稿（2027-01-01，随 v1.1.24 发布；规则触发生效、未进随机池）；已知：计数型 outro 并组后相似度 0 不进 keepedit（走回声/普通模板），亚像素 0~0.3px 微移；回声 A 的装饰层（kwback 大字等）随墨线按 y 一起显露、不做逐 token 精细同步，cardlift/stretch 双列仍走旧重播；回声保留模板结束态样式（含副歌 `.hot` 光晕）。

---

## 三十四、同源分身阶梯 stairs（2027-01-01，新模板·规则触发·不进随机池·已定稿）

- **问题**：有些歌词把同一句在**一行之内**连续说好几遍（蛋堡《I Want You》：`I want you I want you I want you` 是一行歌词）。旧的 token 化会把它排成 9 个独立格的一根长列，既长又看不出“又说了一遍”；`keepedit` / `echoLine` 只比较相邻两句，管不到句内重复。
- **规则**：整句能恰好切成 `k=n/m≥2` 份同一单元 `U`（`srParse`），就进入本模板。比较键 = 小写 + 去尾随标点（`kpNorm` 后剥常见标点）；取最小 `m`（遍数最多）；`m=1` 的单字/单词单元要求 `k≥3`（避免「谢谢」「byebye」「No no」这类普通叠词误触发）；`For real, for real this time` 这类带尾巴的不算整句重复，仍归 keepedit。`echoLine`（整句相同）优先；`ECHO_FREEZE_SKIP` 含 `stairs`，回声句自身重播（不走冻结墨线）。不进 `ASM_POOL` / `asmShouldWhip()`，进出靠跨模板甩镜，run 内不甩镜。
- **画面**（echoLine 阶梯的右向纯水平版 + 空心分身）：
  1. **主列**只留一份 `U`（竖排列，间距 `KP_GAP=0.06×fs`、空格 `KP_SPACE=0.34×fs`，水平 `baseX=VW/2` 居中、垂直居中；主列位置固定不动）。
  2. **第 1 遍**：主列各 token 按自身 `starts` 从屏幕右侧滑入（`KP_SLIDE=0.22s` easeOutCubic、实墨）。
  3. **第 2 遍起**：主列退成旧墨（`.kp-in` 底色 `color-mix(… KP_INK_DIM=40%, transparent)`），词 `i` 从本遍开口 `starts[aj][i]` 起把 `.kp-lit` 实墨层自上而下扫回（`dur=clamp(同遍下一词开口−s, KP_INK_MIN=0.14, KP_INK_MAX=0.45)`，同遍末词铺到下一遍首词，末遍末词封顶 `t1`）——每重复一遍，同一份字被重新描一遍（沿用 keepedit 的「旧墨回墨」语言，不加光、不放大）。
  4. **空心分身**：第 `j=1..k−1` 遍各一个克隆（不带 `.kp-lit`，类 `.kp-tok.kp-ghost`，`z-index:5` 在主列之下，`.kp-in` 常驻 `-webkit-text-stroke-width:1px`）；第 `j` 遍开口时刻 `srRepTimes[j]` 起，整组从主列位**纯向右**滑到阶位 `(j·SR_STEP_X·fs, 0)`，时长 `SR_SLIDE=0.32s`（`e=1−(1−q)³`）；滑出途中从实墨渐变为空心描边——填充 `color` 由 100% 降到 0%、描边 `-webkit-text-stroke-color` 由 0% 升到 100%（`color-mix(… %, transparent)`，逐 token 缓存变化值），整组 `opacity=op_j·e` 淡入；落位后只剩 1px 轮廓，`SR_OP=0.62`（近阶）/`SR_OP_OLD=0.36`（更远阶）。每个分身 token 的 `transform` 自带整组偏移（不依赖父层 transform），甩镜克隆单节点不丢位置。
  5. 尾奏淡出复用 `outroTitleTick` / `outroTitleEligible` / `OUTRO_*`。
- **纯函数**：`asmPaintStairs(p)` 只吃播放位置 `p`，暂停冻住、回拖可逆；`srRepTimes[j]` 取单元首词在第 `j` 遍的开口时刻；当前遍 `aj` = 最后一个 `srRepTimes[j] ≤ p`。逐 token 的 `transform/opacity` 与填充/描边色均按上一值缓存（`_tf/_op/_gh`），不变不写 DOM。
- **常量 / 状态**：`SR_SLIDE=0.32`、`SR_STEP_X=1.15`（纯水平，`dy=0`）、`SR_OP=0.62`、`SR_OP_OLD=0.36`；`let srItems=[], srGhosts=[], srRepTimes=[], srUnitN=0, srReps=1;`（`asmWipe` 复位）。复用 keepedit 的 `KP_GAP/KP_SPACE/KP_INK_DIM/KP_INK_MIN/KP_INK_MAX/KP_SLIDE`。
- **接入点**：CSS `.kp-tok.kp-ghost{z-index:5;}`、`.kp-tok.kp-ghost .kp-in{-webkit-text-stroke-width:1px;-webkit-text-stroke-color:transparent;}`；JS 核心块（`srParse` / `asmBuildStairs` / `asmPaintStairs`）插在 `asmPaintKeepedit` 之后、`// —— hollowline` 之前；`ECHO_FREEZE_SKIP` 加 `stairs`；`asmWipe` 复位三数组；`baseX` 居中名单加 `stairs`；`asmBuild` / `asmPaint` 分派各一行；`render()` 在 `idx===0` 与 keepedit 续演之间加 `curText && srParse(curText)` 分支。
- **验证**：`I want you`×3（9 token）→ `{m:3,k:3}`、主列 3 + 分身 6；主列坐标 (709, 384.8/401.4/470.5)，分身 1 落位 `(734.3, 384.8/401.4/470.5)` op 0.62、分身 2 `(759.6, 384.8/401.4/470.5)` op 0.36（纯右、y 与主列一致）；滑出渐变：t=12.03 g1 op 0.159/fill 74%/stroke 26%，t=12.10 op 0.419/fill 32%/stroke 68%，t=12.20 op 0.587/fill 5%/stroke 95%，t=12.40 落位 fill 0%/stroke 100%，t=14.15 g2 op 0.306/fill 15%/stroke 85%，t=15.6 两阶全空心 `sw=1px`；回墨逐遍重演（12.4 `I` 回满、13.4 `you` 回墨中、15.6 全清）；`我爱你`×3、`夜夜夜夜`、`No no no`、尾标点不同的 `…you.` 均可；`谢谢`、`No no`、`For real, for real this time` 不触发；wedge↔stairs 甩镜克隆 9 个 `.kp-tok` 且 900ms 清空；连续 stairs 不甩镜；stairs 后同句回声：`echo` 命中、`asmEchoFrozen=false`、分身重建 3+6；`err=[]`、`node --check` 通过。
- **状态**：已定稿（2027-01-01，随 v1.1.24 发布；规则触发生效、未进随机池）；已知：只认整句重复（带尾巴不归本模板）、`m=1` 需 `k≥3`、遍数多时每阶仍按固定 1.15em 水平累加（未自动缩放，多阶可能出屏）、显示以首遍原文为准（比较时忽略大小写与尾标点）。

---

## 三十五、尾奏落款 · 歌手小字呼吸光（2027-01-01，视觉增强）

- **问题**：尾奏落款沿用前奏曲目侧标（`#asmPrelude` + `buildTrackStrip`），歌名大字落位、歌手小字淡入后整块静止到淡出；尾奏动辄十几秒，画面偏静。
- **做法**：只给**尾奏落款**的歌手小字（`.pre-artist`）加一层呼吸外发光；歌名大字不动，片头前奏侧标不加。
  - CSS `#asmPrelude .pre-artist.pr-breath`：双层 `text-shadow`（`0 0 var(--pr-g1) color-mix(in srgb, var(--awc1) var(--pr-a1), transparent)` + `0 0 var(--pr-g2) … var(--pr-a2)`），发光色取主题主色 `--awc1`，默认值即谷底微光（0.09em/20% + 0.24em/8%）。
  - `outroTitleTick` 建侧标时 `st.artistEl.classList.add('pr-breath')`、`st.pulse=0`；`preludeAnimate` 在 `pr.isOutro` 时算强度：真实音频（`audioAlive()`）→ `audioLevel` 指数平滑（起音 0.30 / 回落 0.09）；否则慢呼吸 `lv=smoothstep(0.5−0.5cos(2π(p−p0)/PR_GLOW_PERIOD))`，`PR_GLOW_PERIOD=3.0s`，纯 p 函数（暂停冻住、回拖可逆），相位对齐落款时刻。
  - 逐帧映射 `g1=0.05+0.34lv em`、`g2=0.14+0.68lv em`、`a1=16+52lv %`、`a2=5+38lv %`，四值缓存（`pr._g1/_g2/_a1/_a2`）不变不写 DOM。
- **接入点**：CSS `#asmPrelude .pre-artist` 之后；常量 `PR_GLOW_PERIOD` 放在 `PRELUDE_OUT_DUR` 后；`preludeAnimate` 歌手淡入块内；`outroTitleTick` 的 `st.isOutro=true` 后。不改 `buildTrackStrip`，不影响无歌词 / 长混音层。
- **验证**：尾奏 due=30.9 合成呼吸峰值/谷底数值、纯 p 可复现、真实音频起落、前奏无类无光；`err=[]`；`./build.sh` 重装一致。截图 `/tmp/keepedit/og_*.png`。
- **状态**：已完成（待绪实机验收）。

---

## 三十六、间奏筛选（≥5 秒）· 省略号（2027-01-01，调试中）

- **问题**：聚集排版按句触发 `render`，唱完后到下一句开口前（`t1 → nextT0`）仍停在上一句的模板最后一帧；尾奏有专门处理，句间空档没有。绪要求：**<5 秒的间奏保持现状不改；≥5 秒的才交给独立层**。
- **规则（先跑通，再换视觉）**：在 `asmPaint(p)` 外加一层包装（原体改名 `asmPaintCore(p)`），按 `gap = nextT0 − t1` 判定并驱动独立层；先用无歌词 DVD 占位验证规则（《大石碎胸口》实测通过），随后换成「省略号」层 `#asmInter`。
  - 判定：`inGap = kind==='lyrics' && t1>0 && gap>=INTER_GAP_MIN(5) && p>=t1 && !(vocalEnd>0 && p>vocalEnd)`；不满足 → `asmInterHide()` 后直接画模板（`<5s` 完全等同旧行为）。
  - 旧句退场：`p` 从 `t1` 起 `INTER_OUT=0.5s` 内根层透明度乘 `1−smoothstep((p−t1)/INTER_OUT)`；先把 `asmRoot.style.opacity=''` 再调 core，再读它写回的底值乘系数（避免累乘）。
  - 省略号层：窗口 `tA=t1+INTER_IN(0.5)` 到 `tB=nextT0−INTER_EXIT(0.9)`，层透明度按 p smoothstep 淡入/淡出（`INTER_FADE=0.4`，`tB` 后 0.4s 收完）；三粒 `.it-dot`（`0.20em` 圆点、间距 `0.36em`、`left:50%;top:50%`）常驻旧墨 `opacity .28`。
  - 点亮：每记把下一粒（`asmInterNext` 0→1→2→0）的 `asmInterLit[i]` 记为当前 `p`；每帧 `age=p−lit`，`g=(1−age/INTER_DOT_GLOW(0.65))²`；点样式 `opacity = .28+.67g`、`scale = 1+.35g`。值不变不写 DOM（`asmInterOp/Tf/Alpha` 缓存）。
  - 起音来源：`audioAlive()` 时用 `audioLevel` 相对包络 `asmInterEnv` 的上升沿（`rise>INTER_HIT_RISE 0.10`、`lv>INTER_HIT_MIN 0.12`、间隔 `>INTER_HIT_GAP 0.16s`；包络攻击 0.35 / 释放 0.06）；否则按 `p` 每 `INTER_SYNTH_BEAT(0.9)` 一记（`k=floor((p−tA)/.9)`、`age=(p−tA)−.9k`、点亮 `k%3`），纯 p 函数。
  - 复位：`asmWipe()` 调 `asmInterHide(); asmInterStateReset();`；退出窗口/回拖到 `t1` 前/换句自动收起；实时音频下 `p` 回跳 `>0.25s` 就地重置起音状态。
- **常量 / 状态**：`INTER_GAP_MIN=5`、`INTER_OUT=0.5`、`INTER_IN=0.5`、`INTER_EXIT=0.9`、`INTER_FADE=0.4`、`INTER_DOT_GLOW=0.65`、`INTER_HIT_RISE=0.10`、`INTER_HIT_MIN=0.12`、`INTER_HIT_GAP=0.16`、`INTER_SYNTH_BEAT=0.9`；`asmInterOn/Lit/Next/Env/LastHit/PrevP/Op/Tf/Alpha`（放 `asmPaint` 之前、`OUTRO_SINK_DUR` 之后）。
- **接入点**：DOM `#asmNoLyric` 之后 `<div id="asmInter">`；CSS `#asmNoLyric .pre-artist` 之后（`#asmInter` 与 `.it-dots/.it-dot`）；JS `asmPaint` 包装 + `asmInterStateReset/asmInterHide/asmInterPaint`；`asmWipe` 复位。
- **验证**：合成拍 gap=10 p=14.60 alpha .156（点0 .76）→ 14.90 alpha 1（.379）→ 15.40 点1 .95 → 15.80 .379 → 16.30 点2 .95 → 23.00 alpha 1 → 23.30 .5 → 23.60 收；gap=3 不变；5.00 触发/4.99 不触发；vocalEnd 后不进；换句复位；真实音频 `.6/.2/.75/.7/.8` 四点轮转与冷却（0.07s 被忽略）、回拖重置；`stairs`/回声回归通过；`err=[]`。
- **已知**：三粒固定在屏幕列位居中，不跟随个别模板的水平偏移；真实音频的回拖只能就地重算，不能复现过去点亮；无真实音频的 0.9s 合成拍不是从歌曲测出来的拍。
- **状态**：调试中（规则已通，视觉为「省略号」初版，等绪实机听）。

---

## 三十七、无歌词待机 · 随机池 + 侧标「灌满」（2027-01-02，已定稿）

- **问题**：无歌词待机只有 DVD 弹跳一项。绪要复用随机池机制做随机模板，但池内容新做（不整池搬歌词模板）。第一项「翻牌」因竖排不便，改为**空心描边字 + 按整首进度从底往上灌满**（字体与前奏侧标同一套）。
- **随机池**：`NL_TPL_POOL=['dvd','fill']` 洗牌袋（无放回，袋空再洗，换袋避免与上一项相邻）；**一首歌只抽一项、维持到换歌**（不按秒轮换）。`nlBag`/`nlBagLast` 为模块级、跨歌保留（连听不重复）；状态 `nlPool={key,title,artist,dur,cur}`；`nlStandbyShow` / `nlStandbyHide` 是唯一入口（`render()` 无歌词分支 && 所有离开待机的调用点改走它们，收起不动袋；`loop()` 调 `nlPoolTick`，仅剩 `kind!=='title'||layoutMode!=='assemble'` 自愈收起）。
- **灌满层 `#asmNoFill`**：
  - 侧标：`buildTrackStrip` 出竖排（歌名 1.3×`--fs`、歌手 0.62× 贴左），右上角与片头同位；双色由 `applyDualTitleColor(chs)`（从 `noLyricShow` 抽出的共用函数）。
  - 两份歌名：**同字重 500**。空心副本 `.nf-ghost` 为整条侧标克隆（歌手 `visibility:hidden` 占位），字符去内联色、`color:transparent`、`-webkit-text-stroke-color:var(--nf-c, var(--awc1))`；实心副本同细体 + 同色描边（`-webkit-text-stroke-width:var(--nf-sw)`、色取 `currentColor`）加粗。两份共用 `--nf-sw:max(1px,.045em)`（定义在 `.nf-wrap`）。
  - 不可混用字重（如实心 900 / 空心 500）：字重变会换字体/字面，WKWebView 实测中文逐字差 0.8px、英文换整套字体差 20px、韩文字面不同描边与填充不贴合 → 灌满边界错位；同字重 + 同描边宽后四语逐字盒相等。
  - 水位：`lv=clamp(nowPos()/songDur)`（整首进度；`dur` 缺失时 `(nowPos()%NF_NO_DUR_SEC=36)/36`）；实心 `.pre-title` 写 `clip-path: inset((1−lv)·100% 0 0 0)`，`lv≥0.999` → `none`。
  - **无水位线**：交界只靠实心/空心的字形差，不画横线（原 `.nf-line` CSS、`NF_LINE_*`/`NF_FADE_*` 常量与电平发光已删）。
  - 入场：片头同曲线（`PRELUDE_*`，实心/空心两份同步逐字落位），歌手淡入至 0.62 常驻。
  - 逐帧写值均缓存（clip `_cp`、歌手 `aop`、`lv`），不变不写 DOM。
- **验证**（无头 Edge 1440×900，`#E63946/#2A9D8F`）：池 `['dvd','fill']` 连进 8 首 → 交替、相邻不重复；灌满那首 8 秒内不换项；dur=240 p=0/60/120/239/240 → `inset(100/75/50/0.42%)`、`none`，层内无 `.nf-line`；歌词/idle/切排版收起；`err=[]`。
- **状态**：已定稿（2027-01-02，绪验收）；同日修正多语种（中/日/韩/英）实心与空心错位：两份副本统一字重 500 + 共用描边宽加粗。已知：待机模板放右上角片头侧标位；实心不再是最重的 900（500 + 描边加粗，略轻）。
