# Poement 1.6.1 发布说明 / Release Notes（历史说明，并入 v1.7.0，未单独发布）

## 中文

**Poement 1.6.1 · 诗库校订与稳定性更新**
**Library Corrections & Reliability Improvements**

- **公版诗库独立修订**：公版诗库现在使用独立修订号 `2026.12.1`，与应用版本解耦。随包清单记录 SHA-256、条目数、ID 集合哈希和已知官方旧库哈希。
- **安全升级**：仅当现有 `public-poems.json` 的字节与已知官方旧版完全一致时自动升级。手动修改、未知版本、损坏文件、符号链接、旧 Übersicht 目录和自定义目录都不会被静默覆盖。
- **可恢复升级**：升级前独立备份，同卷暂存，原子替换，回读校验；失败自动回滚；中断后下次启动完成或恢复。私人诗库、收藏、阅读历史、设置和导入撤销记录不参与升级。
- **热重载修复**：同时监听两个 JSON 文件的原地写入、原子替换、删除重建和目录恢复；按内容哈希判断变化；无效 JSON 保留上次有效内容。
- **校勘**：修复黄庭坚《鼓笛令》的 U+FFFD 乱码（`𡱰`，U+21C70），修复鲁迅《影的告别》、戴望舒《林下的小语》《对于天的怀乡病》的 U+FFFF 缺字；移除 7 首唐诗中仅用于校勘的单字方括号，保留文学异文。
- **离线质量检查**：新增诗库质量、清单一致性和故障样本检查，接入 CI。
- **译文披露**：300 首外国诗中，286 首为 AI 辅助新译，9 首为项目自译（未注明工具），5 首为郑振铎 1922 年《飞鸟集》译本。本版不重译外国诗，不引入网络现代译本。
- **私人诗摘**：在全文阅读或诗库阅读中选中诗句，右键「摘录选文」保存原样快照；「私人诗摘」支持搜索、复制、回到原诗、移除与撤销移除。原诗校订或删除后，快照仍可阅读和复制。
- **偶遇旧摘（默认关闭）**：开启后仅在正常混合自动轮播中，满足 7 天 / 20 次 / 5% / 每日一次 / 同一摘录 30 天冷却时展示；启动、唤醒、手动切换、搜索、回看和诗库重载不触发。
- **竖排版心优化**：题名与正文在正文 20 pt 时下移 8 pt，天头略宽于地脚；窗口位置、用户 right/top、字号、字距、卡片宽度和横排样式未改动。
- **系统查词实测**：两个阅读窗口的正文可选中，右键系统「查询」可打开系统词典并显示释义；同一菜单提供「摘录选文」，不加入自建词典或联网查询。

**升级提示**：升级前请退出旧版。应用只自动升级能够确认未被修改的官方旧库；如果你手动改过公版诗库，应用会保留你的版本，并在「诗库管理 → 公版诗库」显示状态。需要恢复官方版本时，可显式选择替换，应用会先备份。**偶遇旧摘默认关闭**；私人诗摘保存在独立的 `excerpts.json`，不随公版诗库升级迁移、改写或覆盖。

**已知限制**：`𡱰` 的影印本/权威校注本复核仍未完成；七首唐诗的其他异文（妆/装、壻/婿、树/戍、上/下、窗/牕、之/夫、令/今、征/徴、邻/隣）按原数据保留。安装包未使用 Developer ID 签名，未经 Apple 公证；请核对 `SHA256SUMS.txt`。

**界面与验证截图**：[私人诗摘](images/archive/private-excerpts.png) · [偶遇旧摘](images/archive/desktop-excerpt.png) · [竖排修改前后](images/archive/vertical-before-after.png) · [全文阅读查词](images/archive/lookup-full-reader-chinese.png) · [诗库阅读查词](images/archive/lookup-library-browser-english.png)

详细校勘记录：[docs/LIBRARY-CORRECTIONS-1.6.1.md](LIBRARY-CORRECTIONS-1.6.1.md)

---

## English

**Poement 1.6.1 · Library Corrections & Reliability Improvements**

- **Independent public-library revision**: The public library now uses its own revision, `2026.12.1`, decoupled from the app version. The bundled manifest records SHA-256, entry count, ID-set hash, and known official old-library hashes.
- **Safe upgrades**: Automatic upgrade happens only when the current `public-poems.json` bytes exactly match a known official older revision. Manual edits, unknown revisions, corrupt files, symlinks, legacy Übersicht directories, and custom directories are never silently overwritten.
- **Recoverable upgrades**: Verified backup first, same-volume staging, atomic replacement, and read-back validation. Failures roll back automatically; interrupted upgrades are completed or recovered on the next launch. Your private library, favorites, reading history, settings, and import-undo record are untouched.
- **Hot-reload fix**: Both JSON files are watched for in-place writes, atomic replacements, delete/recreate, and directory recovery. Changes are detected by content hash; invalid JSON keeps the last valid content.
- **Corrections**: Fixed the U+FFFD corruption in Huang Tingjian's *Gudi Ling* (`𡱰`, U+21C70), restored missing `于` characters in Lu Xun's *The Shadow's Farewell* and Dai Wangshu's *A Little Talk in the Woods* and *Homesickness for the Sky*, and removed editorial single-character brackets from seven Tang poems while retaining literary variants.
- **Offline quality gate**: Added library quality, manifest integrity, and bad-sample checks to CI.
- **Translation disclosure**: Of the 300 foreign poems, 286 are AI-assisted new translations, 9 are project self-translations (tool not specified), and 5 are Zheng Zhenduo's 1922 *Stray Birds* translations. No foreign poem was retranslated in this release, and no modern web translation was introduced.
- **Private excerpts**: Select poem text in the full reader or library reader, then right-click **Extract Selection** to keep an original-text snapshot. **Private Excerpts** supports search, copy, go-to-source, remove, and undo-remove. Snapshots remain readable and copyable after the source poem is revised or deleted.
- **Revisit Past Excerpts (off by default)**: When enabled, only normal mixed automatic rotation is eligible, with 7-day / 20-change / 5% / one-per-day / 30-day-per-excerpt limits. Launch, wake, manual changes, search, history, and library reloads never trigger it.
- **Vertical layout refinement**: Title and body move down by 8 pt at body size 20; the top margin is slightly wider than the bottom. Window position, user right/top, font size, tracking, card width, and horizontal layout are unchanged.
- **System Look Up verified**: Both reader text views are selectable; the native **Look Up** context-menu item opens the system dictionary with definitions. The same menu adds **Extract Selection**, with no custom dictionary or network lookup.

**Upgrade note**: Quit the old version before upgrading. The app auto-upgrades only an official older library that it can verify as unmodified. If you edited the public library, your version is kept and its status is shown under **Library Management → Public library**. An explicit replacement is available and always creates a backup first. **Revisit Past Excerpts is off by default**; private excerpts live in a separate `excerpts.json` and are never migrated, rewritten, or overwritten by public-library upgrades.

**Known limitations**: A photocopy/critical-edition check for `𡱰` is still pending. Other variants in the seven Tang poems (妆/装, 壻/婿, 树/戍, 上/下, 窗/牕, 之/夫, 令/今, 征/徴, 邻/隣) are retained as found. The installer is not Developer ID signed or Apple-notarized; verify `SHA256SUMS.txt`.

**Screenshots**: [Private Excerpts](images/archive/private-excerpts.png) · [Revisit Past Excerpts](images/archive/desktop-excerpt.png) · [Vertical before/after](images/archive/vertical-before-after.png) · [Full-reader Look Up](images/archive/lookup-full-reader-chinese.png) · [Library-browser Look Up](images/archive/lookup-library-browser-english.png)

Full correction record: [docs/LIBRARY-CORRECTIONS-1.6.1.md](LIBRARY-CORRECTIONS-1.6.1.md)
