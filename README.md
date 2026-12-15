# Poement · 片刻 · 诗

**简体中文** · [English](README.en.md)

在桌面的一角，留一首诗的位置。

Poement 是一款安静、轻量的 **macOS 原生桌面读诗应用**（Swift / AppKit），内置 **2,448 首公版诗作与项目译文**，直接贴在桌面壁纸上随时间轮播。无账号、无遥测、无第三方运行依赖；只有你主动点击「检查更新…」时才会访问网络。

![Poement 桌面主视觉](docs/images/showcase/01-desktop-hero.png)

## 下载与安装

- **DMG（推荐）**：[下载通用版 DMG](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.dmg)，打开后把 **Poement** 拖入「应用程序」。
- **Homebrew**（Homebrew 7 首次使用第三方 tap 需先信任一次）：

  ```bash
  brew trust --cask panda-star357/tap/poement
  brew install --cask panda-star357/tap/poement
  ```

- 也可使用 [PKG](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.pkg) 或 [ZIP](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.zip)。
- 系统要求：macOS 14.0 (Sonoma) 或更高版本，支持 Apple Silicon 与 Intel。
- 首次打开与升级说明见 [安装与更新](docs/INSTALL.md)。应用为 ad-hoc 签名，安装包未经 Developer ID 签名与 Apple 公证；请核对 `SHA256SUMS.txt`。

## 界面展示

### 1. 桌面主视觉

![桌面主视觉](docs/images/showcase/01-desktop-hero.png)

### 2. 六主题

无框浮墨、轻雾磨砂、素笺宣纸、月白、青瓷、夜墨，支持随系统深浅外观切换。

![六主题](docs/images/showcase/02-six-themes.png)

### 3. 五言七言竖排

古典五、七言诗使用 Core Text 原生竖排（从右至左列序与竖排标点），版心、落款与朱印保持原布局。

![五言七言竖排](docs/images/showcase/03-vertical-layout.png)

### 4. 新版三栏诗库

按分类、作者、收藏、最近/未读、私人诗摘、管理分组浏览，支持全文搜索、批量操作、右键菜单与撤销。

![新版三栏诗库](docs/images/showcase/04-library-browser.png)

### 5. 私人诗摘

在桌面诗卡正文、全文阅读或诗库阅读中拖选文字，右键「摘录选文」即可保存原样文字快照。

![私人诗摘](docs/images/showcase/05-private-excerpts.png)

### 6. 偶遇旧摘

默认关闭；手动开启后，偶尔在桌面重现你曾摘下的句子。摘句是视觉中心，题名、作者、译者与摘录季节退为克制的出处说明。

![偶遇旧摘](docs/images/showcase/06-revisit-excerpt.png)

### 7. 外文对照

300 首外国诗支持中英逐行对照、仅中文译文与仅原文三种显示模式。

![外文对照](docs/images/showcase/07-foreign-parallel.png)

### 8. DMG 安装窗

![DMG 安装窗](docs/images/showcase/08-dmg-install.png)

## 核心功能

### 桌面诗卡原地选句、查词与摘录

- **直接拖选，无需按键或模式**：在桌面诗卡正文上用鼠标拖选即可；位置锁定或解锁时都可用。
- **解锁拖动边界**：解锁时，拖正文只选字，不会移动诗卡；拖空白/背景才移动并记忆位置。
- **右键选区菜单**：在选区上右键会保留选区，提供「摘录选文」「复制」「查询」；「查询」调用 macOS 原生词典，无网络查询或新依赖。
- **空白与无选区**：没有选区或在空白处右键，仍显示原来的桌面诗卡菜单。
- **所见即所选**：支持横排、从右至左竖排、双语对照、跨行跨列、正反向拖动、长诗滚动后选字与组合字符；只包含正文可见文字，不混入标题、印章、装饰或软折行，并保留有意义的换行。
- **偶遇旧摘**：旧摘卡只提供「复制」「查询」，不会被误当作底层诗再次摘录。
- **稳定交互**：拖选或选区菜单打开期间不会自动换诗；结束后恢复原来的暂停/轮播状态。换诗或应用失去焦点时清除旧选区，不会跨诗操作。不新增常驻按钮或设置。

### 诗库与多语种

- **2,448 首公版诗库**：古典中文诗词 1,688 首、国内近现代诗及散文诗 460 首、外国诗 300 首（33 位诗人），首次启动自动初始化到本地，断网可用。
- **外国诗译文来源透明**：300 首中 286 首为 AI 辅助新译（非名家译本、未经人工精校），9 首为项目自译（未注明工具），5 首为郑振铎 1922 年《飞鸟集》译本。
- **私人诗库**：批量导入 JSON / TXT / Markdown 或剪贴板内容，导入前去重预览，按批撤销；也可单首添加或手动编辑 `my-poems.json`。

### 东方排版与六色主题

- 六色主题：无框浮墨、轻雾磨砂、素笺宣纸、月白、青瓷、夜墨；支持随系统深浅外观切换。
- 宋词上下阕智能分片、古典五七言原生 Core Text 竖排、横排居中与极简无眉标模式；支持导入 TTF/OTF/TTC/OTC 字体（仅应用内加载）。

### 轮播与日常交互

- 跨重启的最近 300 首作品去重、最近 5 首作者去重与 100 步历史回看；作者按作品数平方根（√N）加权；支持四类均衡、推荐比例或自定义分类权重。
- 离线应时选诗（二十四节气与昼夜时段意象微调），无定位与联网依赖。
- 长诗桌面节选 + 全文阅读（支持原生系统「查询」与「摘录选文」）、直接滚动阅读、临时固定当前诗、悬停/滚动暂停轮播与悬停快捷胶囊。

### 诗库管理

- **收藏管理**：取消/恢复收藏、单首与批量操作、⌘Z 撤销；兼容历史收藏与默认收藏。
- **不再轮播 / 隐藏此诗**：公版与私人诗均可逻辑排除或隐藏，不修改 `public-poems.json` 字节；可恢复并保持稳定 ID。
- **私人诗回收站**：单首/批量移入，可恢复并保留原字段与顺序；永久删除和清空回收站均需明确二次确认（默认取消，Esc/Return 取消），按钮有明确危险操作区分。
- **原生列表交互**：多选时右侧显示居中的「已选中 N 首诗歌 / 右键可批量管理」摘要并隐藏单首按钮；切回单选恢复正文与操作，单选/空选/搜索/重载/跨分类/撤销/回收站/诗摘页面均可预测。

### 私人诗摘与偶遇旧摘

- 摘录保存原始文字快照，只规范换行符，不裁剪首尾缩进与换行；原诗校订、改题或删除后快照仍可阅读和复制。
- 「偶遇旧摘」默认关闭；手动开启后，仅在正常混合自动轮播满足条件时偶尔展示。桌面旧摘卡以摘句为视觉中心，保留原始快照、标点、换行与空白，不使用多余引号装饰，长内容可滚动。

### 安装与更新

- 原生 DMG 拖拽安装窗、PKG、ZIP 与 Homebrew Cask。
- 应用内检查更新：菜单栏印章 →「关于 Poement → 检查更新…」，仅在主动点击时读取 GitHub 最新正式版本。

## 隐私、数据与诗库说明

- **纯本地运行**：无账号、无遥测、无广告、无第三方运行依赖。唯一联网路径是手动「检查更新…」。
- **本地数据目录** `~/Library/Application Support/PianKeShi/`：包含 `public-poems.json`、`public-library-state.json`、`public-library-upgrade.json`（仅升级中断时存在）、`public-library-backups/`、`my-poems.json`、`excerpts.json`、`revisit-state.json`、`settings.json`、`favorites.json`、`reading-state.json`、`last-import.json`、`poem-preferences.json`、`recycle-bin.json`、`backups/`、`Fonts/`、`THIRD-PARTY-NOTICES.txt` 等。目录结构与文件职责详见 [开发文档](docs/DEVELOPMENT.md)。
- **公版诗库升级边界**：公版诗库带独立修订号与 SHA-256/条目数/ID 集合清单。只有当前文件字节精确匹配已知官方旧版时才自动升级；手动修改、未知版本、损坏文件、符号链接、旧 Übersicht 目录和自定义目录均被保留，不会被自动覆盖。因此，包含个人增补或校订的自定义公版诗库不会自动接收后续官方校勘，需要手动合并；当前版本不提供三方合并。
- **升级可靠性**：升级前备份当前字节，同卷暂存、原子替换、回读校验、失败回滚；事务未完成时保留升级日志与备份，下次启动或手动安装会先安全恢复；清理旧备份只在提交后进行，且不会导致已提交升级被回滚。备份时间优先排序，兼容旧哈希优先文件名。
- **私人数据保护**：私人诗库、收藏、阅读历史、设置、私人诗摘、回收站与导入记录独立于公版诗库，不参与公版升级；取消收藏、隐藏、删除原诗等不会级联删除私人诗摘。
- **译文与内容来源**：286 首 AI 辅助新译未经专业人工精校；`𡱰` 字形依据数字转录与字形结构复核，影印本/权威校注本复核尚未完成；七首唐诗其他异文按原数据保留。完整说明见 [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt) 与 [校勘记录](docs/LIBRARY-CORRECTIONS-1.6.1.md)。
- **签名与公证**：应用为 ad-hoc 签名，安装包未使用 Developer ID，未经 Apple 公证；请核对官方发布页与 `SHA256SUMS.txt`。

## 使用与开发文档

- [安装与更新（中英图文）](docs/INSTALL.md)
- [v1.7.1 发布说明](docs/RELEASE-NOTES-1.7.1.md) · [v1.7.0 发布说明](docs/RELEASE-NOTES-1.7.0.md) · [v1.6.1 历史说明](docs/RELEASE-NOTES-1.6.1.md)
- [开发、构建、测试与仓库结构](docs/DEVELOPMENT.md)
- [公版诗库校勘记录](docs/LIBRARY-CORRECTIONS-1.6.1.md) · [竖排版心记录](docs/VERTICAL-LAYOUT-1.6.1.md)
- [第三方来源与译文许可](THIRD-PARTY-NOTICES.txt) · [MIT License](LICENSE)

## 许可与版权

- 本项目应用代码与项目自制中文译文采用 [MIT License](LICENSE) 开源。
- `data/public-poems.json` 包含古典诗词、历史公版原作、项目自译与 AI 辅助新译；第三方来源、译文构成与许可范围详见 [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt)。代码的 MIT 许可不自动覆盖第三方译者的译文。
- 5 首郑振铎 1922 年《飞鸟集》译本保留原署名与来源，不属于项目 MIT 译文。
- 公版库与私人收藏严格分离：仓库不包含受现行著作权保护的当代诗正文；你自行导入或录入本机 `my-poems.json` 的私人收藏仅供个人欣赏，请勿随公开仓库分发。
