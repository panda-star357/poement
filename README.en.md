# Poement · 片刻 · 诗

**English** · [简体中文](README.md)

A quiet, offline poetry reader for your Mac desktop, built with Swift and AppKit.

Poement makes **no network requests, has no account system, no telemetry, and no third-party runtime dependencies** — except when you explicitly choose **Check for Updates…**. It ships with **2,448 public-domain poems and project translations**, rendered directly on your desktop wallpaper and rotated over time.

**Download:** [DMG (Universal)](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.dmg) · [Homebrew](#option-2-homebrew) · [Bilingual install guide](docs/INSTALL.md) · [What's new in v1.7.0](#whats-new-in-v170)

![Poement desktop cards showcase: Traditional Vertical Celadon, Song Ci Night Ink, and Bilingual Warm Paper](docs/images/desktop-showcase.png)

> **Interface language**: The status-bar menu **Interface Language** offers a single-choice list: **System Default**, **简体中文**, and **English**. New installs follow the system language; upgrades keep any existing macOS per-app language chosen for Poement in **System Settings → General → Language & Region → Applications**. Choosing **System Default** removes the old Poement app-domain language override so the system language truly applies again. The preference is stored only in Poement’s own app domain, never in the global system language or another app. A language change takes effect after restart, with a clear prompt and a Later option; it never changes poem text, translations, seals, reading mode, or data. [Language menu](docs/images/interface-language-menu.png)
> Originally named PianKeShi. To keep existing libraries, favorites, history, and login items working, the app keeps the same bundle identifier and data directory. Quit the old version before upgrading; if you used Launch at Login, turn it off in the old version first, then enable it again in the new one.

---

## What's New in v1.7.0

**Excerpts & Rediscovery**

- **Favorites management**: cancel any previously favorited poem directly in Favorites, without showing it on the desktop first. Single/batch unfavorite, ⌘Z undo, and restart persistence are supported. Historical manual favorites, default favorites, and explicit unfavorites remain compatible; cancelling a default favorite no longer rebounds.
- **Exclude from rotation**: public and private poems can be excluded. Excluded works remain searchable, readable, favoritable, excerptable, and manually displayable, but never enter an automatic rotation pool. Restore one or many at any time.
- **Hide this poem**: public poems are hidden logically; `public-poems.json` is never modified. Hidden poems disappear from ordinary lists, search, authors, favorites, recent, unread, counts, and automatic rotation. Restoring keeps favorites/exclusions, and hidden state survives public-library upgrades.
- **Private recycle bin**: move one or many private poems to Trash and restore after restart. Restore preserves all original fields, unknown extension fields, stable identity, and original order. A same-ID conflict cancels the restore and keeps the Trash item. Permanent delete and empty Trash require explicit confirmation, default to cancel, and let Esc exit safely.
- **Native batch operations**: ⌘-click, Shift-click, ⌘A for the current filtered results, context menus, and ⌘Z undo. Menus show accurate counts; mixed public/private selections disable deletion with an explanation. Targets are frozen by stable identity so background refreshes or rotation cannot affect another poem.
- **Collapsible Manage group**: the sidebar adds Manage → Excluded / Hidden / Trash with real counts, search, viewing, and restore.
- **Desktop context menu**: a normal card offers favorite, exclude, hide, copy, open full reader, and open library. An excerpt card only offers excerpt actions. No delete or empty action is available on the desktop.
- **RC2 fixes**: disabling Revisit Past Excerpts now persists before the card is restored and stays off after restart; concurrent external saves during a public-library upgrade are never rolled back over the user's bytes; privacy scans cover `.excerpts.json.tmp.*`, `.revisit-state.json.tmp.*`, `excerpts-*.json` backups and other atomic-write forms; excerpts keep leading/trailing indentation and newlines and are verified by full bytes and full content.
- **RC4 interface polish**: the library management context menu now uses native section headers and monochrome symbols. Single selection shows the poem title (truncated after 16 characters); multi-selection shows **N Poems Selected**. Favorites, rotation, and visibility each show one action when uniform or two subset actions when mixed. **Move to Trash…** stays in the final group and is disabled with a reason for public or mixed selections. Confirmation dialogs distinguish selected deletion from emptying Trash and show the hidden-by-filter count when relevant, with **Cancel** as default and **Delete Permanently** as the destructive button. The Rotation Strategy submenu is split into **Category Mix**, **Selection**, and **Private Excerpts**, with shorter names, subtitles, and tooltips. Copy, icons, and states were verified in real window captures in Chinese/English and light/dark appearances.
- **In-app interface language**: The status-bar menu adds an **Interface Language** submenu with three single-choice items: System Default, 简体中文, and English. New users follow the system language; upgrades keep an existing macOS per-app language override for Poement. Choosing System Default removes the old Poement app-domain `AppleLanguages` override so the real system language applies. The preference is stored only in Poement’s own app domain (compatible with macOS per-app language settings), never globally or in another app. A change prompts for a later restart instead of quitting automatically, and poem text, translations, seals, reading mode, and data stay unchanged.
- **Independent excerpts**: unfavoriting, hiding, deleting the source, undoing an import, or emptying Trash never cascades into private excerpts. Excerpts whose source is hidden, excluded, or deleted never appear through Revisit Past Excerpts.
- **System Look Up cross-checks**: all four combinations — full reader Chinese/English and library reader Chinese/English — were exercised against the native Look Up menu, a real dictionary window, and definitions. The final run used `serviceFallback=false` for all four. Screenshots: [full reader Chinese](docs/images/lookup-full-reader-chinese.png) · [full reader English](docs/images/lookup-full-reader-english.png) · [library Chinese](docs/images/lookup-library-browser-chinese.png) · [library English](docs/images/lookup-library-browser-english.png).
- **Preserved features**: safe public-library upgrades, JSON hot reload, library corrections, offline quality checks, translation disclosure, private excerpts, Revisit Past Excerpts, system Look Up, vertical layout, batch import/undo, long-poem reading, rotation, and all themes. The public-library revision remains `2026.12.1`; all 2,448 public IDs are unchanged.

Management screenshots: [multi-select browser](docs/images/management-multi-select-browser.png) · [multi-select context menu](docs/images/management-multi-select-menu.png) · [Excluded](docs/images/management-excluded.png) · [Hidden](docs/images/management-hidden.png) · [Trash](docs/images/management-trash.png) · [permanent-delete confirmation](docs/images/management-confirm-empty-trash.png)

Full release notes: [docs/RELEASE-NOTES-1.7.0.md](docs/RELEASE-NOTES-1.7.0.md)

---

## What's New in v1.6.1

- **Independent public-library revision & safe upgrades**: The public library now has its own revision (`2026.12.1`) and a bundled manifest with SHA-256, entry count, ID-set hash, and known official old-library hashes. It upgrades automatically only when the current bytes exactly match a known official older revision. Manual edits, unknown revisions, corrupt files, symlinks, legacy Übersicht directories, and custom directories are never silently overwritten.
- **Recoverable upgrades**: A verified backup is created first, followed by same-volume staging, atomic replacement, and read-back validation. Failures roll back automatically; interrupted upgrades are completed or recovered on the next launch. Your private library, favorites, reading history, settings, and import-undo record are untouched.
- **Hot-reload fix for hand-edited JSON**: `public-poems.json` and `my-poems.json` are now watched for in-place writes, atomic replacements, delete/recreate, and directory recovery. Changes are detected by content hash rather than modification time. Invalid JSON keeps the last valid content and recovers on the next valid save.
- **Library corrections**: Fixed the U+FFFD corruption in Huang Tingjian's *Gudi Ling* (restoring `𡱰`, U+21C70), restored missing `于` characters in Lu Xun's *The Shadow's Farewell* and Dai Wangshu's *A Little Talk in the Woods* and *Homesickness for the Sky*, and removed editorial single-character brackets from seven Tang poems while retaining literary variants. See the [correction record](docs/LIBRARY-CORRECTIONS-1.6.1.md).
- **Offline library quality gate**: `scripts/check-library.py` now blocks invalid JSON, empty required fields, duplicate IDs, U+FFFD/U+FFFF, single-character brackets, inconsistent parallel lines, and manifest hash/count/ID-set mismatches. Variants, all-caps titles, and bracketed translator notes are reported only, never auto-rewritten.
- **Accurate translation disclosure**: Of the 300 foreign poems, 286 are AI-assisted new translations, 9 are project self-translations (the metadata does not name the tool), and 5 are Zheng Zhenduo's 1922 *Stray Birds* translations. The app no longer describes all 300 as AI translations or the 9 as human-reviewed. No foreign poem was retranslated in this release.
- **Private excerpts**: Select poem text in the full reader or library reader, then right-click **Extract Selection**. A new **Private Excerpts** sidebar sits next to **Favorites** with search, copy-original, go-to-source, remove, and undo-remove. Excerpts live in a separate `excerpts.json` and keep their original text snapshot even if the source poem is revised, retitled, retranslated, or deleted. [Screenshot](docs/images/private-excerpts.png)
- **Revisit Past Excerpts (off by default)**: Enable under **Rotation & Scope → Rotation Strategy**. Only normal mixed automatic rotation is eligible: the excerpt must be at least 7 days old and at least 20 normal automatic changes must have completed; each natural switch has a 5% chance, at most one excerpt per local day and no repeat of the same excerpt within 30 days. Launch, wake compensation, manual next/previous, history browsing, search selection, and library reloads never trigger it. [Screenshot](docs/images/desktop-excerpt.png)
- **Vertical layout refinement**: Title and body move down together by 8 pt at body size 20, reusing the existing lower margin; the top margin is slightly wider than the bottom, while the colophon, seal, and favorite heart keep their lower-left anchors. Window position, user right/top, font size, tracking, card width, and horizontal layout are unchanged. See the [vertical layout record](docs/VERTICAL-LAYOUT-1.6.1.md) and [before/after comparison](docs/images/vertical-before-after.png).
- **System Look Up verified**: Both reader text views are selectable; the native **Look Up** context-menu item was exercised on a real macOS window and opens the system dictionary with definitions. The same context menu adds **Extract Selection**; no custom dictionary or network lookup was added. Screenshots: [full reader](docs/images/lookup-full-reader-chinese.png) · [library browser](docs/images/lookup-library-browser-english.png).

Full release notes: [docs/RELEASE-NOTES-1.6.1.md](docs/RELEASE-NOTES-1.6.1.md)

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
- **2,448 works in the bundled public library** (including project translations; initialized locally on first launch and works offline):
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
├── public-poems.json            # 2,448 public-domain poems (revision 2026.12.1)
├── public-library-state.json    # installed revision, SHA-256, upgrade state
├── public-library-upgrade.json  # recovery journal (only during/after an interrupted upgrade)
├── public-library-backups/      # public-library pre-upgrade backups (separate from private backups)
├── my-poems.json                # your private library (starts as [])
├── excerpts.json                # private excerpts (original text snapshots, source, time)
├── revisit-state.json           # revisit day limit, cooldowns, and counters (no excerpt text)
├── settings.json                # appearance, typeface, rotation, position
├── favorites.json               # favorites
├── reading-state.json           # recent history, 300-poem dedup, pin state
├── last-import.json             # last batch import record (for batch undo)
├── backups/                     # automatic private/excerpt backups & pre-restore snapshots
├── Fonts/                       # imported custom fonts (app-local)
└── THIRD-PARTY-NOTICES.txt      # sources, translation composition, and licenses
```

The public library upgrades automatically only when its current bytes exactly match a known official older revision. If you edited `public-poems.json`, Poement keeps your version and shows its status under **Library Management → Public library**. An explicit replacement is available and always creates a backup first.

### Add or import private poems

1. **Batch import (recommended)**: menu bar seal → **Library Management → Import Poems from Files…** (multi-select JSON / TXT / Markdown) or **Import Poems from Clipboard…**. Review the deduplicated preview before saving; everything is backed up automatically and reversible via **Undo Last Import…**.
2. **Single poem**: menu bar seal → **Library Management → Add Poem…**, fill in title, author, era, and body, then save. The poem appears immediately.
3. **Edit JSON**: menu bar → **Library Management → Show Library in Finder**, then edit `my-poems.json` (see [`data/my-poems.example.json`](data/my-poems.example.json)). Poement watches in-place writes, atomic replacements, delete/recreate, and directory recovery, then hot-reloads automatically. Edits to `public-poems.json` are also reflected immediately, but they never trigger an automatic overwrite.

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

v1.7.0 library-specific checks (all isolated or read-only):

```bash
# Library quality, translation-source statistics, and manifest integrity
python3 scripts/check-library.py \
  --expect-total 2448 \
  --expect-foreign 300 \
  --expect-credit "本组件新译（AI 辅助，非既有名家译本）=286" \
  --expect-credit "本组件自译（非出版译文）=6" \
  --expect-credit "本组件自译=3" \
  --expect-credit "郑振铎（1922年译本）=5"

python3 scripts/verify-library-manifest.py

# Prove the quality gate rejects deliberately bad samples
./scripts/test-library-check.sh

# Real v1.6.0 upgrade matrix: fresh, same revision, manual edit, corrupt,
# legacy Übersicht, custom directory, newer/unknown, backup/write/read-back
# failures, interrupted upgrade recovery, and symlinks
./scripts/test-library-upgrade.sh

# In-place writes, repeated atomic replacements, delete/recreate, same-length
# same-mtime edits, invalid-then-valid saves, and rapid saves
./scripts/test-library-watch.sh

# Real default startup path (no --library-dir; injected temporary app-support root)
./scripts/test-default-startup.sh

# Private excerpts: original/translation/parallel, rare characters, cross-line,
# duplicate, source edit/delete, remove/undo, corrupt/write failures, revisit boundaries
./scripts/test-excerpt.sh

# RC2 regressions: settings persistence, concurrent upgrade safety, privacy temp files,
# byte-exact excerpt round trips
./scripts/test-rc2.sh

# Management: favorites, batch unfavorite, exclusion, hiding, Trash, conflicts, restart,
# multi-select, context menus and undo
./scripts/test-management.sh

# Privacy bad samples and same-named files inside unpacked artifacts
./scripts/test-privacy-scan.sh

# Real system Look Up menu and dictionary panel (local GUI + system dictionary; saves screenshots)
./scripts/test-lookup.sh
```

---

## Repository layout

```text
.
├── Sources/                     # Swift / AppKit sources (26 files, no third-party runtime deps)
│   ├── main.swift               # Entry point and --self-test / --smoke-test / --benchmark / --check-update
│   ├── AppDelegate.swift        # Menu bar, imports, public-library status, excerpts, launch at login, updates
│   ├── PublicLibraryManager.swift # Public-library manifest, version detection, safe upgrade, backup, rollback, recovery
│   ├── PoemExcerpts.swift       # Excerpt model, snapshots, safe excerpts.json writes, context menu
│   ├── LibrarySelfTests.swift   # --library-upgrade-test / --library-watch-test isolated tests
│   ├── ExcerptSelfTests.swift   # --excerpt-test snapshots, source edits/deletes, revisit boundaries
│   ├── LookupSelfTest.swift     # --lookup-test real system Look Up menu and dictionary panel
│   ├── DesktopPoemWindow.swift  # Desktop window, traditional palettes, and hover capsule
│   ├── OutlinedTextView.swift   # Outlined text, seal badge, horizontal typography layout
│   ├── VerticalPoemView.swift   # Native Core Text vertical classical poetry renderer
│   ├── CiStanzaSplitter.swift   # Non-destructive 3-tier Song Ci stanza splitter
│   ├── SeasonalImagery.swift    # Offline 24-solar-term, day-period, and imagery index
│   ├── RotationEngine.swift     # Balanced rotation, seasonal weighting, history, file/directory watching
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
│   ├── public-poems.json        # 2,448 public-domain poems (revision 2026.12.1)
│   ├── public-library-manifest.json # SHA-256, entry count, ID set, known official revisions
│   └── my-poems.example.json    # Private library schema example
├── docs/
│   ├── INSTALL.md               # Bilingual illustrated install and update guide
│   ├── LIBRARY-CORRECTIONS-1.6.1.md # Correction record, sources, and remaining risks
│   ├── VERTICAL-LAYOUT-1.6.1.md # Vertical layout, top/bottom margins, before/after measurements
│   ├── RELEASE-NOTES-1.6.1.md   # Bilingual 1.6.1 release notes draft
│   ├── RELEASE-NOTES-1.7.0.md   # Bilingual 1.6.0 → 1.7.0 release notes
│   ├── images/
│   │   ├── desktop-showcase.png # Desktop multi-theme showcase screenshot
│   │   ├── library-browser.png  # Three-pane Library Browser screenshot
│   │   ├── private-excerpts.png # Private Excerpts browse/search/copy/source/remove
│   │   ├── desktop-excerpt.png  # Revisit Past Excerpts desktop card
│   │   ├── lookup-full-reader-chinese.png # Full reader system Look Up
│   │   ├── lookup-library-browser-english.png # Library browser system Look Up
│   │   ├── vertical-before-after.png # Celadon · Kaiti · body20 · title22 comparison
│   │   ├── vertical/            # Xiangsi, Fengqiao, Chunwang before/after singles
│   │   ├── import-preview.png   # Batch import & dedup preview screenshot
│   │   ├── library-glyph-21c70.png # U+21C70 glyph, fallback, horizontal/vertical check
│   │   └── dmg-window.png       # DMG installer screenshot
│   ├── 外国诗歌目录.md          # 300 foreign poems catalog and source anchors
│   └── 诗歌目录.md              # Modern Chinese poetry catalog
├── scripts/
│   ├── build-dmg.sh             # DMG layout, signing, and integrity checks
│   ├── make-dmg-background.swift# Rice-paper/ink-wash DMG background generator
│   ├── rebuild-app-icon.swift   # Remove halo and rebuild on the native icon grid
│   ├── make-app-icon.sh         # Generate AppIcon.icns
│   ├── privacy-scan.sh          # CI privacy guard: copyright, local paths, private files
│   ├── check-library.py         # Offline quality, translation-source stats, manifest check
│   ├── verify-library-manifest.py # Build/CI check that manifest matches shipped files
│   ├── generate-library-manifest.py # Rebuild known-official list from real Git-tag bytes
│   ├── test-library-check.sh    # Prove the quality gate rejects bad samples
│   ├── test-library-upgrade.sh  # Real v1.6.0 upgrade, fault injection, interrupted recovery
│   ├── test-library-watch.sh    # In-place write, atomic replace, delete/recreate hot-reload test
│   ├── test-default-startup.sh  # Default startup path without --library-dir
│   ├── test-excerpt.sh          # Excerpt snapshots, remove/undo, revisit boundaries
│   ├── test-lookup.sh           # Real system Look Up menu and dictionary panel
│   ├── test-interface-language.sh # Isolated language domain, cross-process restart, system default
│   ├── test-interface-language-appdomain.sh # Real app-domain and real-menu language test on a random-bundle-ID copy
│   └── test-foreground-mouse.sh # Best-effort real foreground mouse/keyboard automation (needs unlocked session)
├── .github/workflows/build.yml  # GitHub Actions build, test, and release
├── build.sh                     # Compile, copy resources, sign, and package
├── LICENSE                      # MIT License
└── THIRD-PARTY-NOTICES.txt      # Third-party sources, translation composition, and licenses
```

---

## Foreign translation sources (v1.7.0)

The 300 foreign poems break down as follows. Counts come from each entry's `translationCredit`, not a blanket "all AI" label.

| Source | Count | Notes |
|---|---:|---|
| AI-assisted new translations | 286 | `本组件新译（AI 辅助，非既有名家译本）`; not existing named translators' published versions, not professionally human copy-edited, provided under the package MIT license |
| Project self-translations (tool not specified) | 9 | 6 entries tagged `本组件自译（非出版译文）` plus 3 tagged `本组件自译`; metadata does not name the tool or workflow and does not claim human review |
| Zheng Zhenduo 1922 translation | 5 | *Stray Birds* 1, 6, 82, 120 and 193; attribution and source retained; not a project MIT translation |
| **Total** | **300** | 299 have `parallelLines`; Matsuo Basho's *Old Pond* has no such field and is presented as a three-part whole-poem rendering |

No foreign poem was retranslated in this release, and no modern translation was copied from the web. See **[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt)** for the full source, territorial, and license boundaries.

---

## License

- Application code and project-authored Chinese translations are released under the **[MIT License](LICENSE)**.
- `data/public-poems.json` contains classical poetry, historical public-domain originals, project self-translations, and AI-assisted new translations. See **[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt)** for sources, translation composition, and license scope. The MIT code license does not automatically cover third-party translations.
- The five Zheng Zhenduo 1922 *Stray Birds* translations retain their attribution and source and are not project MIT translations. Their status is assessed under the terms in mainland China and the United States; other jurisdictions may differ.
- **Public and private libraries are strictly separated.** This repository does not contain any copyrighted contemporary poetry. Poems you import or add to `my-poems.json` are for personal use; do not redistribute them with the public repository.
