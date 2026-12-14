# Poement · 片刻 · 诗

**简体中文** · [English](README.en.md)

一款安静、轻量的 **macOS 原生桌面读诗应用**（Swift / AppKit）。

除用户主动点击「检查更新…」外，**无联网请求、无账号登录、无遥测、无第三方运行依赖**。内置 **2,448 首公版诗词**，直接贴在桌面壁纸上随时间轮播，陪你在工作间隙读一首诗。

**下载与安装：** [下载 DMG（通用版）](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.dmg) · [Homebrew 安装](#方式二homebrew) · [中英图文安装说明](docs/INSTALL.md) · [查看 v1.6.0 更新](#v160-更新内容)

![Poement 桌面诗卡展示（传统竖排 · 青瓷、宋词分片 · 夜墨深色、双语对照 · 素笺宣纸）](docs/images/desktop-showcase.png)

> **界面语言**：可在「系统设置 → 通用 → 语言与地区 → 应用程序」中为 Poement 单独选择简体中文或英语，重启生效；界面语言不影响诗歌原文与译文。
> 原名 PianKeShi，升级继续沿用原数据目录与应用标识。升级前请先退出旧版；如旧版开启了开机自启，请先关闭后在新版重新开启。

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
- **内置 2,448 首公版诗库**（首次启动自动初始化到本地目录，断网可用）：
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
├── public-poems.json            # 2,448 首公版诗库
├── my-poems.json                # 你的私人诗库（初始为空 []）
├── settings.json                # 外观、字体、轮播与位置设置
├── favorites.json               # 收藏记录
├── reading-state.json           # 阅读历史、300 首去重记忆与固定状态
├── last-import.json             # 最近一次批量导入记录（用于按批撤销）
├── backups/                     # 私人诗库自动备份与恢复前快照
├── Fonts/                       # 应用内导入的自定义字体副本
└── THIRD-PARTY-NOTICES.txt      # 公版诗库来源与许可说明
```

### 添加或导入私人诗歌

1. **批量导入（推荐）**：点击菜单栏印章 → **诗库管理 → 从文件导入诗歌…**（支持多选 JSON / TXT / Markdown）或 **从剪贴板导入诗歌…**。导入前会先预览去重结果，只写入 `my-poems.json` 并自动备份，误导可通过 **撤销上次导入…** 一键移除。
2. **单首录入**：点击菜单栏印章 → **诗库管理 → 添加私人诗…**，填写诗名、作者、年代与正文保存即可立即展示。
3. **手动编辑 JSON**：在菜单栏点击 **诗库管理 → 打开诗库文件夹**，编辑 `my-poems.json`（参考 [`data/my-poems.example.json`](data/my-poems.example.json)）。保存后应用会自动监听文件变更并热重载。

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

---

## 仓库目录结构

```text
.
├── Sources/                     # Swift / AppKit 源码（18 个文件，零第三方依赖）
│   ├── main.swift               # 入口与 --self-test / --smoke-test / --benchmark / --check-update
│   ├── AppDelegate.swift        # 菜单栏控制、导入协调、开机自启、关于与检查更新
│   ├── DesktopPoemWindow.swift  # 桌面层级透明/磨砂/宣纸/传统色窗口与悬停胶囊
│   ├── OutlinedTextView.swift   # 双层描边文字视图、印章徽标与横排排版构建
│   ├── VerticalPoemView.swift   # Core Text 古诗原生竖排渲染与极简落款
│   ├── CiStanzaSplitter.swift   # 宋词上下阕三级智能分片（不改写原文）
│   ├── SeasonalImagery.swift    # 离线二十四节气、昼夜时段与意象索引
│   ├── RotationEngine.swift     # 均衡抽选引擎、应时加权、历史栈与目录变更监听
│   ├── Models.swift             # 诗库校验、批量写入/撤销、备份恢复与配置持久化
│   ├── PoemImporter.swift       # 本地 JSON / TXT / Markdown / 剪贴板解析与多维去重
│   ├── ImportPreviewWindow.swift# 批量导入预览、默认作者补全与勾选确认窗口
│   ├── AddPoemPanel.swift       # 添加单首私人诗歌面板
│   ├── FullPoemReaderPanel.swift# 长诗全文阅读面板
│   ├── LibraryBrowserWindow.swift # 三栏诗库浏览、搜索与作者视图
│   ├── ImportedFonts.swift      # 自定义字体导入与应用
│   ├── Localization.swift       # 中英界面本地化入口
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
│   ├── public-poems.json        # 2,448 首公版基础诗库
│   └── my-poems.example.json    # 私人诗库结构示例
├── docs/
│   ├── INSTALL.md               # 中英双语安装与更新图文说明
│   ├── images/
│   │   ├── desktop-showcase.png # 桌面诗卡多主题排版实机展示图
│   │   ├── library-browser.png  # 三栏诗库浏览器实机截图
│   │   ├── import-preview.png   # 批量导入与去重预览实机截图
│   │   └── dmg-window.png       # DMG 安装窗口截图
│   ├── 外国诗歌目录.md          # 300 首外国诗目录与来源锚点
│   └── 诗歌目录.md              # 公版近现代诗扩充目录
├── scripts/
│   ├── build-dmg.sh             # DMG 布局、签名与完整性验证
│   ├── make-dmg-background.swift# 生成宣纸/水墨风格 DMG 背景
│   ├── rebuild-app-icon.swift   # 去除图标暗色光晕并重建原生网格
│   ├── make-app-icon.sh         # 生成 AppIcon.icns
│   └── privacy-scan.sh          # CI 隐私检查：版权署名、本机路径与私人文件
├── .github/workflows/build.yml  # GitHub Actions 自动编译、自测与发版
├── build.sh                     # 一键编译、复制图标、签名与打包脚本
├── LICENSE                      # MIT License
└── THIRD-PARTY-NOTICES.txt      # 第三方诗词来源与许可声明
```

---

## 许可与版权说明

- 本项目应用代码与自制中文译文采用 **[MIT License](LICENSE)** 开源。
- `data/public-poems.json` 仅包含古典诗词与历史公版作品，所有第三方来源与原始许可证详见 **[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt)**。
- **公版库与私人收藏严格分离**：本仓库不包含任何受现行著作权保护的当代诗正文；你自行导入或录入到本机 `my-poems.json` 的私人收藏仅供个人欣赏，请勿随公开仓库分发。
