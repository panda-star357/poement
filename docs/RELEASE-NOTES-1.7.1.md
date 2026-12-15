# Poement 1.7.1 发布说明 / Release Notes

**静读 · Quiet Reading**

本版是 1.7.0 之后的一次封版维护：修复 macOS 27 上使用 macOS 15 SDK 构建的正式版全文阅读/诗库阅读正文空白问题，新增桌面诗卡原地选句、复制、原生查询与摘录，加固公版诗库升级备份与未完成事务恢复，把正式构建与测试构建彻底分离，并完成界面、文档与展示图收尾。公版诗库内容、2,448 个公版 ID、修订号 `2026.12.1`、默认设置、主题色板、普通诗卡排版、竖排版心与原有数据格式均未改动。

---

## 中文

### 一、最高优先级：全文阅读与诗库阅读正文空白修复

- **现象**：macOS 27 深色界面，轻雾磨砂桌面诗卡正文正常；右键「展开全文阅读」后，`FullPoemReaderPanel` 标题、作者和底部按钮正常，但中间正文区域整片空白、无法选句。金昌绪《春怨》短诗显示空滚动槽；罗伯特·弗罗斯特《采花》中英双语长诗虽有滚动滑块，正文仍整片空白。
- **根因**：`ExcerptTextView` 以零 frame 创建后直接作为 `NSScrollView.documentView`，`FullPoemReaderPanel` 与诗库浏览器阅读区都没有显式设置文档视图宽度、`autoresizingMask`、`minSize/maxSize` 与容器宽度。以 macOS 15.5 SDK 链接的正式构建在 macOS 27 上运行时，文档视图宽度保持 `0`，文本容器宽度变为负值，`textStorage` 中文字完整但没有任何可见字形（辅助功能树实测 `AXTextArea frame=(…,0,…)`）；短诗随滚动区高度显示空轨道，长诗因文档高度增长显示滑块但宽度仍为零。本地以 SDK 27 构建时 AppKit 兼容路径会自动撑开宽度，因此需用线上 v1.7.0 正式产物隔离副本，或对本地构建设置 `LC_BUILD_VERSION sdk 15.5` 复现。
- **修复**：新增 `ExcerptTextView.configureReaderDocument` / `layoutReaderDocument` / `setReaderText`：安装文档视图前设置明确初始宽度；显示、切换诗作及窗口缩放时按滚动区实际宽度（包含旧式/始终显示滚动条占用的宽度，两趟布局）计算容器尺寸与文档高度，再重排并重置/夹紧滚动原点。`FullPoemReaderPanel` 与诗库浏览器阅读区共同接入。
- **验证**：在隔离测试构建上把链接 SDK 标记为 15.5 以模拟 CI 运行时，运行 `scripts/test-reader-ui.sh` 四组组合（深/浅 × 滚动条自动/始终；深色主题 frostedGlass/nightInk/transparent，浅色 warmPaper/moonWhite/celadon/frostedGlass；楷体/宋体、20/22 pt；短诗《春怨》与双语长诗《采花》；含诗库浏览器短/长），共 120 个真实窗口正文裁切 + Vision OCR 用例（112 个全文 + 8 个浏览器），全部通过；每组还检查重复打开、滚动原点复位与缩放。另对最终正式包隔离副本运行 `scripts/test-release-reader-ui.sh`（外部黑盒驱动：Accessibility 元数据、系统级事件、真实窗口截图/OCR，无测试开关）7 个用例：深/浅短诗、深/浅长诗、始终显示滚动条、浏览器浅/深；全文用例均核对 AX 文本区宽度、正文首句与英文原文 OCR、缩放后重新 OCR、关闭后重开，浏览器用例核对真实正文 OCR，全部通过。修复前线上 v1.7.0 隔离副本截图正文空白且 AX `AXTextArea` 宽度为 0；修复前 SDK 15.5 模拟构建 `tvFrame=0×h`、正文非背景像素为 0、OCR 无结果；修复后 `tvFrame` 与滚动区宽度一致、OCR 命中。自动回归为 `scripts/test-reader-ui.sh`（锁屏时只运行结构检查并报告 `BLOCKED`，不冒充真图证据）。

### 二、桌面诗卡原地选句、查询与摘录

- **直接拖选**：桌面诗卡正文（横排与竖排）支持鼠标直接拖选，无需按键或进入模式；位置锁定与解锁时都可用。解锁时拖正文只选字不移动窗口，拖空白/背景仍移动并记忆位置。
- **基于字形/排版**：横排使用 `NSLayoutManager` 实际字形命中并按行高亮；竖排使用 Core Text 列/字形框几何（从右至左列序、自上而下），跨列选择按阅读顺序产生换行。支持正反向拖动、跨行/跨列、双语对照、滚动后的坐标与组合字符（emoji/ZWJ 序列按完整字素选择）。只选正文可见文字：不包含标题、作者、印章、收藏心标、装饰、竖排中原本省略的标点或软折行；有意义的硬换行保留。横排选区按行紧贴高亮，竖排按可见字形块高亮。
- **选区右键菜单**：在选区上右键保留选区并显示「摘录选文 / 复制 / 查询」（英文为 Extract Selection / Copy / Look Up）。「复制」写入系统剪贴板；「查询」通过公开 `NSView.showDefinition(for:at:)` 调用 macOS 原生词典，不新增网络或第三方依赖；「摘录选文」复用 `RotationEngine.addExcerpt`（原样快照、换行规范化、来源身份/译者/版本指纹、重复检测、原子写入与备份），在卡片底部短暂显示与原界面一致的「已摘录 / 已在私人诗摘中 / 摘录失败：…」，不新增常驻按钮或设置。
- **空白与无选区**：无选区或空白处右键仍显示原桌面诗卡菜单。
- **偶遇旧摘**：旧摘卡只提供「复制 / 查询」，禁用「摘录选文」，避免被当作底层诗再次摘录。
- **稳定交互**：拖选或选区菜单打开期间通过 `RotationEngine.setSelectionInteractionPaused` 暂停轮播，结束后恢复原暂停/轮播状态；换诗、应用失去焦点、点击外部时清除选区，不跨诗操作。
- **验证**：自动回归 `DESKTOP-SELECTION-TEST` 覆盖横排跨行/反向/空白/菜单/复制/摘录写盘+重读/重复提示、双语长诗滚动坐标、软折行、组合字符、竖排跨列/反向/菜单/复制/摘录、旧摘仅复制/查询、换诗/失焦清理、轮播暂停与恢复，并断言可选正文拒绝 AppKit 背景拖动。真实桌面窗口脚本 `scripts/test-desktop-selection-foreground.sh` 在解锁会话内用系统级 CGEvent 坐标/键盘/右键事件、Accessibility 与真实窗口截图驱动隔离随机 Bundle ID 副本的 6 个场景，全部通过：横排深浅（坐标拖选高亮 → 捕获选区右键菜单 → 点击复制 → 点击摘录选文写盘并重读 → 对「黄莺」再次拖选并点击查询，捕获原生词典浮窗且 OCR 命中「黄莺 / oriole」→ 空白处右键原菜单）、解锁（正文拖选不移动窗口，背景拖动移动并记忆位置，移动后再次坐标选字）、长诗滚动后跨行选择并复制、竖排深浅跨列选择/复制/摘录/原菜单。该真实窗口测试暴露并修复了解锁窗口的一个问题：AppKit 可能因 `mouseDownCanMoveWindow` 先于视图启动背景拖动，导致拖动正文时移动窗口；现可选正文返回 false，仅在窗口解锁且正文空白处显式调用 `performDrag(with:)`。所有真实窗口证据都是隔离副本上的自动坐标/OS 事件与截图证据，不是人工物理鼠标测试。

### 三、公版诗库升级可靠性

- **时间优先备份命名**：新备份为 `public-poems-<yyyyMMdd-HHmmss-SSS>-<序号>-<hash12>.json`，仍识别旧 `public-poems-<hash12>-<时间>-<序号>.json` 与 notices 备份。统一按时间戳→数值序号→版式（旧格式在前）→文件名的全序排序，最新查询与保留策略共用同一顺序，不再让哈希前缀决定新旧。同毫秒快速备份按序号递增。
- **仅处理正确归属的普通文件**：保留策略只删除可识别、属主正确、位于备份目录顶层的普通文件；目录、符号链接、未知文件与 notices 不会被误删。当前备份、state 引用与未完成 journal 引用的备份始终受保护，即使超出最近 10 份。
- **提交后清理**：备份保留最多最近 10 份；仅在成功提交（或成功回滚）后清理，清理失败只记录日志，不会把已提交升级错误回滚。
- **中断与手动安装**：`recoverInterruptedUpgrade` 校验 journal 文件名安全、当前文件非符号链接/普通文件；损坏日志、目标版本不一致、未知内容均安全停止。`installBundledLibrary(force:)` 先恢复未完成事务，失败/冲突/未知状态即使 `force` 也不绕过；提交后可重复恢复并保持幂等。保留原有手改、并发修改、旧库、自定义路径与链接保护。
- **测试**：升级矩阵由 22 项扩展为 34 项，新增 `backup-ops`（混合新旧排序/同一时间戳序号并列/最新查询/快速同秒/无关文件与链接/保护引用旧备份/notices 隔离）、10 旧 1 新且新哈希最小、回读失败回滚、清理失败不回滚、强制安装遇中断（提交后/提交前/未知/损坏日志/版本不符）、并发写入与受保护老备份等。保留原有 22 项与坏样本 9 项。

### 四、正式构建与测试构建彻底分离

- **测试移出产品源码**：五个原独立测试文件、原 `main.swift` 的自测/基准/冒烟/截图/探针与测试参数分发移入 `Tests/`；`Sources/main.swift` 测试分发只在 `#if POEMENT_SELF_TESTS` 下编译。故障注入、测试环境变量、测试观察/方法、测试用持久化构造与非生产路径覆盖均以 `#if POEMENT_SELF_TESTS` 隔离；公共生产逻辑保持一致。
- **构建开关**：默认 `./build.sh` 只编译 `Sources/*.swift` 生成正式版；`./build.sh --test` 以 `-D POEMENT_SELF_TESTS` 编译 `Sources/` + `Tests/` 到 `build-test/Poement-Test.app`（独立 Bundle ID，不参与打包/安装，脚本拒绝组合）。测试构建的测试 CLI 要求显式临时 app-support/legacy 覆盖并拒绝真实数据路径，覆盖清空时回退临时目录而非真实用户目录。
- **正式版反向检查**：`scripts/verify-release-binary.sh` 分别抽取 arm64/x86_64 切片，校验签名、架构，并拒绝测试开关、探针字符串、测试符号、测试钩子与构建机 `/Users/` 绝对路径泄露（同时检查应用自有文本资源，不扫描系统框架；在线 v1.7.0 正式产物作为反例会被拒绝）。
- **CI**：GitHub Actions 同时构建正式通用版（APP/DMG/PKG/ZIP 校验、反向检查、隔离启动冒烟、解包三种发行包隐私 + 坏样本注入）与测试版；测试版执行既有回归（self-test、文件监听、默认启动、管理、RC2）并补入界面语言/应用域测试；RC2 套件实际执行一次（其中的诗摘与升级矩阵各执行一次，去除重复执行步骤与冗余 chmod，脚本可执行位在仓库保留）。
- **性能对照**：同一机器、同优化/架构/官方资源下从 Git `v1.7.0` 基线与 1.7.1 分别构建，记录主程序、APP 与安装包体积、隔离启动与稳定 RSS（方法、轮次与波动见交付报告，不宣称未经证实的收益）。

### 五、界面精修

- **正文滚动条**：全文阅读、诗库浏览器阅读与桌面卡片正文统一 `autohidesScrollers`，不再强制覆盖系统滚动条样式；短诗无多余轨道，长诗可滚动/选文/查词/摘录；尊重系统自动/始终显示偏好。
- **原生符号与心标颜色**：侧边栏区分私人诗摘 `text.quote` 与近现代公版 `book.pages`（缺失时按 `book.closed` → `text.quote` 安全降级），「不再轮播」统一 `pause.circle`；阅读窗与浏览器收藏/复制反馈使用原生 `heart`/`heart.fill`/`checkmark` 等模板符号，替换文字心形、勾号、菜单裸「⚠」与图钉 emoji（菜单改用原生警告/图钉符号）。心标参考色实测：浅色 `#B83B2A`（宣纸 5.13:1、月白 5.04:1、青瓷 4.52:1）、深色 `#C66B57`（夜墨 4.10:1）；悬停胶囊强制深色外观后白色图标对比度充足。
- **悬停胶囊与圆角**：悬停胶囊固定深色 HUD 外观，解决浅色胶囊白图标低对比；卡片尺寸与圆角半径保持不变，卡片玻璃/纸面/拖动遮罩/胶囊改用连续圆角（`cornerCurve = .continuous`），检查裁切、滚动渐隐遮罩与印章未被裁切。
- **危险操作与元信息**：回收站永久删除与清空回收站按钮设置 `hasDestructiveAction`，与「恢复」明确区分；确认范围、取消默认、Esc/Return 取消与数据字节不变保持不变。私人诗摘详情已有大标题时元信息不再重复诗题，其他需要出处的展示仍保留诗题；较长的元信息（含译者）单行截断尾部并降低水平抗压缩优先级，不再挤窄三栏或阅读区。
- **普通列表多选摘要**：选择两首及以上时右侧柔和居中显示「已选中 N 首诗歌 / 右键可批量管理」（英文 `%@ Poems Selected / Right-click to manage the selected poems`）并隐藏单首操作栏与正文；切回单选恢复正文与动作；覆盖搜索、重载、空选、跨分类、撤销、回收站与诗摘页面。
- **偶遇旧摘展示层**：摘句作为视觉中心（原字号 +2、正文色），题名作者退为较小的副行出处，译者与摘录季节以更小的次级色显示；保留原始快照、标点、换行、前后空白与中英/对照文本，不添加引号装饰，长题名与长摘句不截断并可滚动；普通诗卡不变。

### 六、公开文档与展示

- 中英文 README 首页按「简短定位 → 主图 → 下载及 Homebrew 安装 → 界面展示 → 核心功能 → 隐私与诗库/译文说明 → 使用及开发文档」重排；去除 RC/QA 流水账与测试术语，工程与测试细节移入 [DEVELOPMENT.md](DEVELOPMENT.md)。
- 正式展示图统一为八组：桌面主视觉、六主题、五言七言竖排、新版三栏诗库、私人诗摘、偶遇旧摘、外文对照、DMG 安装窗；01–07 由隔离测试构建的同一产品视图（与正式版共享 `Sources/`，无调试覆盖层）在自绘不透明背景上并排后真实窗口合成截取，08 为挂载最终 DMG 后的真实 Finder 安装窗；生成脚本为 `scripts/capture-showcase.sh`，历史截图移入 `docs/images/archive/`，全部图链已核对。
- 更正 `RELEASE-NOTES-1.7.0.md` 草稿标记与双语版本名（以实际发布名「拾句与重逢 / Private Excerpts & Reunion」为准），`RELEASE-NOTES-1.6.1.md` 标注为并入 1.7.0 的历史说明；补充数据目录文件清单（含 `poem-preferences.json` 与 `recycle-bin.json`）；更新 tag 工作流正文为 1.7.1，避免再次发布旧说明。

### 七、已知限制

- 应用为 ad-hoc 签名，安装包未使用 Developer ID、未经 Apple 公证。
- macOS 14.0–14.3 的副标题回退仅经可用性编译/逻辑检查，未在旧系统实机目视。
- 286 首 AI 辅助译文未人工精校；`𡱰` 校勘复核与七首唐诗其他异文沿用原说明。
- 桌面选句/词典/真实窗口与正式包阅读窗验证都是隔离随机 Bundle ID 副本上的自动 OS 事件（CGEvent 坐标/键盘/右键）、Accessibility 元数据与窗口截图/OCR，未进行人工物理鼠标目测；自动事件不等同于人工测试。若验证时会话锁定，对应实机项目明确记为未通过/受限而非通过。
- 自定义公版诗库（含个人增补或校订）仍不会自动接收官方后续校勘，本版不提供三方合并。

---

## English

### 1. Top priority: blank body in the full reader and library reader

- **Symptom**: on macOS 27 in dark appearance, the frosted-glass desktop card body was normal, but opening **Read Full Poem** showed the `FullPoemReaderPanel` title, author, and bottom buttons while the whole body was blank and unselectable. Jin Changxu's short poem *Spring Grievance* showed an empty scroll track; Robert Frost's bilingual long poem *Flower-gathering* showed a scrollbar thumb but still a completely blank body.
- **Root cause**: `ExcerptTextView` was created with a zero frame and assigned directly as `NSScrollView.documentView`; neither `FullPoemReaderPanel` nor the library browser reader set an explicit document width, `autoresizingMask`, `minSize/maxSize`, or container width. In release builds linked against the macOS 15.5 SDK running on macOS 27, the document view width stayed `0`, the text container width became negative, and the text existed in `textStorage` without any visible glyphs (accessibility tree measured `AXTextArea frame=(…,0,…)`). Short poems showed an empty track; long poems grew in height and showed a scroller while width remained zero. SDK 27 local builds happened to auto-expand the width through a compatibility path, so reproduction used an isolated copy of the published v1.7.0 release artifact or a local build marked `LC_BUILD_VERSION sdk 15.5`.
- **Fix**: added `ExcerptTextView.configureReaderDocument`, `layoutReaderDocument`, and `setReaderText`: set an explicit initial width before installing the document view; on show, poem change, and live resize, compute container and document height from the real scroll content width (including legacy/always-visible scroller width via a two-pass layout), relayout, and reset/clamp the scroll origin. Both `FullPoemReaderPanel` and the library browser reader use it.
- **Verification**: on an isolated test build re-stamped with `LC_BUILD_VERSION` SDK 15.5 to simulate the CI runtime, `scripts/test-reader-ui.sh` ran four combinations (dark/light × scrollbars automatic/always; dark themes frostedGlass/nightInk/transparent, light themes warmPaper/moonWhite/celadon/frostedGlass; Kaiti/Songti, 20/22 pt; short *Spring Grievance* and bilingual long *Flower-gathering*; plus short/long library-browser cases): 120 real-window body-crop + Vision OCR cases (112 full-reader, 8 library-browser), all passing, with repeated-open, scroll-origin reset and resize checks in each. A separate black-box driver (`scripts/test-release-reader-ui.sh`: Accessibility metadata, OS-level events, real window capture/OCR, no test switches) verified isolated copies of the final RELEASE bundle across 7 cases — dark/light short, dark/light long, Always scrollbars, and light/dark browser; each full-reader case checked AX text-area width, body-crop OCR for the opening line and English original, resize re-OCR and close/reopen, and each browser case OCR’d the visible body. Before the fix the isolated published v1.7.0 release showed a blank body with AX `AXTextArea` width 0, and the unfixed SDK 15.5 build had `tvFrame=0×h`, zero non-background body pixels and empty OCR; after the fix `tvFrame` matches the scroll width and OCR hits. Automated regression is `scripts/test-reader-ui.sh` (structural checks only when locked, reported `BLOCKED`, never as real screenshots).

### 2. In-place desktop selection, Look Up, and Extract

- **Direct drag selection** on the desktop body (horizontal and vertical) with no modifier key or mode; works locked or unlocked. When unlocked, dragging the body selects text without moving the window; dragging blank/background space still moves and remembers position.
- **Layout-based hit testing**: horizontal uses real `NSLayoutManager` glyphs with tight per-line highlights; vertical uses Core Text column/glyph-box geometry (right-to-left columns, top-to-bottom) and maps cross-column selections to reading-order line breaks. Supports forward/reverse drags, cross-line/cross-column selection, bilingual text, scrolled coordinates, and composed characters (emoji/ZWJ sequences stay whole). Only visible body text is selected — never title, author, seal, favorite heart, decoration, punctuation already omitted by vertical layout, or soft wraps — while meaningful hard line breaks are preserved.
- **Selection context menu** keeps the selection and offers **Extract Selection / Copy / Look Up**. Copy writes the system pasteboard; Look Up calls the native macOS dictionary through public `NSView.showDefinition(for:at:)` with no new network or third-party dependency; Extract reuses `RotationEngine.addExcerpt` (exact snapshot, line-ending normalization, source identity/translator/version fingerprints, duplicate detection, atomic write and backup) and shows the same transient “Extracted / Already in Private Excerpts / Extraction failed…” feedback at the card bottom without persistent buttons or settings.
- **Blank/no selection**: right-clicking without a selection or on blank space still shows the original card menu. **Revisit excerpt cards** offer only Copy and Look Up, never Extract.
- **Stable interaction**: dragging a selection or opening its menu pauses rotation through `RotationEngine.setSelectionInteractionPaused`, then restores the previous paused/rotating state; changing poems, app focus loss, or clicking outside clears the selection so nothing crosses poems.
- **Tests**: `DESKTOP-SELECTION-TEST` covers horizontal cross-line/reverse/blank/menu/copy/extract write+reload/duplicate, scrolled bilingual selection, soft wraps, composed characters, vertical cross-column/reverse/menu/copy/extract, revisit-only copy/lookup, clear on poem change/focus loss, and rotation pause/restore, and asserts selectable views refuse AppKit background dragging. The real-window script `scripts/test-desktop-selection-foreground.sh` used OS-level CGEvent coordinates/keys/right-click, Accessibility and real window captures on an isolated random-bundle copy across 6 scenarios: horizontal dark/light (drag highlight → selection context-menu capture → click Copy → click Extract and reload from disk → drag-select 黄莺, click Look Up, capture the native dictionary popover and OCR 黄莺 / oriole → blank right-click original menu), unlocked (body drag selects without moving, background drag moves and remembers position, selection works again after the move), scrolled long bilingual selection + Copy, and vertical dark/light cross-column selection/copy/extraction/original menu. All passed. This real-window test exposed and led to fixing an unlocked-window bug: AppKit’s `mouseDownCanMoveWindow` background drag could start before the view handled the drag, moving the window while selecting text; selectable body views now return false and explicitly call `performDrag(with:)` for blank-area drags only when the window is unlocked. All real-window evidence is automated coordinate/OS-event and screenshot evidence on isolated copies, not manual physical-mouse testing.

### 3. Public-library upgrade reliability

- **Time-first backups**: new names are `public-poems-<yyyyMMdd-HHmmss-SSS>-<seq>-<hash12>.json`; legacy hash-first `public-poems-<hash12>-<time>-<seq>.json` and notices backups remain recognized. Unified order is timestamp → numeric sequence → layout (legacy before current) → file name, shared by latest lookup and retention; hash text never decides age. Rapid same-millisecond backups increment the sequence.
- **Only owned regular backups are touched**: retention deletes only recognized, correctly owned regular files directly in the backup directory; directories, symlinks, unknown files, and notices stay. The current backup and backups referenced by state or an unfinished journal are always protected even beyond the newest 10.
- **Cleanup after commit**: keep up to 10 recent backups; cleanup runs only after a successful commit (or completed rollback), and a cleanup failure is logged without turning a committed upgrade into a rollback.
- **Interrupted and manual installs**: recovery validates journal child names and that the current file is a regular non-symlink file; corrupt journal, target version mismatch, or unknown content stops safely. `installBundledLibrary(force:)` settles unfinished transactions first; failures/conflicts/unknown states are never bypassed by `force`; repeated recovery is idempotent. Existing manual-edit, concurrent-write, legacy, custom-path, and symlink protections remain.
- **Tests**: the upgrade matrix grew from 22 to 34 cases, adding `backup-ops` (mixed order, timestamp/sequence ties, correct latest, rapid backups, unrelated files/symlinks, protected referenced old backup, notices isolation), 10 old + 1 new with the smallest new hash, rollback-on-verify-failure, cleanup failure not rolling back, forced installs meeting interrupted transactions (post-commit/pre-commit/unknown/corrupt journal/version mismatch), concurrent writes, and protected old backups. The original 22 cases and 9 bad samples remain.

### 4. Release and test builds fully separated

- **Tests out of product sources**: the five standalone test files and the former `main.swift` self-test/benchmark/smoke/screenshot/probe and test argument dispatch moved to `Tests/`; the dispatch in `Sources/main.swift` compiles only under `#if POEMENT_SELF_TESTS`. Fault injection, test environment variables, observation/test helpers, test-only persistence construction, and non-production path overrides are isolated by `#if POEMENT_SELF_TESTS`; shared production logic is unchanged.
- **Build switches**: default `./build.sh` compiles only `Sources/*.swift` into the release app; `./build.sh --test` compiles `Sources/` + `Tests/` with `-D POEMENT_SELF_TESTS` into `build-test/Poement-Test.app` (separate bundle ID, never packaged/installed; packaging combinations are rejected). Test CLI modes require explicit temporary app-support/legacy overrides, reject real data paths, and fall back to temporary directories rather than real user folders when tests clear overrides.
- **Release reverse check**: `scripts/verify-release-binary.sh` thin-slices arm64/x86_64, verifies signature/architectures, and rejects test switches, probe strings, test symbols, test hooks, and build-machine `/Users/` paths in the executable and app-owned text resources (system frameworks are not scanned; the published v1.7.0 artifact fails this check as a negative example).
- **CI**: builds both the universal release (APP/DMG/PKG/ZIP payload checks, reverse check, isolated startup smoke, unpacked-package privacy plus bad-sample injection) and the test build; test regressions cover self-test, watcher, default startup, management, and RC2 once, plus interface-language/app-domain tests. RC2 runs once (its excerpt and upgrade matrix each execute once); duplicate execution steps and redundant chmod calls were removed after checking the call graph.
- **Performance comparison**: Git `v1.7.0` baseline and 1.7.1 built on the same machine with the same optimization/architectures/resources; executable, app, and installer sizes, isolated startup, and stable RSS with method/rounds/variation are recorded in the delivery report without overstating gains.

### 5. Interface polish

- **Body scrollbars**: full reader, library reader, and desktop body use `autohidesScrollers` without overriding system scroller style; short poems have no extra track, long poems scroll/select/look up/extract, and Automatic/Always preferences are respected.
- **Native symbols and heart colors**: sidebar distinguishes private excerpts (`text.quote`) from modern/contemporary public-domain poetry (`book.pages`, safely degrading to `book.closed` → `text.quote`); Excluded uses `pause.circle` consistently. Reader/browser favorite/copy feedback uses native template `heart`/`heart.fill`/`checkmark`; raw text hearts/checks and menu warning/pin emoji are replaced by native warning/pin symbols. Measured heart reference colors: light `#B83B2A` (Warm Paper 5.13:1, Moon White 5.04:1, Celadon 4.52:1), dark `#C66B57` (Night Ink 4.10:1); the hover capsule is forced-dark HUD so light icons retain strong contrast.
- **Hover capsule and corners**: the capsule keeps dark HUD appearance in both system appearances; card size and radii stay unchanged, with continuous corner curves (`cornerCurve = .continuous`) on glass/paper/drag overlay/capsule; clipping, scroll fade mask, and seal bounds were checked.
- **Destructive actions and metadata**: Trash permanent-delete and empty-Trash buttons set `hasDestructiveAction` to distinguish them from Restore; confirmation scope, default Cancel, Esc/Return cancel, and unchanged data bytes remain. Excerpt detail metadata no longer repeats the title when a large title is already shown; views that need attribution keep it. Long metadata (including translator credit) truncates its tail on one line with low horizontal compression resistance so it no longer squeezes the three-pane layout or reader area.
- **Multi-select summary**: two or more selected rows show the soft centered “N Poems Selected / Right-click to manage the selected poems” summary and hide the single-poem reader/actions; single selection restores them. Search, reload, empty selection, cross-category, undo, Trash, and Excerpts pages are covered.
- **Revisit excerpt presentation**: the quote is the visual center (+2 pt body color), title/author step back as a smaller source line, and translator/season metadata use a quieter secondary size; exact snapshot punctuation/newlines/whitespace, Chinese/English/parallel text are kept, no decorative quote marks are added, long titles/quotes are never truncated and may scroll; normal poem cards are unchanged.

### 6. Public documentation and showcase

- Chinese/English READMEs reordered to positioning → hero image → download/Homebrew → interface showcase → core features → privacy/library/translation notes → usage and development links; RC/QA logs and test jargon removed from the homepage and kept in [DEVELOPMENT.md](DEVELOPMENT.md).
- Eight official showcase groups: desktop hero, six themes, vertical five/seven-character layout, new three-pane library browser, private excerpts, revisit past excerpts, foreign parallel text, and DMG installer window. Images 01–07 were captured from the isolated test build’s production views (same `Sources/`, no debug overlays) arranged over an opaque harness backdrop; 08 is the real Finder window of the mounted final DMG. `scripts/capture-showcase.sh` regenerates them; historical screenshots moved to `docs/images/archive/`; all links checked.
- Corrected the draft marker and bilingual release name in `RELEASE-NOTES-1.7.0.md` to the actually published “拾句与重逢 / Private Excerpts & Reunion”; marked `RELEASE-NOTES-1.6.1.md` as historical notes folded into 1.7.0; completed the file list including `poem-preferences.json` and `recycle-bin.json`; updated the tag workflow body to 1.7.1 so old notes are never republished.

### 7. Known limitations

- Ad-hoc signed app; installers are not Developer ID signed or Apple notarized.
- macOS 14.0–14.3 subtitle fallback is compile/logic checked only, not visually verified on old hardware.
- 286 AI-assisted translations are not human-proofread; `𡱰` verification and other Tang variants follow the prior notes.
- Desktop selection, Look Up, real-window and release-reader evidence comes from automated OS-level events (CGEvent coordinates/keys/right-click), Accessibility metadata and window screenshots/OCR on isolated random-bundle copies; no manual physical-mouse test was performed, and automated events are not presented as manual testing. If the session is locked during verification, affected real-window items are reported as blocked/unverified rather than passed.
- A customized public library (personal additions or edits) still does not receive future official corrections automatically; no three-way merge is implemented.
