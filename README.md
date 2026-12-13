# Poement · 片刻 · 诗

A quiet, offline poetry reader for your Mac desktop. Built with Swift and AppKit. Choose English or Simplified Chinese in System Settings → General → Language & Region → Applications. The interface language does not change the poems or translations.

**界面语言**可在「系统设置 → 通用 → 语言与地区 → 应用程序」为 Poement 单独选择简体中文或英语，重新打开应用生效。诗歌原文和译文设置独立保留。

原名 PianKeShi。为兼容旧版，继续使用原数据目录和应用标识。升级时请先退出旧版，原先开启登录启动的用户请先在旧版关闭，再在新版重新开启。

一款安静、轻量的 **macOS 原生桌面读诗应用**（Swift / AppKit）。

无联网请求、无账号登录、无遥测、无第三方运行依赖。内置 **2,448 首公版诗词**，直接贴在桌面壁纸上随时间轮播，陪你在工作间隙读一首诗。

---

## 特性亮点

- **纯原生 Swift / AppKit**：无需 Electron、Node.js 或 Übersicht，单文件原生编译，常驻内存轻量。
- **内置 2,448 首公版诗库**（首次启动自动初始化到本地目录，断网可用）：
  - **古典中文诗词（1,688 首）**：唐诗三百首、宋词三百首，以及秦观、苏轼、贺铸、周邦彦、姜夔、黄庭坚宋词六大家专选。
  - **国内近现代诗及散文诗（460 首）**：徐志摩、胡适、戴望舒、朱自清、鲁迅、闻一多、朱湘、刘半农、林徽因等公版原作。
  - **外国诗（300 首）**：覆盖 33 位诗人（狄金森、叶芝、弗罗斯特、惠特曼、布莱克、济慈、雪莱、华兹华斯、泰戈尔等），支持**中英逐行对照**。
- **三种桌面视觉风格**：
  - **无框浮墨（纯透明）**：米白字芯 + 细深色描边与微阴影，兼顾深浅壁纸。
  - **轻雾磨砂（玻璃卡片）**：macOS 原生 `NSVisualEffectView` 毛玻璃材质。
  - **素笺宣纸（米黄纸卡）**：温润纸感与墨色排版。
- **内置字体和自定义字体**：宋体书卷 / 楷体雅韵 / 苹方极简，支持 15–24 px 字号切换与中文自适应列宽。
- **均衡抽选引擎**：默认开启**分类均衡**与**作者均衡**，避免高频作者霸屏，同时避免连续重复；支持 100 步历史回看（上一首 / 下一首）。
- **优雅交互**：
  - 菜单栏常驻控制（切换范围、外观、字体、字号、轮播间隔、开机自启等）。
  - 鼠标悬停在桌面诗卡上浮现快捷胶囊（上一首 / 下一首 / 收藏 / 复制全文）。
  - 解锁后可自由拖动调整桌面位置，自动记忆坐标。
  - 内置「添加私人诗…」面板，支持本地私人诗库实时热重载。

---

## 系统要求

- **macOS 14.0 (Sonoma)** 或更高版本
- Apple Silicon（arm64）与 Intel（x86_64）均支持
- 从源码编译需要 Xcode Command Line Tools（`xcode-select --install`）

---

## 快速开始

### 方式一：下载预编译版本（Releases）

1. [下载通用安装包](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.pkg)，退出正在运行的旧版，双击打开，按安装器提示操作。
2. 在「应用程序」里打开 Poement，点击菜单栏的印章。长诗默认直接滚动，也可选节选后展开。
3. 如需手动安装，可在 [Releases](https://github.com/panda-star357/poement/releases/latest) 下载 ZIP，解压后把 Poement.app 拖入「应用程序」。

应用使用本地临时签名，安装包没有 Developer ID 签名，未经 Apple 公证。若系统无法验证开发者，请核对下载来源与同版 SHA256SUMS.txt，确认信任后参阅 [Apple 的打开说明](https://support.apple.com/zh-cn/102445)。

Double-click the universal PKG, follow Installer, then open Poement from Applications. The installer is unsigned and not notarized. A ZIP is also available.

#### 导入字体 / Import fonts

在「外观与排版 → 字体风格 → 导入字体…」选择 TTF、OTF、TTC 或 OTC 文件。导入后自动应用，集合中的其他字重可在同一菜单中选择。切回内置字体即可恢复原风格。字体副本保存在 `~/Library/Application Support/PianKeShi/Fonts/`，仅供本应用加载。退出后移除对应文件即可删除字体，缺失时自动回退。

Choose **Appearance & Layout → Typeface → Import Font…**. Fonts are copied locally for Poement only. Select a built-in typeface to switch back.

### 方式二：从源码一键编译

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
./build.sh --install             # 编译并安装到 /Applications/Poement.app
./build.sh --universal           # 构建 arm64 + x86_64 通用二进制
./build.sh --universal --pkg     # 生成双击安装包
./build.sh --universal --zip     # 构建通用二进制并打包 build/Poement-macos-universal.zip
```

---

## 本地数据与私人诗库

首次启动 `Poement.app` 时，应用会自动将内置公版诗库复制到你的用户目录：

```text
~/Library/Application Support/PianKeShi/
├── public-poems.json            # 2,448 首公版诗库
├── my-poems.json                # 你的私人诗库（初始为空 []）
├── settings.json                # 外观、字体、轮播与位置设置
├── favorites.json               # 收藏记录
└── THIRD-PARTY-NOTICES.txt      # 公版诗库来源与许可说明
```

### 添加私人诗歌

1. **界面录入（推荐）**：点击菜单栏印章图标 → **添加私人诗…**，填写诗名、作者、年代与正文保存即可立即展示。
2. **手动编辑 JSON**：在菜单栏点击 **打开诗库文件夹**，编辑 `my-poems.json`（参考 [`data/my-poems.example.json`](data/my-poems.example.json)）。保存后应用会自动监听文件变更并热重载。

> 英文诗及外国诗支持可选的 `translation` 与 `parallelLines` 字段，详见 [`data/public-poems.json`](data/public-poems.json) 中的条目格式。

---

## 内置自测

项目二进制自带两个非侵入测试模式，配合 `--library-dir` 可在不触碰本机用户数据的情况下运行验证：

```bash
# 校验诗库 schema、逐行对照一致性、列宽计算、历史回退及 5,000 次均衡抽选分布
./build/Poement.app/Contents/MacOS/Poement --self-test --library-dir ./data

# 在图形会话中实测三种视觉主题与字体渲染像素及内存占用（RSS）
./build/Poement.app/Contents/MacOS/Poement --smoke-test --library-dir ./data
```

---

## 仓库目录结构

```text
.
├── Sources/                     # Swift / AppKit 源码（7 个文件，零第三方依赖）
│   ├── main.swift               # 入口与 --self-test / --smoke-test
│   ├── AppDelegate.swift        # 菜单栏控制与 LaunchAgent 开机自启
│   ├── DesktopPoemWindow.swift  # 桌面层级透明/磨砂/宣纸窗口与悬停胶囊
│   ├── OutlinedTextView.swift   # 双层描边文字视图、印章徽标与排版构建
│   ├── RotationEngine.swift     # 均衡抽选引擎、历史栈与目录变更监听
│   ├── Models.swift             # 诗库校验、首次启动初始化与配置持久化
│   └── AddPoemPanel.swift       # 添加私人诗歌面板
├── Resources/
│   └── Info.plist               # 应用 Bundle 元信息
├── data/
│   ├── public-poems.json        # 2,448 首公版基础诗库
│   └── my-poems.example.json    # 私人诗库结构示例
├── docs/
│   ├── 外国诗歌目录.md          # 300 首外国诗目录与来源锚点
│   └── 诗歌目录.md              # 公版近现代诗扩充目录
├── .github/workflows/build.yml  # GitHub Actions 自动编译、自测与发版
├── build.sh                     # 一键编译、复制图标、签名与打包脚本
├── LICENSE                      # MIT License
└── THIRD-PARTY-NOTICES.txt      # 第三方诗词来源与许可声明
```

---

## 许可与版权说明

- 本项目应用代码与自制中文译文采用 **[MIT License](LICENSE)** 开源。
- `data/public-poems.json` 仅包含古典诗词与历史公版作品，所有第三方来源与原始许可证详见 **[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt)**。
- **公版库与私人收藏严格分离**：本仓库不包含任何受现行著作权保护的当代诗正文；你自行录入到本机 `my-poems.json` 的私人收藏仅供个人欣赏，请勿随公开仓库分发。
