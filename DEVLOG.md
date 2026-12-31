# 开发记录 · 版本区间台账

> 用途：记录「一次上传（发布 tag）之后 → 下一次上传之前」的所有修改方向与开发过程，给下一版发版说明和 **Windows 端（LyricPress-Win）同步**当依据。
> 规则：每次发布 tag 后，在文件顶部新开一段（日期 + 版本区间 + tag 名），旧段保留不动；本段内每完成一项就即时追加，不等发版才补。
> 详细设计原理仍在 `DESIGN.md`（这里只记：改了什么、为什么这么改、改在哪、怎么验证、Win 端要做什么）。

---

## v1.1.23 → 下一版（未发布；始于 2027-01-01）

状态：暂无改动。

---

## v1.1.22 → v1.1.23（2027-01-01 发布，tag `v1.1.23`）

状态：已发布。本段共 4 项：1. stretch 长体先立模板（定稿，主歌/副歌随机池都入）；2. wedge 斜楔劈列模板（定稿，含收尾停靠/收刀，入副歌随机池）；3. 通用甩镜缓动改对称 ease-in-out；4. 重复句专用处理「定格回声 · 同模板原地重播」。Win 端同步见本段末尾清单。

### 1. stretch 新模板：长体先立（action/stretch · 句首长体列 · 含短句压短/按单词计数）

**方向演变**
- 绪要一个「把关键词做得很明显」的模板，且**只用字体排版、不用颜色/光效**；初版关键词留在正文列内拉伸 1.9× + 组内字距展开/收紧。
- 改版一：关键词从句子里摘出，单独成列紧贴正文列左侧，整组拉长到整句长度；正文列不重排。
- **改版二（2027-01-01 绪反馈，最终方向）**：
  - **不再读关键词标记（kwS/kwE 作废）**，改为**按句子长度取句首前几个字**做长体列：前缀单位数 `target = max(1, round(总单位数/4))`，**中文一字 = 1 单位、英文一整个词 = 1 单位（按单词计，不按字母）**，标点不计。
  - **英文前缀用 Impact（极粗压缩体）**；Mac 与 Windows 均系统自带，零新增字体、不改 `win-fonts.css`。
  - **取消收起动作**：前缀列整句期间保持拉长、唱到不动（原来唱到关键词首字才收紧，现在没有关键词，若开场就收会看不到拉长效果）。
- **改版三（2027-01-01 绪追加反馈）**：
  - **短句前缀装不下自然长体时不再保底 1.9×，改为压短到与正文列同长**（不再让前缀列超出剩余句子）；压短最低到自然字号 1×，再低（如首词字母数多于正文能塞下的格数）就停在 1× 并整列相对正文居中，避免压成碎点。
  - **英文计单位从「按字母」改为「按单词」**（见上）。

**行为（已定稿）**
- 正文列 `.st-line`（竖排流式容器，贴右缘字列中心线、垂直居中）只排剩余正文；括号旁注不进正文。
  - **普通词入场（2027-01-01 绪追加：从右侧滑入 + 轻微超量回正）**：未唱 `opacity:0` 且 `.st-ch` 在列右侧偏移 `D=fs*ST_SLIDE`（`ST_SLIDE=1.25em≈27.5px`）；唱到后按阻尼弹簧 `x(τ)=D·e^(-λτ)·cos(ωτ)`（`λ=ST_SLIDE_DAMP=16`、`ω=ST_SLIDE_FREQ=21`）从右向左滑过原位、向左轻微过冲（首峰约 -11% D≈3px，仍在列间空隙内不压左列）再衰减回正到 0，同时 `ST_FADE=0.16s` 线性淡入显形；`|x|<0.05px` 吸附 0。`el.style.transform=translateX(x)` 逐帧写（缓存 `w.stTx` 只在变时写），暂停冻住、回拖复原（τ≤0 回 D+opacity 0）。
- 前缀挑选：遍历可见 token（非空、非括号旁注），按顺序取连续前缀；**每个非标点 token 一律 1 单位（中文一字 = 1、英文一整词 = 1）**；遇标点跳过（留在正文），取够 `target` 个单位即收口（英文整词入列、不拆词）；紧邻被摘出前缀的空格一并省掉。
- 前缀独立列 `.st-lead`（`display:flex;flex-direction:column`）绝对定位在正文列左侧，间隙 `ST_GAP=0.12em`；列高目标 = 正文列高 `lh`，每格平分：`cellH = min(fs*ST_STRETCH_MAX, max(fs, lh/n))`（无正文 `lh=0` 时回退 `fs*ST_STRETCH=1.9`；`lh/n` 在 1.9 以下时压短，最低 1× 自然字号；`ST_STRETCH_MAX=3.4` 上限）；字形 `scale(ST_NARROW=0.92, cellH/fs)`。
- 前缀逐字拆格：中文一字一格；**英文整词按字母拆开逐字母一格竖堆**（不再整词横躺），英文 glyph 加 `.st-en` → `font-family:"Impact",...; font-weight:400`。
- **副歌括号旁注（2027-01-01 绪追加）**：仅 `curSection==='chorus'` 且有括号内容时生成 `.st-bgnote`：整串去括号竖排、主色、字号同正文（700）、字距 0，作为**背景淡字**垫在两列后方（`z-index:1`，低于两列 10/11）；常态 `opacity=ST_NOTE_OP=0.14`；整块按「长体列 + 正文列」两列合并包围盒的宽/高分别 `scale` **拉伸/压短**填满（宽≈47px、高=两列高的并集；布局坐标取自 `lineBox/leadBox`，不用 viewport rect 以免滚动偏移）；**唱到括号首字时轻微发亮一下**：`t=p-stNoteStart`，`rise=min(1,t/ST_NOTE_ATTACK)`、`dec=exp(-(t-ATTACK)/ST_NOTE_DECAY)`，`op=ST_NOTE_OP+(ST_NOTE_PEAK-ST_NOTE_OP)*rise*dec`（0.14→峰值 0.30→回落 0.14），paint 逐帧算（暂停冻住、回拖复原）；非副歌或无括号不生成。
- 前缀列从入场起 `opacity:1`、第二主色；若列高与正文列不等（封顶或压到 1× 下限），整列相对正文列垂直居中；尾奏淡出沿用 squashpop 同款 `outOp`；入场交甩镜；paint 只驱动正文淡入与尾奏（暂停冻住、回拖复原）。

**常量（`SP_SHOCK_DUR` 行之后）**
- `ST_STRETCH=1.9`（仅无正文可依 `lh=0` 时的回退倍率；不再是前缀下限，短句按正文列高压短）
- `ST_NARROW=0.92`（横向收窄）
- `ST_STRETCH_MAX=3.4`（拉满整句时单字纵向拉伸上限，防单字拉成条码）
- 派生：前缀格高 `cellH = min(fs*ST_STRETCH_MAX, max(fs, lh/n))`，纵向缩放 `sy=cellH/fs`（可 <1.9 压短，最低 1×）
- `ST_FADE=0.16`（正文普通词淡入秒）
- `ST_SLIDE=1.25`（正文词从右侧滑入起始位移 em）、`ST_SLIDE_DAMP=16`（弹簧衰减 λ）、`ST_SLIDE_FREQ=21`（弹簧角频率 ω）
- `ST_NOTE_OP=0.14`（副歌括号背景淡字常态透明度）、`ST_NOTE_PEAK=0.30`（发亮峰值）、`ST_NOTE_ATTACK=0.08`（上升秒）、`ST_NOTE_DECAY=0.28`（回落时间常数秒）
- `ST_GAP=0.12`（前缀列与正文列间隙 em）
- 已删除：`ST_TRACK / ST_TRACK_DUR`（tracking 方案）、`ST_SETTLE_DUR`（收起动作）

**接入点**
- CSS 主块（squashpop CSS 与 filmgate CSS 之间）：`.st-line / .st-ch / .st-wd / .st-glyph / .st-sp` + `.st-lead / .st-leadcell / .st-lead .st-glyph / .st-lead .st-glyph.st-en`；`#asmDissolve / #asmEggLayer` 克隆基础样式同步加 `.st-lead` 整组与 `.st-en`。
- JS：`asmBuildStretch(baseX, base, metaIdx)` + `asmPaintStretch(p)`，插在 filmgate JS 之前；无前缀列持久状态变量（静态列，只由 build 写内联 transform）。
- `asmShouldWhip()` 加 `|| asmTemplate==='stretch'`；`asmClear` 两处旧句选择器串加 `.st-line, .st-lead, .st-bgnote`；writing-mode 固化列表加 `g.classList.contains('st-lead') || g.classList.contains('st-bgnote')`；彩蛋改色跳过加 `eggPrevTpl!=='stretch'`（自身两色分明）；`asmBuild` / `asmPaint` 分派各一行。
- **入池（2027-01-01 绪拍板定稿）**：`ASM_DEV_LOCK` 及 `pickAsmTemplate` 开头调试锁分支已删除（无残留引用）；`ASM_POOL.verse` 追加 `'stretch'`（主歌池 9 项），绪随后确认**副歌池也加** → `ASM_POOL.chorus` 也追加 `'stretch'`（副歌池 13 项）；池子上方注释改「flingcard、filmgate、stretch 主歌副歌都入池」。甩镜、消散克隆、彩蛋留屏、改色跳过等接入点不变。

**验证（无头 Edge，1440×900）**
- 中文 8 字「夜风掠过霓虹街角」（故意传 kwS=1,kwE=3 确认被忽略）：前缀「夜风」2 字、正文「掠过霓虹街角」6 字；前缀列 22×143 与正文列同高同顶、左偏 25px，2 字各 71px=`scale(0.92,3.2408)`、`op=1`、第二主色；正文未唱 `op=0`。
- 10 字「我把手伸向窗口外的雨」：前缀「我把手」3 字、正文 7 字，列高=正文高 166；「心动」：前缀「心」压到与正文同高 24px（`sy=1.08`）、与「动」同列齐平（旧版按 1.9 下限 42px 居中）；英文句 `we dance in neon lights`（5 词 → target 1）：前缀首词「we」，逐字母 2 格 Impact、`scale(0.92,3.4)` 封顶高 150 vs 正文 209，居中，正文 `dance/in/neon/lights`（we 2 格封顶 3.4× 列高 150 vs 正文 209，居中）；`dancing in the neon lights tonight`（6 词 → target 2）：前缀两词「dancing in」共 9 字母格、`sy=1.1812` 压短到列高 234 = 正文 234；`dancing in`（2 词 → target 1）：前缀「dancing」7 字母压到 1× 下限（22px/格、列高 154）相对正文「in」18 居中，不压成碎点；「雨停了」前缀「雨」`sy=2.1605` 列高 48=正文；`I love you`（3 词）前缀 `I` 封顶 3.4× 75 vs 85 居中；`in the night` 前缀 `in` 列高 92=正文 92。
- 全程时间推进（10.2 → 11.0 → 14.8）：前缀列 `transform` 不变（无收起），正文按唱词滑入淡入；`err=[]`。
- 滑入逐帧（首正文词「掠」starts=11.25，D=27.5px）：未唱 `translateX(27.5px) op0` → +0.02s `18.23px op0.125` → +0.04 `9.68px op0.25` → +0.065 `1.89px op0.409` → +0.10 `-2.80px op0.625` → +0.131 `-3.13px op0.819`（过冲峰 ≈ -11% D）→ +0.18 `-1.24px op1` → +0.26 `0.29px` → +0.40 `0px`；回拖到未唱复原 `27.5px op0`、回到 +0.131 复原 `-3.13px`；第二个词按自己的 starts 独立滑入（+0.8s 时 `-1.44px`）；`err=[]`。
- 甩镜彩蛋克隆到 `#asmEggLayer` 后 `.st-line` 与 `.st-lead` 均保留：flex column、`scale(0.92,3.2408)`、两色、transform，`eggLine=1、eggLead=1、err=[]`。
- 副歌括号背景淡字（`夜风掠过霓虹街角（oh yeah）` chorus）：`.st-bgnote` 文本 `oh yeah`，rect `[1353,-..,47,143]` = 左起长体列左缘、右至正文列右缘、高 143=正文列高（与两列包围盒完全对齐），`opacity 0.14`、`z-index 1`、`vertical-rl`；verse 段落同样输入不生成；无括号不生成；长括号「和声永远陪着你直到最后」压到 47×95 与两列并集齐平（长体列高 75 居中其中）。
- 发亮逐帧（starts 首括号字 12.647）：-0.5s `0.14` → +0 `0.14` → +0.04 `0.22` → +0.08 `0.30`（峰）→ +0.16 `0.26` → +0.28 `0.218` → +0.44 `0.184` → +0.70 `0.157` → +1.20 `0.143`；回拖到 +0.08 复原 `0.30`；`err=[]`。
- 彩蛋克隆：`#asmEggLayer` 同时保留 `.st-line/.st-lead/.st-bgnote`（bg `vertical-rl`、text `oh yeah`、transform 带 scale(2.12,2.0384)、当前 op 0.26），`err=[]`。
- `node --check` 通过；`./build.sh` 已装 `/Applications/LyricPress.app`。
- 入池后随机池抽样（无头 Edge，1440×900）：主歌 27 句 → 首轮 9 句恰为 9 个池内模板各一次（含 `stretch`），27 句里 `stretch` 3 次、无副歌专属/`base` 等池外模板；副歌 40 句 `stretch` 3 次、13 个池内模板全覆盖、无 `base`；随机命中 `stretch` 时主歌 DOM 正常（`.st-line` 8 个 `.st-ch`、`.st-lead` 3 格），副歌命中时 `.st-bgnote` 正常生成（文本 `oh yeah`、常态 op `0.14`、z-index `1`、vertical-rl）；运行期 `err=[]`。入池两次抽样均 `node --check` 通过、`./build.sh` 重装。

**当前状态**
- **已定稿**：调试锁已删、`stretch` 入主歌池（9 项）与副歌池（13 项）；`node --check`、`./build.sh` 通过并已重装。
- **彩蛋**：绪评估了三个模板专属彩蛋方向（A 松绷：唱到前缀时长体列整列 `scaleY` 松一下再回弹；B 套印错位：停稳后长体列相对正文列竖直错开再滑回；C 抽格：抽走一格活字、余格重新平分列高再落回）后认为效果都不好，**stretch 不做专属句内彩蛋**。跨模板「甩镜留屏」彩蛋照常生效（克隆保留 `.st-line/.st-lead/.st-bgnote` 与两色原色，已在改色跳过列表）。
- 副歌括号旁注 `.st-bgnote`（背景淡字 + 唱到轻微发亮）只在 `curSection==='chorus'` 生成；`stretch` 已入副歌池，副歌随机到它时生效。
- 预览：`/Users/xu/Documents/workbuddy-sandbox/stretch-preview/prefix-unsung.png / prefix-cn.png / prefix-en.png`、短句压短 `squash-a.png / squash-b.png / squash-c.png`、滑入 `slide-in.png / slide-over.png`、副歌括号背景 `note-base.png / note-peak.png / note2-base.png / note2-peak.png`；字体候选对照 `font-compare.png`（已标 Impact 采用），均不入库。
- **Win 端同步**：入池后 `verse.html` 已可直接拷（`verse-win/sync-assets.sh`）；本模板零新增字体（Impact 为 Mac/Win 系统自带），无需改 `win-fonts.css`。

### 2. wedge 斜楔劈列 · 甲（前摇开槽+慢吐字 · 新模板·构成主义方向·已定稿，副歌随机池）

**方向演变（绪 2027-01-01）**
- 灵感来自《赛博朋克：边缘行者》第一季 OP 的构成主义版面与踩点鼓点；在三个雏形（色板条带 / 斜楔劈列 / 剪影闪帧）里选了**斜楔劈列**，并追加两个手感：唱的进度加「卡顿感」、唱得长的词加「往复感」；长音往复定为**锯齿慢锯**。内部标识 `wedge`；开发期用 `ASM_DEV_LOCK='wedge'` 锁定调完，定稿时删锁、只入副歌池。
- 初版：未唱被第二主色剪影条盖住、唱到被斜刀口劈开露实心（字一直在条下）。之后讨论「结合空心字体」→ 绪提出「从顶往下锯、未锯到的实心、锯到的在色带里空心、交接无级」→ 又提出「锯子先伸出去、然后慢慢吐出词」。定为**甲**：未吐 = 槽带里的空心模子，吐字 = 刀口退开后露出实心并从刀口挤出；入场加「探刀先伸出」。
- 注意：前端拿不到鼓点/音频能量，所有「踩点」只能落在每字的开口时间 `starts` 上（字头≈演唱拍点）。

**画面（甲）**
- 两层同字同字体竖排一列（括号旁注不进正文，同 stretch）：
  - 实心层 `.wd-line`（z10）：主色 `a` 实心字（中文 `Hiragino Sans W8` ↔ Win 替身 Noto Sans SC 800；英文 `.wd-en` Impact 400 侧躺）；
  - 空心模子层 `.wd-line.wd-mold`（z12）：同字透明填充 + `-webkit-text-stroke: WD_STROKE=0.05em 主色 a`，常显在槽带之上（与实心层逐字 rect 对齐误差 0）；
  - 槽带 `.wd-slab`（z11，包在裁框 `.wd-saw` 内）：第二主色 `b`，上缘是固定斜率斜线（`WD_SKEW=-9°`，右高左低），向左伸出 `WD_PADL=0.60em` 当刀刃、右 `WD_PADR=0.24em`；裁框上下沿包住整列，色带只出现在句子这一截里，盖住未吐出的区域。
- 未吐出 = 槽带 + 空心模；吐出的 = 槽带退开露出实心、并从刀口挤出（两层 glyph 同做 `scaleY`，`transform-origin:50% 0`）。
- 探刀 `.wd-probe`（槽带裁框内、槽带之上模子层之下）：主色斜条（与槽带同宽同斜角，高 `WD_PROBE_H=0.50em`）；新句一到屏就从列顶快速探到列底再弹回顶部，全程穿过整列——「锯子先伸出」。
- **时序坑**：Swift 换句判定是 `line.time <= matchedPos + 0.05`，新句只在 `t0-0.05s` 才推到前端；所以在 `t0` 之前放 0.4s 的前摇在真机根本看不到（headless 直接 render 单句才看得到）。因此「先伸出」改用入屏起算的探刀 `ps = t0 - WD_PRE_LEAD(0.05)`，吐字仍严格踩字头。

**节奏（纯按播放位置 `p` 算；暂停冻住、回拖复原）**
- 时值：每字 `d = 下一个唱字的开口 − 本字开口`（下一个唱字含被跳过的括号旁注）；句末用 `t1`。长音：`d > max(WD_LONG_MIN=0.55, 句内中位×1.6)` 或 `d ≥ WD_LONG_ABS=1.2s`。
- 刀口（槽带上缘）`yc` 逐帧算：**短字棘轮**（预抽 `WD_PRE=0.035s` 上提 `WD_LIFT=0.09em` → `WD_HIT=0.11s` easeOut 前 45% 冲到位 → 过冲 `min(0.22×字程, WD_OVER=0.20em)` → 平滑回锁）；**长字锯齿**（`N=max(2, round((d−pre)/WD_SAW_P=0.40))` 轮，每轮 `f<0.36` 下劈推进 + 锯齿 `-0.3A→+0.7A`（`A=WD_SAW_AMP=0.34em`）→ 0.36~0.50 停 → 0.50~0.86 慢回抽 → 停）。与初版相同。
- 槽带变换：`translate(0, yc − sawTop − cutX·tan) skewY(WD_SKEW)`（裁框内局部坐标），缓存不变不写。末字 `to = 字底 + edgeDrop + 2`（连同左端刀刃一起退过字底，句末槽带归零）。
- **吐出挤出**：每字两层 glyph 同做 `scaleY`（缓存不变不写）：字头前 `sq` 秒预抽窗口内 1 → `WD_EXT=0.60`（预压，`smoothstep`，消除咬入跳变）；切开中（短字 `hit` 内 / 长字 `sawSpan` 内）按刀口位置 `e=(yc−top)/(bot−top)` 从 `WD_EXT` 撑满到 1（`e` 上限 1.2 → 过冲 ~1.08，直接由刀口过冲带出；锯齿往复时字形同步轻微伸缩）。
- 探刀：`u=(p−ps)/WD_PROBE(0.34)`；`u<WD_PROBE_DOWN(0.55)` 下探 easeOutCubic 从 `wdTop0` 到 `wdProbeEnd = 末字底 − 0.10fs`；之后 smoothstep 回位；窗口外 `display:none` 且不写样式。

**常量（新增，`WD_SKEW` 之前）**
- `WD_PRE_LEAD=0.05`、`WD_PROBE=0.34`、`WD_PROBE_DOWN=0.55`、`WD_PROBE_H=0.50`、`WD_EXT=0.60`、`WD_STROKE=0.05`
- 原有：`WD_SKEW=-9`、`WD_PADL=0.60`、`WD_PADR=0.24`、`WD_HIT=0.11`、`WD_OVER=0.20`、`WD_PRE=0.035`、`WD_LIFT=0.09`、`WD_LONG_MULT=1.6`、`WD_LONG_MIN=0.55`、`WD_LONG_ABS=1.2`、`WD_SAW_P=0.40`、`WD_SAW_AMP=0.34`、`WD_SAW_CUT=0.36`、`WD_SAW_HOLD=0.50`、`WD_SAW_BACK=0.86`

**接入点**
- CSS 主块（stretch 之后、filmgate 之前）：`.wd-line`（+`.wd-mold` z12、`.wd-glyph` `transform-origin:50% 0%`）、`.wd-glyph.wd-en`、`.wd-sp`、`.wd-saw`（overflow hidden z11）、`.wd-slab`、`.wd-probe`（display none）+ `#asmDissolve/#asmEggLayer` 克隆样式全套（含 `.wd-mold`、`.wd-saw`、`.wd-probe`）。
- JS：`asmBuildWedge / asmPaintWedge`（stretch 之后）；`asmShouldWhip` 加 wedge；`asmClear`：bbox 选择器加 `.wd-line`、克隆选择器加 `.wd-line, .wd-saw`（探刀在裁框里随裁框一起 clone）、writing-mode 固化加 `wd-line`；彩蛋改色跳过加 `eggPrevTpl!=='wedge'`；build/paint 分派。
- 调试锁：`let ASM_DEV_LOCK='wedge'` + `pickAsmTemplate` 开头调试锁分支（入池前删，同 stretch 流程）。

**验证（无头 Edge 1440×900；示例句「夜风掠过霓虹街角」，starts 10/12.4/13.1/13.6/14.0/14.5/15.0/15.4，t1=16，t0=10）**
- 结构：实心层 8 字 / 模子层 8 字，逐字 rect 对齐差 `[0,0,0,0]`；模子 `color rgba(0,0,0,0)`、`-webkit-text-stroke 1.1px rgb(230,57,70)`；z 顺序 10/12/11（实心/模子/槽带裁框）；裁框 overflow hidden、rect 41×186（slot 上下沿）；槽带 `rgb(42,157,143)`、`translate(0px, ty) skewY(-9deg)`。
- 探刀（`ps=9.95`，末字底 538→`wdProbeEnd=535.8`）：9.94 隐藏 → 9.96 yc `385.3` → 10.00 `466.0`（下探中，同时首字已开始吐：`scaleY(0.60)`）→ 10.12 `535.7`（触底）→ 10.16 `525.0` → 10.20 `470.3` → 10.28 `360.5` → 10.30 隐藏；同时刀口 `yc` 由 358.3 缓慢推进到 367.8（首字长音慢锯）。
- 吐字/挤出：首字「夜」(d=2.4→N=6) 9.98 预压 `scaleY(0.843)` → 10.00 `0.600`（连续）→ 10.14 刀口 367.8 时 `0.705`（e=0.26）→ 10.30 回抽 `0.600` → 11.00 `0.857`（e=0.64）→ 12.39 字末复位为空；短字「风」(12.4)：12.39 预压 `0.679` → 12.41 切开中 `0.818` → 12.45 刀口过冲 410.4 时 `scaleY(1.080)` → 12.50 `1.006` → 12.62 复位为空并锁死 `yc=406.0`；末字「角」15.45 `yc=548.2` 过冲 `scaleY(1.080)` → 16.2 `yc=543.8`、槽带出裁框不可见。
- 英文 `dance tonight`：两层各 2 词（Impact 400），对齐差 0，11.0 `scaleY(0.759)`；副歌括号句：两层各 8 字、括号不进正文，末字时值正确；2 字「心动」/单字「雨」（无 wt 比例分布）正常；11 字无 wt 正常；回拖 10.0→16.2→10.0→9.5→10.0 状态（槽带/探刀/挤出）完全一致；彩蛋留屏克隆（wedge→base 强制抽中）：egg 层 `.wd-line`×2、`.wd-mold`×1、`.wd-saw`×1（overflow hidden、z11）、`.wd-slab`×1（底色+transform 保留）、模子描边与透明填充保留、vertical-rl；全程 `err=[]`；`node --check`、`./build.sh` 通过并已重装 `/Applications/LyricPress.app`。
- 预览归档：`/Users/xu/Documents/workbuddy-sandbox/wedge-preview-jia/`（不入库）。

**改版·两块四边形的锯子 + 字不再形变（2027-01-01，绪定）**
- 问题：一整块比字列宽得多的平涂斜切色块，只有面积没有造型；左翼/刀脊/齿等装饰方案被绪否掉，绪指出是「体量」问题——锯子应是两块四边形：**槽带收窄到字列左右只多 2pt**，另加一块**右缘与带子左缘对齐、向左伸出、上沿恒定比刀口低一截**的翼。
- 结构：`.wd-slab` 改为刚体容器（一个 transform 带两块，每帧仍只写一次），内含 `.wd-wing`（先 append，压在下面）+ `.wd-band`（第二主色 b，压在上面、紧贴字列）。`WD_SIDE=0.12em`（fs22→2.65px≈2pt）、`WD_WING=0.46em`（12.1px，右缘多伸 2px 藏进带子下免斜边亚像素缝）、`WD_STEP=0.26em`（比刀口恒定低 5.7px）；斜率仍 `WD_SKEW=-9°`，末字退让按新窄带半宽 `edgeDrop=|tan|·bandW/2` 重算。左翼纯黑/纯白（`WD_LUM=0.5`：取**主色 a** 的相对亮度，浅色系→`#FFFFFF`、深色→`#000000`），构成主义三色：主色字 + 第二色带 + 黑白印版。
- 探刀沿用但收窄到槽带同宽（`left=wingW`、宽 `bandW`，按自身中心 `wdProbeCx=bandW/2` 对齐刀口）。
- **字不再形变**：删掉整套 glyph `scaleY`（预抽预压 + 随刀口撑满 + 过冲），`WD_EXT` 常量一并移除；`wdItems` 去掉 glyph/mglyph/st 字段。字只由刀口退开「由空心描边变实心」，不会跟着锯头上下颠（绪：喧宾夺主）。paint 里只剩锯子刚体一个 transform。
- 验证（1440×900，同示例句）：`lw=22`、`bandW=27.3`（side 2.65）、`wingW=12.1`（含 2px 叠压）；rig 子序 `wd-wing,wd-band`；主色 #E63946 → 翼 `rgb(0,0,0)`，主色 #FFD166 → `rgb(255,255,255)`；实心/模子逐字 rect 差 0；样例全程 `gt=''`（首字长音 6 轮、短字过冲到 12.45 yc 410.4 时两层字都无 transform）；探刀宽=bandW（27.3/30.3，英文句 30.3）；回拖 450→542.2→450 复原；彩蛋克隆保留 `.wd-wing/.wd-band`（底色、position、left）与 `.wd-slab` transform、`.wd-saw` overflow hidden z11、描边；2 字/单字/11 字无 wt 正常；`err=[]`；`node --check`、`./build.sh` 通过并重装。

**收尾改版：停靠 + 收刀两拍（2027-01-01，绪提 A+C 结合）**
- 问题：原收尾不是「下到某处」而是被裁框切掉——裁框底 = 末字字底+2，末字一吐完（约 0.11s）槽带与左翼就整块滑出框外，没有落定这一拍；讨论过 A 底座留尾 / B 整把坠出屏外 / C 刀走垫留，绪定 **A+C 结合**。
- 裁框底 = 末字字底 + `WD_TAIL`（1.50em≈33px）：整句期间槽带与左翼下缘都齐在这条地线上，锯子有了自己的底（句首开槽时字列下就已垫出一截）；`wdProbeEnd` 顺势改到 `wrapBot − fs·WD_PROBE_H − 2`（探刀探到槽底）。
- 收尾两拍：末字落定时刻 `lockT = s + (long ? sawSpan : hit)` → 驻留 `WD_DWELL=0.09s`（双色底座压住字脚）→ 槽带尾巴按 `WD_EXIT=0.17s` ease-in（`u²`）向下滑出裁框，刀口多走 `(wrapBot+edgeRise)−to` 才完全出框；左翼在刚体里反向补位 `translate(0, −exitAdv)` 留在列底当黑白垫块（终态可见约 `WD_TAIL−0.62em` 高），直到换句清掉。回拖/暂停纯按 p 复原。
- 验证（1440×900）：saw 底 571、停靠 15.52~15.60 slab 191.81/wing 0、退场 15.64→15.80 wing 依次 −1.72/−6.87/−18.13/−31 且 wingT 恒 549.7、16.3 终态 slab 222.81/wing −31、回拖 15.62 wing −0.43 复原；浅色主色 #FFD166→白翼白垫；长末字（t1=18）、单字、副歌、探刀均正常；跨模板克隆层保留 `.wd-wing` 的 `translate(0px,-31px)`、`.wd-band` 底色、`.wd-slab` transform、模子描边；`err=[]`；`node --check`。预览 `wedge-preview-quads/08-hybrid-end-strip.png`、`09-hybrid-states.png`。
- 新常量：`WD_TAIL=1.50 / WD_DWELL=0.09 / WD_EXIT=0.17`（`WD_STEP` 行之后）。

**定稿：删调试锁、入副歌随机池（2027-01-01，绪定）**
- 绪实机确认收尾参数合适（`WD_TAIL=1.50 / WD_DWELL=0.09 / WD_EXIT=0.17` 保留）；问是否适合留彩蛋，结论：**不做专属彩蛋**（模板每句都是探刀-棘轮/锯齿-停靠-收刀，没有「静底」；候选多落进套印/错位/装饰陷阱；通用留屏彩蛋零改动可用、改色跳过保留）。
- 改动：`ASM_POOL.chorus` 追加 `'wedge'`（14 项）；删除 `ASM_DEV_LOCK='wedge'` 与 `pickAsmTemplate` 调试锁分支；池注释改「squashpop、wedge 只在副歌」。主歌池不动（wedge 不在主歌出现）。
- 验证（无头 Edge 1440×900，直接调 `pickAsmTemplate` 抽样）：`typeof ASM_DEV_LOCK`→undefined；副歌 56 句 = 4 轮 × 14 模板，每轮恰 1 次 wedge、14 模板全覆盖（wedge 共 4 次）；主歌 27 句 = 9 模板各 3 次、无 wedge、无连续同模板；`err=[]`；`node --check`、`./build.sh` 通过并重装。
- （甩镜/whip 调整另议，见后续记录。）

**状态**：已定稿，入副歌随机池（主歌池不含）。可调：`WD_PROBE / WD_PROBE_DOWN / WD_PROBE_H / WD_STROKE / WD_SKEW / WD_SIDE / WD_WING / WD_STEP / WD_TAIL / WD_DWELL / WD_EXIT / WD_LUM / WD_HIT / WD_OVER / WD_LONG_ABS / WD_SAW_P / WD_SAW_AMP / WD_SAW_CUT/HOLD/BACK`。

### 3. 通用甩镜缓动：不对称曲线 → 对称 ease-in-out（2027-01-01）

**绪反馈**：wedge 入池后聊甩镜，绪指出问题在**运镜速度**——应当「开始缓、中间快、落位缓」。

**改动**
- `asmWhipAnimate()` 里唯一一处甩镜缓动：`cubic-bezier(.35,0,.85,1)` → `cubic-bezier(.42,0,.58,1)`（CSS `ease-in-out`，对称：起步缓 → 中段最快 → 落位缓）；旧句消散层与新句 `#asm` 两条容器同用该曲线，同步平推不变。时长仍为 `clamp(第二字开口−当前进度, 0.18, 0.55)s`，位移/方向/彩蛋留屏/留屏漂移/跨模板判定均未动。
- flingcard 的「卡片甩出」（`FLC_CARD_FLING_DUR`，DESIGN §15.2）仍是旧曲线，本次未改（它是旧卡片单独甩出、新句不动，不是通用运镜）。

**为什么**
- 旧曲线起步即近高速、中后段长拖尾（归一化速度 @10%→90%：0.45 / 0.76 / 0.99 / 1.15 / 1.27 / 1.35 / 1.37 / 1.32 / 1.09，峰值 t≈0.60），90% 处仍以 1.09× 均速滑行 → 观感像「先急后拖慢」。
- 新曲线速度剖面 0.40 / 0.84 / 1.27 / 1.60 / 1.72 / 1.60 / 1.27 / 0.84 / 0.40，峰值在 t=0.50，完全对称 → 有「起幅—甩—落幅」的运镜感。

**验证**（无头 Edge 1440×900，wedge→wedge，方向 `[-1,0]`，`dur=0.32s`）
- 两条容器 `style.transition` 均为 `transform 0.32s cubic-bezier(0.42, 0, 0.58, 1)`。
- rAF 实采 `#asm` 平移（起点 1350px → 0）：t=4ms 1350 → 20ms 1342.96 → 70ms 1230.29 → 120ms 976.37 → 170ms 626.93 → 220ms 293.86 → 254ms 132.49 → 287ms 35.19 → 320ms 0.29 → 337ms 0；每 ~16.5ms 位移 7 → 22 → 38 → 53 → 70 → 85 → 99 → 111 → 118 → 122 → 121 → 112 → 102 → 92 → 80 → 73 → 57 → 41 → 25 → 10 → 0.3px，起步缓、中段（约 120~220ms）最快、落位缓；消散层同步镜像到 −1350。
- 收尾：`dur*1000+60` 后两容器 `transition:none`、`transform:translate(0px,0px)`、消散层子节点清空；`err=[]`；`node --check`、`./build.sh` 通过并重装（安装包 verse.html 与 src 一致）。

### 4. 重复句专用处理：定格回声 · 同模板原地重播（2027-01-01）

**绪需求**：连续两句完全一致的歌词要单独一种处理方式；讨论 A 定格回声重播 / B 换新模板只留旧句残影 / C 专属复读模板 后定 **A**（对应参数按建议默认：三连阶梯叠、原色克隆整体淡化、只克隆正文列那套选择器、重播完整重演）。

**改动**
- **判定**（render）：`echoLine=(curText!=='' && curText===lastCurText && idx>=0 && prevIdx>=0 && idx!==prevIdx)`（排除切排版/同句重渲染）。
- **分流**：`kwwall`/`flingcard` 保留原样（同模板原地重播、不叠回声层）；其余模板 `setAsmTemplate(上一句模板)` 强制沿用、更新 `sameRun/lastAsmTemplate`、`asmEchoMode=true` —— 不重抽模板袋、不走甩镜/彩蛋。
- **顺手修 bug**：原 `echoLine && asmPrevTemplate==='kwwall'/'flingcard'` 判的是 Tₙ₋₂（`asmPrevTemplate` 已被上一句 pick 更新），改为 `asmTemplate`（Tₙ₋₁）；`n-2=kwwall / n-1=hollow / n 重复 hollow` 不再误粘 kwwall；强制重播也补上洗牌袋/`sameRun` 记账。
- **回声层**：新增 `<div id="asmEchoLayer">`（CSS `fixed inset:0; z-index:6`）+ `.asm-echo-grp`（absolute inset:0）；把所有含 `#asmEggLayer` 的克隆选择器自动加平行 `#asmEchoLayer` 别名（94 处，复用彩蛋留屏的模板克隆基础样式）；删掉 hollow 专属 `.echo`（CSS 块 + asmBuild 段）。
- **asmEchoPush**（asmClear 的 echo 分支调用）：克隆选择器与甩镜同套（`.aw/.note/.kwback/.kwcard-line/.kwcard-card/.hollowline-line/.flowline/.duo-line/.og-line/.od-line/.ht-line/.fu-line/.fd-line/.fg-line/.sp-line/.st-line/.st-lead/.st-bgnote/.wd-line/.wd-saw`），剔除 `.fg-leak` 与 glitch `.gdup`，内联固化 writing-mode，克隆内全部 `animation:none; transition:none`；组从主列位 (0,0,1) 起、下一帧起 `0.32s cubic-bezier(.25,.6,.3,1)` 滑到 `(-1.15em, +0.85em)`、淡到 `0.25`；旧一级组再滑到 `(-2.30em,+1.70em)`、淡到 `0.10`；最多保留 2 组。
- **asmClear 改造**：模板消散分支与甩镜分支加 `!asmEchoMode`；新增 echo 分支（asmEchoPush → 清 egg 层/`asmEggActive/asmEggMode/asmEggDir`/`asmWhipTimer`/`asmDissolveRoot` → 清空 asmRoot 并复位 transition/transform → `asmLastPhase='normal'`）；非回声换句在 asmClear 开头（早于各转场分支）`asmEchoClear(false)` 0.22s 淡出 260ms 后移除；末尾 `if(!asmEchoMode) asmWhipAnimate()`；`asmWipe` 立即清空并复位 `asmEchoMode`。
- **常量**：`ECHO_OP=0.25 / ECHO_OP_OLD=0.10 / ECHO_DX=1.15em / ECHO_DY=0.85em / ECHO_SLIDE=0.32s / ECHO_MAX=2`。

**验证**（无头 Edge 1440×900）
- 池内 15 个模板（除 kwwall/flingcard）逐一出回声：1 组、op 0.25、位移 (-25.3, 18.7)、克隆节点类正确、`err=[]`；独立页面「克隆归位（opacity 1 / translate 0）vs 原句终态」像素对比仅 0.00%~0.51% 像素差异（抗锯齿为主，kwglow 0；duotone computed 对比仅容器默认色/恒等 transform 差异）。
- 三连/四连：组上限 2，旧组 op 0.1 (-50.6,37.4)、新组 0.25 (-25.3,18.7)；切不同歌词：回声清掉（hollow 模板消散 / wedge 同模板甩镜均验，甩镜 transition 仍 `cubic-bezier(0.42, 0, 0.58, 1)`，收尾后 echo 层与 dissolve 均空）。
- kwwall 特例：tpl=kwwall、mode=false、echo 层空、kwwall 持久层正常；修复用例走 hollow echo；彩蛋残留态（egg 层有内容 + asmEggActive=true + phase throw）进回声被清（eggKids 0 / active false / phase normal / dir null）；切 reveal→assemble 清场（groups [] / mode false）。
- 预览（工作区，未进 git）：`repeat-echo-preview/01-wedge-echo-end.png`（重复句终态）、`02-wedge-echo-slide.png`（旧句左滑淡出中途）、`03-wedge-echo-triple.png`（三连阶梯回声）。

---

### Win 端同步清单（给 LyricPress-Win 会话看）

1. 本段全部是纯前端改动（`src/verse.html`），无 macOS 专属 Swift / 菜单 / 权限改动；Win 端跑 `verse-win/sync-assets.sh` 把新 HTML 拷进 `assets/verse.html` 即可。
2. Win 的 `assets/verse.html` 目前停在 2026-12-29 01:36，缺上一版的 filmgate（含关键词烧白、抖动固化）/ squashpop / 彩蛋 6 向，也缺本段 4 项（stretch、wedge、甩镜缓动、定格回声），需重新同步。
3. 本段要点：stretch 前缀英文与 wedge 英文侧躺字用 Impact（Win 自带）；wedge 中文粗黑体在 Mac 是 `Hiragino Sans W8`，Win 走 CSS 里的替身（Noto Sans SC 800），需实机核对该字体是否随 `win-fonts-build/` 字体包提供。回声层 `#asmEchoLayer` 是把含 `#asmEggLayer` 的 94 处克隆选择器加了平行别名；若 Win 端单独维护过 CSS 副本要一起合。
4. 发版时把本段内容压缩成 Release notes，并同步 README 版本号/日期。

---

## v1.1.21 → v1.1.22（2026-12-31 发布，tag `v1.1.22`）

状态：已发布。本段共 5 项：squashpop 压缩弹开模板（定稿入副歌池，含余震彩蛋）、甩镜彩蛋 8→6 向、README Win 链接。Win 端同步见文末清单；`verse-win/assets/verse.html` 仍是 2026-12-29 01:36 的旧副本，需重新 `sync-assets.sh`。

### 1. squashpop 新模板：压缩弹开（action/squash-pop · verse → 定稿 chorus）

**方向**
- 目标：做一套主歌用的新动作模板，突出「词的显现方式」，只用 2D 平面运动、要现代感。
- 选型：在切片合拢、压缩弹开、字距收拢里选了**压缩弹开**（squash & pop）——纯缩放形变、无旋转无透视，和拍点最贴，实现成本最低。
- 中途方向变更：初版「未唱 = 字格中心一枚胶囊横条待命」，绪实机看后认为横线不如图形凭空出现 → **整条删掉胶囊条，改为未唱完全不可见、唱到时凭空冒出并弹开**。

**行为（定稿版）**
- 竖排流式容器 `.sp-line`，列位同正文列（贴右缘字列中心线、垂直居中），括号旁注不进正文。
- 每个非空格 token 一个 `.sp-ch`，内含 `.sp-glyph`；空格用不换行空格 `.sp-sp` 占位。
- 未唱：`opacity:0` + 压扁态 `scale(1.1536, 0.04)`，画面上不占任何可见元素。
- 唱到：`SP_POP=0.52s` 内，前 `SP_FADE=0.10` 进度淡入（约 0.05s），同时按阻尼弹簧弹开：
  `s(k)=1-(1-SP_FLAT)·e^(-SP_DAMP·k)·cos(SP_OMEGA·k)`；
  `scaleY` 0.04 → 过冲 ~1.146 → 回压 ~0.978 → 1；`scaleX=1+(1-s)·SP_X` 反向补偿（压扁时略宽、过冲时略窄）。
- 停稳：普通词主色、关键词第二主色（两色互换，同 flipdown / halftone）；单色封面按主色 HSL+180° 推互补色。
- 入场/换句/尾奏落款沿用通用甩镜与彩蛋；彩蛋改色跳过 squashpop（同 filmgate）；甩镜克隆保持竖排、字形变换与颜色。

**改在哪（`src/verse.html`）**
- CSS：`#asm .sp-line` 段 + `#asmDissolve / #asmEggLayer` 克隆基础样式（都带 `.sp-line`）。
- JS：`asmBuildSquashPop()`、`asmPaintSquashPop()`；常量 `SP_POP / SP_FLAT / SP_X / SP_DAMP / SP_OMEGA / SP_FADE`（常量区 `FD_RIM` 行之后）。
- 接入点：`asmShouldWhip()` 判断、`asmClear` 两处选择器（`.sp-line`）、writing-mode 固化列表、彩蛋改色判断（`eggPrevTpl!=='squashpop'`）、`asmBuild` / `asmPaint` 分派、`asmWhip` 的 clone 列表 `.sp-line`。
- 开发期调试锁：`let ASM_DEV_LOCK='squashpop';`（在 `ASM_POOL` 前，`pickAsmTemplate` 开头直接返回该模板）——**入池前必须删掉**。

**验证**
- 逐帧采样（无头 Edge，1440×900，中英文）：未唱 `op=0 / scaleY .04`；`+0.01s` op .096；`+0.04s` op .385；`+0.10s` op .962；过冲 `scaleY 1.146`；回压 `scaleY .978`；停稳 `1`；回拖复原不可见。无 `.sp-bar` 节点。
- 8 句中英混排压力 `err=[]`、同时只有一条 `.sp-line`；切模板彩蛋克隆保留竖排与双色；`node --check` 通过。
- 预览：`previews/squashpop_*.png`（未进 git）；拼图 `workbuddy-sandbox/squashpop-preview/sheet.png`。

**当前状态**：已定稿（见第 5 条）——调试锁已删、已入副歌随机池；`SP_POP / SP_FLAT / SP_FADE / SP_OMEGA / SP_DAMP` 为当前定稿值。

---

### 2. 甩镜彩蛋：方向 8 向 → 6 向（剔除纯上下）

**方向**
- 现象：彩蛋留屏的旧句按 8 向（含纯上/下）挪开时，竖排字列纵向挪开后仍在同一列，残影会和下一句字列大面积重合。
- 决定：彩蛋只保留 6 向（左右 + 四对角），纯上下 `[0,-1]` / `[0,1]` 剔除；普通甩镜仍是 8 向。

**改在哪**
- `src/verse.html` → `asmWhip` 抢方向处（`const cands=`）：
  `DIRS.filter(dd=>dd[0]!==0).map(...)`；候选数变少后原来的兜底仍在（可见面积全部 <30% 时取可见面积最大的那个，不会选不出来）。
- 「连续彩蛋沿用上次方向」`asmEggDir` 逻辑不变（存的就是 6 向内的方向）。

**验证**
- 固定种子随机 300 次换句：normal 142 / egg 79 / throw 79；79 次彩蛋方向纯上下 0 次，只出现 `-1,0`、`-0.7071,±0.7071` 等朝屏内或对角的方向；`err=[]`；`node --check` 通过。

---

### 3. README 两处 Win 仓库占位换真链接

- `README.md` 第 13 行、Q&A 节各把占位 `[LyricPress-Win 仓库（暂未建立，建立后填链接）]` 换成 `https://github.com/Phon0zz/LyricPress-Win`（绪 17:47 改的，随下次提交）。

---

### 4. squashpop 彩蛋「余震」（整列拨弦波）+ 调试概率菜单（2026-12-31）

**方向**
- 从「压缩弹开」母题延伸的句内彩蛋：整句停稳后若本句抽中，整列像被拨了一下的弹簧，自末字向首字传一道衰减压缩波（末字先动，越往前起振越晚）。不加 DOM、不加滤镜，只在停稳态逐帧改字形 `scaleY`。

**实现（`src/verse.html`）**
- 常量（`SP_FADE` 之后）：`let SP_SHOCK_P=0.18`（每句触发概率 0–1，可被 setter 改）、`SP_SHOCK_DELAY=0.10`、`SP_SHOCK_STAGGER=0.045`、`SP_SHOCK_AMP=0.12`、`SP_SHOCK_DECAY=4.2`、`SP_SHOCK_OMEGA=20`、`SP_SHOCK_DUR=0.62`。
- 触发：`asmBuildSquashPop` 末尾每句抽一次 → 全局 `let spShockOn = SP_SHOCK_P>0 && Math.random()<SP_SHOCK_P`（paint 只读，不再抽）。
- 波形：停稳态 `k>=1` 的字，`tau = p - (shockBase + SP_SHOCK_DELAY + (n-1-i)*stag)`；`0<tau<SP_SHOCK_DUR` 时 `s = 1 - A·e^(-λτ)·sin(ωτ)`，横向照旧 `sx=1+(1-s)·SP_X`。第一个波谷 0.914（+0.079s）→ 峰 1.045（+0.236s）→ 第二谷 0.977 → 第二峰 1.012 → 0.62s 回 1。
- `shockBase = max(sD+SP_POP)`（整句停稳）。句尾预留：`avail = nextT0-0.02-(shockBase+DELAY)-DUR`；`avail<0.05` 本句不演（避免刚起震就被甩镜截断），否则 `stag = min(STAGGER, avail/(n-1))` 压小间隔确保播完。
- `w.spT` 记上一次 transform，停稳态只在变化时写样式。

**调试（已于第 5 条固化删除）**
- JS：`function setSpShockP(v)`（0–1 夹取）。
- Swift：`var spShockPct: Int = 18`（UserDefaults 键 `spShockPct`）；「外观」菜单末尾新增可见项「压缩弹开余震概率」（弹窗输入百分比）；`applyStyle` 下发 `setSpShockP(...)`。

**验证**
- `setSpShockP(1)`，8 字句（starts 10…14.375，settle 14.895）：+0.05 全 1；+0.179 末字 dip 0.9137（前一字仍 1）；+0.336 末字 peak 1.0445 且依次往前传播；+0.493 首字 dip 0.9135；+0.80 回 1；回拖 13.5 → 15.45 与首次逐字一致。
- `setSpShockP(0)` 停稳后全 1；`nextT0` 收紧到 25.35（avail 不足）时本句跳过全 1；setter 夹取 `[0,1]` 正确。
- 默认 0.18、固定种子 120 次 build 命中 22 次（0.183）；`err=[]`；`node --check`、`swiftc -typecheck`、`./build.sh` 通过；安装包 `verse.html` 含 `setSpShockP`，二进制含 `spShockPct`。预览 `previews/squashpop_shock_dip.png`。

---

### 5. squashpop 定稿：固化余震概率 + 删调试锁 + 入**副歌**随机池（2026-12-31）

**方向**
- 绪确认 squashpop 效果后拍板定稿：余震彩蛋概率固化 0.18；模板加入**副歌**随机池（主歌池不加）。调试功能按之前约定在正式版中清除。

**改动（`src/verse.html`）**
- 概率固化：`let SP_SHOCK_P=0.18` → `const SP_SHOCK_P=0.18`（注释改「已固化写死」）；删除 `setSpShockP`。
- 删调试锁：删除 `let ASM_DEV_LOCK='squashpop'` 与 `pickAsmTemplate` 开头的调试锁分支。
- 入池：`ASM_POOL.chorus` 末尾追加 `'squashpop'`（11 → 12 项）；`ASM_POOL.verse` 保持不变（8 项，不含 squashpop）；池注释补「squashpop 只在副歌」，模板头注释 `· verse` → `· chorus`。

**改动（`src/main.swift`）**
- 删除 `spShockPct` 属性、UserDefaults 读取、`applyStyle` 里的 `setSpShockP(...)`、「外观」菜单项「压缩弹开余震概率」、`applySpShockP` / `customSpShockP` / `presentSpShockEditor`。

**验证**
- 固定种子直接调 `pickAsmTemplate`：副歌 240 次 → 12 个模板各 20 次；主歌 160 次 → 8 个模板各 20 次，且不含 squashpop。
- 副歌 120 句 render 混排 `err=[]`；`SP_SHOCK_P=0.18`；`typeof setSpShockP === 'undefined'`、`typeof ASM_DEV_LOCK === 'undefined'`；余震固定种子命中 24/120，停稳后仍正常起波（末字 dip 0.9137 → peak 1.0445，逐字往前传）。
- `node --check`、`swiftc -typecheck`、`./build.sh` 通过；安装包 `verse.html` 无 `ASM_DEV_LOCK`/`setSpShockP`，`chorus` 池含 squashpop；二进制无 `spShockPct`/「余震」字符串；UserDefaults 无 `spShockPct` 键。

---

### Win 端同步清单（给 LyricPress-Win 会话看）

1. 页面唯一真相是 `verse-lyrics/src/verse.html`，纯前端；Win 端跑 `verse-win/sync-assets.sh` 把新 HTML 拷进 `assets/verse.html` 即可（本段无 macOS 专属 Swift 改动，不用跟菜单/权限）。
2. squashpop 已定稿：调试锁与余震概率调试已清除，模板在**副歌**池（12 项），主歌池不含它；本段 `src/verse.html` 可直接同步。但 Win 的 `assets/verse.html` 目前停在 2026-12-29 01:36，缺 filmgate（含关键词烧白、抖动固化）+ squashpop + 彩蛋 6 向等本段全部内容。
3. 发版时：把本段内容压缩成发布说明（Release notes），并在 README 版本号/日期同步后一起提交。
