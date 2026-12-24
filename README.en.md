# Poement · 片刻 · 诗

[简体中文](README.md) · **English** · [Website: www.poement.com](https://www.poement.com/)

Leave a place for a poem in a corner of your desktop.

Poement is a quiet, lightweight **native macOS desktop poetry reader** (Swift / AppKit). It ships with **2,448 public-domain poems and project translations**, displayed on the desktop wallpaper and rotated gently through the day. No account, no telemetry, no third-party runtime dependencies; the only network request happens when you explicitly choose **Check for Updates…**.

![Poement desktop hero](docs/images/showcase/01-desktop-hero.png)

## Download & Install

- **DMG (recommended)**: [download the universal DMG](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.dmg), open it, and drag **Poement** into Applications.
- **Homebrew** (Homebrew 7 requires trusting the third-party tap once):

  ```bash
  brew trust --cask panda-star357/tap/poement
  brew install --cask panda-star357/tap/poement
  ```

- Also available as [PKG](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.pkg) or [ZIP](https://github.com/panda-star357/poement/releases/latest/download/Poement-macos-universal.zip).
- Requirements: macOS 14.0 (Sonoma) or later; Apple Silicon and Intel are both supported.
- First launch and upgrade instructions: [Install & Update](docs/INSTALL.md). The app is ad-hoc signed; the installer is not Developer ID signed or Apple notarized. Verify `SHA256SUMS.txt`.

## Interface Showcase

### 1. Desktop Hero

![Desktop hero](docs/images/showcase/01-desktop-hero.png)

### 2. Six Themes

No-frame Ink, Frosted Glass, Warm Paper, Moon White, Celadon, and Night Ink, with light/dark appearance switching.

![Six themes](docs/images/showcase/02-six-themes.png)

### 3. Vertical Five- and Seven-Character Verse

Classical five- and seven-character poems use native Core Text vertical layout (right-to-left columns and vertical punctuation), keeping the original card geometry, colophon, and seal.

![Vertical layout](docs/images/showcase/03-vertical-layout.png)

### 4. New Three-Pane Library Browser

Browse by category, author, favorites, recent/unread, private excerpts, and Manage sections, with full-text search, batch actions, context menus, and undo.

![Library browser](docs/images/showcase/04-library-browser.png)

### 5. Private Excerpts

Drag-select text directly on the desktop poem card, in the full reader, or in the library reader, then right-click **Extract Selection** to save an exact text snapshot.

![Private excerpts](docs/images/showcase/05-private-excerpts.png)

### 6. Revisit Past Excerpts

Off by default. When explicitly enabled, previously saved lines occasionally return to the desktop card. The quote is the visual center while title, author, translator, and excerpt season step back into a restrained source attribution.

![Revisit past excerpts](docs/images/showcase/06-revisit-excerpt.png)

### 7. Foreign Poetry in Parallel

300 foreign poems support line-by-line Chinese/English parallel, Chinese-only, and original-only display modes.

![Foreign parallel text](docs/images/showcase/07-foreign-parallel.png)

### 8. DMG Installer Window

![DMG installer window](docs/images/showcase/08-dmg-install.png)

## Core Features

### Select, Look Up, and Extract Directly on the Desktop Card

- **Direct drag selection, no key or mode**: drag the mouse over the desktop poem body; works whether the card position is locked or unlocked.
- **Double-click a word, triple-click a sentence**: double-click selects a natural word — Chinese uses system tokenization with common-word merging (no fixed character cap), English selects the whole word, and unsegmentable text falls back to a single character without splitting composed characters. Triple-click selects a whole poetic sentence; holding the third click and dragging expands sentence by sentence forward or backward and retracts. Sentences follow poetic lines and punctuation, not screen soft wraps; vertical columns read right to left and top to bottom, cross-column selections keep line breaks, bilingual text separates original and translation, and blank lines are skipped.
- **Unlocked drag boundaries**: when unlocked, dragging the body only selects text and never moves the card; dragging blank/background space moves and remembers the position.
- **Selection context menu**: right-clicking a selection keeps it and offers **Extract Selection**, **Copy**, and **Look Up**; Look Up uses the native macOS dictionary with no network lookup or new dependency.
- **Blank / no selection**: right-clicking without a selection or on blank space still shows the original desktop card menu.
- **What you see is what you select**: horizontal text, right-to-left vertical columns, bilingual parallel text, cross-line/cross-column and reverse drags, scrolled long poems, and composed characters are supported. Only visible body text is included — never title, seal, decorations, or soft wraps — while meaningful line breaks and punctuation are preserved.
- **Revisit excerpt cards**: old excerpt cards only offer **Copy** and **Look Up**; they are never treated as the underlying poem for another extraction.
- **Stable interaction**: rotation is paused while dragging a selection or while its menu is open, then returns to its previous paused/rotating state. Changing poems or losing focus clears the old selection; selections never cross poems. No persistent buttons or new settings.

### Pin the Current Poem with the Desktop Paperclip

- **Revealed on hover, pinned on click**: hovering the desktop poem card reveals a native paperclip in the top-right tool area; clicking it pins the current poem until manually unpinned. It reuses the existing **Pin Current Poem** state, stays in sync with menu-bar timed/today pins and expiry, and adds no settings.
- **Quietly always visible while pinned**: when pinned, the paperclip remains subtly visible and can be clicked directly to unpin; the previous, next, favorite, and copy buttons still appear only on hover. When hover expands, the paperclip aligns with the four buttons on the same row and keeps its position, so approaching from outside the card never makes the target jump; it works whether the card position is locked or unlocked.
- **No reading disruption**: the paperclip and tool row keep reasonable top and right margins, move no body text, do not squeeze the title, never cover the title, seal, favorite button, or selected text, and do not change the card size. On narrow cards, the secondary pin hint in the eyebrow is hidden or gracefully truncated (never left as a dangling bracket or symbol), with the full pin timing shown in the paperclip tooltip.
- **Unpin and rotation**: clicking the paperclip again, manually moving to the next poem, or timed/today pin expiry clears the pin and restores the normal rotation interval; if rotation was already paused by the setting, it stays paused. Existing hover, scroll, and selection pause semantics are unchanged.
- **Eligible states**: revisit excerpt cards, empty/no-poem states, and recovery hints do not show the paperclip, so the underlying poem cannot be pinned by mistake.

### Library & Languages

- **2,448 public-domain poems**: 1,688 classical Chinese poems, 460 modern Chinese poems and prose poems, and 300 foreign poems by 33 poets, initialized locally on first launch and fully offline.
- **Translation credits**: of the 300 foreign poems, 286 are new AI-assisted translations (not classic human translations and not human-proofread), 9 are project self-translations with unspecified tooling, and 5 are Zheng Zhenduo's 1922 *Stray Birds* translations.
- **Private library**: batch import JSON / TXT / Markdown or clipboard text with deduplication preview and per-batch undo; add single poems or edit `my-poems.json` manually.

### Typography & Six Themes

- Six themes: No-frame Ink, Frosted Glass, Warm Paper, Moon White, Celadon, and Night Ink, with optional light/dark system appearance switching.
- Ci stanza splitting, native Core Text vertical layout for five- and seven-character verse, horizontal centered layout, minimal mode, and imported TTF/OTF/TTC/OTC fonts registered only inside Poement.

### Rotation & Daily Interaction

- Persistent 300-poem deduplication, last-5-author deduplication, and 100-step history; authors weighted by the square root of eligible poem count; equal mix, recommended mix, or custom category weights.
- Offline seasonal selection using the 24 solar terms and seven day/night periods, with no location or network dependency.
- Long-poem desktop excerpt and full reader (with native Look Up and Extract Selection), direct scrolling, temporary pin (menu bar or desktop paperclip), hover/scroll pause, and hover quick controls.

### Library Management

- **Favorites**: unfavorite/refavorite, single and batch actions, ⌘Z undo, compatible with historical and default favorites.
- **Exclude / Hide**: public and private poems can be logically excluded or hidden without changing `public-poems.json` bytes; both can be restored by stable ID.
- **Private-poem Trash**: single/batch move with field- and order-preserving restore; permanent deletion and emptying Trash require explicit confirmation (Cancel is default; Esc/Return cancel), and destructive actions are visually distinguished.
- **Native list interaction**: with two or more rows selected, the right pane shows a soft centered “N Poems Selected / Right-click to manage the selected poems” summary and hides single-poem buttons; selecting one row restores the reader and actions. Search, reload, empty selection, cross-category, undo, Trash, and Excerpts pages are covered.

### Private Excerpts & Revisit Past Excerpts

- Excerpts store exact text snapshots; only line endings are normalized, never leading/trailing indentation or newlines. Snapshots remain readable and copyable after source edits, retitling, or deletion.
- **Revisit Past Excerpts** is off by default. When enabled, eligible excerpts appear only during normal mixed automatic rotation. The desktop excerpt card centers the quote, preserves snapshot punctuation/newlines/whitespace, adds no decorative quotation marks, and scrolls when needed.

### Installation & Updates

- Styled DMG drag-to-Applications window, PKG, ZIP, and Homebrew Cask.
- In-app update check: menu bar seal → **About Poement → Check for Updates…**, reading only the latest stable GitHub release on explicit request.

## Privacy, Data & Library Notes

- **Local only**: no account, no telemetry, no ads, no third-party runtime dependencies. The only network path is the manual **Check for Updates…** action.
- **Local data directory** `~/Library/Application Support/PianKeShi/`: `public-poems.json`, `public-library-state.json`, `public-library-upgrade.json` (only after an interrupted upgrade), `public-library-backups/`, `my-poems.json`, `excerpts.json`, `revisit-state.json`, `settings.json`, `favorites.json`, `reading-state.json`, `last-import.json`, `poem-preferences.json`, `recycle-bin.json`, `backups/`, `Fonts/`, `THIRD-PARTY-NOTICES.txt`, and related files. See [Development](docs/DEVELOPMENT.md) for the directory and file map.
- **Public-library upgrade boundary**: the public library has its own revision, SHA-256, entry count, and ID-set manifest. It upgrades automatically only when the current file bytes exactly match a known official old revision; manual edits, unknown versions, corrupt files, symlinks, the legacy Übersicht directory, and custom directories are preserved. Consequently a customized public library with personal additions or edits does not receive future official corrections automatically and requires manual merging; this release does not implement a three-way merge.
- **Upgrade reliability**: backups use time-first names while remaining compatible with legacy hash-first names, and latest lookup and retention share one chronological order. Upgrades keep pre-write backup, staging, atomic replace, read-back verification, and rollback; interrupted transactions are recovered before new work or manual reinstall (force never bypasses an unsafe state). Old-backup cleanup runs only after a successful commit and cannot turn a committed upgrade into a rollback.
- **Private data protection**: private library, favorites, reading history, settings, private excerpts, Trash, and import records are independent of public-library upgrades. Unfavoriting, hiding, deleting a source poem, or emptying Trash never cascade-deletes private excerpts.
- **Content & translations**: 286 AI-assisted translations are not human-proofread; the `𡱰` glyph rests on digital transcriptions and glyph structure pending print/critical-edition verification; seven Tang poems retain other variants as provided. See [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt) and [library corrections](docs/LIBRARY-CORRECTIONS-1.6.1.md).
- **Signing & notarization**: the app is ad-hoc signed; installers are not Developer ID signed or Apple notarized. Verify the official release page and `SHA256SUMS.txt`.

## Usage & Development Docs

- [Install & Update (bilingual)](docs/INSTALL.md)
- [v1.7.3 Release Notes](docs/RELEASE-NOTES-1.7.3.md) · [v1.7.2 Release Notes](docs/RELEASE-NOTES-1.7.2.md) · [v1.7.1 Release Notes](docs/RELEASE-NOTES-1.7.1.md) · [v1.7.0 Release Notes](docs/RELEASE-NOTES-1.7.0.md) · [v1.6.1 history](docs/RELEASE-NOTES-1.6.1.md)
- [How Poement began (中文)](docs/STORY.md) · [Contributors and AI collaboration](docs/CONTRIBUTORS.md)
- [Development, build, tests, and repository layout](docs/DEVELOPMENT.md)
- [Library corrections](docs/LIBRARY-CORRECTIONS-1.6.1.md) · [Vertical layout notes](docs/VERTICAL-LAYOUT-1.6.1.md)
- [Third-party notices](THIRD-PARTY-NOTICES.txt) · [MIT License](LICENSE)

## License & Copyright

- Application code and project-authored Chinese translations are released under the [MIT License](LICENSE).
- `data/public-poems.json` contains classical poetry, historical public-domain originals, project self-translations, and new AI-assisted translations; see [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt) for third-party sources and translation scope. The MIT license on code does not automatically cover third-party translator works.
- Five Zheng Zhenduo 1922 *Stray Birds* translations keep their original attribution and source and are not project MIT translations.
- Public library and private collection stay strictly separate: the repository contains no in-copyright contemporary poems; poems you import or enter into your local `my-poems.json` are for personal reading only and must not be redistributed with public repositories.
