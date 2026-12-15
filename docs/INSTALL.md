# 安装与更新 · Install & Update

Poement（片刻 · 诗）是一款 **macOS 14+** 的原生桌面读诗应用，同时支持 Apple Silicon 与 Intel。应用完全离线运行，只有在你主动点击「检查更新…」时才会访问 GitHub。

Poement is a native desktop poetry reader for **macOS 14+**, universal for Apple Silicon and Intel. It works fully offline and contacts GitHub only when you choose **Check for Updates…**.

[简体中文](#简体中文) · [English](#english)

---

## 简体中文

### 方式一：DMG 拖拽安装（推荐）

1. 从 [Releases](https://github.com/panda-star357/poement/releases/latest) 下载 `Poement-macos-universal.dmg`。
2. 双击打开磁盘映像，把左边的 **Poement** 图标拖到右边的 **Applications（应用程序）** 文件夹。
3. 弹出磁盘映像，打开「启动台」或「应用程序」中的 Poement。菜单栏会出现红色印章图标，桌面上开始显示诗句。

![Poement DMG 安装窗口](images/showcase/08-dmg-install.png)

> 升级前请先退出旧版。若旧版开启了「开机自动启动」，请先在旧版菜单里关闭，再在新版重新开启。

### 方式二：Homebrew

Homebrew 7 首次使用第三方 tap 需要先信任一次：

```bash
brew trust --cask panda-star357/tap/poement
brew install --cask panda-star357/tap/poement
```

升级、卸载：

```bash
brew upgrade --cask poement
brew uninstall --cask poement
```

Homebrew 安装的同样是未经过 Apple 公证的版本。如果首次打开被系统拦截，请按下面的「首次打开」处理。

### 方式三：PKG 或 ZIP

- **PKG**：下载 `Poement-macos-universal.pkg`，双击后按安装器提示完成安装。
- **ZIP**：下载 `Poement-macos-universal.zip`，解压后把 `Poement.app` 拖入「应用程序」。

### 首次打开：未公证说明

Poement 使用本地临时签名（ad-hoc），没有 Developer ID 签名，也没有经过 Apple 公证。因此 macOS 第一次打开时可能提示“无法验证开发者”或“Apple 无法检查其是否包含恶意软件”。这是未公证应用的正常提示，不代表应用被篡改。

按以下任一方式打开：

1. **系统设置**：打开「系统设置 → 隐私与安全性」，在“安全性”区域找到 Poement，点击「仍要打开」，输入管理员密码确认。
2. **右键打开**：在「应用程序」中右键点击 Poement，选择「打开」，再在弹窗中选择「打开」。
3. **终端（仅在确认来源可信时）**：

   ```bash
   xattr -d com.apple.quarantine /Applications/Poement.app
   ```

每次发布都会附带 `SHA256SUMS.txt`。下载后可在文件所在目录执行：

```bash
shasum -a 256 -c SHA256SUMS.txt
```

### 检查更新

点击菜单栏的红色印章，选择「关于 Poement → 检查更新…」。Poement 会读取 GitHub 上最新的正式版本：

- 如果已有新版本，可直接下载 DMG，或打开发布页查看更新内容。
- 如果已经是最新版本，会显示当前版本号。
- 如果网络不可用，会显示错误提示，不会影响本地读诗。

Poement 不会在后台自动联网，不会上传诗库、收藏或任何使用数据。

### 从源码编译

```bash
git clone https://github.com/panda-star357/poement.git
cd poement

./build.sh                  # 当前架构，输出 build/Poement.app
./build.sh --universal      # Apple Silicon + Intel 通用二进制
./build.sh --universal --dmg    # 带拖拽安装界面的 DMG
./build.sh --universal --pkg    # PKG 安装包
./build.sh --universal --zip    # ZIP
```

---

## English

### Option 1: DMG drag-and-drop (recommended)

1. Download `Poement-macos-universal.dmg` from [Releases](https://github.com/panda-star357/poement/releases/latest).
2. Open the disk image and drag **Poement** onto the **Applications** folder.
3. Eject the disk image, then open Poement from Launchpad or Applications. A red seal appears in the menu bar and poems begin to appear on the desktop.

![Poement DMG installer window](images/showcase/08-dmg-install.png)

> Quit the old version before upgrading. If it was set to launch at login, turn that off in the old version first, then enable it again in the new one.

### Option 2: Homebrew

Homebrew 7 requires trusting a third-party tap once:

```bash
brew trust --cask panda-star357/tap/poement
brew install --cask panda-star357/tap/poement
```

Upgrade or uninstall:

```bash
brew upgrade --cask poement
brew uninstall --cask poement
```

The Homebrew build is also ad-hoc signed and not notarized. If macOS blocks the first launch, follow **First launch** below.

### Option 3: PKG or ZIP

- **PKG**: download `Poement-macos-universal.pkg` and follow the installer.
- **ZIP**: download `Poement-macos-universal.zip`, unzip it, and drag `Poement.app` into Applications.

### First launch: unsigned and not notarized

Poement is ad-hoc signed, has no Developer ID signature, and is not notarized by Apple. On first launch macOS may say the developer cannot be verified or that Apple cannot check the app for malicious software. This is expected for an unsigned app; it does not mean the download was modified.

Use either path:

1. **System Settings**: open **System Settings → Privacy & Security**, find Poement under Security, click **Open Anyway**, and confirm with your administrator password.
2. **Right-click**: in Applications, right-click Poement, choose **Open**, then confirm **Open**.
3. **Terminal (only if you trust the source)**:

   ```bash
   xattr -d com.apple.quarantine /Applications/Poement.app
   ```

Every release ships with `SHA256SUMS.txt`. To verify a download:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

### Check for updates

Click the red seal in the menu bar and choose **About Poement → Check for Updates…**. Poement reads the latest published release from GitHub:

- If a newer version exists, download the DMG directly or open the release page for notes.
- If you are current, the alert shows your version.
- If the network is unavailable, Poement reports the error and local reading continues normally.

Poement never checks in the background and never uploads your library, favorites, or usage data.

### Build from source

```bash
git clone https://github.com/panda-star357/poement.git
cd poement

./build.sh                      # host architecture, build/Poement.app
./build.sh --universal          # Apple Silicon + Intel
./build.sh --universal --dmg    # styled drag-and-drop DMG
./build.sh --universal --pkg    # PKG installer
./build.sh --universal --zip    # ZIP archive
```
