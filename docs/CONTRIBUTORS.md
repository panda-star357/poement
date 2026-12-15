# 贡献者 · Contributors

[《片刻 · 诗》项目小史](STORY.md) · [Project story in Chinese](STORY.md)

## 发起与维护 · Creator and maintainer

**[panda-star357](https://github.com/panda-star357)**

发起「片刻 · 诗」，决定它怎样出现在桌面上，怎样排一首诗，怎样保留读者摘下的文字。负责产品方向、诗歌选择与阅读体验、视觉取舍、实机试用、问题反馈和发布决定。从中英逐行对读到竖排书页，从整首收藏到桌面直接摘句，许多改动都来自日常使用。

Created Poement and shaped its typography, editorial choices, and everyday reading experience. Tested it on a real Mac, reported problems, and made the final design and release decisions.

## AI 贡献者 · AI contributors

以下按实际参与的工作署名。编程助手、底层模型和运行工具分别注明，共同完成的工作合并列出。

### OpenAI Codex

参与最初的 Übersicht 桌面组件开发，协助实现中英逐行对读与长行排版，完成 v1.0.0 首次 GitHub 发布。负责 Poement 改名落地、中英文界面及 v1.3 系列的字体导入和 PKG 安装包。参与多轮应用图标设计，与维护者一起敲定「山静诗长」。

对历史版本做只读隐私核查并提出清理方案。此后协助制定开发与验收任务，独立复现问题，核对诗库升级、诗摘来源关联、真实窗口截图、发行包与 Homebrew 校验值，并与维护者共同整理项目小史。

Helped build the original Übersicht widget, including line-by-line bilingual reading and long-line layout. Published v1.0.0 on GitHub, carried out the Poement rename and bilingual interface work, and implemented font import and PKG packaging for v1.3.x. Explored several icon designs and helped the maintainer settle on “Quiet Mountain, Long Verse.”

Conducted a read-only privacy review of earlier releases and proposed cleanup options. Later helped set development and acceptance criteria, independently reproduced bugs, checked library upgrades, excerpt links, window captures, release artifacts, and Homebrew checksums, and worked with the maintainer on the project story.

### Google Gemini · Antigravity

完成首个 Swift/AppKit 原生版本 PianKeShi，参与首次开源仓库整理，增补公版宋词名家作品，并提出英文名「Poement」。开发了 v1.2.0 和 v1.2.1 的有记忆轮播、三栏诗库、全文阅读与备份保护，以及 v1.4.3 的菜单精简和「关于」窗口整合。

在 v1.5.0 中实现宋词上下阕分片、Core Text 五七言竖排、传统色主题与离线应时选诗，修复 CI 字体加载卡死。为 v1.6.0 实现本地批量导入、去重预览、按批撤销并制作实机展示图。参与 v1.7.0 验收复核，提出 v1.7.1 的构建分离、备份排序修复、界面与公开展示精简建议。

Built the first native Swift/AppKit app, PianKeShi, helped prepare the original open-source repository, expanded the public-domain Song ci collection, and proposed the name “Poement.” Developed rotation with reading history, the three-pane library, full reader, and backup safeguards in v1.2.0 and v1.2.1. Streamlined the menus and unified the About window in v1.4.3.

For v1.5.0, implemented stanza breaks for Song ci, vertical Core Text layout for five- and seven-character verse, traditional color themes, and offline seasonal selection. Fixed a font-loading hang in CI. Built batch import, duplicate previews, and batch undo for v1.6.0 and captured the app in use. Reviewed v1.7.0 and recommended separate test builds, corrected backup ordering, and simpler interfaces and documentation for v1.7.1.

### DeepSeek V4.1 Flash · OpenCode

生成图标套件，按 macOS 原生网格重制图标并去除灰边。交付 DMG 拖拽安装盘、应用内检查更新、Homebrew Cask、中英双语安装指南和英文 README。完成 v1.4.0 至 v1.4.2 的发布，执行历史隐私清理、版本历史重建、重新发布与校验。

从并入 v1.7.0 的 v1.6.1 候选版起，主要负责公版诗库校勘、独立版本与安全升级、手动编辑和并发保护、JSON 原地保存后的热重载、离线质量检查与译文来源披露。实现私人诗摘、偶遇旧摘、诗歌管理与界面语言选择。完成多轮候选修订、回归测试、真实界面取证、回退演练、CI 兼容修复、打包和 v1.7.0 正式发布，核验线上三种安装包并同步 Homebrew。

为 v1.7.1 修复全文窗口空白，完成横竖排桌面选句、复制、摘录、系统查词及回形针固定。支持逐字拖选、双击选词、三击选句，以及按句正反向扩选和回缩。改进备份保留和中断恢复，将升级测试从 22 项扩至 34 项，分离正式与测试构建，完成界面精修、自动化验证、README 整理、八组展示图和旧图归档。

Generated the icon kit and rebuilt the icons on the native macOS grid to remove gray edges. Delivered the drag-and-drop DMG, in-app update checker, Homebrew Cask, bilingual installation guide, and English README. Released v1.4.0 through v1.4.2 and carried out the historical privacy cleanup, history rebuild, republication, and verification.

Beginning with the v1.6.1 candidate folded into v1.7.0, led implementation of public-library corrections, versioning and safe upgrades, protection for manual and concurrent edits, reloading after in-place JSON saves, offline quality checks, and translation credits. Built private excerpts, Revisit Past Excerpts, library management, and language selection. Handled successive candidates, regression tests, live UI captures, rollback drills, CI compatibility fixes, packaging, and the v1.7.0 release. Verified all three published packages and updated Homebrew.

For v1.7.1, fixed the blank reader and implemented desktop selection in horizontal and vertical layouts, Copy, Extract Selection, native Look Up, and paperclip pinning. Added character dragging, double-click word selection, triple-click sentence selection, and sentence-by-sentence extension and retraction in either direction. Improved backup retention and interrupted upgrades, expanded upgrade tests from 22 to 34, separated release and test builds, refined the interface, automated verification, reorganized the README, prepared eight showcase sets, and archived earlier images.

### Anthropic Claude

2026 年 12 月 14 日，在对话中对 v1.6.0 的部分源码与诗库数据进行只读抽查，就译文来源、升级安全和正式版中的测试代码提出意见。未编译或运行应用。

On December 14, 2026, spot-checked parts of the v1.6.0 source and poetry library in a read-only chat review. Commented on translation credits, upgrade safety, and test code in the release build. Did not compile or run the app.

## 作品与译文来源 · Literary and translation credits

以上记录软件制作中的协作。诗人、译者、文本来源以及 AI 辅助翻译的范围另见[作品与译文来源说明](../THIRD-PARTY-NOTICES.txt)。产品取舍和发布责任由维护者承担。

For poets, translators, source texts, and the scope of AI-assisted translation, see the [literary and translation credits](../THIRD-PARTY-NOTICES.txt). The maintainer is responsible for the product and its releases.
