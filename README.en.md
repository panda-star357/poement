# Poement · 片刻 · 诗

**English** · [简体中文](README.md)

A quiet, offline poetry reader for your Mac desktop, built with Swift and AppKit.

Poement makes **no network requests, has no account system, no telemetry, and no third-party runtime dependencies** — except when you explicitly choose **Check for Updates…**. It ships with **2,448 public-domain poems**, rendered directly on your desktop wallpaper and rotated over time.

**Download:** [DMG (Universal)](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.dmg) · [Homebrew](#option-2-homebrew) · [Bilingual install guide](docs/INSTALL.md) · [What's new in v1.6.0](#whats-new-in-v160)

![Poement desktop cards showcase: Traditional Vertical Celadon, Song Ci Night Ink, and Bilingual Warm Paper](docs/images/desktop-showcase.png)

> **Interface language**: Choose English or Simplified Chinese in **System Settings → General → Language & Region → Applications** and reopen Poement. The interface language does not change the poems or translations.
> Originally named PianKeShi. To keep existing libraries, favorites, history, and login items working, the app keeps the same bundle identifier and data directory. Quit the old version before upgrading; if you used Launch at Login, turn it off in the old version first, then enable it again in the new one.

---

## What's New in v1.6.0

- **Local batch poem import**: Added **Import Poems from Files…** and **Import Poems from Clipboard…** under **Library Management**, supporting multi-file `.json`, `.txt`, and `.md` selection as well as direct clipboard paste.
- **Preview & smart deduplication**: Shows every parsed poem and full text before writing, matching against both public and private libraries for **New**, **In Library** (Traditional/Simplified folding, punctuation normalization, and quote/excerpt containment), **Suspected** (same-author 2-gram variant detection), **Duplicate in Batch**, and **Cannot Import**, plus one-click default author fill.
- **One-click batch undo**: Records each batch ID so **Undo Last Import (N)…** removes only that batch without touching poems added manually afterwards — even across restarts, backed by pre-write validation and automatic backups.
- **Refreshed documentation & real screenshots**: Reorganized the bilingual READMEs with live screenshots of the desktop cards, three-pane Library Browser, and batch Import Preview window.

---

## Screenshots

### Three-Pane Library Browser (`⌘O`)

Search across titles, authors, poems, translations, eras, and tags in real time, browse by category, author, Favorites, Recent, Unread, or Six Song Masters, and display any poem on the desktop or rotate a single author.

![Poement three-pane Library Browser](docs/images/library-browser.png)

### Batch Import & Deduplication Preview

All imported poems stay strictly in your local private library (`my-poems.json`), with schema validation and automatic backups before every write.

![Poement batch import preview window](docs/images/import-preview.png)

---

## Highlights

### Library & Multilingual Support
- **2,448 public-domain poems** (initialized locally on first launch; works offline):
  - **Classical Chinese poetry (1,688)**: *Three Hundred Tang Poems*, *Three Hundred Song Ci Poems*, and dedicated selections from six major Song ci poets: Qin Guan, Su Shi, He Zhu, Zhou Bangyan, Jiang Kui, and Huang Tingjian.
  - **Modern Chinese poetry and prose poems (460)**: public-domain works by Xu Zhimo, Hu Shi, Dai Wangshu, Zhu Ziqing, Lu Xun, Wen Yiduo, Zhu Xiang, Liu Bannong, Lin Huiyin, and others.
  - **Foreign poetry (300)**: 33 poets including Dickinson, Yeats, Frost, Whitman, Blake, Keats, Shelley, Wordsworth, and Tagore, with **line-by-line Bilingual**, **Chinese Translation Only**, and **Original Only** modes.

### Typography & Six Traditional Themes
- **Six desktop visual themes**: **Ink (Transparent)**, **Frosted Glass**, **Warm Paper**, **Moon White**, **Celadon**, and **Night Ink**, with optional automatic Light/Dark switching between Frosted Glass and Night Ink.
- **Dedicated Chinese poetry layout**: non-destructive **Song Ci upper/lower stanza splitting**, native **Core Text traditional vertical layout** for regular 5/7-character classical verse, centered horizontal layout, and **Minimal Mode** (hides header chrome and places signature + red seal beside/below the verse).
- **Custom font import**: choose **Appearance & Layout → Typeface → Import Font…** for TTF, OTF, TTC, or OTC files — loaded only by Poement without touching Font Book.

### Rotation Engine & Interaction
- **Memory-aware & seasonal rotation engine**: persists 300-poem dedup and 5-author dedup across restarts; weights authors by √N; supports equal categories, recommended weights (Private 40 · Classical 30 · Modern 15 · World 15), or custom category weights, plus a 100-step Previous/Next history and offline **Seasonal Selection** guided by 24 solar terms and 7 day periods (no network or location access).
- **Uninterrupted reading**: auto-pauses rotation while hovering or scrolling; hover capsule for Previous / Next / Favorite / Copy Full Poem; long-poem desktop excerpt or direct scroll mode with a dedicated full-poem reader window and temporary pinning (15/30/60 min, until tomorrow, or until unpinned).
- **Lightweight native build**: pure Swift / AppKit with no Electron, Node.js, or Übersicht; unlock to drag the card anywhere and remember coordinates across restarts.

### Installation & Updates
- **Native macOS installation**: bilingual rice-paper/ink-wash DMG drag-and-drop window, double-click PKG, universal ZIP, and Homebrew Cask.
- **In-app update check**: menu bar seal → **About Poement → Check for Updates…**, reading the latest GitHub release only when you ask.

---

## Requirements

- **macOS 14.0 (Sonoma)** or later
- Apple Silicon (arm64) and Intel (x86_64)
- Building from source requires Xcode Command Line Tools (`xcode-select --install`)

---

## Install

### Option 1: DMG drag-and-drop (recommended)

1. Download the [universal DMG](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.dmg).
2. Open the disk image and drag **Poement** onto the **Applications** folder.
3. Eject the disk image, then open Poement from Launchpad or Applications.

![Poement DMG installer window](docs/images/dmg-window.png)

The full illustrated guide in Simplified Chinese and English — including first launch, PKG, ZIP, uninstall, and updates — is in **[docs/INSTALL.md](docs/INSTALL.md)**.

### Option 2: Homebrew

Homebrew 7 requires trusting a third-party tap once:

```bash
brew trust --cask panda-star357/tap/poement
brew install --cask panda-star357/tap/poement
```

```bash
brew upgrade --cask poement     # update
brew uninstall --cask poement   # uninstall
```

The Homebrew build is also ad-hoc signed and not notarized. If macOS blocks the first launch, follow the [first-launch guide](docs/INSTALL.md#first-launch-unsigned-and-not-notarized).

### Option 3: PKG or ZIP

- **PKG**: download `Poement-macos-universal.pkg` and follow the installer.
- **ZIP**: download `Poement-macos-universal.zip`, unzip it, and drag `Poement.app` into Applications.

The app uses an ad-hoc signature. The installer has no Developer ID signature and is not notarized by Apple. If macOS cannot verify the developer, confirm the download source and the matching `SHA256SUMS.txt`, then see [Apple's guidance](https://support.apple.com/102445).

### Option 4: Build from source

```bash
git clone https://github.com/panda-star357/poement.git
cd poement

# Host architecture (output: build/Poement.app)
./build.sh

# Run it
open build/Poement.app
```

Other build options:

```bash
./build.sh --install                 # build and install to /Applications/Poement.app
./build.sh --universal               # arm64 + x86_64 universal binary
./build.sh --universal --dmg         # styled drag-and-drop DMG
./build.sh --universal --pkg         # double-click PKG installer
./build.sh --universal --zip         # universal ZIP archive
```

---

## Check for updates

Click the red seal in the menu bar and choose **About Poement → Check for Updates…**. Poement reads the latest published GitHub release and shows one of these results:

- **New version**: download the DMG directly or open the release page for notes.
- **Up to date**: show the current version number.
- **Network error**: show the error without affecting local reading.

This is the only code path that accesses the network. Poement never checks in the background and never uploads your library, favorites, or usage data.

---

## Local data and private poems

On first launch, Poement copies its bundled public-domain library into your user folder:

```text
~/Library/Application Support/PianKeShi/
├── public-poems.json            # 2,448 public-domain poems
├── my-poems.json                # your private library (starts as [])
├── settings.json                # appearance, typeface, rotation, position
├── favorites.json               # favorites
├── reading-state.json           # recent history, 300-poem dedup, pin state
├── last-import.json             # last batch import record (for batch undo)
├── backups/                     # automatic private backups & pre-restore snapshots
├── Fonts/                       # imported custom fonts (app-local)
└── THIRD-PARTY-NOTICES.txt      # sources and licenses
```

### Add or import private poems

1. **Batch import (recommended)**: menu bar seal → **Library Management → Import Poems from Files…** (multi-select JSON / TXT / Markdown) or **Import Poems from Clipboard…**. Review the deduplicated preview before saving; everything is backed up automatically and reversible via **Undo Last Import…**.
2. **Single poem**: menu bar seal → **Library Management → Add Poem…**, fill in title, author, era, and body, then save. The poem appears immediately.
3. **Edit JSON**: menu bar → **Library Management → Show Library in Finder**, then edit `my-poems.json` (see [`data/my-poems.example.json`](data/my-poems.example.json)). Poement watches the file and reloads it automatically.

> Foreign poems support optional `translation` and `parallelLines` fields. See entries in [`data/public-poems.json`](data/public-poems.json) for the schema.

---

## Built-in self-tests

The binary includes non-destructive test modes. Combine them with `--library-dir` to avoid touching your real library:

```bash
# Validate schema, parallel lines, batch import & undo, vertical matrix, and balanced rotations
./build/Poement.app/Contents/MacOS/Poement --self-test --library-dir ./data

# Exercise themes, font rendering, Library Browser jump, and RSS in a GUI session
./build/Poement.app/Contents/MacOS/Poement --smoke-test --library-dir ./data

# Read-only GitHub release check: 0 = up to date, 2 = update available, 1 = failed
./build/Poement.app/Contents/MacOS/Poement --check-update
```

---

## Repository layout

```text
.
├── Sources/                     # Swift / AppKit sources (18 files, no third-party runtime deps)
│   ├── main.swift               # Entry point and --self-test / --smoke-test / --benchmark / --check-update
│   ├── AppDelegate.swift        # Menu bar, import coordination, launch at login, About, update check
│   ├── DesktopPoemWindow.swift  # Desktop window, traditional palettes, and hover capsule
│   ├── OutlinedTextView.swift   # Outlined text, seal badge, horizontal typography layout
│   ├── VerticalPoemView.swift   # Native Core Text vertical classical poetry renderer
│   ├── CiStanzaSplitter.swift   # Non-destructive 3-tier Song Ci stanza splitter
│   ├── SeasonalImagery.swift    # Offline 24-solar-term, day-period, and imagery index
│   ├── RotationEngine.swift     # Balanced rotation, seasonal weighting, history, file watching
│   ├── Models.swift             # Library validation, batch write/undo, backups, settings
│   ├── PoemImporter.swift       # Local JSON / TXT / Markdown / clipboard parser & deduplicator
│   ├── ImportPreviewWindow.swift# Batch import preview, default author fill & selection window
│   ├── AddPoemPanel.swift       # Single private poem entry panel
│   ├── FullPoemReaderPanel.swift# Full-poem reader
│   ├── LibraryBrowserWindow.swift # Three-pane library browser, search, author view
│   ├── ImportedFonts.swift      # Custom font import and application
│   ├── Localization.swift       # Chinese/English interface localization
│   ├── UpdateChecker.swift      # GitHub Releases check and version comparison
│   └── UpdatePanel.swift        # Lightweight update-check HUD
├── Resources/
│   ├── Info.plist               # Bundle metadata
│   ├── AppIcon.icns             # Native macOS icon
│   ├── AppIcon-1024.png         # Clean 1024 px icon
│   ├── AppIcon-source.png       # Original artwork for regeneration
│   ├── dmg-background.png       # DMG installer background (1320×840)
│   ├── en.lproj/                # English interface
│   └── zh-Hans.lproj/           # Simplified Chinese interface
├── data/
│   ├── public-poems.json        # 2,448 public-domain poems
│   └── my-poems.example.json    # Private library schema example
├── docs/
│   ├── INSTALL.md               # Bilingual illustrated install and update guide
│   ├── images/
│   │   ├── desktop-showcase.png # Desktop multi-theme showcase screenshot
│   │   ├── library-browser.png  # Three-pane Library Browser screenshot
│   │   ├── import-preview.png   # Batch import & dedup preview screenshot
│   │   └── dmg-window.png       # DMG installer screenshot
│   ├── 外国诗歌目录.md          # 300 foreign poems catalog and source anchors
│   └── 诗歌目录.md              # Modern Chinese poetry catalog
├── scripts/
│   ├── build-dmg.sh             # DMG layout, signing, and integrity checks
│   ├── make-dmg-background.swift# Rice-paper/ink-wash DMG background generator
│   ├── rebuild-app-icon.swift   # Remove halo and rebuild on the native icon grid
│   ├── make-app-icon.sh         # Generate AppIcon.icns
│   └── privacy-scan.sh          # CI privacy guard: copyright, local paths, private files
├── .github/workflows/build.yml  # GitHub Actions build, test, and release
├── build.sh                     # Compile, copy resources, sign, and package
├── LICENSE                      # MIT License
└── THIRD-PARTY-NOTICES.txt      # Third-party poem sources and licenses
```

---

## License

- Application code and original Chinese translations are released under the **[MIT License](LICENSE)**.
- `data/public-poems.json` contains only classical and public-domain works. See **[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt)** for sources and original licenses.
- **Public and private libraries are strictly separated.** This repository does not contain any copyrighted contemporary poetry. Poems you import or add to `my-poems.json` are for personal use; do not redistribute them with the public repository.
