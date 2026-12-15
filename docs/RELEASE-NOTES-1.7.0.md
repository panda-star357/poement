# Poement 1.7.0 发布说明 / Release Notes

## 中文

**Poement 1.7.0 · 拾句与重逢**
**Private Excerpts & Reunion**

本版汇总从正式 v1.6.0 到 v1.7.0 的全部变化：既有 v1.6.1 候选中的公版诗库安全升级、热重载、校勘、离线质量检查、译文披露、私人诗摘、偶遇旧摘和竖排优化，也包含本版新增的诗歌管理与 RC2 修复。公版诗库修订号仍为 `2026.12.1`，本版没有改动公版诗库内容或 2,448 个公版 ID。

---

## 中文

### 一、RC2 修复

- **关闭偶遇旧摘现在可靠保存**：关闭开关不再提前返回；无论当前是否正在展示旧摘，都会先持久化设置，再立即撤下旧摘并恢复原诗卡。设置写失败会显示提示并回滚内存状态，不再出现“界面已关闭、重启又打开”。
- **公版诗库并发编辑保护**：升级过程显式记录“是否已提交本次替换”。替换前发现外部修改、删除或链接变化时，不写回旧库；替换后只有确认目标仍等于本次写入的字节时才回滚。未知内容保留现场、升级日志和备份，重启后也不会被静默覆盖。
- **隐私扫描补齐临时文件**：`.excerpts.json.tmp.*`、`.revisit-state.json.tmp.*`、`.my-poems.json.tmp.*`、`.public-poems.upgrade.*.tmp`、`excerpts-*.json`、`poem-preferences.json`、`recycle-bin.json` 及备份目录均纳入 `.gitignore`、已跟踪文件扫描和 APP/ZIP/PKG/DMG 解包检查。普通 `git add` 会忽略，`git add -f` 后扫描会拒绝，包内出现同名文件也会失败。
- **诗摘原样保存与回读**：两个阅读入口不再裁掉首尾缩进和换行，只规范换行符；空白判断使用临时值，原选区单独保存。写入后先比较完整字节，再比较完整摘录内容；同 ID、同数量但正文被篡改的注入样本会被发现并回滚，回滚失败会保留备份并显式报告。
- **永久删除后的来源身份**：永久删除私人诗时，关联旧摘会持久化标记为“来源已解除”，快照仍可搜索和复制；之后即使新作品复用同一 ID，也不会被误认为原诗，不会重新进入偶遇旧摘。移入回收站后原样恢复仍保留关联，公版校勘按稳定 key 继续关联。
- **偏好不可读时停止展示**：管理偏好文件损坏、版本未知或不可读时，不仅停止轮播计时器，还在首次启动、上次阅读恢复、固定恢复、热重载、唤醒、普通选诗和旧摘展示入口统一拦截，仅显示中性恢复提示，不写入错误阅读历史。
- **旧 Übersicht 回收站路径统一**：回收站按实际诗库目录读写、恢复、清空和协调；应用状态目录中的错位文件会保留但不会混入当前诗库，切换到其他诗库也不会看到或清空别的库的记录。
- **界面证据重采**：管理菜单与确认框截图重新生成并逐像素验证非透明；永久删除和清空回收站的 Esc 取消已通过真实确认框与文件字节比对验证。

### 二、第二候选来源身份收尾

- **临时故障不再永久解绑**：私人诗库暂时损坏或缺失时，来源查询、回原诗和偶遇旧摘自动展示保守停止，但不写入 `sourceDetached`；恢复完全相同的文件后关联与候选资格恢复。回收站不可读同样只视为未知状态，不视为确认删除。临时故障期不重写 `excerpts.json`。
- **作品身份与正文版本分离**：私人来源新增稳定身份指纹（来源、ID、规范题名、作者）与完整正文版本指纹。正文校勘只改变版本指纹，不改变作品身份；旧摘仍可回到原诗，摘录快照保留。仅凭相同 ID 不再关联。
- **旧格式迁移需要证据**：没有身份字段的旧摘，只有完整正文指纹匹配，或题名/作者匹配且原始摘句仍能在当前作品或回收站快照中找到时，才补全身份。无法确认时保留摘录、禁止误跳和自动展示；重启重复迁移保持幂等。
- **真实界面复核**：管理菜单和确认框改用真实前台窗口捕获。真实模态 `NSAlert` 显示完整警告和两个按钮，无英文占位、空白按钮、警告截断或标题重叠；此前的异常来自非模态/离屏截图的占位布局。Esc 与 Return 经真实确认路径和文件字节不变验证。

### 三、RC4 界面收尾与界面语言

- **诗库管理右键菜单**：普通诗歌列表的右键菜单使用原生分区标题；单选显示诗题（超过 16 个 Swift Character 时保留前 16 个字符并加「…」，不切断组合字符），多选显示「已选 N 首」。复制/在桌面显示置顶；收藏、轮播、显示三类按实际状态只显示一个同态动作，混合时按「其余 X 首 / 已设置 Y 首」拆分并只作用于对应子集；图标使用系统单色模板符号（`doc.on.doc`、`macwindow`、`heart`、`heart.slash`、`pause.circle`、`play.circle`、`eye.slash`、`eye`、`trash`），缺失符号自动省略。「移到回收站…」固定在末组；全公版和公私混选时该项保持标题「移到回收站…」并禁用，禁用原因「公版诗不能删除」或「含 P 首公版诗，不能删除」作为系统副标题显示（macOS 14.4+）并同时写入 toolTip（macOS 14.0–14.3 仅 toolTip），菜单关闭自动校验后仍保持禁用。原 action、target、representedObject、快捷键与撤销保持不变。
- **永久删除确认框**：所选删除显示「永久删除所选的 N 首诗？」，清空回收站显示「永久删除回收站中的 N 首诗？」；清空时按回收记录 ID 计算总数 N，搜索/过滤生效且存在未显示记录 M 时正文追加「其中包含当前未显示的 M 首。」；所选删除只统计实际目标，不追加全库提示。按钮统一为「取消」和「永久删除」，「取消」为默认且响应 Return，Esc 与点击取消均只取消。
- **轮播策略菜单**：按「分类比例 / 抽选方式 / 私人诗摘」三个原生分区显示；使用短名称「四类均衡 / 推荐比例 / 自定义比例 / 设置自定义比例… / 按分类权重抽选 / 均衡不同作者 / 按作品数量适度加权 / 应时选诗 / 偶遇旧摘」。推荐比例与偶遇旧摘在 macOS 14.4+ 显示系统副标题，macOS 14.0–14.3 将完整说明放入 toolTip；「按作品数量适度加权」缩进 1 级、父项关闭时禁用，并带完整说明 tooltip；移除原独立灰色旧摘说明行。`CategoryWeightMode.displayName`、设置面板和实际比例不变。
- **应用内界面语言**：状态栏菜单新增「界面语言 / Interface Language」子菜单，三项单选勾选「跟随系统 / System Default」「简体中文」「English」。新安装默认跟随系统；升级保留既有 macOS 为 Poement 单独设定的应用域 `AppleLanguages`（例如英文系统下 Poement 中文优先）。选择「跟随系统」会移除旧的 Poement 应用域 `AppleLanguages` 覆盖，使系统语言真正生效；偏好只写入 Poement 自己的应用域，与 macOS 应用语言设置兼容，不改系统全局或其他应用。语言偏好按顺序取第一个受支持语言，支持地区变体（如 `zh_CN`、`zh-Hant-TW`、`en-GB`），跳过不支持的前导语言，无匹配时回退英文。语言切换在下次启动生效，界面提示可稍后手动重启，不自动退出程序，也不改诗歌、译文、印章、阅读模式或数据。
- **真实窗口证据**：在隔离合成数据下以真实 `NSMenu` 弹出和真实 `NSAlert.runModal()` 捕获 7 种状态 × 中/英 × 浅/深色共 28 张原始 PNG，并交付与 RC3 的三组并排对照（混选菜单、过滤清空确认、轮播策略）及 4 张界面语言子菜单实拍。

### 四、诗歌管理

- **收藏管理**：在诗库浏览器「我的收藏」中可直接取消任意已收藏作品，无需先显示到桌面。支持单首、批量取消收藏与撤销；兼容历史手动收藏、默认收藏和显式取消记录。取消默认收藏后重启及公版升级不会反弹。
- **不再轮播**：公版和私人诗均可排除。被排除作品仍可搜索、阅读、收藏、摘录和手动指定展示，但不会进入任何自动轮播候选池。支持恢复轮播和批量恢复。
- **隐藏此诗**：公版诗采用逻辑隐藏，绝不修改或删除 `public-poems.json` 内的记录。隐藏后从普通诗库、搜索、作者列表、收藏列表、最近、未读、计数和自动轮播中移除。恢复显示时保留原有收藏、排除和阅读记录。公版诗库升级后隐藏状态仍按稳定 ID 保留。
- **私人诗回收站**：私人诗支持单首和批量移到回收站；重启后仍可恢复。恢复时保留原始字段、未知扩展字段、稳定标识和原顺序；同 ID 冲突时取消恢复并保留回收站项。支持永久删除和清空回收站，均需明确二次确认，默认取消，Esc 安全退出。
- **原生批量操作**：诗库浏览器支持 ⌘ 多选、Shift 连选、⌘A 选择当前筛选结果、右键上下文菜单和 ⌘Z 撤销。批量菜单显示准确数量；公私混选时禁用删除并说明原因。菜单打开时按稳定身份冻结目标，后台刷新或轮播不会误操作其他诗。
- **可折叠管理分组**：侧边栏新增「管理」，下设「不再轮播」「已隐藏」「回收站」，显示实际计数，可搜索、查看和恢复。
- **桌面右键菜单**：正常诗卡右键提供收藏/取消收藏、不再轮播/恢复轮播、隐藏/恢复显示、复制全文、展开全文和打开诗库。旧摘卡只提供摘录相关操作，避免误作用于后台诗。桌面不提供删除或清空。
- **诗摘独立**：取消收藏、隐藏、删除原诗、撤销导入或清空回收站都不会级联删除私人诗摘。被隐藏、排除或来源已删除作品的关联诗摘不会通过偶遇旧摘自动出现；来源恢复后重新遵守原开关和限制。
- **稳定保存**：管理偏好保存在独立 `poem-preferences.json`；回收站保存在独立 `recycle-bin.json`。两者均使用稳定 `origin:id` key、原子写入、备份、回读验证和中断恢复。管理文件损坏或版本未知时保留原文件、提示恢复，并暂停可能泄露内容的自动展示。

### 五、保留的既有功能

- 公版诗库独立修订号与安全升级：仅当现有字节精确匹配已知官方旧库哈希时自动升级；手改、未知、损坏、符号链接、旧 Übersicht 和自定义目录均保留。
- 公版 JSON 原地写入、原子替换、删除重建和目录恢复热重载；按内容哈希而非修改时间判断。
- 7 首唐诗单字方括号清理、黄庭坚《鼓笛令》`𡱰`（U+21C70）恢复、鲁迅/戴望舒 U+FFFF 缺字修复；保留文学异文与《希望》译注。
- 离线诗库质量检查、清单校验、坏样本测试及 CI 接入。
- 300 首外国诗译文披露：286 AI 辅助、9 项目自译、5 郑振铎 1922 年译本；本版不重译外国诗。
- 私人诗摘：全文阅读与诗库阅读两个入口、原样快照、搜索、复制、回原诗、移除、撤销。
- 偶遇旧摘：默认关闭，7 天 / 20 次 / 5% / 每日一次 / 30 天冷却；仅正常混合自动轮播触发。
- 原生系统查词：两个阅读窗口均可选中并调用系统「查询 / Look Up」。本版补充全文阅读英文与诗库中文交叉验证。
- 竖排版心：题名与正文整体下移 8 pt（正文 20 pt 基准），天头略宽于地脚；窗口位置、用户 right/top、字号、字距、卡片宽度和横排样式不变。
- 批量导入与撤销、长诗滚动与全文阅读、原有轮播算法、应时选诗、全部主题/字体/中英文界面。

### 六、升级与兼容

- 应用版本：`1.7.0`（`CFBundleShortVersionString` 与 `CFBundleVersion` 一致）。
- 公版诗库修订号：`2026.12.1`，与 1.6.1 候选相同；公版 SHA-256、条目数和 ID 集合不变。
- 新文件：`poem-preferences.json`、`recycle-bin.json` 及其 `backups/` 备份；均位于现有应用数据目录。
- 旧版 `settings.json`、`favorites.json`、`reading-state.json`、`my-poems.json`、`last-import.json`、`excerpts.json`、`revisit-state.json` 保持兼容；缺少管理字段按空状态处理。
- 旧版不认识隐藏/排除/回收站状态。回退到旧版时，旧版不会遵守这些新偏好，但不会删除管理文件；再次升级后偏好恢复生效。
- 界面语言选择写入 Poement 自己的应用域 `AppleLanguages`（与 macOS「系统设置 → 应用程序」单项语言兼容）；「跟随系统」会移除该应用域键，使系统语言生效，不写入全局域或其他应用。切换后需重新启动 Poement 生效。
- 本版不自动清空回收站，不修改公版诗库内容，不重译外国诗。

### 七、已知限制与剩余风险

- `𡱰` 的影印本/权威校注本复核仍未完成；当前依据为 ctext 字条、多个独立数字转录和字形结构。
- 七首唐诗其他异文按原数据保留，未统一。
- 286 首 AI 辅助译文未经专业人工精校。
- 安装包为 ad-hoc 签名，未使用 Developer ID，未经 Apple 公证。
- 「偶遇旧摘」菜单开关已通过真实菜单显示、Return 激活和重启验证覆盖；本机未提供 Codex Computer Use（`cua_repl`），真实物理鼠标打开菜单/点击确认框仍建议人工复核一次。
- macOS 14.0–14.3 的副标题回退分支仅通过可用性检查与格式自动测试验证，未在旧系统实机运行。
- 系统查词在 CLI 测试环境偶尔需要系统词典服务回退；最终交叉测试以实际词典窗口和释义为准。

---

## English

**Poement 1.7.0 · Private Excerpts & Reunion**
**拾句与重逢**

### 1. RC2 fixes

- **Disabling Revisit Past Excerpts now persists reliably**: the disable branch no longer returns before saving. Whether or not an excerpt is on screen, the setting is written first, then the excerpt is removed and the normal card restored immediately. A failed write is surfaced and the in-memory state is rolled back, so the switch can no longer reappear enabled after a restart.
- **Concurrent public-library edits are protected**: the upgrade records whether this invocation actually committed its replacement. Before replacement, an external edit, deletion, or link change aborts without writing the old library back. After replacement, rollback happens only when the target still contains exactly the bytes this invocation wrote. Unknown content keeps the current file, journal, and backup, and is not silently overwritten on restart.
- **Privacy scan covers temporary files**: `.excerpts.json.tmp.*`, `.revisit-state.json.tmp.*`, `.my-poems.json.tmp.*`, `.public-poems.upgrade.*.tmp`, `excerpts-*.json`, `poem-preferences.json`, `recycle-bin.json`, and backup directories are covered by `.gitignore`, tracked-file scans, and APP/ZIP/PKG/DMG payload checks. Ordinary `git add` ignores them, `git add -f` is rejected, and a same-named file inside a package fails the gate.
- **Excerpts are stored and verified byte-exactly**: both reader entry points no longer trim leading/trailing indentation or newlines; only line endings are normalized. Emptiness uses a temporary value while the original selection is stored separately. After writing, the full bytes are compared, then the complete excerpt content. An injected same-ID/same-count body corruption is detected and rolled back; a rollback failure keeps the backup and reports it.
- **Source identity after permanent deletion**: permanently deleting a private poem now marks its excerpts as detached from the source and persists that state. The snapshot remains searchable and copyable, but a later work reusing the same ID cannot inherit the source relationship or revisit eligibility. Recycle-bin restore of the exact record still reconnects; public-library corrections remain key-based.
- **No display when preferences are unreadable**: a corrupt, unknown-version, or unreadable management file now blocks every automatic display entry point — first launch, last-read restore, pinned restore, hot reload, wake, normal selection, and old excerpts — and shows a neutral recovery hint instead of writing a false reading history. Stopping only the timer is no longer sufficient.
- **Legacy Übersicht recycle path unified**: recycle read, write, restore, empty, pending reconciliation, and restart now use the effective library directory consistently. A misplaced file in the app-support directory is preserved but never merged or cleared; switching libraries cannot show or clear another library's records.
- **Interface evidence recaptured**: management menu and confirmation screenshots were regenerated and verified to contain non-transparent pixels; Esc cancellation for permanent delete and empty Trash was exercised against the real confirmation panel and checked against unchanged file bytes.

### 2. Second-candidate source identity wrap-up

- **Temporary failures no longer detach permanently**: when the private library is temporarily corrupt or missing, source lookup, go-to-source, and automatic revisit display stop conservatively, but `sourceDetached` is not written. Restoring the identical file restores the association and revisit eligibility. An unreadable recycle bin is likewise treated as unknown, not as proof of deletion. The temporary failure period does not rewrite `excerpts.json`.
- **Work identity is separate from body version**: private sources now carry a stable identity (origin, ID, canonical title, author) and a full-body version fingerprint. Proofreading changes only the version; the work identity and the ability to return to the source remain, and the excerpt snapshot is preserved. A same-ID match alone is never enough.
- **Legacy migration requires evidence**: an excerpt with no identity is backfilled only when the exact full-body fingerprint matches, or the title and author match and the quoted text is still present in the current work or a recycle-bin snapshot. When the match is ambiguous, the excerpt is kept but cannot jump to a source or enter automatic revisit display; repeated migration across restarts is idempotent.
- **Real interface re-check**: management menus and the confirmation dialog are now captured from real foreground windows. The real modal `NSAlert` shows the complete warning and exactly two buttons, with no English placeholder, blank button, truncated warning, or title overlap; the earlier defects came from the non-modal/offscreen placeholder layout. Esc and Return are verified through the real confirmation path with byte-identical files.

### 3. RC4 interface polish and interface language

- **Library management context menu**: uses native section headers; single selection shows the poem title (truncated to the first 16 Swift Characters plus “…” without splitting grapheme clusters), and multi-selection shows **N Poems Selected**. Copy/Show on Desktop stay first; favorites, rotation, and visibility show one uniform action or two subset actions with remaining/configured counts and only target the corresponding subset. Monochrome template symbols are used (`doc.on.doc`, `macwindow`, `heart`, `heart.slash`, `pause.circle`, `play.circle`, `eye.slash`, `eye`, `trash`), omitted safely if unavailable. **Move to Trash…** stays in the final group; for all-public and mixed selections the item keeps the title **Move to Trash…** and is disabled, while the reason (**Public-domain poems can’t be deleted.** or **Selection includes P public-domain poems and can’t be deleted.**) is shown as the system subtitle on macOS 14.4+ and in the toolTip on all supported versions. The disabled item stays disabled after menu validation. Actions, targets, represented objects, shortcuts, and undo are unchanged.
- **Permanent-deletion confirmations**: selected deletion shows **Permanently delete N selected poems?**; emptying Trash shows **Permanently delete N poems in Trash?**. Emptying counts unique recycle-record IDs; when a real search/filter hides M records, the body adds **This includes M poems currently hidden by the filter.** Selected deletion counts only its actual targets. Buttons are **Cancel** (default, responds to Return) and **Delete Permanently**; Esc and Cancel click only cancel.
- **Rotation Strategy menu**: native sections **Category Mix**, **Selection**, and **Private Excerpts** with short names **Equal Mix**, **Recommended Mix**, **Custom Mix**, **Set Custom Mix…**, **Use Category Weights**, **Balance Authors**, **Weight by Poem Count**, **Seasonal & Time-Aware Selection**, and **Revisit Past Excerpts**. Recommended Mix and Revisit Past Excerpts use system subtitles on macOS 14.4+; macOS 14.0–14.3 receive the complete explanation in toolTips. **Weight by Poem Count** has indentation level 1, is disabled while its parent is off, and carries the full tooltip. The old gray revisit note row is removed. `CategoryWeightMode.displayName`, settings panels, and actual weights are unchanged.
- **In-app interface language**: the status-bar menu adds **Interface Language** with three single-choice items: **System Default**, **简体中文**, and **English**. New installs follow the system; upgrades keep an existing macOS per-app `AppleLanguages` override for Poement (for example Chinese on an English system). Choosing **System Default** removes the old Poement app-domain `AppleLanguages` override so the real system language applies. The preference is stored only in Poement’s own app domain and stays compatible with macOS per-app language settings; it never changes the global language or another app. The preference list is scanned in order for the first supported language, including regional variants such as `zh_CN`, `zh-Hant-TW`, and `en-GB`; unsupported leading languages are skipped, and English is the fallback. Changes take effect on the next launch, with a clear prompt and a Later option; the app never quits automatically, and poems, translations, seals, reading mode, and data are unchanged.
- **Real-window evidence**: 28 raw PNGs covering 7 states × Chinese/English × light/dark captured from real `NSMenu` popups and real `NSAlert.runModal()` windows, plus three RC3/RC4 side-by-side comparisons (mixed menu, filtered empty-Trash confirmation, strategy menu) and four extra language-submenu captures.

### 4. Poetry management

- **Favorites management**: cancel any previously favorited poem directly in Favorites, without showing it on the desktop first. Single and batch unfavorite, plus undo. Historical manual favorites, default favorites, and explicit unfavorites remain compatible; cancelling a default favorite no longer rebounds after restart or a public-library upgrade.
- **Exclude from rotation**: public and private poems can be excluded. Excluded works remain searchable, readable, favoritable, excerptable, and manually displayable, but never enter an automatic rotation pool. Restore one or many at any time.
- **Hide this poem**: public poems are hidden logically; `public-poems.json` is never modified or deleted. Hidden poems disappear from ordinary lists, search, authors, favorites, recent, unread, counts, and automatic rotation. Restoring keeps the previous favorite/exclusion/reading state. Hidden state survives public-library upgrades by stable ID.
- **Private recycle bin**: move one or many private poems to Trash; restore after restart. Restore preserves all original fields, unknown extension fields, stable identity, and original order. A same-ID conflict cancels the restore and keeps the Trash item. Permanent delete and empty Trash require explicit confirmation, default to cancel, and let Esc exit safely.
- **Native batch operations**: ⌘-click, Shift-click, ⌘A for the current filtered results, context menus, and ⌘Z undo. Menus show accurate counts; mixed public/private selections disable deletion with an explanation. Targets are frozen by stable identity so background refreshes or rotation cannot affect another poem.
- **Collapsible Manage group**: the sidebar adds Manage with Excluded, Hidden, and Trash, each with real counts, search, viewing, and restore.
- **Desktop context menu**: a normal card offers favorite/unfavorite, exclude/include, hide/show, copy, open full reader, and open library. An excerpt card only offers excerpt actions, so it cannot accidentally change the background poem. No delete or empty action is available on the desktop.
- **Independent excerpts**: unfavoriting, hiding, deleting the source, undoing an import, or emptying Trash never cascades into private excerpts. Excerpts whose source is hidden, excluded, or deleted never appear through Revisit Past Excerpts; when the source returns, the original switch and limits apply again.
- **Stable storage**: management preferences live in `poem-preferences.json`; the recycle bin lives in `recycle-bin.json`. Both use stable `origin:id` keys, atomic writes, backups, read-back verification, and interrupted-operation recovery. Corrupt or unknown-version files are preserved with a warning, and automatic display is paused when exclusion state cannot be trusted.

### 5. Preserved features

- Independent public-library revision with safe upgrades: automatic only when the current bytes exactly match a known official old hash; manual edits, unknown/corrupt files, symlinks, legacy Übersicht directories, and custom directories are preserved.
- Hot reload for in-place writes, atomic replacement, delete/recreate, and directory recovery, using content hashes rather than mtimes.
- Seven Tang single-character brackets removed, `𡱰` (U+21C70) restored in Huang Tingjian's *Gudi Ling*, and missing `于` characters restored in Lu Xun and Dai Wangshu; literary variants and the translator note in *Hope* remain.
- Offline library quality checks, manifest verification, bad-sample tests, and CI integration.
- Accurate translation disclosure for 300 foreign poems: 286 AI-assisted, 9 project translations, 5 Zheng Zhenduo 1922 *Stray Birds* translations. No foreign poem was retranslated.
- Private excerpts: two reader entry points, exact snapshots, search, copy, go to source, remove, and undo.
- Revisit Past Excerpts: off by default, 7 days / 20 rotations / 5% / one per local day / 30-day cooldown; only normal mixed automatic rotation is eligible.
- Native system Look Up in both readers; this release adds the full-reader English and library-browser Chinese cross-checks.
- Vertical layout: title and body move down together by 8 pt at body size 20; the top margin is slightly wider than the bottom. Window position, user right/top, font size, tracking, card width, and horizontal layout are unchanged.
- Batch import and undo, long-poem scrolling and full reader, existing rotation algorithm, seasonal selection, all themes, fonts, and Chinese/English UI.

### 6. Upgrade and compatibility

- App version: `1.7.0` (`CFBundleShortVersionString` and `CFBundleVersion` match).
- Public-library revision: `2026.12.1`, unchanged from the 1.6.1 candidate; SHA-256, entry count, and ID set are unchanged.
- New files: `poem-preferences.json`, `recycle-bin.json`, and their `backups/` copies in the existing application data directory.
- Existing `settings.json`, `favorites.json`, `reading-state.json`, `my-poems.json`, `last-import.json`, `excerpts.json`, and `revisit-state.json` remain compatible; missing management fields decode as empty state.
- Older versions do not understand hidden/excluded/Trash state. If you roll back, the old version will not honor the new preferences, but it does not delete the management files; upgrading again restores the behavior.
- The interface language choice is stored in Poement’s own app-domain `AppleLanguages` (compatible with the per-app language in macOS System Settings). System Default removes that app-domain key so the system language applies, without writing the global domain or another app. A restart is required for a language change.
- This release never empties Trash automatically, does not change public poem content, and does not retranslate foreign poems.

### 7. Known limitations and remaining risks

- The photocopy/critical-edition check for `𡱰` is still pending; current evidence is the ctext entry, multiple independent digital transcriptions, and glyph structure.
- Other variants in seven Tang poems remain as received and were not normalized.
- The 286 AI-assisted translations have not been professionally edited.
- The installer is ad-hoc signed, not Developer ID signed, and not notarized by Apple.
- The Revisit Past Excerpts switch is covered by a real menu presentation, Return activation, and restart checks. Codex Computer Use (`cua_repl`) was not available in this environment, so a final physical-mouse click-through is still recommended during acceptance.
- The macOS 14.0–14.3 subtitle fallback is covered by availability checks and format tests, not by running on an old macOS installation.
- System Look Up occasionally needs the system dictionary service fallback in the CLI test environment; the final cross-checks are judged by the actual dictionary window and definitions.
