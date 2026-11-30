<div align="center">

<img src="docs/icon.png" alt="Stash" width="128" height="128">

# Stash

**Clipboard history for macOS that stays on your Mac.**

⌥⌘V opens a Liquid Glass panel of everything you've copied — search it, filter it,
pin what matters, hit ↩ and it pastes straight back into the app you were in.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000?style=flat-square&logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
![No dependencies](https://img.shields.io/badge/dependencies-none-4C1?style=flat-square)
![No telemetry](https://img.shields.io/badge/telemetry-none-4C1?style=flat-square)

</div>

---

## What it does

Stash watches the system clipboard and keeps a searchable history. ⌘V stays the
ordinary system paste — Stash never intercepts it, it only ever synthesises one.

**Five categories, sorted automatically.** Text, Links, Images, Files and Colors.
A URL is filed as a link, a `#FF00AA` becomes a colour swatch, a Finder copy keeps its
file identity, and formatting rides along with text instead of splitting it into a
separate bucket.

**Search that finds things.** Case- and diacritic-insensitive substring match across
everything with text, with live result counts per category.

**Pins.** Pinned items sit at the top, are exempt from the history limit and are never
evicted by the image budget.

**A preview pane.** Full-size images, colour swatches with their hex, file lists that
tell you when a path no longer exists, and formatted text rendered the way it will
paste.

## Privacy

Your clipboard never leaves this Mac. No sync, no telemetry, no accounts, no
analytics.

The one outbound request Stash makes is an update check: once per launch it asks the
GitHub releases API whether a newer version exists. It sends nothing but the request
itself. Turn it off in Settings › General › *Check for updates at launch*.

- Content that password managers mark with `org.nspasteboard.ConcealedType` is never
  recorded.
- Transient content (`org.nspasteboard.TransientType`) is skipped.
- You can exclude specific apps by bundle identifier in Settings › Privacy.
- History lives in `~/Library/Application Support/Stash/`. Delete that folder and it
  is gone.

App attribution is best-effort: macOS does not report which app wrote to the
clipboard, so Stash infers it from the frontmost app. A copy made during an app switch
may be attributed to the wrong app.

## Install

With [Homebrew](https://brew.sh):

```bash
brew tap debsnil24/tap
brew trust debsnil24/tap
brew install --cask stash-clipboard
```

The cask is `stash-clipboard` because Homebrew already has an unrelated `stash`.
`brew uninstall --zap --cask stash-clipboard` also deletes your history and settings.

Or download `Stash-<version>.dmg` from [Releases][releases], open it and drag Stash to
Applications.

From 1.2.0 Stash is signed with a Developer ID and notarised by Apple, so it opens like
any other app. It is distributed under the Aeza Innovations developer account, so
macOS shows that name as the developer.

Versions 1.0.0 and 1.1.0 were not notarised. If you install one of those, allow it
once in **System Settings › Privacy & Security › Open Anyway**.

### Permissions

| Permission | Why | When |
|---|---|---|
| Accessibility | Synthesises ⌘V so the selected item pastes into the app you were in | Asked on your first paste. Decline it and Stash still copies the item — you press ⌘V yourself. |
| Login item | Opens Stash at login | Optional, in Settings › General |

## Using it

| Key | Does |
|---|---|
| `⌥⌘V` | Open the panel (rebindable) |
| `↩` | Paste the selected item |
| `⌘1` – `⌘9` | Paste that row directly |
| `↑` `↓` | Move the selection |
| `⌘`/`⇧` click | Select several items |
| `⇧` `↑` `↓` | Extend the selection |
| `⌘⌫` | Delete the selected item(s) |
| `esc` | Clear search, then the category filter, then close |

A single click selects and previews; double-click pastes.

**Pasting several at once.** Select multiple rows and `↩` pastes them as one block —
one paste, one undo step in the target app. They come out in the order you originally
copied them, oldest first, which is the reverse of how the panel lists them. Several
file rows paste as several files, the way Finder does. Images have no text to
contribute, so they are left out and Stash tells you how many. The preview pane shows
the exact block before you paste it.

## Settings

**General** — open at login, update check at launch, paste as plain text, history
limit (50–2000 items), clear history on quit, and **Expiry**: optionally delete
unpinned items once they are older than a set number of days (1–365, off by default).
Stash asks before a change that would delete items straight away.
**Shortcut** — rebind the global hotkey by pressing the combination you want. Stash
warns you when a combination is reserved by macOS or shadows a common app shortcut.
**Privacy** — the excluded-apps list.
**About** — version, update check, credits.

## Limits

- **500 unpinned items** by default, adjustable to 2000. Pinned items are exempt.
- **Optional expiry** after 1–365 days, off by default. Pinned items are exempt.
- **500 MB of images**, oldest evicted first. Pinned images are exempt.
- **32 MB per image**. Anything larger is skipped rather than stored.

## Build from source

Requires macOS 26+ and Swift 6.3+ (Xcode 26). No third-party dependencies.

```bash
git clone https://github.com/Debsnil24/Stash.git
cd Stash
swift test              # unit tests
scripts/make-app.sh     # assembles .build/.../Stash.app
open .build/arm64-apple-macosx/debug/Stash.app
```

`swift run Stash` also works, but the bare executable has no bundle, so the global
hotkey grant and the open-at-login toggle need `scripts/make-app.sh`.

### Testing

| Layer | Command | Covers |
|---|---|---|
| Unit | `swift test` | `StashCoreTests` (capture, store, settings) and `StashTests` (selection, multi-delete, expiry confirmation, update checker, shortcut validation) |
| Store load | `STASH_PERF=1 swift test --filter storeHandlesTenThousandItems` | record, fetch, search, item cap, expiry and delete-all over 10,000 items + 300 images, with time ceilings. Skipped without `STASH_PERF=1` |
| End to end | `scripts/e2e.sh` | A release build driven through its real clipboard, panel and store: capture, categories, concealed and credential filtering, search, paste-to-clipboard, pinned multi-delete, persistence, file permissions. Prints PASS/FAIL per scenario |
| App load | `scripts/load.sh [copies] [interval-ms] [seeded]` | Copies captured vs written at a fast rate, RSS/CPU, panel-open and search times at 2000 items and at 20,000 seeded items |
| CI | `.github/workflows/test.yml` | `swift build` and `swift test` on a `macos-26` runner, on every push and pull request |

The two scripts need no permissions beyond what the terminal already has and never
touch your real history: the app runs from a temporary folder (`STASH_SUPPORT_DIR`)
in test mode (`STASH_E2E=1`), which turns off the global hotkey, the update check,
the Accessibility prompts and ⌘V synthesis, and accepts commands over a distributed
notification. They quit `/Applications/Stash.app` while they run (refusing if it is
set to clear history on quit), then restore your clipboard and relaunch it. The panel
takes keyboard focus for a few seconds while it is open.

### Cutting a release

```bash
scripts/release.sh 1.0.1
```

Stamps the version, runs the tests, builds the app, packages a DMG in `dist/`, then
notarises and staples it. It needs a Developer ID identity and a notarytool keychain
profile (`aeza-notary`, or set `NOTARY_PROFILE`), and stops before building without them.
It also extracts that version's section from [`CHANGELOG.md`](CHANGELOG.md) as the
release notes, and refuses to run if the section is missing — so a release can never
ship notes that disagree with the changelog. It prints the git and `gh release`
commands to finish the job.

### The icon

`Resources/Stash.icns` is generated, not checked in as art:

```bash
swift scripts/make-icon.swift
```

Every shape is a proportion of the canvas, so each size renders natively instead of
being downsampled from one master, and detail drops out deliberately as the canvas
shrinks — at 16 pt only the card stack survives.

## Project layout

```
Sources/StashCore/    capture, classification, storage, settings — no AppKit UI
Sources/Stash/        the app: panel, menu bar, hotkey, paste, settings
Sources/StashSeed/    fills a throwaway history for scripts/load.sh
Tests/                StashCoreTests and StashTests
scripts/              make-icon.swift, make-app.sh, release.sh, e2e.sh, load.sh
docs/                 design spec, implementation plan, audit
```

`StashCore` holds everything testable and has no window code; `Sources/Stash` holds
everything that needs AppKit.

## Docs

- [Design spec](docs/superpowers/specs/2026-07-28-clipboard-manager-design.md)
- [Implementation plan](docs/superpowers/plans/2026-07-28-stash-clipboard-manager.md)
- [Changelog](CHANGELOG.md) — what changed in each version
- [Audit](docs/audit-2026-08-05.md)

---

<div align="center">

Made with ♥ by [Debsnil Samudra](https://github.com/Debsnil24)

</div>

[releases]: https://github.com/Debsnil24/Stash/releases
