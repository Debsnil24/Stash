# Changelog

All notable changes to Stash are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and
Stash uses [semantic versioning](https://semver.org/spec/v2.0.0.html).

`scripts/release.sh` reads the section matching the version it is cutting and uses it
as the GitHub release notes, so this file is the single source of truth — if a version
has no section here, the release stops rather than shipping empty notes.

## [Unreleased]

## [1.2.1] - 2026-11-30

### Changed

- **Copying stays fast however long your history gets.** Saving a copy no longer
  re-reads your whole history, so it takes a few milliseconds whether you keep 50 items
  or 20,000 pinned ones, and Stash no longer spikes the CPU while you copy.
- **The panel opens and searches instantly on large histories.** Stash keeps the list in
  memory instead of reloading it from disk on every open and every keystroke.
- **Less memory for formatted copies.** Large formatting (rich text from web pages and
  documents) is kept in files beside the history and loaded only for the items you
  are looking at. Your existing history carries over unchanged.

## [1.2.0] - 2026-11-30

### Added

- **Clipboard item expiry.** Settings › Expiry can delete items older than a set number
  of days (1–365, with week and month presets). Pinned items are never expired. It is
  off by default, so updating does not delete anyone's history, and turning it on
  warns you before anything is removed. Stale items are swept at launch and once a day.

### Fixed

- **One-time codes no longer land in Colors.** A bare six- or eight-digit code is valid
  hex, so OTPs were being filed as colour swatches. Without a `#`, a string now needs at
  least one a–f letter to count as a colour. `#112233` still works; `112233` is now text.
- **The expiry presets now apply** when clicked.
- **No more scroll jump** when right-clicking a row or showing very long text.
- **Search then ↩ pastes the top result.** The selection used to keep its old row
  number when the list changed, so ↩ could paste the wrong item.
- **Panel shortcuts stay in the panel.** ↩, esc, the arrows and ⌘1–9 no longer act
  while you type in Settings or an alert.
- **Paste problems are shown where you can see them**, in a small notice by the
  pointer, instead of in the panel that has just closed.
- **"Clear history now…" asks first**, and deleting several selected items keeps the
  pinned ones.
- **The global shortcut needs ⌘, ⌥ or ⌃.** A Shift-only shortcut would have fired on
  every capital letter you typed.
- **The selected row is readable**, and the hidden pin button no longer catches
  clicks meant for the row.
- **The Privacy pane no longer claims Stash has no network code** — the optional
  update check is the one request it makes.

### Security

- **Notarised by Apple and built with the hardened runtime.** Stash is signed with a
  Developer ID, so it opens with a normal double-click, and other processes can no
  longer inject code into it to borrow its Accessibility permission. macOS shows Aeza
  Innovations as the developer.
- **More private copies are skipped:** markers used by 1Password, KeeWeb and other
  password tools, plus text that is clearly a secret (AWS access keys, private-key
  blocks, GitHub tokens).
- **Whatever is on the clipboard when Stash starts is no longer recorded.**
- **Paste only goes to the app you opened the panel from.** If another app has come
  to the front, Stash leaves the item on the clipboard and tells you instead.
- **History is owner-only and is scrubbed on delete:** the folder is 0700 and files
  0600, it is excluded from Time Machine, deleted text is flushed out of the database
  journal, and set-aside corrupt histories are removed with the rest.
- **Crafted clipboard content can no longer hang or crash Stash:** images are checked
  for size and frame count before decoding, rich text is capped, and the preview only
  makes http and https links clickable.
- **A copied file path containing a line break is not recorded**, so it cannot paste
  as a different file.

### Changed

- **Tests:** unit tests for the app itself, CI on every push, a self-driving
  end-to-end suite and load tests. See *Testing* in the README.

## [1.1.0] - 2026-08-05

### Added

- **Paste several items at once.** ⌘-click or ⇧-click to select multiple rows, then ↩
  pastes them as one block — one paste, so one undo step in the app you paste into.
  They come out in the order you originally copied them, oldest first. ⇧↑/⇧↓ extends
  the selection by keyboard, and ⌘⌫ deletes everything selected.
  - Several file rows paste as several files, the way Finder does.
  - Images have no text to join, so they are left out and Stash tells you how many
    rather than quietly pasting fewer items than you picked.
  - The preview pane shows the exact block before you paste it.
- **A settings button in the panel**, next to the search field, and ⌘, to match.
- **Open Stash at login**, in Settings › General.
- **Check for updates**, at launch and on demand from the About pane. This is the only
  network request Stash makes, and it can be switched off.
- **Paste as plain text**, for when you want a snippet without its formatting. The
  formatting stays in your history either way.
- **A configurable history limit** — 50 to 2000 items — and an option to clear history
  when Stash quits.
- **A live Accessibility status row** in Settings, with a button through to System
  Settings.

### Fixed

- **Pasting stopped working after a rebuild.** macOS ties the Accessibility permission
  to an app's code signature, and an unsigned build's signature changes every time it
  is built — so each rebuild silently revoked the permission. Builds are now signed
  with a certificate, which keeps the grant. *You will need to grant Accessibility once
  more after installing 1.1.0, because the signature has genuinely changed.*
- **Settings were resetting on every launch.** Adding any new option made Stash unable
  to read the settings file it had written itself, so it silently fell back to
  defaults — losing a customised shortcut and the excluded-apps list. Settings files
  from older versions now load correctly.
- **Right-clicking a row left the highlight on the previous one**, so the menu looked
  like it would act on the wrong item.
- **The settings window was titled "Untitled".** It now names the pane you are on, the
  way System Settings does.
- Pasting an item no longer silently does nothing when Accessibility is off — Stash
  says the item was copied and that you can press ⌘V.

### Changed

- Settings opens as one window whether you use the menu bar, the panel's gear button
  or ⌘,.

## [1.0.0] - 2026-08-05

First release.

### Added

- **Clipboard history** in a Liquid Glass panel, opened with a global shortcut.
- **Five categories, sorted automatically** — Text, Links, Images, Files and Colors. A
  URL is filed as a link, `#FF00AA` becomes a colour swatch, a Finder copy keeps its
  file identity, and formatting travels with text rather than splitting it into a
  category of its own.
- **Search** across everything with text, case- and diacritic-insensitive, with live
  per-category counts.
- **Pins** — pinned items sit at the top and are exempt from both the history limit and
  the image budget.
- **A preview pane** — full-size images, colour swatches with their hex, file lists that
  flag paths that no longer exist, and formatted text rendered the way it will paste.
- **Keyboard control** — ↩ pastes, ⌘1–⌘9 paste a row directly, ⌘⌫ deletes, esc backs out
  one level at a time.
- **A rebindable global shortcut**, which warns when a combination is reserved by macOS
  or shadows a common app shortcut.
- **Per-app exclusions** by bundle identifier, plus automatic skipping of anything a
  password manager marks concealed.

[Unreleased]: https://github.com/Debsnil24/Stash/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/Debsnil24/Stash/releases/tag/v1.1.0
[1.0.0]: https://github.com/Debsnil24/Stash/releases/tag/v1.0.0
