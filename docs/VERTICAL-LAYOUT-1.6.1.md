# Poement 1.6.1 竖排版心与天头地脚记录

- 主题：青瓷
- 字体：楷体
- 正文字号：20 pt
- 标题字号：22 pt
- 卡片尺寸与缩放：与修改前完全相同；仅调整 `VerticalPoemView` 内部题名/正文的纵向位置
- 未改动：桌面窗口位置、用户 right/top、字号、字距、卡片宽度、横排样式

## 修改内容

`VerticalPoemLayout` 原本将题名与正文的顶部固定在 `topY = totalHeight - 8`。本次将题名与正文整体下移：

```swift
requestedDownshift = bodySize * 0.40
contentDownshift = min(8.0, max(0.0, requestedDownshift))
contentTopY = topY - contentDownshift
```

- 正文 20 pt 时采用 **8 pt**。
- 题名与正文一起下移；落款、朱印、收藏心标保持左下角锚点。
- 下方余量来自原有 8 pt 安全边距；生产环境上限为 8 pt，避免长题或小卡片把列框推出视图。
- 测试时另比较了 6 pt 与 10 pt。10 pt 的主文字块更接近 55:45，但列框只剩 2 pt 安全余量，长题风险更高，因此最终采用 8 pt。

## 可见字形留白实测

测量方法：渲染真实 `VerticalPoemView`，截取透明视图像素，排除左侧落款/朱印列，取右侧题名/正文字形的最上/最下非透明像素；再按卡片实际 frame 换算到卡片上下边缘。

| 样例 | 修改前 上/下（pt） | 修改前 比例 | 修改后 上/下（pt） | 修改后 比例 |
|---|---:|---:|---:|---:|
| 相思 · 五言绝句 | 62.5 / 48.5 | 1.29 | 70.5 / 40.5 | 1.74 |
| 枫桥夜泊 · 七言绝句 | 62.0 / 54.0 | 1.15 | 70.0 / 46.0 | 1.52 |
| 春望 · 五言律诗 | 62.0 / 48.0 | 1.29 | 70.0 / 40.0 | 1.75 |

注：上/下包含卡片顶部眉标区域；若只看题名/正文组成的主文字块，8 pt 下移后约为 **51:49**，接近任务书建议的 55:45 起点。天头因眉标而略宽于地脚，符合“天头略宽于地脚”的目标。

## 对照截图

- 合并对照：`docs/images/archive/vertical-before-after.png`
- 单张：
  - `docs/images/archive/vertical/vertical-before-xiangsi.png`
  - `docs/images/archive/vertical/vertical-after-xiangsi.png`
  - `docs/images/archive/vertical/vertical-before-fengqiao.png`
  - `docs/images/archive/vertical/vertical-after-fengqiao.png`
  - `docs/images/archive/vertical/vertical-before-chunwang.png`
  - `docs/images/archive/vertical/vertical-after-chunwang.png`

复跑：

```sh
# 修改前基线（需要先保留修改前的 VerticalPoemView）
./build/Poement.app/Contents/MacOS/Poement --capture-vertical-metrics <before-dir> --library-dir ./data

# 当前版本
./build/Poement.app/Contents/MacOS/Poement --capture-vertical-metrics <after-dir> --library-dir ./data

# 比较 6 / 8 / 10 pt（测试专用环境变量）
POEMENT_VERTICAL_SHIFT=6  ./build/Poement.app/Contents/MacOS/Poement --capture-vertical-metrics <shift6-dir> --library-dir ./data
POEMENT_VERTICAL_SHIFT=10 ./build/Poement.app/Contents/MacOS/Poement --capture-vertical-metrics <shift10-dir> --library-dir ./data
```

## 其他检查

- 相思、枫桥夜泊、春望三首均完整显示，无截字。
- `verifyAllColumnsVisible` 竖排矩阵仍通过。
- 青瓷以外的主题、极简模式、收藏心标、长题与长落款仍需在最终回归中抽查；本次截图重点为任务书指定的青瓷 · 楷体 · 正文 20 · 标题 22。
- 横排样式、桌面位置、用户 right/top 均未改动。

## 1.7.0 复测（未改动设计）

1.7.0 保留 8 pt 基准，未调整 `VerticalPoemView` 的排版算法。使用同一 `--capture-vertical-metrics` 路径复测 6 / 8 / 10 pt，测量口径与上表一致：包含顶部眉标区域，取题名/正文列最上/最下可见字形到卡片边缘的距离。

| 偏移 | 相思 上/下 | 枫桥夜泊 上/下 | 春望 上/下 |
|---:|---:|---:|---:|
| 6 pt | 68.5 / 42.5 | 68.0 / 48.0 | 68.0 / 42.0 |
| **8 pt（基准）** | **70.5 / 40.5** | **70.0 / 46.0** | **70.0 / 40.0** |
| 10 pt | 72.5 / 38.5 | 72.0 / 44.0 | 72.0 / 38.0 |

结论：8 pt 仍在安全余量内，天头略宽于地脚；10 pt 更接近 55:45 但下方安全距离更小，维持 8 pt。窗口位置、用户 right/top、字号、字距、卡片宽度和横排样式未改动。
