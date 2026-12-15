# 开发、构建、测试与仓库结构

本文承接了旧版 README 首页的工程记录与自测说明，面向开发者和第三方审计；面向使用者的介绍见 [README](../README.md) / [README.en.md](../README.en.md)。

## 构建（正式版与测试版分离）

需要 macOS 14.0+ 与 Xcode Command Line Tools。

```bash
# 正式构建（只编译 Sources/，不包含 Tests/ 或任何测试钩子/开关）
./build.sh
./build.sh --universal --zip --pkg --dmg

# 测试构建（独立输出到 build-test/Poement-Test.app，非发行命名，禁止打包/安装）
./build.sh --test
```

- 正式版 `build.sh` 只把 `Sources/*.swift` 交给 `swiftc -O -swift-version 5`，不定义 `POEMENT_SELF_TESTS`，不包含测试入口、探针环境变量、故障注入或测试专用方法。`--test` 才会以 `-D POEMENT_SELF_TESTS` 编译 `Sources/*.swift Tests/*.swift`，输出到 `build-test/`，并拒绝与 `--zip/--pkg/--dmg/--install` 同用。测试包的 Bundle ID 为 `com.piankeshi.desktop.selftest`，测试进程内的 library/app-support/legacy 覆盖均有显式临时根目录，缺省时落到临时目录而不回退真实 `~/Library/Application Support/PianKeShi` 或 Übersicht 目录。
- 正式版只接受用户参数 `--library-dir <目录>` 与 `--check-update`；未知长参数（包括旧测试开关）在接触任何数据或启动 GUI 前以状态 2 退出。
- 旧式测试命令（`--self-test`、`--management-test` 等）只在测试版二进制中存在。

## 测试

所有测试均在隔离临时目录/临时副本中运行；正式版反向检查与隐私检查不接触真实用户数据。

```bash
# 正式版反向检查：两种架构、测试开关/探针/测试符号、构建机 /Users/ 路径
./scripts/verify-release-binary.sh build/Poement.app

# 正式版隔离启动与功能冒烟（sandbox-exec 拒绝真实数据目录，仅用临时 --library-dir）
./scripts/test-release-smoke.sh build/Poement.app

# 解包 APP/ZIP/PKG/DMG 后注入坏样本，证明隐私扫描拒绝
./scripts/test-artifact-privacy-bad-samples.sh build

# 完整阅读窗/诗库阅读正文实机截图 + OCR（需要未锁屏窗口会话；锁屏时结构检查通过并报告 BLOCKED）
./build.sh --test
./scripts/test-reader-ui.sh

# 正式包隔离副本的真实阅读窗/浏览器黑盒验证（Accessibility + OS 事件 + 窗口裁切 OCR）
./scripts/test-release-reader-ui.sh

# 桌面原地选句真实坐标拖选/右键菜单/复制/查询/摘录/多击手势证据（需要未锁屏会话与辅助功能）
./scripts/test-desktop-selection-foreground.sh

# 桌面回形针固定真实坐标点击/解除/重启/到期/暂停语义证据（需要未锁屏会话与辅助功能）
./scripts/test-desktop-pin.sh

# 重新生成八组公开展示图（隔离测试构建同一产品视图 + 挂载最终 DMG 的真实 Finder 窗口）
./scripts/capture-showcase.sh
```

测试版回归脚本默认使用 `build-test/Poement-Test.app/Contents/MacOS/Poement`（可用 `POEMENT_APP` 覆盖）：

- `scripts/test-library-check.sh`：坏样本证明库质量检查失败（9 类）。
- `scripts/test-library-upgrade.sh`：34 项升级/回滚/并发/备份排序与事务矩阵（含原有 22 项、新建/混合备份名、10 旧 1 新且新哈希最小、清理失败不回滚、强制安装遇中断、重复恢复、受保护旧备份等）。
- `scripts/test-library-watch.sh`：原地写入、原子替换、删除重建、同长度同 mtime、快速保存热重载。
- `scripts/test-default-startup.sh`：不使用 `--library-dir` 的默认启动路径（注入临时 app-support/legacy 根）。
- `scripts/test-excerpt.sh`：私人诗摘、原样快照、改文/删诗、移除撤销、偶遇旧摘边界。
- `scripts/test-rc2.sh`：RC2 回归（设置持久化、并发升级、隐私扫描、诗摘；并调用 excerpt 与 upgrade 矩阵各一次）。
- `scripts/test-management.sh`：管理、回收站、批量/撤销、右键菜单、确认框、界面语言、1.7.1 UI 与桌面原地选句/多击手势/回形针固定自动回归（`DESKTOP-SELECTION-TEST`、`PIN-CONTROL-TEST`）。
- `scripts/test-interface-language.sh` / `scripts/test-interface-language-appdomain.sh`：应用内语言、跨进程重启、随机 Bundle ID 真实应用域。
- `scripts/test-lookup.sh`：两个阅读窗口的原生「查询」与系统词典面板（需要本地 GUI 与词典）。
- `scripts/test-ui-acceptance.sh`：真实菜单/确认框交互（Esc/Return/取消、策略菜单、偶遇旧摘重启）。
- `scripts/test-foreground-mouse.sh`：外部辅助功能 CGEvent 真实前台鼠标/键盘（需要未锁屏会话；锁屏时返回 BLOCKED）。
- `scripts/test-privacy-scan.sh` / `scripts/test-artifact-privacy-bad-samples.sh` / `scripts/verify-artifacts-privacy.sh`：隐私扫描与发行包解包检查。
- `scripts/test-reader-ui.sh`：深/浅色 × 多主题 × 楷/宋 20/22 × 短诗《春怨》/双语长诗《采花》× 滚动条自动/始终显示，真实窗口正文裁切截图 + Vision OCR；含诗库浏览器正文裁切与 OCR、重复打开、滚动复位与缩放；可用 `POEMENT_APP` 指向 `vtool -set-build-version macos 14.0 15.5` 标记的测试副本模拟 CI 的 SDK 15.5 链接运行时。
- `scripts/test-release-reader-ui.sh`（配合 `scripts/release-reader-driver.swift`）：把最终 `build/Poement.app` 复制为随机 Bundle ID 的临时签名副本，用临时官方诗库作为 `--library-dir`，通过系统级右键/点击、Accessibility 元数据与窗口裁切 + OCR 黑盒验证正式版全文阅读与诗库浏览：深/浅短诗、深/浅长诗、Always 滚动条、浏览器浅/深共 7 个用例；全文用例覆盖缩放与关闭重开，不依赖测试构建或测试开关。
- `scripts/test-desktop-selection-foreground.sh`（场景实现位于 `Tests/DesktopSelectionLiveTests.swift`，仅测试构建）：解锁会话内以系统级 CGEvent 坐标/点击计数/拖选/右键/键盘与 Accessibility 驱动随机 Bundle ID 副本的真实桌面窗口，覆盖横排深浅、解锁移动、长诗滚动、竖排深浅，以及《春怨》横竖双击选词/三击整句/第三下拖动扩选与回缩/跨列/复制，和《采花》英文整词、中文词、含逗号整句、两行拖动、软折行整句、复制、查询、摘录重读共 9 个场景，捕获高亮、选区菜单、原卡片菜单、原生词典浮层并 OCR。
- `scripts/test-desktop-pin.sh`（场景实现位于 `Tests/DesktopSelectionLiveTests.swift` 的 `--desktop-pin-live`，仅测试构建）：以系统级鼠标坐标悬停并点击随机 Bundle ID 副本的诗卡回形针，覆盖横排深浅、竖排深浅、横竖极简、长短诗（《春怨》与《采花》深浅）、原已暂停保持、今日固定、限时到期自动解除、跨进程重启保持，并在固定状态做真实双击选词与锁定位空白拖动回归，共 13 个用例；断言回形针与悬停胶囊同行对齐、悬停进出位置不变、从卡外靠近点击解除、不遮挡实际字形/题名/朱印、窄卡片眉题提示隐藏或优雅截断且 tooltip 含完整时限。
- `scripts/capture-showcase.sh`：调用测试构建 `--capture-showcase` 在自绘不透明背景上布置并截面截取真实产品视图（01–07），再挂载最终 DMG 并验证 Finder 安装窗为最顶层普通窗口后截取 08；不读取任何用户数据。

桌面原地选句自动回归（在 `test-management.sh` 中）覆盖：横排/竖排双击选词（中文自然分词合并、英文整词、不限 4 字、无法分词回退单字）、三击整句、同行标点分句、软折行整句、第三下按住逐句扩选/反向/回缩、竖排跨列、组合字符不拆散，以及原有横排跨行/反向/空白/选区菜单/复制/摘录写盘+重读/重复提示、双语长诗滚动坐标、软折行不插换行、竖排跨列/反向/菜单/复制/摘录、旧摘只复制/查询、换诗与失焦清理、轮播暂停恢复与原有暂停保持。回形针回归 `PIN-CONTROL-TEST` 覆盖固定/解除、状态持久化与重启、自动唤醒不改诗、解除恢复普通间隔、手动切下一首、限时/今日固定、短时到期、原已暂停保持、横竖/长短/深浅/极简/透明布局同行对齐与稳定点击目标、字形/眉题/朱印/题名无重叠、眉题隐藏/优雅截断与 tooltip 完整时限、尺寸不变，以及旧摘/无诗/恢复提示门控。

## 1.7.0 起保留的测试与验证证据

- 公版诗库升级矩阵原有 22 项、坏样本 9 项全部保留并通过；升级矩阵扩展为 34 项。
- 管理套件保留 RC2、升级、坏样本、管理、旧摘边界、确认框 Esc/Return/取消与指令字节不变等检查，并新增 1.7.1 UI 与桌面选句回归。
- 全量本地验证记录、修复前后对照、实机截图与发布产物保存在交付目录 `outputs/Poement-1.7.1-Final/`（见该目录 `Report.md`）。

## 1.7.1 重点实现说明

### 阅读窗正文空白修复

根因：`FullPoemReaderPanel` 与诗库浏览器阅读区的 `ExcerptTextView` 以零 frame 创建后直接设为 `NSScrollView.documentView`，未显式设置文档视图宽度/高度、`autoresizingMask`、`minSize/maxSize` 与容器宽度。使用 macOS 15 SDK 链接的正式构建在 macOS 27 上运行时，文档视图宽度保持 0，文本容器宽度变成负值，`textStorage` 内容存在但正文整片空白（AX 检查 `AXTextArea frame=(…,0,…)`），短诗显示空滚动槽、长诗有滑块但无文字。本地以 SDK 27 构建时 AppKit 兼容路径会自动撑开宽度，因此不易复现；用在线 v1.7.0 正式产物隔离副本或对本地构建设置 `LC_BUILD_VERSION sdk 15.5` 可稳定复现。

修复：新增 `ExcerptTextView.configureReaderDocument` 与 `layoutReaderDocument/setReaderText`，在安装文档视图前给定初始宽度，并在显示与窗口缩放时按滚动区实际宽度分两趟布局（兼容旧式/始终显示滚动条占用宽度）显式计算文档高度、重置/夹紧滚动原点；全文阅读与诗库浏览器阅读均已接入。

### 公版诗库升级可靠性

`PublicLibraryManager` 备份命名改为时间优先（`public-poems-<时间>-<序号>-<哈希>.json`），统一解析旧哈希优先格式，按时间戳→序号→版式→文件名排序；只识别并清理正确归属的普通备份文件，跳过目录、符号链接、未知文件与 notices。备份保护覆盖当前、state 引用与未完成 journal 引用的文件；清理只发生在提交或成功回滚后，失败只记录日志不会导致回滚。`recoverInterruptedUpgrade` 校验 journal 文件名安全与当前文件类型，手动 `installBundledLibrary(force:)` 先恢复未完成事务，失败/冲突/未知状态即使 `force` 也不绕过。

### 正式版与测试构建隔离

- 五个原 `Sources/*SelfTests.swift`、`LookupSelfTest.swift` 以及原 `main.swift` 内自测/基准/冒烟/截图/探针与测试参数分发已移至 `Tests/`；`Sources/main.swift` 测试分发仅在 `#if POEMENT_SELF_TESTS` 下编译。
- 故障注入（`PublicLibraryUpgradeHooks`、`ExcerptStoreTestHooks`、`PoemManagementStoreTestHooks`）、测试环境变量（`POEMENT_TEST_*`）、测试观察/操作方法（`testing*`、`*ForTesting`）、`persistChanges` 测试构造、`appSupportDirectoryOverride`/`legacyLibraryOverride` 均以 `#if POEMENT_SELF_TESTS` 隔离；正式版二进制经 `verify-release-binary.sh` 反向检查两种架构。

### 桌面原地选句、复制、查询与摘录

- `OutlinedTextView`（横排）与 `VerticalPoemView`（竖排）实现基于实际排版/字形的选区：横排用 `NSLayoutManager` 命中和按行高亮，竖排用 Core Text 列/字形框几何（只取正文列，排除标题、落款、印章、收藏心标与竖排中已省略的标点）；支持正反向拖选、跨行/跨列、双语、滚动坐标与组合字符边界，选区文本按可见字素复制（不插入软换行）。
- 鼠标落在正文实际字形上才开始选区并消费事件；可选正文视图覆盖 `mouseDownCanMoveWindow` 返回 false，避免 AppKit 在视图处理前把拖动当作背景拖窗。空白处点击若窗口已解锁（`isMovableByWindowBackground`）则显式调用 `performDrag(with:)` 移动诗卡并记忆位置，否则按普通视图处理；锁定状态下仍可拖选。右键选区保留选区并显示「摘录选文 / 复制 / 查询」；无选区或空白处右键回退原卡片菜单。旧摘卡禁用摘录，仅保留「复制 / 查询」。
- 「查询」使用公开的 `NSView.showDefinition(for:at:)` 调用系统词典；「摘录选文」复用 `RotationEngine.addExcerpt` 与相同成功/重复/失败提示（卡片内短暂提示，不新增常驻控件或设置）。
- 拖动或选区菜单期间通过 `RotationEngine.setSelectionInteractionPaused` 暂停轮播，结束恢复原状态；换诗、应用失去焦点、点击外部清除选区。
- 多击手势使用原生 `NSEvent.clickCount`：`TextSelectionUnits.swift` 对每条硬换行做 `NLTokenizer(unit: .word)` 分词并合并相邻单字中文词、合并连字符英文复合词（不设 4 字上限），句单位按句末标点（`。！？.!?…` 及闭合引号/括号）切分并保留标点，逗号不拆分，空行不选。横排与竖排共用单位解析；竖排将右到左每列上到下的单位映射为阅读顺序。拖选模式区分字符/词/句，三击第三下按住可逐句正向/反向扩选并回缩；非文字组合字素按完整字素回退。

### 桌面回形针固定当前诗

- `DesktopPoemWindow` 在右上角新增独立紧凑的 `pinCapsule`/`pinButton`（24×24、强制深色 HUD 外观、原生模板 `paperclip` 符号、连续圆角）。回形针与四按钮悬停胶囊同一行居中（6pt 间距），点击目标在固定常显与悬停展开之间位置、尺寸完全不变；固定且非悬停时用同一胶囊低调常显（alpha 约 0.72）。标准卡片沿用原工具行位置，极简卡片因无眉题/标题区将工具行略上移（顶部 12pt / 回形针 14pt）以避开首行字形；右侧保持原有边距，不移动正文、不挤压题名、不遮挡实际字形/题名/朱印/收藏/选区、不改变卡片尺寸。
- 状态不落地第二份：`AppDelegate` 注入 `pinStateProvider`（读取 `engine.currentExcerpt == nil && engine.isPinnedActive`）与 `onTogglePin`（复用 `engine.pinCurrentPoem(.untilManual)` / `engine.clearPin(save: true)`），因此与菜单栏限时/今日固定、到期、手动切诗解除完全同步，不新增设置。固定时 tooltip 为「解除固定 · <固定状态>」以显示完整时限，无障碍标签保持简洁动作名「解除固定」。
- 旧摘卡、无诗、恢复提示及缺少 provider 时隐藏且不响应点击。`layoutHoverTools` 在渲染、悬停进出、锁定位切换与点击后统一布局；无悬停、无 provider 或不可固定时四按钮胶囊维持原位置。眉题通过 `topRightToolLeftEdge` 预留工具行宽度，经 `PoemAttributedBuilder.buildEyebrow(maxWidth:)` 按可用宽度隐藏或尾部省略次要固定提示（不会只剩括号/符号），窄竖排卡片只显示「片刻 · 诗」；最小化模式隐藏整行眉题，卡片高度不变。`syncHoverWithPointerLocation` 在渲染/锁定变化后若窗口尺寸或位置改动导致指针已不在卡内，则清除悬停状态，避免手动切到不同高度诗作后工具条滞留。锁定时按钮位于最上层，可直接点击固定/解除。

## 数据目录与文件清单

`~/Library/Application Support/PianKeShi/`：

```text
public-poems.json              # 2,448 首公版诗库
public-library-manifest.json   # 仅在应用包内 DefaultLibrary（清单/哈希/已知旧库）
public-library-state.json      # 公版诗库已安装版本、SHA-256、来源
public-library-upgrade.json    # 仅升级中断时存在的恢复日志
public-library-backups/        # 公版诗库/notices 升级前备份
my-poems.json                  # 私人诗库（初始 []）
excerpts.json                  # 私人诗摘（原样快照、身份/版本指纹、时间）
revisit-state.json             # 偶遇旧摘日限、冷却与计数
settings.json                  # 外观、字体、轮播、位置等设置
favorites.json                 # 显式收藏/取消记录
reading-state.json             # 阅读历史、去重记忆、固定状态
last-import.json               # 最近批量导入记录
poem-preferences.json          # 不再轮播 / 隐藏 等管理偏好（稳定 key）
recycle-bin.json               # 私人诗回收站记录与待处理事务
backups/                       # 私人诗库/诗摘/回收站等备份与恢复前快照
Fonts/                         # 应用内导入字体副本
THIRD-PARTY-NOTICES.txt        # 第三方来源、译文构成与许可
```

## 仓库目录结构

```text
.
├── Sources/                     # 正式产品 Swift/AppKit 源码（无测试文件/测试开关）
│   ├── main.swift               # 入口、正式参数校验、--check-update；测试分发仅在 #if POEMENT_SELF_TESTS
│   ├── AppDelegate.swift        # 菜单栏、桌面窗口回调、导入、更新、语言、选句摘录接线
│   ├── PublicLibraryManager.swift # 公版清单、时间优先备份、升级/回滚/中断恢复
│   ├── PoemExcerpts.swift       # 诗摘模型/存储/ExcerptTextView 阅读配置与选区文本工具
│   ├── PoemManagement.swift     # 管理偏好、回收站两阶段提交
│   ├── DesktopPoemWindow.swift  # 桌面诗卡、主题、悬停胶囊/回形针、选句接线、短暂提示
│   ├── OutlinedTextView.swift   # 描边文字视图、横排选区/菜单、排版构建、旧摘展示构建
│   ├── VerticalPoemView.swift   # Core Text 竖排、竖排选区几何与菜单
│   ├── TextSelectionUnits.swift # 字符/词/句单位解析（中文分词合并、英文整词、诗句标点边界）
│   ├── TextSelectionSupport.swift # 选区菜单、剪贴板、showDefinition 原生查询
│   ├── FullPoemReaderPanel.swift# 全文阅读面板（显式文档视图布局）
│   ├── LibraryBrowserWindow.swift # 三栏诗库、管理/多选摘要、阅读区布局
│   ├── PoementVisuals.swift     # 原生符号、心标颜色与对比度辅助
│   └── ...                      # Models、RotationEngine、PoemImporter 等
├── Tests/                       # 仅测试构建编译（-D POEMENT_SELF_TESTS）
│   ├── SelfTest.swift / Benchmark.swift / SmokeTest.swift / ScreenshotCapture.swift
│   ├── LibrarySelfTests.swift / ManagementSelfTests.swift / ExcerptSelfTests.swift
│   ├── LookupSelfTest.swift / RC2SelfTests.swift / TestSupport.swift
│   ├── ReaderUITests.swift       # 全文/浏览器正文真实窗口裁切 + OCR
│   ├── DesktopSelectionLiveTests.swift # 桌面选句/多击/回形针真实 OS 事件 + 窗口捕获
│   └── ShowcaseCapture.swift     # 展示图 01–07 的隔离产品视图布置与截取
├── Resources/                   # Info.plist、图标、DMG 背景、en/zh-Hans lproj
├── data/                        # 2,448 首公版诗库、清单、私人诗库示例
├── docs/                        # INSTALL、DEVELOPMENT、发布说明、校勘/竖排记录、目录、展示图
│   └── images/
│       ├── showcase/            # 八组正式展示图（01…08）
│       └── archive/             # 历史展示/证据图（不在 README 主线展示）
├── scripts/                     # 构建/打包/隐私/测试/正式版反向检查脚本
├── .github/workflows/build.yml  # CI：正式版 + 测试版双构建、回归、反向检查、隐私与发版正文
├── build.sh                     # 正式版/测试版分离构建
├── LICENSE / THIRD-PARTY-NOTICES.txt
```

## 外国诗译文来源

300 首外国诗中：286 首为 `本组件新译（AI 辅助，非既有名家译本）`（未经专业人工精校，按 MIT 提供）；9 首为项目自译（6 条 `本组件自译（非出版译文）` + 3 条 `本组件自译`，未注明工具）；5 首为郑振铎 1922 年《飞鸟集》译本（保留署名，不属于项目 MIT 译文）。共 299 首有 `parallelLines`；松尾芭蕉《古池》为三段式整首译文。详见 [THIRD-PARTY-NOTICES.txt](../THIRD-PARTY-NOTICES.txt)。
