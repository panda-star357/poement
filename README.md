# Poement · 片刻 · 诗

**简体中文** · [English](README.en.md)

一款安静、轻量的 **macOS 原生桌面读诗应用**（Swift / AppKit）。

除用户主动点击「检查更新…」外，**无联网请求、无账号登录、无遥测、无第三方运行依赖**。内置 **2,448 首公版诗作与项目译文**，直接贴在桌面壁纸上随时间轮播，陪你在工作间隙读一首诗。

**下载与安装：** [下载 DMG（通用版）](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.dmg) · [Homebrew 安装](#方式二homebrew) · [中英图文安装说明](docs/INSTALL.md) · [查看 v1.7.0 更新](#v170-更新内容)

![Poement 桌面诗卡展示（传统竖排 · 青瓷、宋词分片 · 夜墨深色、双语对照 · 素笺宣纸）](docs/images/desktop-showcase.png)

> **界面语言**：状态栏菜单 →「界面语言」提供「跟随系统」「简体中文」「English」三项单选：新安装默认跟随系统，升级保留此前在 macOS「系统设置 → 语言与地区 → 应用程序」中为 Poement 单独设定的语言。选择「跟随系统」会清除旧的 Poement 应用域语言覆盖并真正恢复系统语言；偏好只写入 Poement 自己的应用域，不改系统全局或其他应用。切换在下次启动生效并提示可稍后重启，不影响诗歌原文、译文、印章、阅读模式与数据。[界面语言菜单](docs/images/interface-language-menu.png)
> 原名 PianKeShi，升级继续沿用原数据目录与应用标识。升级前请先退出旧版；如旧版开启了开机自启，请先关闭后在新版重新开启。

---

## v1.7.0 更新内容

**拾句与重逢 · Excerpts & Rediscovery**

- **收藏管理**：在诗库浏览器「我的收藏」中可直接取消以前收藏的诗，无需先显示到桌面；支持单首、批量取消收藏、⌘Z 撤销与重启保持。历史手动收藏、默认收藏和显式取消记录均兼容，取消默认收藏后不会反弹。
- **不再轮播**：公版与私人诗均可排除。被排除作品仍可搜索、阅读、收藏、摘录和手动指定展示，但不会进入任何自动轮播候选池；支持恢复轮播和批量恢复。
- **隐藏此诗**：公版诗只做逻辑隐藏，绝不改写 `public-poems.json`。隐藏后从普通诗库、搜索、作者列表、收藏列表、最近、未读、计数和自动轮播中移除；恢复显示时保留原收藏与排除状态，公版升级后仍保持隐藏。
- **私人诗回收站**：私人诗支持单首/批量移到回收站，重启后可恢复；恢复保留原始字段、未知扩展字段、稳定 ID 和原顺序，同 ID 冲突时取消并保留回收站项。永久删除和清空回收站均需二次确认，默认取消，Esc 安全退出。
- **原生批量操作**：支持 ⌘ 多选、Shift 连选、⌘A 选择当前筛选结果、右键菜单和 ⌘Z 撤销。批量菜单显示准确数量；公私混选时禁用删除并说明原因；菜单打开后按稳定身份冻结目标，后台刷新或轮播不会误操作其他诗。
- **可折叠管理分组**：诗库侧边栏新增「管理」→「不再轮播 / 已隐藏 / 回收站」，显示实际计数，可搜索、查看和恢复。
- **桌面右键菜单**：正常诗卡提供收藏、不再轮播、隐藏、复制、展开全文和打开诗库；旧摘卡只提供摘录相关操作。桌面不提供删除或清空。
- **RC2 修复**：关闭「偶遇旧摘」现在会可靠写入磁盘并在重启后保持关闭；公版升级遇到外部编辑器并发保存时不再回滚覆盖用户内容；隐私扫描补齐 `.excerpts.json.tmp.*`、`.revisit-state.json.tmp.*` 等临时文件和 `excerpts-*.json` 备份；私人诗摘不再裁掉首尾缩进/换行，写入后按完整字节与内容校验。
- **界面与菜单收尾（RC4）**：诗库管理右键菜单改用原生分区标题与单色系统图标，单选显示诗题（超过 16 个字符省略），多选显示「已选 N 首」；收藏、轮播、显示三类按实际状态显示单一动作或分别处理子集的混合动作；「移到回收站…」固定在末组，公版或混选时禁用并说明原因。永久删除确认框区分所选与清空、普通与过滤后隐藏记录，统一为「取消」默认和「永久删除」破坏性按钮。轮播策略菜单分为「分类比例 / 抽选方式 / 私人诗摘」三区，使用更短的菜单名称、副标题与提示。界面文案已在中文/英文与浅色/深色下用真实窗口截图核验。
- **应用内界面语言**：状态栏菜单新增「界面语言」子菜单，三项单选勾选：跟随系统、简体中文、English。新用户默认跟随系统；升级保留既有 macOS 为 Poement 单独设定的语言；选择跟随系统会移除旧的 Poement 应用域 `AppleLanguages` 覆盖，真正恢复系统语言。偏好仅保存在 Poement 自己的应用域（与 macOS 应用语言设置兼容），不改系统全局或其他应用；切换后提示重新启动以应用，允许稍后手动重启，不自动退出；诗歌、译文、印章、阅读模式与数据不变。
- **诗摘独立**：取消收藏、隐藏、删除原诗、撤销导入或清空回收站都不会级联删除私人诗摘；来源被隐藏、排除或删除时，关联旧摘不会通过「偶遇旧摘」自动出现。
- **系统查词交叉验证**：全文阅读中文/英文、诗库阅读中文/英文四个组合均实测原生「查询」、词典窗口和释义，最终运行 `serviceFallback=false`。截图：[全文中文](docs/images/lookup-full-reader-chinese.png) · [全文英文](docs/images/lookup-full-reader-english.png) · [诗库中文](docs/images/lookup-library-browser-chinese.png) · [诗库英文](docs/images/lookup-library-browser-english.png)。
- **保留既有能力**：公版安全升级、JSON 热重载、校勘、离线质量检查、译文披露、私人诗摘、偶遇旧摘、系统查词、竖排版心、批量导入与撤销、长诗阅读、轮播和全部主题均保留。公版诗库修订号仍为 `2026.12.1`，2,448 个公版 ID 不变。

管理界面截图：[收藏多选](docs/images/management-multi-select-browser.png) · [多选右键菜单](docs/images/management-multi-select-menu.png) · [不再轮播](docs/images/management-excluded.png) · [已隐藏](docs/images/management-hidden.png) · [回收站](docs/images/management-trash.png) · [永久删除确认](docs/images/management-confirm-empty-trash.png)

完整发布说明：[docs/RELEASE-NOTES-1.7.0.md](docs/RELEASE-NOTES-1.7.0.md)

---

## v1.6.1 更新内容

- **公版诗库独立版本与安全升级**：公版诗库现在有独立修订号 `2026.12.1` 和随包清单（SHA-256、条目数、ID 集合哈希、已知官方旧库哈希）。仅当现有文件字节与已知官方旧版完全一致时才自动升级；手动修改、未知版本、损坏文件、符号链接、旧 Übersicht 目录和自定义目录都不会被静默覆盖。
- **升级全程可恢复**：升级前创建独立备份，同卷暂存、原子替换、回读校验；失败自动回滚；中断后下次启动完成或恢复。私人诗库、收藏、阅读历史、设置和导入撤销记录不参与升级。
- **手改 JSON 热重载修复**：同时监听 `public-poems.json` 与 `my-poems.json` 的原地写入、原子替换、删除重建和目录恢复；按内容哈希而非修改时间判断变化；无效 JSON 保留上次有效内容，下一次有效保存自动恢复。
- **诗库校勘**：修复黄庭坚《鼓笛令》的 U+FFFD 乱码（恢复 `𡱰`，U+21C70），修复鲁迅《影的告别》、戴望舒《林下的小语》《对于天的怀乡病》的 U+FFFF 缺字；移除 7 首唐诗中仅用于校勘的单字方括号，保留文学异文。详见 [校勘记录](docs/LIBRARY-CORRECTIONS-1.6.1.md)。
- **离线诗库质量检查**：新增 `scripts/check-library.py`，阻断非法 JSON、空必填字段、重复 ID、U+FFFD/U+FFFF、单字方括号、逐行对照不一致和清单哈希/条数/ID 集合不一致；异文、全大写标题与方括号译注只报告，不自动改写。
- **译文来源披露修正**：300 首外国诗中，286 首为 AI 辅助新译，9 首为项目自译（元数据未注明工具），5 首为郑振铎 1922 年《飞鸟集》译本；不再把全部外国诗统称为 AI 新译，也不把 9 首自译称为人工精校。本版不重译外国诗。
- **私人诗摘**：在全文阅读或诗库阅读中选中诗句，右键「摘录选文」即可保存原样快照。诗库浏览器在「我的收藏」旁新增「私人诗摘」，支持搜索、复制原选文、回到原诗、移除与撤销移除。摘录保存在独立的 `excerpts.json`，原诗校订、改题、重译或删除后仍可阅读和复制。[界面截图](docs/images/private-excerpts.png)
- **偶遇旧摘（默认关闭）**：在「轮播与范围 → 轮播策略」中可开启。开启后，仅在正常混合自动轮播中、摘录满 7 天且已完成至少 20 次正常自动换诗后，每次自然切换有 5% 概率展示一次；每个本地自然日最多一次，同一摘录 30 天内不重复。启动、唤醒补偿、手动上下一首、回看、搜索选诗和诗库重载都不会触发。[展示截图](docs/images/desktop-excerpt.png)
- **竖排版心优化**：题名与正文整体下移 8 pt（正文 20 pt 时），从原有下方余量重新分配，天头略宽于地脚；落款、朱印、收藏心标保持左下角锚点，窗口位置、用户 right/top、字号、字距、卡片宽度和横排样式均未改动。见 [竖排对照记录](docs/VERTICAL-LAYOUT-1.6.1.md) 与 [修改前后对照图](docs/images/vertical-before-after.png)。
- **系统查词实测**：两个阅读窗口的正文均可选中；右键菜单保留系统「查询」并实测可打开系统词典、显示释义。另在右键菜单加入「摘录选文」，不提供自建词典或联网查询。实测截图：[全文阅读](docs/images/lookup-full-reader-chinese.png) · [诗库阅读](docs/images/lookup-library-browser-english.png)。

完整发布说明：[docs/RELEASE-NOTES-1.6.1.md](docs/RELEASE-NOTES-1.6.1.md)

---

## v1.6.0 更新内容

- **本地批量导入诗歌**：在菜单栏「诗库管理」新增 **从文件导入诗歌…** 与 **从剪贴板导入诗歌…**，支持多选 `.json`、`.txt`、`.md` 文件或直接粘贴纯文本 / JSON。
- **导入前预览与智能去重**：写入前展示完整列表与正文预览，自动比对公版与私人全库，区分**新增**、**已在库**（含繁简折叠、去标点与摘句包含匹配）、**疑似重复**（同作者 2-gram 异文提示）、**批内重复**与**无法导入**，并支持为缺少作者的条目批量补全默认作者。
- **一键按批撤销导入**：每次批量导入自动记录批次 ID，菜单栏提供 **撤销上次导入（N 首）…**，仅精确移除该批导入的作品，不影响导入后另行手添的诗歌（跨重启依然有效，写前自动备份与回滚保护）。
- **文档焕新与实机展示图**：优化中英文 README 结构，补充桌面诗卡、三栏诗库浏览器与批量导入预览窗口实机截图。

---

## 界面一览

### 三栏诗库浏览器（`⌘O`）

支持按诗名、作者、正文、译文、年代、标签实时全文检索，也可按分类、作者、收藏、最近/未读与宋词六大家浏览，一键在桌面展示或单作者轮播。

![Poement 三栏诗库浏览器](docs/images/library-browser.png)

### 本地批量导入与去重预览

所有导入内容只写入本地私人诗库（`my-poems.json`），写入前自动校验并生成备份。

![Poement 批量导入预览窗口](docs/images/import-preview.png)

---

## 特性亮点

### 诗库与多语种支持
- **内置 2,448 首公版诗库**（含项目译文；首次启动自动初始化到本地目录，断网可用）：
  - **古典中文诗词（1,688 首）**：唐诗三百首、宋词三百首，以及秦观、苏轼、贺铸、周邦彦、姜夔、黄庭坚宋词六大家专选。
  - **国内近现代诗及散文诗（460 首）**：徐志摩、胡适、戴望舒、朱自清、鲁迅、闻一多、朱湘、刘半农、林徽因等公版原作。
  - **外国诗（300 首）**：覆盖 33 位诗人（狄金森、叶芝、弗罗斯特、惠特曼、布莱克、济慈、雪莱、华兹华斯、泰戈尔等），支持**中英逐行对照**、仅中文译文与仅原文三种显示模式。

### 东方排版与六色主题
- **传统六色桌面外观**：**无框浮墨、轻雾磨砂、素笺宣纸、月白、青瓷、夜墨**，支持随 macOS 深浅外观在轻雾磨砂与夜墨间自动切换。
- **诗词专属排版**：**宋词上下阕智能分片**（非侵入式显示分片，不改动原始诗库）、**古典五七言原生 Core Text 竖排**、横排居中与**极简无眉标模式**（作者落款置于底部或末列并配朱印）。
- **自定义字体导入**：在「外观与排版 → 字体风格 → 导入字体…」导入 TTF / OTF / TTC / OTC，仅在应用内加载，不污染系统字体册。

### 轮播引擎与日常交互
- **有记忆与应时的轮播引擎**：跨重启持久化最近 300 首作品去重与最近 5 首作者去重；作者按作品数平方根（√N）加权；支持四类均衡、推荐比例（现当代 40 · 古典 30 · 近代 15 · 外国 15）或自定义分类权重，并提供 100 步历史回看。内置**离线应时选诗**，结合二十四节气与昼夜七个时段意象微调权重，无定位与联网依赖。
- **不被打断的阅读体验**：鼠标悬停或滚动正文时自动暂停轮播，悬停浮现快捷胶囊（上一首 / 下一首 / 收藏 / 复制全文）；支持长诗桌面节选 + 独立全文阅读窗、直接滚动阅读以及临时固定当前诗（15/30/60 分钟、今天不再切换、直到手动解除）。
- **轻量原生体验**：纯 Swift / AppKit 编译，无 Electron / Node.js / Übersicht 依赖；解锁后可自由拖动桌面位置并自动记忆坐标。

### 安装与更新
- **原生安装包**：宣纸水墨风格 DMG 拖拽安装窗口、双击 PKG、通用 ZIP 与 Homebrew Cask 一键安装。
- **应用内检查更新**：菜单栏印章 →「关于 Poement → 检查更新…」，仅在主动点击时读取 GitHub 最新正式版本。

---

## 系统要求

- **macOS 14.0 (Sonoma)** 或更高版本
- Apple Silicon（arm64）与 Intel（x86_64）均支持
- 从源码编译需要 Xcode Command Line Tools（`xcode-select --install`）

---

## 安装

### 方式一：DMG 拖拽安装（推荐）

1. [下载通用 DMG](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.dmg)。
2. 双击打开磁盘映像，把 **Poement** 拖到右侧的 **Applications（应用程序）** 文件夹。
3. 弹出磁盘映像，从「启动台」或「应用程序」打开 Poement。

![Poement DMG 安装窗口](docs/images/dmg-window.png)

完整的简体中文 / English 图文说明（含首次打开、PKG、ZIP、卸载与更新）见 **[docs/INSTALL.md](docs/INSTALL.md)**。

### 方式二：Homebrew

Homebrew 7 首次使用第三方 tap 需要先信任一次：

```bash
brew trust --cask panda-star357/tap/poement
brew install --cask panda-star357/tap/poement
```

```bash
brew upgrade --cask poement     # 更新
brew uninstall --cask poement   # 卸载
```

Homebrew 安装的同样是未公证版本。若首次打开被系统拦截，请按 [首次打开说明](docs/INSTALL.md#首次打开未公证说明) 处理。

### 方式三：PKG 或 ZIP

- **PKG**：[下载 `Poement-macos-universal.pkg`](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.pkg)，双击后按安装器提示操作。
- **ZIP**：[下载 `Poement-macos-universal.zip`](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.zip)，解压后把 `Poement.app` 拖入「应用程序」。

应用使用本地临时签名，安装包没有 Developer ID 签名，未经 Apple 公证。若系统无法验证开发者，请核对下载来源与同版 `SHA256SUMS.txt`，确认信任后参阅 [Apple 的打开说明](https://support.apple.com/zh-cn/102445)。

### 方式四：从源码一键编译

```bash
git clone https://github.com/panda-star357/poement.git
cd poement

# 编译当前架构版本（输出到 build/Poement.app）
./build.sh

# 直接运行
open build/Poement.app
```

其他构建选项：

```bash
./build.sh --install                 # 编译并安装到 /Applications/Poement.app
./build.sh --universal               # 构建 arm64 + x86_64 通用二进制
./build.sh --universal --dmg         # 生成带拖拽安装界面的 DMG
./build.sh --universal --pkg         # 生成双击安装包
./build.sh --universal --zip         # 构建通用二进制并打包 ZIP
```

---

## 检查更新

点击菜单栏的红色印章，选择「关于 Poement → 检查更新…」。Poement 会向 GitHub 读取最新正式版本，并显示：

- 有新版本：直接下载 DMG，或打开发布页查看更新内容。
- 已是最新：显示当前版本号。
- 网络失败：显示错误信息，不影响本地读诗。

该操作是唯一会访问网络的路径；Poement 不会在后台自动检查，也不会上传诗库、收藏或使用数据。

---

## 本地数据与私人诗库

首次启动 `Poement.app` 时，应用会自动将内置公版诗库复制到你的用户目录：

```text
~/Library/Application Support/PianKeShi/
├── public-poems.json            # 2,448 首公版诗库（修订 2026.12.1）
├── public-library-state.json    # 公版诗库已安装版本、SHA-256 与升级状态
├── public-library-upgrade.json  # 仅升级中断时存在的恢复日志
├── public-library-backups/      # 公版诗库升级前备份（独立于私人备份）
├── my-poems.json                # 你的私人诗库（初始为空 []）
├── excerpts.json                # 私人诗摘（原样文字快照、出处与时间）
├── revisit-state.json           # 偶遇旧摘的日限、冷却与计数（不含摘录正文）
├── settings.json                # 外观、字体、轮播与位置设置
├── favorites.json               # 收藏记录
├── reading-state.json           # 阅读历史、300 首去重记忆与固定状态
├── last-import.json             # 最近一次批量导入记录（用于按批撤销）
├── backups/                     # 私人诗库/诗摘自动备份与恢复前快照
├── Fonts/                       # 应用内导入的自定义字体副本
└── THIRD-PARTY-NOTICES.txt      # 公版诗库来源、译文构成与许可说明
```

公版诗库只会在「当前字节与已知官方旧版完全一致」时自动升级。若你手动改过 `public-poems.json`，应用会保留你的版本并在菜单栏「诗库管理 → 公版诗库」显示状态；需要恢复官方版本时，可显式选择替换，应用会先备份。

### 添加或导入私人诗歌

1. **批量导入（推荐）**：点击菜单栏印章 → **诗库管理 → 从文件导入诗歌…**（支持多选 JSON / TXT / Markdown）或 **从剪贴板导入诗歌…**。导入前会先预览去重结果，只写入 `my-poems.json` 并自动备份，误导可通过 **撤销上次导入…** 一键移除。
2. **单首录入**：点击菜单栏印章 → **诗库管理 → 添加私人诗…**，填写诗名、作者、年代与正文保存即可立即展示。
3. **手动编辑 JSON**：在菜单栏点击 **诗库管理 → 打开诗库文件夹**，编辑 `my-poems.json`（参考 [`data/my-poems.example.json`](data/my-poems.example.json)）。保存后应用会自动监听原地写入、原子替换、删除重建与目录恢复并热重载；`public-poems.json` 的手动修改也会立即反映，但不会触发自动覆盖。

> 英文诗及外国诗支持可选的 `translation` 与 `parallelLines` 字段，详见 [`data/public-poems.json`](data/public-poems.json) 中的条目格式。

---

## 内置自测

项目二进制自带非侵入测试模式，配合 `--library-dir` 可在不触碰本机用户数据的情况下运行验证：

```bash
# 校验诗库 schema、逐行对照一致性、批量导入与撤销、竖排矩阵及均衡抽选分布
./build/Poement.app/Contents/MacOS/Poement --self-test --library-dir ./data

# 在图形会话中实测主题渲染像素、诗库浏览跳转与内存占用（RSS）
./build/Poement.app/Contents/MacOS/Poement --smoke-test --library-dir ./data

# 只读检查 GitHub 最新版本：0 = 已是最新，2 = 有新版本，1 = 检查失败
./build/Poement.app/Contents/MacOS/Poement --check-update
```

v1.7.0 新增与保留的专项检查（全部使用临时目录或只读数据）：

```bash
# 诗库质量、译文来源统计与清单一致性
python3 scripts/check-library.py \
  --expect-total 2448 \
  --expect-foreign 300 \
  --expect-credit "本组件新译（AI 辅助，非既有名家译本）=286" \
  --expect-credit "本组件自译（非出版译文）=6" \
  --expect-credit "本组件自译=3" \
  --expect-credit "郑振铎（1922年译本）=5"

python3 scripts/verify-library-manifest.py

# 用故意做坏的样本证明质量检查会失败
./scripts/test-library-check.sh

# 真实 v1.6.0 旧库升级矩阵：新装、同版本、手改、损坏、旧 Übersicht、
# 指定目录、较新/未知库、备份失败、写入失败、回读失败、中断恢复、符号链接
./scripts/test-library-upgrade.sh

# 原地写入、连续原子替换、删除重建、同长度同 mtime、无效后修复、快速保存
./scripts/test-library-watch.sh

# 真实默认启动路径（不使用 --library-dir，注入临时 app-support 根目录）
./scripts/test-default-startup.sh

# 私人诗摘：原文/译文/对照、罕见字、跨行、重复、改文/删诗、移除撤销、损坏与回访边界
./scripts/test-excerpt.sh

# RC2 回归：设置持久化、并发升级保护、隐私扫描临时文件、诗摘原样保存
./scripts/test-rc2.sh

# 诗歌管理：收藏、批量取消、排除、隐藏、回收站、冲突、重启、多选、菜单与撤销
./scripts/test-management.sh

# 隐私扫描坏样本与包内同名文件
./scripts/test-privacy-scan.sh

# 真实系统「查询」菜单与词典面板（需要本地 GUI 与系统词典；输出截图）
./scripts/test-lookup.sh
```

---

## 仓库目录结构

```text
.
├── Sources/                     # Swift / AppKit 源码（26 个文件，零第三方依赖）
│   ├── main.swift               # 入口与 --self-test / --smoke-test / --benchmark / --check-update
│   ├── AppDelegate.swift        # 菜单栏控制、导入协调、公版诗库状态、诗摘、开机自启与更新
│   ├── PublicLibraryManager.swift # 公版诗库清单、版本识别、安全升级、备份、回滚与中断恢复
│   ├── PoemExcerpts.swift       # 私人诗摘模型、原样快照、 excerpts.json 安全写入与右键菜单
│   ├── PoemManagement.swift     # 管理偏好、回收站、两阶段提交与恢复
│   ├── ManagementSelfTests.swift # --management-test 管理、回收站与批量 UI 测试
│   ├── RC2SelfTests.swift       # --rc2-settings-test 等 RC2 设置持久化测试
│   ├── LibrarySelfTests.swift   # --library-upgrade-test / --library-watch-test 隔离测试
│   ├── ExcerptSelfTests.swift   # --excerpt-test 诗摘、快照、回访边界与浏览器测试
│   ├── LookupSelfTest.swift     # --lookup-test 真实系统「查询」菜单与词典面板验证
│   ├── DesktopPoemWindow.swift  # 桌面层级透明/磨砂/宣纸/传统色窗口与悬停胶囊
│   ├── OutlinedTextView.swift   # 双层描边文字视图、印章徽标与横排排版构建
│   ├── VerticalPoemView.swift   # Core Text 古诗原生竖排渲染与极简落款
│   ├── CiStanzaSplitter.swift   # 宋词上下阕三级智能分片（不改写原文）
│   ├── SeasonalImagery.swift    # 离线二十四节气、昼夜时段与意象索引
│   ├── RotationEngine.swift     # 均衡抽选引擎、应时加权、历史栈与文件/目录监听
│   ├── Models.swift             # 诗库校验、批量写入/撤销、备份恢复与配置持久化
│   ├── PoemImporter.swift       # 本地 JSON / TXT / Markdown / 剪贴板解析与多维去重
│   ├── ImportPreviewWindow.swift# 批量导入预览、默认作者补全与勾选确认窗口
│   ├── AddPoemPanel.swift       # 添加单首私人诗歌面板
│   ├── FullPoemReaderPanel.swift# 长诗全文阅读面板
│   ├── LibraryBrowserWindow.swift # 三栏诗库浏览、搜索与作者视图
│   ├── ImportedFonts.swift      # 自定义字体导入与应用
│   ├── Localization.swift       # 中英界面本地化入口
│   ├── InterfaceLanguage.swift  # 应用内界面语言偏好、应用域兼容与本地化 Bundle 解析
│   ├── UpdateChecker.swift      # GitHub Releases 版本检查与语义化比较
│   └── UpdatePanel.swift        # 检查更新时的轻量浮动提示
├── Resources/
│   ├── Info.plist               # 应用 Bundle 元信息
│   ├── AppIcon.icns             # 原生 macOS 图标
│   ├── AppIcon-1024.png         # 干净版 1024 px 图标
│   ├── AppIcon-source.png       # 原始图标素材（用于重新生成）
│   ├── dmg-background.png       # DMG 双击安装背景（1320×840）
│   ├── en.lproj/                # 英文界面
│   └── zh-Hans.lproj/           # 简体中文界面
├── data/
│   ├── public-poems.json        # 2,448 首公版基础诗库（修订 2026.12.1）
│   ├── public-library-manifest.json # 公版诗库 SHA-256、条目数、ID 集合与已知旧库
│   └── my-poems.example.json    # 私人诗库结构示例
├── docs/
│   ├── INSTALL.md               # 中英双语安装与更新图文说明
│   ├── LIBRARY-CORRECTIONS-1.6.1.md # 1.6.1 校勘记录、依据与剩余风险
│   ├── VERTICAL-LAYOUT-1.6.1.md # 竖排版心、天头地脚与修改前后实测
│   ├── RELEASE-NOTES-1.6.1.md   # 1.6.1 中英文发布说明草稿
│   ├── RELEASE-NOTES-1.7.0.md   # 从 1.6.0 到 1.7.0 的中英文发布说明
│   ├── images/
│   │   ├── desktop-showcase.png # 桌面诗卡多主题排版实机展示图
│   │   ├── library-browser.png  # 三栏诗库浏览器实机截图
│   │   ├── private-excerpts.png # 私人诗摘浏览、搜索、复制、回原诗与移除截图
│   │   ├── desktop-excerpt.png  # 偶遇旧摘桌面卡片实机截图
│   │   ├── lookup-full-reader-chinese.png # 全文阅读系统「查询」实测
│   │   ├── lookup-library-browser-english.png # 诗库阅读系统「查询」实测
│   │   ├── vertical-before-after.png # 青瓷 · 楷体 · 正文20 · 标题22 修改前后对照
│   │   ├── vertical/            # 相思、枫桥夜泊、春望单张前后对照
│   │   ├── import-preview.png   # 批量导入与去重预览实机截图
│   │   ├── library-glyph-21c70.png # U+21C70 字形、回退与横竖排验证
│   │   └── dmg-window.png       # DMG 安装窗口截图
│   ├── 外国诗歌目录.md          # 300 首外国诗目录与来源锚点
│   └── 诗歌目录.md              # 公版近现代诗扩充目录
├── scripts/
│   ├── build-dmg.sh             # DMG 布局、签名与完整性验证
│   ├── make-dmg-background.swift# 生成宣纸/水墨风格 DMG 背景
│   ├── rebuild-app-icon.swift   # 去除图标暗色光晕并重建原生网格
│   ├── make-app-icon.sh         # 生成 AppIcon.icns
│   ├── privacy-scan.sh          # CI 隐私检查：版权署名、本机路径与私人文件
│   ├── check-library.py         # 离线诗库质量、译文来源统计与清单校验
│   ├── verify-library-manifest.py # 构建/CI 前核对清单与实际文件
│   ├── generate-library-manifest.py # 从真实 Git 标签字节重新生成已知旧库列表
│   ├── test-library-check.sh    # 用坏样本证明质量检查会失败
│   ├── test-library-upgrade.sh  # 真实 v1.6.0 升级、故障注入与中断恢复矩阵
│   ├── test-library-watch.sh    # 原地写入、原子替换、删除重建热重载测试
│   ├── test-default-startup.sh  # 不使用 --library-dir 的默认启动路径
│   ├── test-excerpt.sh          # 私人诗摘、快照、移除撤销与偶遇旧摘边界
│   ├── test-lookup.sh           # 真实系统「查询」菜单与词典面板验证
│   ├── test-interface-language.sh # 隔离应用域语言偏好、跨进程重启与跟随系统测试
│   ├── test-interface-language-appdomain.sh # 随机 bundle ID 副本的真实应用域与真实菜单语言测试
│   └── test-foreground-mouse.sh # 真实前台鼠标/键盘自动化尝试（需要未锁屏的窗口服务器会话）
├── .github/workflows/build.yml  # GitHub Actions 自动编译、自测与发版
├── build.sh                     # 一键编译、复制图标、签名与打包脚本
├── LICENSE                      # MIT License
└── THIRD-PARTY-NOTICES.txt      # 第三方诗词来源、译文构成与许可声明
```

---

## 外国诗译文来源（v1.7.0 口径）

300 首外国诗的译文构成如下。统计基于每条记录的 `translationCredit` 字段，不是笼统的“全部 AI 新译”。

| 译文来源 | 数量 | 说明 |
|---|---:|---|
| AI 辅助新译 | 286 | `本组件新译（AI 辅助，非既有名家译本）`；非既有名家译本，未经专业人工精校，按包内 MIT 许可提供 |
| 项目自译（未注明工具） | 9 | 6 条 `本组件自译（非出版译文）` + 3 条 `本组件自译`；元数据未写明工具或流程，不宣称经过人工精校 |
| 郑振铎 1922 年译本 | 5 | 《飞鸟集》第 1、6、82、120、193 首；保留署名与来源，不属于项目 MIT 译文 |
| **合计** | **300** | 299 首有 `parallelLines`；松尾芭蕉《古池》没有该字段，为三段式整首译文 |

本次没有批量重译外国诗，也没有从网络复制现代译本入库。更完整的来源、地域性与许可边界见 **[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt)**。

---

## 许可与版权说明

- 本项目应用代码与项目自制中文译文采用 **[MIT License](LICENSE)** 开源。
- `data/public-poems.json` 包含古典诗词、历史公版原作、项目自译与 AI 辅助新译；第三方来源、译文构成与许可范围详见 **[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt)**。代码的 MIT 许可不会自动覆盖第三方译者的译文。
- 5 首郑振铎 1922 年《飞鸟集》译本保留原署名与来源，不属于项目 MIT 译文；其权利状态按中国大陆与美国的相关期限判断，其他法域可能不同。
- **公版库与私人收藏严格分离**：本仓库不包含任何受现行著作权保护的当代诗正文；你自行导入或录入到本机 `my-poems.json` 的私人收藏仅供个人欣赏，请勿随公开仓库分发。
