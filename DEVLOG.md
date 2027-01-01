# 开发记录 · 版本区间台账

> 用途：记录「一次上传（发布 tag）之后 → 下一次上传之前」的所有修改方向与开发过程，给下一版发版说明和 **Windows 端（LyricPress-Win）同步**当依据。
> 规则：每次发布 tag 后，在文件顶部新开一段（日期 + 版本区间 + tag 名），旧段保留不动；本段内每完成一项就即时追加，不等发版才补。
> 详细设计原理仍在 `DESIGN.md`（这里只记：改了什么、为什么这么改、改在哪、怎么验证、Win 端要做什么）。

---

## v1.1.24 → v1.1.25（2027-01-02 发布，tag `v1.1.25`）

状态：已发布。本段共 3 项：1. **尾奏落款 · 歌手小字呼吸光**（只给尾奏歌名侧标的歌手小字加一层随节奏呼吸的外发光，歌名不动；默认合成慢呼吸，开真实音频时跟电平；已 `./build.sh` 重装）；2. **间奏筛选（≥5 秒）· 省略号（已随本版发布，实机验收待补）**（句间空档 `nextT0 − t1 ≥ 5s` 才进间奏：旧句 0.5s 退场，独立层 `#asmInter` 在列位正中立三粒墨点——每声起音点亮下一粒（主色、微放大、0.65s 回落旧墨），三粒轮完从第一粒重来；真实音频取 `audioLevel` 上升沿，没开真实音频按 `p` 每 0.9s 一记；<5s 半字不改；`./build.sh` 重装）；3. **无歌词待机随机池 + 侧标「灌满」（定稿，池内一项；含四语实心/空心对齐修正）**（待机不再只有 DVD：洗牌袋两项 `dvd`/`fill`，一项维持一整首、换歌才抽下一项（袋跨歌保留，连听不重复）；`fill` 为竖排侧标空心描边、实心副本按整首进度 `nowPos()/songDur` 从底往上裁开灌满；`./build.sh` 重装）。Win 端同步见本段末尾清单。

### 1. 尾奏落款 · 歌手小字呼吸光

**方向**
- 绪：「现在我觉得尾奏时的歌名标题可不可以做一些效果 比如只给歌手小字加一个随着节奏的呼吸光效？」

**行为**
- 范围：只在**尾奏落款**（`outroTitleTick` 复用 `#asmPrelude` 的曲目侧标）生效；片头前奏侧标、无歌词层、长混音层都不受影响。只作用在 `.pre-artist`（歌手小字），歌名 `.pre-title` 不加光。
- 光晕：双层 `text-shadow`（紧光 + 柔光），发光色取主题主色 `var(--awc1, var(--c1,#fff))`；强度逐帧写入 `--pr-g1/--pr-g2/--pr-a1/--pr-a2`（值不变不写 DOM）：g1 0.05→0.39em、g2 0.14→0.82em、a1 16%→68%、a2 5%→43%。
- 节奏：`audioAlive()`（开着真实音频且 3 秒内有电平）时跟 `audioLevel` 指数平滑（起音 0.30 / 回落 0.09），谷底仍留 16% 轻光；否则按播放位置做慢呼吸（周期 `PR_GLOW_PERIOD=3.0s`，`lv=smoothstep(0.5−0.5cos(2π(p−p0)/周期))`，纯 p 函数，暂停冻住、回拖可逆；相位对齐落款时刻，由暗亮起）。
- 挂接：`outroTitleTick` 建好侧标后 `st.pulse=0` 并 `st.artistEl.classList.add('pr-breath')`；`preludeAnimate` 在歌手淡入块内 `if(pr.isOutro && pr.artistEl)` 计算并缓存；随 `preludeClear` 一起回收。

**接入点**
- CSS：`#asmPrelude .pre-artist` 之后新增 `#asmPrelude .pre-artist.pr-breath{text-shadow: …}`（复用 noLyric / kwglow 的双层 text-shadow 写法）。
- JS：`PR_GLOW_PERIOD=3.0` 放在 `PRELUDE_OUT_DUR` 之后；`preludeAnimate` 的歌手淡入块内加 `isOutro` 分支；`outroTitleTick` 的 `st.isOutro=true` 后挂类。

**验证**（无头 Edge 1440×900，主色 `#E63946`；脚本 `/tmp/keepedit/test_outroglow.py`，未进工作区）
- 尾奏 `vocalEnd=30 / dur=60`（due=30.9）：合成呼吸 p=32.4/35.4/38.4 峰值 `g1 0.390em / g2 0.820em / a1 68% / a2 43%`、p=33.9 谷底 `0.050 / 0.140em / 16% / 5%`；同位置重复定位值不变（纯 p）；歌名计算 `text-shadow: none`；歌手字色/字号（13.64px）不变。
- 真实音频（`setEnergy('audio')`）：`setLevel(0.85)` 重复 40 次 pulse=0.850 → `a1 60%`；`setLevel(0)` 60 次回落至 `a1 16%`；`setLevel(0.9)` 4 次起音至 `a1 52%`（起音快回落慢）。
- 前奏侧标（flow，`p=2 < vocalStart=8`）：`.pre-artist` 无 `pr-breath` 类、`text-shadow: none`，行为不变；`err=[]`、`node --check` 通过。
- 截图：`/tmp/keepedit/og_peak.png`（峰值）、`og_valley.png`（谷底）、`og_audio_hi.png`（电平高）；已 `./build.sh` 重装。

**可调**
- `PR_GLOW_PERIOD`（3.0 秒）；光晕范围/浓度在 `preludeAnimate` 的 g1/g2/a1/a2 四行（CSS 里的默认值同谷底）。

**Win 端同步**
- 纯前端（`src/verse.html` 内 CSS+JS）；Win 端跑 `verse-win/sync-assets.sh` 拷 `verse.html` 即可。

---

### 2. 间奏筛选（≥5 秒）· 省略号（独立层 · 已随本版发布，实机验收待补）

**方向**
- 绪：「独立做间奏效果是对的 然后现在我想做一个小区分 小于五秒的间奏还是现在的效果 不改动 大于五秒的效果才做现在的独立层 而方向我觉得这几个都不是很出色 再找找？」
- 看过四个新方向（声纹 / 光斑 / 雪花 / 墨散）后：「我觉得可以暂时复用之前的 dvd 模式 先做出间奏筛选 我测试规则通了再慢慢改」→ 先用无歌词的 DVD 弹跳把规则跑通。
- 规则验证（《大石碎胸口》实测）后：「筛选机制完全没问题 现在来想想 间奏应该怎么做才能克制又准确」→ 在 落墨 / 墨栏 / 省略号 三案里选了 **丙 · 省略号**：三粒极小的墨点立在列位正中，每声起音只点亮下一粒（主色、微微放大、约 0.65s 回落旧墨），三粒轮完从第一粒重来。真实音频按起音驱动，没开真实音频就按播放位置每 0.9s 一记。

**规则**（只动聚集排版；`gap = nextT0 − t1`，在 `asmPaint(p)` 包装层里）
- 门槛 `INTER_GAP_MIN = 5`：`gap < 5` 半字不改（旧句照旧停在最后一帧等下一句甩镜）；`gap = 5` 整加入（`>=`）。
- 其余条件：`kind==='lyrics'`、`t1 > 0`、`p >= t1`、且没过人声尾（`vocalEnd > 0 && p > vocalEnd` 时归尾奏 `outroTitleTick`，不进间奏）。最后一句 `nextT0 = t1 + 1`（Swift 端）自然不触发。
- 旧句退场：`p` 从 `t1` 起 `INTER_OUT = 0.5s` 内根层 `#asm` 透明度乘 smoothstep 系数（`1 → 0`）；先清 `asmRoot.style.opacity=''` 再重画、最后乘系数写回——不读旧值、不逐帧累乘。

**省略号层**（`#asmInter`，独立于 `#asm` 与 `#asmNoLyric`）
- 窗口：`tA = t1 + INTER_IN(0.5s)` 入场，`tB = nextT0 − INTER_EXIT(0.9s)` 开始收；层透明度按 `p` 走 smoothstep 渐显/渐隐（`INTER_FADE = 0.4s`），不抢旧句退场与下一句甩镜。
- 造型：三粒 `.it-dot`（`0.20em` 圆点、间距 `0.36em`）置于列位正中（`left:50%;top:50%`）；底色 `--awc1` 常驻 `opacity .28`；点亮时升到 `.95` 并 `scale(1+0.35·g)`；只写 `opacity/transform`，值不变不写 DOM（`asmInterOp/Tf/Alpha` 缓存）。
- 点亮：每记把下一粒（`asmInterNext` 0→1→2→0）的 `asmInterLit[i]` 记为当前 `p`；每帧按 `age=p−lit` 得 `g=(1−age/INTER_DOT_GLOW(0.65))²`，0.65s 内回落到旧墨。
- 起音来源：
  - 真实音频（`audioAlive()`）：`audioLevel` 相对包络 `asmInterEnv` 的上升沿 `rise>INTER_HIT_RISE(0.10)`、`lv>INTER_HIT_MIN(0.12)`、两记间隔 `>INTER_HIT_GAP(0.16s)` 才算一记（包络攻击 0.35 / 释放 0.06）；安静段真的不动。
  - 没开真实音频：按 `p` 每 `INTER_SYNTH_BEAT(0.9s)` 一记（`k=floor((p−tA)/0.9)`、`age=(p−tA)−0.9k`，点亮 `k%3`），纯 `p` 函数，暂停冻住、回拖可逆。
- 可逆 / 复位：`p` 退出窗口、回拖到 `t1` 前、换句、切排版都会 `asmInterHide()` 收起；实时音频下播放位置往回跳 `>0.25s` 时起音状态就地重置（`asmInterStateReset()`）；`asmWipe()` 收起并清状态。

**接入点**
- DOM：`<div id="asmNoLyric">` 之后加 `#asmInter`（内含 `.it-dots` 与 3 个 `.it-dot`）。
- CSS：`#asmNoLyric .pre-artist` 之后、长混音注释之前新增 `#asmInter` 段。
- JS：`asmPaint(p)` 包装层（原体改名 `asmPaintCore`）+ 常量 `INTER_GAP_MIN/OUT/IN/EXIT/FADE/DOT_GLOW/HIT_RISE/HIT_MIN/HIT_GAP/SYNTH_BEAT`、状态 `asmInterOn/Lit/Next/Env/LastHit/PrevP/Op/Tf/Alpha`、函数 `asmInterStateReset/asmInterHide/asmInterPaint`（`OUTRO_SINK_DUR` 之后）；`asmWipe()` 改调 `asmInterHide(); asmInterStateReset();`。

**验证**（无头 Edge 1440×900，主色 `#E63946`；脚本 `/tmp/keepedit/test_inter_dots.py`、`shot_inter_dots.py`，未进工作区）
- 合成拍 `gap=10s`（t1=14 → tA=14.5、tB=23.1）：p=13.5 层未开、根透明 1；14.25 旧句退场 0.5、无层；14.60 淡入 alpha .156（点0 .76）；14.90 alpha 1（点0 .379）；15.40 第 2 拍点亮（点1 .95）；15.80 回落 .379；16.30 第 3 拍点亮（点2 .95）；23.00 alpha 1、23.30 alpha .5、23.60 层收；回拖 12.0 根透明 1。
- `gap=3s` 全段不变（层未开、根透明 1）；`gap=5.00` 触发 / `4.99` 不触发；`vocalEnd=14` 时 p=15.0 归尾奏；换句后 `asmInterOn=false`、根透明 1。
- 真实音频（`setEnergy('audio')`）：入层 p=14.6 三点全 .28；`setLevel(.6)` → 点0 .95、next 1；降到 .2 后点0 回落 .76；`.75` → 点1 .95（点0 .474）；`.7` → 点2 .95；`.8` → 轮回到点0 .95、next 1；0.07s 后的 `.9` 被冷却忽略（next 不变）；回拖 14.8 状态重置（三点 .28、next 0）。`err=[]`。
- 回归：`test_stairs_hollow.py`、`test_echoA.py` 复跑通过；`node --check` 通过；截图 `/tmp/keepedit/d_*.png`、`d_*_crop.png`、`d_audio_hit.png`。

**可调 / 已知**
- 可调：`INTER_GAP_MIN`(5s)、`INTER_OUT`(0.5s)、`INTER_IN`(0.5s)、`INTER_EXIT`(0.9s)、`INTER_FADE`(0.4s)；点的观感在 CSS `#asmInter .it-dot`（大小 0.20em、间距 0.36em、底色 .28）与 `asmInterPaint` 的 `opS`（.95）与 `scale`（1+0.35·g）；起音灵敏度 `INTER_HIT_RISE/HIT_MIN/HIT_GAP`；合成拍 `INTER_SYNTH_BEAT`；回落时长 `INTER_DOT_GLOW`。
- 已知：三粒是固定列位居中，某些模板本体有水平偏移时不跟随（居中类模板对齐）；真实音频的回拖只能“就地重算”，不能复现过去的点亮（没有记录电平历史）；没开真实音频时的 0.9s 合成拍只是替代，不是从歌曲里测出来的拍。

**Win 端同步**
- 纯前端（`src/verse.html` 内 CSS/DOM/JS）；Win 端跑 `verse-win/sync-assets.sh` 拷 `verse.html` 即可。

### 3. 无歌词待机 · 随机池 + 侧标「灌满」（空心字 · 定稿）

**方向**
- 绪：「做法合适 现在我想 也许无歌词待机不一定只能dvd 我想在这个模式也做随机模板」→ 明确：**只复用洗牌袋机制，不整池搬歌词模板**，池内容新做。
- 绪：「翻牌 的确是我想做的 之前在歌词模板里因为有相似的就搁置了 但是竖着不好做翻牌 我想把它做成空心字 然后从底部往上慢慢灌满 灌满的速度取决于进度条 字体大小和前奏的处理一样」→ 竖排侧标改用「空心描边 → 按整首进度从底往上灌满」。
- 续：「现在改成让一个待机选项维持一首歌 然后把灌满效果的那条穿过字的红线去掉」→ 去掉按秒轮换（一项维持整首，换歌才抽下一项），灌满层去掉水位线。
- 绪验收：「这个做好了 写好开发日志 然后想想接下来做什么」→ **定稿**（无调试锁：一项一首歌写死、无水位线；可调项只剩 `NL_TPL_POOL` 与空心观感）。
- 后续修正：「韩语歌名下 实心字与空心字有错位现象」→ 实心副本由 900 改回 **500**、与空心副本同字重，并用**同一描边宽**（`.nf-wrap --nf-sw:max(1px,.045em)`）加粗（实心 = 同色填充 + 同色描边，轮廓与空心逐字重合）。

**随机池**（`NL_TPL_POOL` 洗牌袋；`nlPool*` 一组）
- 池：`['dvd','fill']`（DVD 弹跳原样保留 / `fill` = 灌满）。无放回抽取，抽完一轮再洗；换袋时避免与上一项相邻；池只剩一项时恒取该项。
- **一首歌只抽一项**：抽中后维持到换歌（不再按秒轮换）；`nlBag` / `nlBagLast` 是模块级（跨歌保留），所以连听几首无歌词的歌按袋依次轮、不连着重复；同一首反复推 title（同 `key`）不重建，只更新 `dur`；换歌（`key` 变）才抽下一项并换层。
- 接入：`render()` 无歌词分支改调 `nlStandbyShow(cur, next, dur)`；其它离开待机的调用点（歌词 / idle / dot / 整专 / 长混音 / 切排版）统一改调 `nlStandbyHide()`（收池 + 收当前层，不动袋）；`loop()` 每帧 `nlPoolTick()`（只剩 `kind!=='title'||layoutMode!=='assemble'` 自愈收起）。

**灌满层**（`#asmNoFill`，独立层，放片头侧标同款右上角 pad 位）
- 侧标：`buildTrackStrip` 原样出竖排侧标（歌名 1.3×`--fs`、歌手 0.62× 贴左）；双色由 `applyDualTitleColor(chs)`（从 `noLyricShow` 抽出的共用函数）。
- 空心：克隆整条侧标叠在原位（`.nf-ghost`，歌手 `visibility:hidden` 只占位）；克隆字符去内联色、改 `color:transparent` + `-webkit-text-stroke`（宽 `max(1px,.03em)`，色取各自 `--nf-c` 或 `--awc1`）。
- 关键点：**两份副本同字重 500**。细体 500 描边才看清空心（中文重体 900/600 描边会把内白挤没、看着仍像实心）；实心副本不再用 900，而是**同一细体 + 同色描边**（`-webkit-text-stroke-width:var(--nf-sw)`、色取 `currentColor`）加粗——两边共用 `--nf-sw:max(1px,.045em)`，所以实心填充与空心描边逐字完全同形同宽。
  - 为什么不能 900/500 混用：字重不同会换字体/字面 → 盒高或字宽不同。WKWebView 实测 5 字中文「大石碎胸口」实心 151.3px / 空心 147.3px（每字差 0.8px 逐字累积）、英文「I Want You」实心 140.5 / 空心 120.4（换了一整套字体）、韩文同盒但 Medium/ExtraBold 字面不同（中缝实心边缘凸出空心描边）→ 灌满边界处「错位」。
- 灌满：实心 `.pre-title` 写 `clip-path: inset((1−lv)·100% 0 0 0)`，水位 `lv=clamp(nowPos()/songDur)`（整首进度；时长未知时退回 `(nowPos()%36)/36`，每 36 秒一轮）；`lv≥0.999` 置 `none`，`lv=0` 即 `inset(100%…)` 全空。
- **不画水位线**：交界只靠实心/空心的字形差，「空 → 实」推进时没有那条横线（原主题色细亮线已去掉，连同其 `#asmNoFill .nf-line` CSS、`NF_LINE_*`/`NF_FADE_*` 常量与电平发光逻辑）。
- 入场：片头同曲线（`PRELUDE_*`）；歌名实心/空心两份同步逐字自上而下落位，歌手随后淡入至 0.62 并常驻。逐帧写值均缓存（clip `_cp`、歌手 `aop`、`lv`），不变不写 DOM。

**验证**（无头 Edge 1440×900，主色 `#E63946`/第二色 `#2A9D8F`；脚本 `/tmp/keepedit/test_nltpl_song.py`、`test_nf_align.py`、`/tmp/wkprobe/v2.swift`（WKWebView 真机引擎离屏），未进工作区）
- 一首一项：池 `['dvd','fill']` 连进 8 首 → `dvd,fill,dvd,fill,…` 相邻不重复、两项都用；灌满那首等 8 秒（每 0.5s 推一次 title）仍是 `cur=fill`、同 `key`、层常开；DVD 那首 1.2s 后仍 `dvd`、弹跳照常位移。
- 灌满裁切（无红线）：dur=240 p=0/60/120/239/240 → `inset(100%/75%/50%/0.42%…)`、`none`；层内无 `.nf-line`（0 个）、`.nf-wrap` 仍是实心 + 空心两份。
- 收场：歌词 / idle / 切 scan → 池清、当前层收；回 assemble 重新抽项正常；`err=[]`、`node --check` 通过。
- 截图：`/tmp/nofill/no_line_60.png`、`no_line_120.png`（无横线，仅空心→实心推进）。
- 简中 / 日文 / 韩文 / 英文对齐（中英日韩各取一首，lv≈0.42 切在字中）：改后 solid/ghost 的 title 盒与逐字盒完全相等（Edge：zh/ja 147.34、kr 70.38、en 120.38；WKWebView：zh/ja 147.3、kr 70.4、en 120.4），两边描边宽同为 1.287px、字重 500；截图 `/tmp/wkprobe/w_{zh,kr,ja,en}_final_big.png`、`/tmp/nofill/align_{zh,ja,kr,en}.png`。
- 改前（WKWebView）：中文每字差 0.8px、英文差 20px、韩文盒同但字面不同，均可见错位。

**可调 / 已知**
- 可调：`NL_TPL_POOL`；空心/实心观感在 CSS `#asmNoFill .pre-title{font-weight:500}` 与 `.nf-wrap` 的 `--nf-sw`（实心加粗程度跟它走）——两者任意改字重都会重新引出错位，改字重必须同时改两份；未知时长一轮 `NF_NO_DUR_SEC`。一项一首歌的节奏是写死的（换歌才换项），不再有停留秒数可调。
- 已知：待机模板放在片头侧标右上角位（未居中）；`dur` 未知时是 36s 合成轮；实心不再是最重的 900（改用 500 + 同宽描边加粗，比 900 略轻）。

**Win 端同步**
- 纯前端（`src/verse.html`）；Win 端跑 `verse-win/sync-assets.sh`。

---

### Win 端同步清单（给 LyricPress-Win 会话看）

1. 本段全部是纯前端改动（`src/verse.html`），无 macOS 专属 Swift / 菜单 / 权限改动；Win 端跑 `verse-win/sync-assets.sh` 把新 HTML 拷进 `assets/verse.html` 即可。同版还带一次性能提交：keepedit/stairs 逐帧样式写入加值缓存（`e433370`，已在 v1.1.24 已发布内容里）。
2. Win 的 `assets/verse.html` 目前停在 2026-12-29 01:36，缺 stretch / wedge / 定格回声、v1.1.24 的 cardlift / keepedit / stairs 与性能缓存、以及本段 3 项（尾奏歌手呼吸光、间奏省略号、无歌词待机随机池 + 灌满），需重新同步。
3. 本段要点：① 尾奏呼吸光 `#asmPrelude .pre-artist.pr-breath` 双层 `text-shadow`（默认合成慢呼吸，`audioAlive()` 跟 `audioLevel`）；② 间奏省略号 `#asmInter`（仅 `kind==='lyrics'`、`t1>0`、`gap>=5s`、未过 `vocalEnd`；`asmPaint` 包装层 + `asmInterHide/StateReset`，`asmWipe` 联动）；③ 无歌词待机 `NL_TPL_POOL=['dvd','fill']` 一项一首歌、`nlBag/nlBagLast` 跨歌保留、`#asmNoFill` 与 `#asmNoLyric` 两独立层；灌满两份副本**必须同字重 500 + 共用 `.nf-wrap --nf-sw:max(1px,.045em)`**（改字重两处一起改，否则换字体/字面错位）；`-webkit-text-stroke-width/color` 与 `clip-path: inset()` 需较新 WebView2。
4. 发版时把本段内容压缩成 Release notes，并同步 README 版本号/日期。

---

## v1.1.25 → 下一版（未发布；始于 2027-01-02）

状态：暂无改动。

---

## v1.1.23 → v1.1.24（2027-01-01 发布，tag `v1.1.24`）

状态：已发布。本段共 3 项：1. **cardlift 卡片抬字（定稿，入副歌随机池）**（左入右出扫动 + 双排左 2/3 右 1/3 紧贴 + 右列底部对齐 + 专属彩蛋「回洗」`CL_EGG_P=0.18`；调试锁已删、概率已固化 `const`；副歌池 14→15 项，主歌池不变）；2. **keepedit 保留编辑（定稿，规则触发·不进随机池）**（近似相邻句共享词原位保留 + 差异原地增删换 + **唱到旧墨回墨（A）**；回声统一改走旧墨回墨——冻结上一句成品 + 墨线裁切实墨层，模板无关；run 内不甩镜，进出靠跨模板甩镜）；3. **stairs 同源分身阶梯（定稿，规则触发·不进随机池）**（同句内连续重复同一词块的整句专用：主列只留一份、逐遍旧墨回墨，第 2 遍起每遍开口克隆一份分身纯向右踏一阶，滑出途中由实心渐变为空心描边（1px 轮廓））。全部已 `./build.sh` 重装；Win 端同步见本段末尾清单。

### 1. cardlift 新模板：卡片抬字（action/card-lift · 每个字一张卡片 · 已定稿入副歌池）

**方向**
- 绪：「查看 kwcard 的卡片实现方式，现在新建一个模板，让每个字按唱到的顺序像那样被卡片送上来」。
- 复用 kwcard 的卡片语言（主题色实心长方形、关键词卡片先行/退去露字），但**每个字各有一张卡**（中文一字一张、英文整词一张），按唱到的顺序由卡片送进字格。
- 迭代（2027-01-01 晚，绪进调试模式）：**不要从上往下，改成和 kwcard 一样从左出现，但在这个模板从右边滑出**。于是卡片不再位移，改为纯 `clip-path` 扫动：唱到时右边界往右退（从左扫入，同 kwcard 扫色方向），离场时左边界往右收（向右扫出）。
- 迭代（第 2 步）：**和 stretch 一样双排，左列占 2/3 的词、右列占 1/3，两排紧贴**。整句按非空格 token 数拆分（`leftN=round(total*2/3)`，total≥2 时左右各至少 1 个），左列 `.cl-line.cl-col-l` 排前 2/3、右列 `.cl-line.cl-col-r` 排后 1/3；两列各自竖排流式、顶端对齐、整块水平/垂直居中；列间缝隙 = 两侧卡片留边（`2×0.18em`）+ `CL_GAP=0.12em`（卡片外沿之间实际 2.64px，紧贴）。空格跟随前一个非空格所在列，列首/列尾空格裁掉；括号 token 仍不进正文；右列无词（单字句）时不建右列。

**行为**
- 结构：`.cl-line` 竖排流式容器（列位同 kwcard：屏幕水平中心线、整句垂直居中，括号 token 不进正文，空格 nbsp 占位）；每 token = `.cl-ch`（relative）：
  - 双排：`.cl-col-l`（左 2/3 词）/`.cl-col-r`（右 1/3 词）两个 `.cl-line` 兄弟容器，各自独立排版；右列底部对齐（`translate` 的 y = topY + blockH - rh，右列底边与左列底边齐平）。
  - `.cl-glyph` 底字（主题色 `a`，默认 `opacity:0`，卡片到位那一帧起显形；底字与卡片同色，被卡片盖住时天然隐形）；
  - `.cl-mask` 字格小窗（absolute，四边各扩 `-0.18em` 横 / `-0.08em` 纵，`overflow:hidden`）；
  - `.cl-card` 卡片（absolute 填满小窗，`padding:0.08em 0.18em` → 内容盒正好 = 字格；背景 `a`）；内含 `.cl-ink` 反色墨字（与底字同字体/字号/排版，墨色按 `a` 相对亮度二选一：`L>0.5` 用 `rgb(18,18,18)`、否则白，同 duotone 章上墨）。
- 节奏（`asmPaintCardlift` 按播放位置 `p` 逐帧算，暂停冻住、回拖复原；`s0=starts[tk.a]`；卡片不再位移，只用 `clip-path`）：
  - 唱到前：`clip-path: inset(0 100% 0 0)`（`CL_HIDE`）、底字 `opacity 0`（整格不可见）；
  - 唱到：`CL_RISE=0.20s` 内 `clip-path: inset(0 (1−e)·100% 0 0)`，`e=1−(1−k)³`（cubic easeOut）——右边界往右退，卡片从左扫入把反色墨字带出来（底字仍隐藏）；
  - 落位：停 `CL_HOLD=0.08s`，`clip-path: inset(0 0 0 0)`（`CL_FULL`），卡片满窗、底字显形（被卡片盖住）；
  - 离场：`CL_EXIT=0.24s` 内 `clip-path: inset(0 0 0 e·100%)`（`e=k²` easeInQuad）——左边界往右收，**卡片向右扫出**，底下同色的主题色字从左往右露出；扫尽后 `clip-path: inset(0 0 0 100%)`（`CL_GONE`），只剩主题色字。
- 彩蛋「回洗」（2027-01-01 第 4 步，绪：「做出回洗效果 概率 debug 给我」）：整句最后一张卡扫出完毕（`max(s0)+t3`）后停 `CL_EGG_DELAY=0.10s`；若本句抽中（每句在 build 时按 `CL_EGG_P` 抽一次，不按字抽），全部卡片按读序（左列上→下，再右列上→下）用压缩时长重演一遍三拍——扫入 `CL_EGG_RISE=0.13s`（cubic easeOut）、落位停 `CL_EGG_HOLD=0.04s`、扫出 `CL_EGG_EXIT=0.15s`（easeInQuad），相邻字起扫错开 `CL_EGG_STAG=0.03s`。重演时该字先回 `CL_HIDE` + 底字藏（字短暂消隐）、卡片带墨字扫入、扫出露底字，像整句被重新印了一遍。到下一换句点 `nextT0` 不够播完整段就压小字间距（`avail/(n-1)`），余量 `<0.05s` 本句不演（避免刚起洗就被甩镜截断）。全程纯按播放位置 `p` 算：暂停冻住、回拖复原。
- 彩蛋概率（定稿固化）：`const CL_EGG_P=0.18`（每句 18%，同 squashpop 余震量级；调试期曾用 `let` 便于控制台改，定稿按 `SP_SHOCK_P` 惯例改回 `const` 写死）。其余参数（`CL_EGG_DELAY/RISE/HOLD/EXIT/STAG`）均为 `const`，调参需改源码。
- 参数调优记录：初版垂直方案离场用 `translateY(-H)` 滑出小窗 → 墨字上移与底字露出形成双影；改 `clip-path` 擦除后无重影。垂直方案的窗外位移需要 `CL_OFF=2px` 防亚像素漏线；改横向 `clip-path` 扫动后不再有窗外位移，`CL_OFF` 与 `translateY` 逻辑一并删除。
- 样式为全局 `.cl-*`（不以 `#asm` 限定）：甩镜/回声/彩蛋克隆后同套样式继续生效，无需另写克隆层副本。

**接入点**
- CSS 主块在 flingcard 之后、点阵屏之前（`.cl-line/.cl-ch/.cl-wd/.cl-sp/.cl-glyph/.cl-mask/.cl-card/.cl-ink`）。
- JS：`asmBuildCardlift(baseX, base, metaIdx)` + `asmPaintCardlift(p)`，插在 `asmBuildKwcard` 之后；`asmBuild` 分派、`asmPaint` 分派各一行；`baseX` 居中名单加 `cardlift`；`asmShouldWhip()` 加 `cardlift`；`asmClear` 三处克隆选择器串加 `.cl-line`、两处 writing-mode 固化 classList 加 `cl-line`；彩蛋改色跳过名单加 `eggPrevTpl!=='cardlift'`（两色同一主色、改色无意义）。
- 常量（glitch 常量区之后）：`CL_RISE=0.20`、`CL_HOLD=0.08`、`CL_EXIT=0.24`、`CL_HIDE='inset(0 100% 0 0)'`、`CL_FULL='inset(0 0 0 0)'`、`CL_GONE='inset(0 0 0 100%)'`、`CL_PADX=0.18`（卡片横向留边 em，须与 CSS 同步）、`CL_GAP=0.12`（双排列间卡片外沿缝隙 em）。
- 调试锁（调试期用过，定稿已删）：`let ASM_DEV_LOCK='cardlift'` + `pickAsmTemplate` 开头分支；定稿时连同分支一并删除。
- 入池：`ASM_POOL.chorus` 末尾追加 `'cardlift'`（14 → 15 项）；`ASM_POOL.verse` 不动（9 项，不含 cardlift）；池注释更新为「squashpop、wedge、cardlift 只在副歌」。`asmShouldWhip()`、彩蛋改色跳过名单、`baseX` 居中名单此前已含 cardlift，无需再改。

**验证**（无头 Edge，1440×900，强制池 `cardlift`；句「夜风掠过霓虹街角」starts 10/12.4/13.1/13.6/14.0/14.5/15.0/15.4）
- 对齐：首字 ch/底字 rect 707.4,354.9,25.3,23.8；墨字 rest 时与底字 rect 逐项差 0（中文、英文词 `I/love/you` 均 0）；小窗 33.2×27.3，`H=27.27`、`H0=29.27`。
- 时序：9.95 `ty 29.27 / clip auto / gl 0` → 10.05 `12.35` → 10.10 `3.66` → 10.15 `0.46` → 10.20 `0`（gl 0 边界帧）→ 10.27 `gl 1` → 10.30 clip `0.69%` → 10.32 `2.78%` → 10.40 `25%` → 10.45 `50.17%` → 10.50 `84.03%` → 10.52 `100%`；回拖 15.55→10.10 复原 `ty 3.66 / clip auto / gl 0`。
- 场景：中文 8 字 / 带标点 11 字 / 32 字长句（整列 784px 内居中）/ 单字「啊」/ 英文混排 `I love you 霓虹街角` 全部正常；浅色主色 `#FFD166` 墨字 `rgb(18,18,18)`、深色 `#E63946` 墨字白；空格不建卡。
- 重复句回声：第 2 句同文走 echo——1 组、`op 0.25`、translate `(-25.3,18.7)`、组内 `.cl-line` 1 条（`writing-mode: vertical-rl`）、卡片底色与内联 transform 保留；克隆层对照原句终态无异常。
- 跨模板甩镜（cardlift→wedge）：`asmDissolveRoot` 内 `.cl-line` 1 条、内层 40 节点、甩镜正常；彩蛋留屏（强制命中）：egg 层 1 个 `.cl-line`、8 张卡 `ty 0`、底字 op 1、未改色、显形正常。
- `err=[]`；`node --check` 通过。预览归档 `cardlift-preview/01-column-states.png ~ 09-egg.png`（工作区，未进 git）。

**验证（横向版，2027-01-01 晚）**
- 调试锁：真实池下 `idx=0`（原走 intro `flow`）也落到 `cardlift`（`hasFlow=false`）；换句（副歌池、idx=5）仍为 `cardlift`；连续 12 句 render 无报错。
- 时序（首字）：9.95 `clip inset(0 100% 0 0) gl0` → 10.05 `inset(0 42.19% 0 0)` → 10.10 `inset(0 12.5% 0 0)` → 10.19 `inset(0 0.01% 0 0)` → 10.20 `inset(0 0% 0 0) gl0` → 10.27 `inset(0 0 0 0) gl1`（落位）→ 10.30 `inset(0 0 0 0.69%)` → 10.40 `inset(0 0 0 25%)` → 10.50 `inset(0 0 0 84.03%)` → 10.51 `inset(0 0 0 91.84%)` → 10.55 `inset(0 0 0 100%)`；回拖 10.10 复原 `inset(0 12.5% 0 0) gl0`。
- 重复句回声：1 组 `op 0.25` translate `(-25.3,18.7)`，组内 `.cl-line` 1 条、8 张卡保留；彩蛋留屏（`Math.random=()=>0` 强制命中）：egg 层 1 个 `.cl-line`、8 张卡、`writing-mode: vertical-rl`、克隆保留；`err=[]`、pageerror 空。
- 预览新增 `cardlift-preview/10-horizontal-frames.png`、`11-horizontal-column.png`、`12-horizontal-english.png`；`node --check` 通过。

**验证（回洗彩蛋，2027-01-01 晚）**
- `CL_EGG_P=1` 强制命中、8 字句（`nextT0=17`、末字 `s0=15.4`、`lastEnd=15.92`、起洗 16.02）：15.90 全终态 → 16.00 全终态 → 16.05 首字 `inset(0 45.52% 0 0)/gl0` → 16.10 `inset(0 5.69% 0 0)/gl0` → 16.16 首字满窗/gl1、第 5 字扫入 60.58% → 16.24 首字扫出 11.11%、第 5 字 1.23%、第 8 字 78.65% → 16.40 首字 100%、末字满窗 gl1 → 16.48 末字扫出 28.44% → 16.55 全 `inset(0 0 0 100%)` 终态；读序正确（左列 0–4 先、右列 5–7 后）。回拖 16.05 复原为首字 45.52%/gl0，15.90 全终态。
- `CL_EGG_P=0`：16.05/16.16/16.30 全程终态无重演。紧句尾 `nextT0=15.95`：`clEggOn=true` 但 `rlBase=-1` 不演；`nextT0=16.45`（avail 0.09s）：字距自动压到 ~0.0129s，各字依次重演仍完整。
- 回洗进行中换句：下一句正常、无残留；重复句回声正常（1 组）；回洗完成后 16.6 全 8 字 `CL_GONE/gl1`；`err=[]`、pageerror 空、`node --check`、`./build.sh` 重装一致。
- 预览归档 `cardlift-preview/20-egg-rewash-frames.png`（15.96→16.58 十二帧，1440×900 取字块）。

**验证（双排，2027-01-01 晚）**
- 8 字「夜风掠过霓虹街角」→ 左 5 字「夜风掠过霓」/右 3 字「虹街角」；两列 `translate(689.4,390.6)` 与 `translate(725.3,390.6)`，列宽均 25.3，列间行盒距 10.56px，卡片外沿实测缝隙 `2.7px`（=0.12em），整块中心 x=720。
- 11 字带标点「夜风，掠过霓虹街角。」：左 7（含 2 标点）/右 3；26 字长句：左 17/右 9（左列高 404、右列 213.9，右列落下 190.1 后底边同为 652，长句仍在屏内垂直居中）；英文混排 `I love you 霓虹街角`（7 个非空格 token）：左 5（`I love you 霓虹`）/右 2（`街角`），空格归左列。
- 边界：单字「啊」只建左列 1 字；2 字「夜风」左 1 右 1；3 字「夜风掠」左 2 右 1，块中心均 720。
- 动画/克隆：首字 9.95 `inset(0 100% 0 0)` → 10.10 `12.5%` → 10.27 满窗 → 10.45 `inset(0 0 0 50.17%)` → 15.6 两列全 `inset(0 0 0 100%)`，回拖 10.10 复原；重复句回声组内 2 条 `.cl-line`（卡数 [5,3]、各带原 translate、writing-mode 固化 vertical-rl、op 0.25）；彩蛋留屏 2 条 `.cl-line`；`err=[]`、pageerror 空；`node --check`、`./build.sh` 重装一致。
- 底部对齐验证：8 字左列 y 390.6 高 118.8 底 509.4、右列 y 438.1 高 71.3 底 509.4（底差 0，顶差 47.5）；26 字底差 0；英文 `I love you 霓虹街角` 左底 535.8 / 右底 535.8（底差 0）；回声克隆两列 transform 保留（`689.4,390.6` / `725.3,438.1`）。
- 预览归档 `cardlift-preview/13-two-col-8.png`、`14-two-col-26.png`、`15-two-col-en.png`、`16-bottom-8.png`。

**验证（定稿入池，2027-01-01 晚）**
- 删除 `ASM_DEV_LOCK` 后 `typeof ASM_DEV_LOCK==='undefined'`；`CL_EGG_P` 为 `const 0.18`。
- 池：`chorus` 15 项含 `cardlift`（末尾）；`verse` 9 项不含。
- 直接抽签副歌 60 句 = 4 轮 × 15：15 个模板各 4 次、每轮 15 个各不相同、每轮都有 cardlift、最长连 1；主歌 27 句 = 3 轮 × 9：9 个各 3 次、无 cardlift、最长连 1。
- 真实 render：副歌连跑 30 句（句句不同避免回声）→ 15 模板各 2 次；第 4 句抽到 cardlift，两列 `.cl-line`（`translate(688.9,383.1)` / `(725.8,445.6)`）、9 张卡、终态 `inset(0 0 0 100%)`；前奏 `idx=0` 恢复走 `flow`（`hasFlow=true`）；`err=[]`、pageerror 空、`node --check`、`./build.sh` 重装一致（版本仍 1.1.23）。

**状态**
- **已定稿并入副歌池**：`./build.sh` 已重装 `/Applications/LyricPress.app`（安装包 `verse.html` 与 src `cmp` 一致，版本仍 1.1.23）。双排布局为「左列顶对齐、右列**底部对齐**」；专属彩蛋「回洗」`const CL_EGG_P=0.18`。
- 可调：`CL_RISE / CL_HOLD / CL_EXIT`、`CL_GAP`、`CL_EGG_*`、卡片留边（CSS `.cl-mask` ±0.18em/±0.08em 与 `.cl-card` padding 需同步）、墨色阈值 `L>0.5`。
- 已知小项：标点也按普通 token 建卡（红卡白逗号）；kwwall 锁定末句推镜成色块（旧问题，未动）。

**Win 端同步**
- 只需随 `verse.html` 同步（`sync-assets.sh`）：新模板全在前端（CSS+JS），Mac/Win 共用；字体为 PingFang SC / Futura（Win 已有替身映射），无新增字体资源、无 Swift 改动。

---

### 2. keepedit 新模板：保留编辑（action/keep-edit · 近似相邻句群 · 规则触发 · 不进随机池 · 已定稿）

**方向**
- 绪：「现在缺少一个『近似相邻歌词排版』的方式」，以 Tyler, The Creator《EARFQUAKE》为例：相邻两句大部分重复、只换/增/删个别词（`'Cause you make my earth quake` → `Oh, you make my earth quake`、`For real, for real this time` → `For real, for real, for real this time`），需要单独一个模板处理。
- 绪定的规则（全部照做）：
  1. **第一句唱完后，保留它与第二句相同的部分**；第二句**不改动相同的部分**，直接在它前/后添加字使这一句成为第二句歌词，**落点原位保留**；
  2. 中间有不同：**把相同部分分开、从右侧插入**（让位是设计出来的，要有一个打开/收缩来适配下一句的词）；
  3. 重复的部分被唱到也做**播放进度效果**（初版发亮一下，后改为「旧墨回墨」，见下）；
  4. 删除也要有：**合拢**；
  5. run 内部**不甩镜**，直到模板结束后自然甩走给下一句不同的句子；
  6. 模板内重复部分本身相当于关键词，**本模板不做关键词特化**；
  7. 完全相同的句子仍走 `echoLine`（定格回声），不进 keepedit 的差异编辑。
- **迭代（2027-01-01 晚）**：
  - 绪：「发光效果太大 轻微发光就好」→ 先调柔（`KP_PULSE_SCALE 0.10→0.03`、发光色主题色 45% 透明、半径随强度 0.28em 封顶）。
  - 绪：「echoline 也是有点过于亮了 但是先不要去改 我们想想有没有更好的播放进度方案」→ 我列四种（墨量灌回 A / 侧轨进度 B / 聚光带 C / 字阶点亮 D），推荐 A。
  - 绪：「我觉得可以做 A，做好 A echoline 也去做 A 试试」→ ① keepedit 的「唱到提亮」整体换成**旧墨回墨**（删 `KP_PULSE_*`/`KP_GLOW_COL`）；② 回声（`echoLine`）除 skip 名单外不再重播模板，改走同一套「旧墨回墨」：冻结上一句成品 DOM 当实墨层，底层垫淡墨克隆，按本句开口时刻自上而下推一条墨线（mask 裁切实墨层）——模板无关、不加光、不闪。
  - 绪验收：「可以 我觉得做的很好」→ 本轮定稿（keepedit + 回声 A），已写入 DEVLOG/DESIGN，安装包已重装，等绪挑相邻句相近的歌实机试。
- **状态**：已定稿（规则触发、不进随机池，无调试锁）。验收后随 v1.1.24 发布。

**行为**
- **触发（规则，不抽签）**：`render()` 里 assemble 分支、`pickAsmTemplate` 之前：
  - 续演：`asmTemplate==='keepedit' && asmPrevText && curText && kpSim(asmPrevText, curText)>=KP_SIM` → 保持 `keepedit`，`sameRun` 照常记账；
  - 起点：`curText && s.next && kpSim(curText, s.next)>=KP_SIM` → 强制 `setAsmTemplate('keepedit')`；若上一句也是 keepedit 但与本句不相似（上一段 run 刚断又起新 run），把 `asmPrevTemplate` 置哨兵 `'__kpbreak'`，强制跨模板甩镜并让 build 当全新句；
  - 跨模板进入/退出走既有甩镜（`asmClear` 依据 `asmPrevTemplate!==asmTemplate`）；`keepedit` **不进 `asmShouldWhip()`** → run 内重建不甩镜；
  - 相同句仍先命中 `echoLine`（`curText===lastCurText` 优先），回声句重演 keepedit，之后有快照可续演。
- **token 分组**（`kpGroupChars`）：内容单元 = 中文一字 / 英文整词（`tokenize` 非空格 token）；纯标点（`，。、！？；：…—,.!?;:'"“”‘’()（）【】[]《》~～-`）并入相邻单元：**紧贴前词的收进前词尾巴**（`complication,`、`Oh,`、`'Cause` 的前引号）、**被空格隔开的留给后一个词当前缀**（`fault (Girl)` 的左括号不粘到 `fault` 上）；句首悬空标点攒成前缀贴第一个词。Punctuation 不单独参与 diff（避免只共享括号被判相似）。
- **相似度与对齐**：`kpNorm` 小写（英文大小写不敏感）；`kpAlign` 先裁公共前缀、再裁公共后缀，中段 DP LCS（`Uint16Array`），返回 `[prevIdx, curIdx]` 对；`kpSim = pairs / min(句A token 数, 句B token 数)`，阈值 `KP_SIM=0.6`。
- **版面**（`asmBuildKeepedit(baseX, base, metaIdx)`，基准 x = `VW/2`，`baseX` 居中名单已加 `keepedit`）：竖排列，token 间距 `KP_GAP=0.06×fs`；原文词间空格不渲染空格块，折算成竖向间隔 `KP_SPACE=0.34×fs`（存 `gb`，`stepAfter` 计入）。每个 token 一个 `.kp-tok`（内含 `.kp-in`）；保留词在 `.kp-in` 内再叠一层同字 `.kp-lit` 实墨层（见下「唱到回墨」），英文词 `kp-wd`（Futura 侧躺）、括号词 `kp-meta`（0.72em、`opacity .55`）。
- **续演（对齐成功）**：
  - 保留 token 沿用上句快照的 `w/h/gb/x/y`（不重新量），`x` 钉原坐标，anchor = 第一个保留 token，向上/向下按 `r1(…+h+S+gb)` 递推整列 `ys`；锚点锚在原位，整列不重新居中；
  - 间隙 `bounds=[(-1,-1)] + pairs + [(prevToks.length, curToks.length)]`；只有**夹在两个保留对之间**（`mid`）的间隙推动后续保留词让位/合拢：`hIns = curSpan − direct`、`hDel = prevSpan − direct`（`curSpan/prevSpan` 为左右保留词间整段跨度、`direct` 为两端保留词直接步进），`curD/prevD` 一并写到 `item.prevY` 让快照记终态位防漂移；
  - 间隙时间窗：有插入 `tEnd=首个新词.t`、`tStart=max(t0, tEnd−KP_OPEN)`（提前量不跨句）；纯删除 `tStart=t0`、`tEnd=tStart+KP_CLOSE`；
  - 退场旧词：对 `del` 在上一句原位建 `.kp-old`（`kpOld`）；有补位新词时旧词留到新词开滑那刻（`tEnd`）才退，0.22s 淡出（避免替换槽位空窗）；纯删除则句首直接退；
  - 快照 `kpSnap={text, items:[{s,k,meta,gb,x,y,w,h}]}`，保留词 `y = r1(prevY + Σmid(hIns−hDel))`（本句唱完的最终显示位）。
- **全新句（run 起点/无快照）**：整列按 `r1` 0.1px 格累进计算后垂直居中（`topY = clamp((VH−blockH)/2)`），所有 token 标 `role:'ins'`，按各自 `wt` 从右入场。
- **绘制**（`asmPaintKeepedit(p)`，全部是播放位置 `p` 的纯函数，暂停冻住、回拖复原）：
  - 保留词 `y = prevY + Σ_{mid && leftRank<rank}(hIns·o − hDel·d)`：打开 `o=1−(1−k)³`（easeOutCubic，`k` 在 `[tStart,tEnd]`）、收拢 `d=k²(3−2k)`（smoothstep），`op=1`；
  - 新词 `dt=p−it.t`：`dt≤0` 隐藏于屏幕右外 `x=VW−it.x+40`；`0<dt<KP_SLIDE`（0.22s）easeOutCubic 滑到原位、前 0.35 时长内淡入；之后 `op=1, tx=0`；
  - **唱到回墨（A，原「提亮」已删）**：保留词在新句开始时底色退成旧墨淡色（`.kp-in` 行内 `color-mix(… 40%, transparent)`，`KP_INK_DIM=0.40`），内叠同字 `.kp-lit` 实墨层（初始 `clip-path: inset(0 0 100% 0)`）；到开口时刻 `it.t` 起把实墨自上而下扫出：`k=clamp((p−ink0)/(ink1−ink0))`，`clip-path: inset(0 0 ((1−k)·100)% 0)`；`ink1=ink0+clamp(下一词.t−ink0, KP_INK_MIN=0.14, KP_INK_MAX=0.45)`（末词封顶 `t1`）。不加光、不缩放；
  - 旧词 `k=clamp((p−tStart)/(tEnd−tStart))`、`d=k²(3−2k)`，`opacity=1−d`、`.kp-in` `scale(1−0.12d)`；
  - 尾奏淡出复用 cardlift 的 `outroTitleTick` + `outroTitleEligible/OUTRO_*`，`asmRoot.style.opacity`。
  - **性能**：逐 token 的 `transform/opacity` 加值缓存（主列 `_tf/_op`，旧词 `_op/_sc`），值不变不写 DOM；暂停/静止帧不再重复写样式（`asmPaintCardlift` 的 `clApplyClip/clApplyGlyph` 同思路）。
- **回声·旧墨回墨（A，通用模板；keepedit 之外的 echoLine）**：重复句不再重播模板：
  - 判定：echo 进入 `asmClear` 时，模板不在 `ECHO_FREEZE_SKIP=['keepedit','cardlift','stretch','kwwall','flingcard']`（stairs 加入后名单再加 `'stairs'`，见第 3 条）且 `asmEchoInkCapture()` 能抓到 token 锚点 → 冻结：上一句成品 DOM 原样留在 `#asm`（不重建、不清空，`asmBuild` 见 `asmEchoFrozen` 提前 return，`asmPaint` 改走 `asmPaintEchoInk`），`asmEchoPush(true)` 把上一句克隆到 `#asmEchoLayer` 当「旧墨」底（留原位 translate(0,0)、`ECHO_INK_OP=0.36`，不左沉）；旧级回声组只左沉一格、淡到 0.10。
  - 锚点捕获（`asmEchoInkCapture`，模板无关）：取当前句（=上一句）非空格/非括号 token 及开口 `starts`；扫 `asmRoot` 内叶文本元素（有直接非空文本节点，排除 `.note`/`.gdup`），按「文字匹配 + 位置重叠归并（同 token 多层 base/hot、模具层）/ 乱序兜底 / 最近纵向兜底」映射回 token，汇总每 token 的 `top/bot`（视口坐标），按 `t` 排序成 `anchors`。无锚点则退回旧「同模板原地重播」。
  - 墨线（`asmPaintEchoInk`）：`p≤anchors[0].t` 前沿在首词上方（全隐）；两锚点间按 `(p−t_i)/(t_{i+1}−t_i)` 从 `top_i` 线性走到 `top_{i+1}`；末词用 `dLast=clamp(t1−t_last,0.12,0.55)` 走到 `bot_last`；写 `#asm` 的 `-webkit-mask-image/mask-image: linear-gradient(to bottom, #000 front, transparent front+ECHO_INK_EDGE=1.5px)`，实墨层只在前沿以上显示，以下透出底下的旧墨克隆。纯播放位置函数，暂停/回拖可逆。
  - 清理：`asmClear` 开头复位 `asmEchoFrozen/asmEchoInk` 并清 `#asm` 的 mask；`asmWipe` 同样复位清 mask；`asmClear` 尾部 `asmRoot.opacity` 重置在 `asmEchoFrozen` 时跳过（glitch 不压 0）。
- **清理**：`asmWipe` 复位 `asmPrevText=''; kpSnap=null; kpItems=[]; kpGaps=[]; kpOld=[]`。
- **不进池、不走甩镜**：`ASM_POOL` 未加 `keepedit`，`asmShouldWhip()` 未加；只有相邻相似句触发。跨模板进入时 `setAsmTemplate('keepedit')` 自动走跨模板甩镜；退出后下一句不同时 `asmPrevTemplate==='keepedit'` 走跨模板甩镜，`asmClear` 选择器含 `.kp-tok` 克隆旧句进消散层（两处克隆选择器 + `freezeAsmFonts` 的 `SEL` 已加 `.kp-tok`/`.kp-old`/`.kp-in`）。

**接入点**
- CSS 主块：`.cl-line .cl-ink{display:block;}` 之后（`.kp-tok/.kp-old`、`.kp-wd`、`.kp-meta`、`.kp-in`、`.kp-lit`；`.kp-in` 加 `position:relative`，`.kp-lit` 绝对定位叠同字实墨层），全局类不以 `#asm` 限定；头部有规则注释。
- JS 常量与函数：`const KP_SIM=0.6; KP_OPEN=0.16; KP_SLIDE=0.22; KP_CLOSE=0.22; KP_INK_DIM=0.40; KP_INK_MIN=0.14; KP_INK_MAX=0.45; KP_GAP=0.06; KP_SPACE=0.34;` + `let kpSnap=null, kpItems=[], kpGaps=[], kpOld=[];`；核心块插在 `// —— hollowline（整齐空心灌入）` 之前；`lastCurText` 附近加 `let asmPrevText=''`。
- 回声 A：`ECHO_INK_OP=0.36`、`ECHO_INK_EDGE=1.5`、`ECHO_FREEZE_SKIP=[…]`、`let asmEchoFrozen=false, asmEchoInk=null`（`ECHO_MAX` 之后）；`asmEchoInkCapture()` / `asmPaintEchoInk(p)` 插在 `asmEchoPush` 之前；`asmEchoPush(ghost)` 加 ghost 分支；`asmClear` 开头复位 + echo 分支试 freeze；`asmBuild`、`asmPaint` 开头各一行 frozen 早退；`asmClear` 尾 opacity 重置加 `!asmEchoFrozen`；`asmWipe` 复位。
- `render()` 开头：`const curText=s.cur||''; asmPrevText=lastCurText; echoLine=…; lastCurText=curText;`。
- `render()` 模板分支两条（续演 + 起点，均在 `else if(idx===0)` 之后、`else{ pickAsmTemplate }` 之前）。
- `asmWipe` 追加 `asmPrevText=''; kpSnap=null; kpItems=[]; kpGaps=[]; kpOld=[];`。
- `baseX` 居中名单加 `keepedit`；`asmBuild` / `asmPaint` 分派各加一行 `keepedit`。
- `asmClear` 两处克隆选择器串在 `.cl-line` 后加 `.kp-tok`；`freezeAsmFonts` 的 `SEL` 末尾加 `, .kp-tok, .kp-in`。

**验证**（无头 Edge，1440×900，强制主题色 `#E63946`；预览脚本 `/tmp/keepedit/test1~3.py`（A–H 编辑场景）、`test_inkA.py`（回墨 A）、`test_echoA.py`/`test_echoA_edge.py`/`test_echoA_trans.py`/`test_kp_echoA.py`（回声 A 逐模板/边界/衔接），均未进工作区）
- A 首词替换 `'Cause you make my earth quake` → `Oh, you make my earth quake`：保留 5 词 y（331.7/385.2/460.2/505.6/578.1）逐位不变；`Oh,` 从右滑入落 x=709、y=280.4；旧 `'Cause` t=15 退场；间隙非 mid（`ins:[0],del:[0]`）。
- B 中间插入 `For real, for real this time` → `For real, for real, for real this time`：gap mid `ins:[3,4]`、`hIns=106.2`、`ts=16.68,te=16.84`；前缀 3 词不动、`real this time` 让位；终态 8 token y 连续 295.3→659.6。
- C 中间替换 `I don't want no confrontation, no` → `I don't want no complication, no`：mid `ins:[4],del:[4]`、`hIns=165,hDel=175.1`；旧词原位淡出与新词同槽落位（443.7），末词 `no` 618.9→608.7；t=17.0 旧词 op 0.568、新词 x=834.1 在途；t=17.3 新词落位 709、旧词 0（无空窗）。
- D 中间删除 `…side information` → `…information`：mid `ins:[],del:[4]`、`hDel=56.4`、`ts=15,te=15.22`；`information` 505.4→448.9 合拢，`side` 句首淡出。
- E 回声+续演 `Don't leave, it's my fault (Girl)` → 同句回声（`asmEchoMode=true`、回声层 1 组、克隆 6 个 `.kp-tok`、位移 `(-25.3,18.7)`、op 0.25）→ `Don't leave, it's my fault`（保留 5 词 y 278.8/348.7/429.6/470.1/515.5 逐位不变，`(Girl)` 淡出）→ `…(One)` 再回声，`echoGroups` 仍 1。
- F/G 进出甩镜：`asmShouldWhip()` 对 keepedit 返回 false；wedge→keepedit 进入 `asmWhipBetween=true`、消散层 3 节点（wedge 旧句）、主层 6 `.kp-tok`；续演 `… now`（尾插 `ins`、`mid:false`，wt 18.61 滑入）；退出 `prev:'keepedit', whip:true`、消散层克隆 7 个 `.kp-tok`、1100ms 后清空；`wasKeep` 新 run 哨兵 `prev:'__kpbreak', whip:true` 正常。纯前缀插入 `Oh,` 顶部 y=245.5、保留 5 词不动。
- 中文插入 `夜风掠过霓虹街角` → `夜风轻掠过霓虹街角`：mid `ins:[2]`、`hIns=24.2`、终态 9 字 y 353.9→547.5 连续。
- 回墨 A（`you` wt 15.5926，`make` wt 16.185、`ink1=16.635`）：t=15.55 保留词 `.kp-in` 底色 `color-mix(... 40%, transparent)`、`.kp-lit` 全部 `inset(0 0 100% 0)`；t=15.5926 `you` 起始；t=16.3 `you` 已清空 `clip=''`、`make` `clip='inset(0 0 74.49% 0)'`（k=0.256）；t=16.9/19.0 全部实墨；`.kp-in` 与 `.kp-lit` 的 rect 逐项差 0（dx/dy/dw/dh 全 0）；无 scale/无 textShadow；`inTf=''`。
- 回声 A（keepedit 模板重复句，`For real, for real this time`×2）：`asmEchoFrozen=false`（走 keepedit 自己的回墨）、`echo=true`、6 词全部 `ret`；t=14.55 首词 clip 88.89%、t=15.05 首词清空、t=15.6 第三词未起、t=17.0 第四词清空、t=18.4 全清；旧回声组仍 1 组 op 0.25 位移 (-25.3,18.7)。
- 回声 A（通用模板，冻结 + 墨线）：除 skip 名单外 16 个模板逐一「普通句 → 同句 echo」：`asmEchoFrozen=true`、`#asm` 成品不重建（子节点数不变）、`#asmEchoLayer` 1 组 `translate(0,0)` op 0.36、锚点数=可见 token 数（8）；`mask-image` 随播放位置推进（如 wedge 15.05→386.2px、16.60→454.4px；kwcard 381→454.7px；anim 98.6→238.4px）；`err=[]`。skip：cardlift/stretch/keepedit 仍走旧重播（frozen=false、回声组 (-25.3,18.7) op 0.25）。重复词句 `For real, for real this time` 锚点 6 个且按 y 单调；带括号句 `Don't leave, it's my fault (Girl)` 锚点 5 个（括号词归旁注不参与）；全同字句 `夜夜夜夜` 4 个。三连回声：第 2 次 echo 后组为 `[(0,0) 0.36, (-25.3,18.7) 0.10]`；换成不同句后 `frozen=false, mask=''`、回声组清空、正常重建。截图：`c3_kwcard_b.png`（夜风全墨、掠半墨、其下旧墨）等（`/tmp/keepedit/c3_*.png`，未进工作区）。
- 选模板序列：`'Cause…→Oh…→quake→For real…`：idx1 `wedge`、idx2 `keepedit` 起、idx3 续、idx4 续（前段结束哨兵）、idx5–6 同句 echo、idx7 `Don't leave…→(One)` 相似度 0 退回 `wedge`、idx8–10 `wedge`。
- 10 句链式压力测试（confrontation→complication→side information→information→info→huh→no information, huh→中文→啊→中文）：全部 keepedit（idx0 flow 除外），落位顺序单调、终态全可见；保留 token 相邻句坐标差 0~0.3px（0.1px 格舍入，亚像素微差，不影响视觉）。
- 未入池未走甩镜；`err=[]`、pageerror 空；`node --check` 通过。

**可调 / 已知与提示**
- 目前**不进随机池、无调试锁**：只有相邻句相似度 ≥ `KP_SIM` 才会触发（绪会挑相邻句相近的歌试）。若临时想看效果，可在控制台改 `ASM_POOL` 或后续加 `ASM_DEV_LOCK`，但会破坏「到相似句才起」的语义，未做。
- 可调：`KP_SIM`（0.6）、`KP_OPEN`（0.16）、`KP_SLIDE`（0.22）、`KP_CLOSE`（0.22）、`KP_INK_DIM`（0.40）、`KP_INK_MIN/MAX`、`KP_GAP`、`KP_SPACE`；回声 A：`ECHO_INK_OP`（0.36）、`ECHO_INK_EDGE`（1.5px）、`ECHO_FREEZE_SKIP`。
- 已知：计数型 outro（`(One)/(Two, two)/(Three, three, three)`）并组后相似度 0，不进 keepedit（改走 echoLine/普通模板），这是「差异大不算近似」的预期；亚像素 0~0.3px 微移来自 0.1px 格舍入。回声 A：装饰层（kwback 大字等）随墨线按 y 一起显露，不做逐 token 精细同步；cardlift/stretch 双列为保持读序仍走旧重播；回声走 A 后保留模板结束态样式（含副歌 `.hot` 光晕），若仍嫌亮可后续单独调。

**Win 端同步**
- 纯前端（`src/verse.html` 内 CSS+JS）；Win 端跑 `verse-win/sync-assets.sh` 拷 `verse.html` 即可；无新增字体/资源、无 Swift 改动。

---

### 3. stairs 新模板：同源分身阶梯（action/stair-clone · 同句内连续重复整句 · 规则触发 · 不进随机池 · 已定稿）

**方向**
- 绪：「为了 蛋堡《I Want You》这种**同一句里把同一句歌词连说三遍**（`I want you I want you I want you` 在网易云是一行歌词）怎么办？」——句内重复本身就是这一句的钩子，不能当 9 个普通词排成一根长列。
- 我先给两个方向：甲「折叠重墨」（只留一份、逐遍回墨）、乙「同源分身」（保留每一遍，但后两遍从第一遍原位复制出来）；并建议甲。
- 绪定方向：「我想让这样的句子**横向阶梯式做同源分身**，和之前的 echoline 一样，只是这次**往右边做**」——选乙并指定做成 echoLine 的镜像：保留主列一份，第 2 遍起每遍从主列克隆一份淡影分身，向右下踏阶（echoLine 是向左下，这次 dx 取正）。
- 迭代：绪看首版后指出「不是纯向右侧移动 然后也许向右移动时可以变成空心字体？」——方向改成**纯向右**（不再下沉，`dy=0`）；分身改为**空心描边**，并且滑出途中由实心渐变为空心（`e` 从 0→1 时填充 100%→0%、描边 0%→100%），落位后只有轮廓，不再用 25%/10% 的淡影实心字（改为 62%/36%，描边需要更高不透明度才读得清）。
- 绪验收：「我觉得做的很棒」→ 定稿；状态为规则触发、不进随机池。

**行为**
- **触发（规则，不抽签）**：`render()` 的 assemble 分支、`echoLine` / `idx===0` 之后、`keepedit` 之前加一条：`curText && srParse(curText)` → `setAsmTemplate('stairs')`（`sameRun`/`lastAsmTemplate` 照常记账）。`echoLine`（整句相同）仍先命中，走回声（`ECHO_FREEZE_SKIP` 已加 `'stairs'`，回声句自身重播 stairs，不走冻结墨线）。`stairs` 不进 `ASM_POOL`、不进 `asmShouldWhip()`：run 内同模板重建不甩镜，进出靠跨模板既有甩镜（`.kp-tok` 已在克隆选择器里，主列与分身都随旧句进消散层）。
- **识别**（`srParse(text)`）：`kpTokList(text)` 的内容单元（中文一字 / 英文整词，标点附在相邻词上）；若整句能按某个 `m` 恰好切成 `k=n/m≥2` 段且各段相同（比较键 = 小写 + 去尾随标点 `kpNorm` 后再剥 `，。、！？；：…,.!?;:'"“”‘’()（）【】[]《》~～-`），即判定重复。取**最小** `m`（最多遍）；`m===1`（单字/单词单元）要求 `k≥3`，避开「谢谢」「byebye」「No no」这类普通叠词；`For real, for real this time` 不是整句重复（尾巴不同），仍归 keepedit；带括号的重复句同样可识别（括号内容按 `metaIdx` 走 `kp-meta`）。返回 `{m,k}` 或 `null`。
- **版面**（`asmBuildStairs(baseX, base, metaIdx)`，`baseX=VW/2` 名单已加 `stairs`）：主列只建单元 U 的 `m` 个 token（`.kp-tok` + 内 `.kp-in` + 叠 `.kp-lit` 实墨层；`.kp-in` 底色行内写旧墨 `color-mix(… KP_INK_DIM=40%, transparent)`）；竖向排布与 keepedit 同：`KP_GAP=0.06×fs`、原文词间空格折算 `KP_SPACE=0.34×fs`（存 `gb`）；整列水平 `baseX` 居中、垂直居中（`topY=clamp((VH−blockH)/2)`，0.1px 格）；**主列留在标准列位不动**，分身纯向右踏（`dy=0`）。
- **分身**（`k−1` 组）：第 `j` 遍（`j=1..k−1`）一组克隆，克隆主列单元（不带 `.kp-lit`），初始停主列位、`opacity 0`；阶位偏移只有水平方向 `dx = j·SR_STEP_X·fs`（`SR_STEP_X=1.15`，同 `ECHO_DX`）、`dy=0`；元素带 `.kp-tok.kp-ghost`（`z-index:5`，在主列之下；`.kp-in` 常驻 `-webkit-text-stroke-width:1px`）；目标不透明度 `SR_OP=0.62`（近阶）/ `SR_OP_OLD=0.36`（更远阶），这是空心描边的整组不透明度，不再是淡影实心字；每个分身 token 的 `transform` 自带整组偏移（不靠父层 transform），甩镜克隆单节点不丢位置。
- **绘制**（`asmPaintStairs(p)`，纯 `p` 函数，暂停冻住、回拖可逆）：
  - 当前遍 `aj` = 最后一个 `srRepTimes[j] ≤ p` 的 `j`（`srRepTimes[j]` = 单元首词在第 `j` 遍的开口时刻 `starts[首词]`）；
  - 第 1 遍（`aj===0`）：主列 token 各自按 `starts[该词]` 从屏幕右侧滑入（`KP_SLIDE=0.22s` easeOutCubic、前 0.35 线性淡入；未到 `op0` 在右外 `VW−x+40`），实墨（`.kp-lit` 不裁）；
  - 第 2 遍起（`aj≥1`）：主列整列退成旧墨，词 `i` 从 `starts[aj][i]` 起把 `.kp-lit` 实墨自上而下扫回（`k=clamp((p−s)/dur)`，`dur=clamp(同遍下一词开口 − s, KP_INK_MIN=0.14, KP_INK_MAX=0.45)`；同遍末词铺到下一遍首词，末遍末词封顶 `t1`；`clip-path: inset(0 0 (1−k)·100% 0)`）——每唱一遍都重新“描”一遍；
  - 分身：第 `j` 遍开口起 `q=clamp((p−t_j)/SR_SLIDE=0.32)`，`e=1−(1−q)³`，整组从主列位纯向右滑到阶位（`ox=dx·e, oy=0`，`opacity = op_j·e` 淡入），同时**实心→空心**：每帧对每个分身 token 写 `color = color-mix(… (1−e)·100%, transparent)`（填充淡出）与 `-webkit-text-stroke-color = color-mix(… e·100%, transparent)`（描边显出），变化才写（`_gh` 缓存 `fp|sp`）；落位后填充 0、描边 100%，保持空心轮廓；主列/分身的 `transform/opacity` 同样按 `_tf/_op` 值缓存，静止帧只在播放位置变化时写 DOM；
  - 尾奏淡出复用 `outroTitleTick` / `outroTitleEligible` / `OUTRO_*`（同 keepedit）；
  - 清理：`asmWipe` 复位 `srItems/srGhosts/srRepTimes`，build 开头也重置。
- **不进池、无调试锁**；只有整句为 `U^k` 的行会用到它，其余模板零影响（`keepedit` 行为未改）。
- **状态**：已定稿（2027-01-01，随 v1.1.24 发布）。

**接入点**
- CSS：`.kp-lit` 规则之后加 `.kp-tok.kp-ghost{z-index:5;}` 与 `.kp-tok.kp-ghost .kp-in{-webkit-text-stroke-width:1px;-webkit-text-stroke-color:transparent;}`（复用 keepedit 的 `.kp-tok/.kp-in/.kp-lit/.kp-wd/.kp-meta` 全部样式，不新增字体）。
- JS：`const SR_SLIDE=0.32; SR_STEP_X=1.15; SR_OP=0.62; SR_OP_OLD=0.36;` + `let srItems=[], srGhosts=[], srRepTimes=[], srUnitN=0, srReps=1;` + `srParse()` / `asmBuildStairs()` / `asmPaintStairs()`，整块插在 `asmPaintKeepedit` 之后、`// —— hollowline` 之前。
- `ECHO_FREEZE_SKIP` 加 `'stairs'`（`['keepedit','stairs','cardlift','stretch','kwwall','flingcard']`）；`asmWipe` 追加 `srItems=[]; srGhosts=[]; srRepTimes=[];`；`baseX` 居中名单加 `stairs`；`asmBuild` / `asmPaint` 分派各加 `stairs` 一行；`render()` 在 `idx===0` 与 keepedit 续演之间加 `else if(curText && srParse(curText))` 分支。

**验证**（无头 Edge 1440×900，主色 `#E63946`；脚本 `/tmp/keepedit/test_stairs.py`、`test_stairs2.py`、`shot_stairs.py`、`test_stairs_hollow.py`，未进工作区）
- 蛋堡式 `I want you I want you I want you`（wt：I/want/you 三遍 = 10/10.5/11、12/12.5/13、14/14.5/15）：`srParse` → `{m:3,k:3}`，`asmTemplate='stairs'`；DOM 9 个 `.kp-tok`（主列 3 + 分身 6），主列坐标 (709, 384.8 / 401.4 / 470.5)，垂直居中、水平居中。
- 时序（纯右 + 空心版）：分身阶位 `dx=25.3`（j=1）/`50.6`（j=2），`dy=0`；落位坐标主列 (709, 384.8/401.4/470.5)、分身 1 `(734.3, 384.8/401.4/470.5)` op 0.62、分身 2 `(759.6, 384.8/401.4/470.5)` op 0.36（同一 y，纯右）。滑出途中实心→空心渐变：t=12.03 g1 `op 0.159`、fill 74% / stroke 26%；t=12.10 g1 `op 0.419`、fill 32% / stroke 68%；t=12.20 g1 `op 0.587`、fill 5% / stroke 95%；t=12.40 落位 fill 0% / stroke 100%；t=14.15 g2 `op 0.306`、fill 15% / stroke 85%；t=15.6 两阶均 fill 0% / stroke 100%，`sw=1px`；主列回墨仍逐遍重演（12.4 `I` 已回满旧墨；13.4/15.6 全实墨）；`err=[]`。
- 触发边界：`I want you`×3、×2 → stairs；`我爱你我爱你我爱你` → stairs；`夜夜夜夜` → stairs（m=1,k=4）；`No no no` / `ha ha ha` → stairs；`I want you, I want you, I want you.`（尾标点不同）→ stairs；`谢谢`、`No no`、`byebye`、`For real, for real this time`、普通句 → 不进 stairs（走既有模板）。
- 进出甩镜：wedge→stairs：`asmWhipBetween` 走甩镜，消散层 3 个 wedge 旧节点，主层 9 个 `.kp-tok`，900ms 后消散清空；连续两句 stairs（`I want you`×3 → 我爱你×3）：`prev:'stairs'`、`dissolve 0`（run 内不甩镜）；退出到别句：消散层克隆 9 个 `.kp-tok`（主列 + 分身），900ms 后清空。
- 回声：stairs 句后接整句相同 → `echoLine` 命中、模板保持 stairs、`asmEchoFrozen=false`（在 skip 名单，自身重播）、回声组 1 个 `(-25.3,18.7) op 0.25`、主层仍 9 token（3 主 + 6 分身）；换不同句后清干净；`err=[]`。
- 视觉截图：`/tmp/keepedit/h_*.png`、`h_cn_end.png`（主列实色，两阶分身纯右排列的空心描边；中文 `我爱你`×3 同样成立）。

**可调 / 已知**
- 可调：`SR_SLIDE`（0.32）、`SR_STEP_X`（1.15em，纯水平）；回墨用 keepedit 的 `KP_INK_DIM`/`KP_INK_MIN`/`KP_INK_MAX`/`KP_SLIDE`；分身空心不透明度 `SR_OP`（0.62）/`SR_OP_OLD`（0.36）；描边宽度在 CSS `.kp-tok.kp-ghost .kp-in`（1px）。
- 已知：只认**整句**由同一单元连续重复而成的行（`U^k`）；带尾巴的（`For real, for real this time`）不归本模板；`m=1` 需 `k≥3`，`AA` 型叠词不触发；重复遍数多（k≥4）时每阶仍按固定 1.15em 水平累加、未自动缩放（会越排越靠右/可能出屏）；空心背景在主列同 y 上只有轮廓，主列实墨压在其上；识别按小写+去尾标点比较，显示以首遍原文为准。

**Win 端同步**
- 纯前端（`src/verse.html` 内 CSS+JS）；Win 端跑 `verse-win/sync-assets.sh` 拷 `verse.html` 即可；无新增字体/资源、无 Swift 改动。

---

### Win 端同步清单（给 LyricPress-Win 会话看）

1. 本段全部是纯前端改动（`src/verse.html`），无 macOS 专属 Swift / 菜单 / 权限改动；Win 端跑 `verse-win/sync-assets.sh` 把新 HTML 拷进 `assets/verse.html` 即可。
2. Win 的 `assets/verse.html` 目前停在 2026-12-29 01:36，缺上一版的 stretch / wedge / 定格回声，也缺本段 3 项（cardlift、keepedit + 回声旧墨回墨、stairs 同源分身），需重新同步。
3. 本段要点：cardlift 入副歌池 15 项（左 2/3 右 1/3 双排、回洗彩蛋 18%）；keepedit 与 stairs 规则触发、不进池；回声统一旧墨回墨（`ECHO_FREEZE_SKIP` 跳过 `keepedit/stairs/cardlift/stretch/kwwall/flingcard`）；样式 `.cl-*` / `.kp-*` 均不以 `#asm` 限定（甩镜/回声/彩蛋克隆后继续生效）；`color-mix()` 与 `-webkit-text-stroke-color` 需较新的 WebView2（Win 端现有 Chromium 内核支持）。
4. 发版时把本段内容压缩成 Release notes，并同步 README 版本号/日期。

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
