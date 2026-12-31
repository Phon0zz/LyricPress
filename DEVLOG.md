# 开发记录 · 版本区间台账

> 用途：记录「一次上传（发布 tag）之后 → 下一次上传之前」的所有修改方向与开发过程，给下一版发版说明和 **Windows 端（LyricPress-Win）同步**当依据。
> 规则：每次发布 tag 后，在文件顶部新开一段（日期 + 版本区间 + tag 名），旧段保留不动；本段内每完成一项就即时追加，不等发版才补。
> 详细设计原理仍在 `DESIGN.md`（这里只记：改了什么、为什么这么改、改在哪、怎么验证、Win 端要做什么）。

---

## v1.1.22 → 下一版（未发布；始于 2026-12-31）

状态：暂无改动。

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
