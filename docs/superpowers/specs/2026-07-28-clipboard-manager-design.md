# Stash — macOS clipboard manager

**Date:** 2026-07-28
**Status:** Approved design, ready for implementation planning
**Scope:** Personal-use macOS app. Single user, single machine, no sync, no distribution.

---

## 1. Purpose

A clipboard history manager for macOS. Copying works as it always has; a global hotkey opens a
panel showing recent clipboard items, and selecting one pastes it into the app you were using.

The panel should look like part of the operating system — macOS 26 Liquid Glass, using the real
system material rather than an imitation blur.

---

## 2. Requirements

### Captures
- Plain text
- Rich text (RTF / HTML), so pasting into Notes or Word keeps formatting
- Images (screenshots, copied images)

Files and folders are **out of scope** for the MVP.

### Interaction
- **⌘V is untouched.** It remains the system paste. The app never intercepts it.
- **⌘⇧V** opens the history panel. Arrow keys or typing to filter, Enter to paste the selection
  into the previously focused app.
- Menu bar icon (no Dock icon) for status, Settings and Quit.

### History
- Persistent across reboots
- ~500 items, oldest evicted first
- Pinned items are exempt from the cap
- Search (live filter as you type)
- Category filter: text / rich text / image

### Privacy
- Skip anything flagged `org.nspasteboard.ConcealedType` or `org.nspasteboard.TransientType`
  (password managers set these)
- User-editable list of applications never to record from

---

## 3. Architecture

Four units with narrow interfaces, each understandable and testable in isolation.

| Unit | Responsibility | Depends on |
|---|---|---|
| `ClipboardMonitor` | Poll for pasteboard changes, extract content, apply privacy filters, emit items | AppKit |
| `Store` | Persistence, 500-item cap, pinning, search, image file management | SwiftData |
| `PanelController` | Non-activating panel, hotkey registration, focus restore, synthesised paste | AppKit, Carbon |
| `UI` | Panel views, search, category tabs, Settings, `MenuBarExtra` | `Store` (read-only) |

**Why AppKit is present at all:** SwiftUI cannot create a window that appears without taking key
focus, and auto-paste depends on the previous app staying focused. `PanelController` is the only
place that AppKit complexity lives; the rest of the UI is SwiftUI.

**Chosen stack:** SwiftUI + SwiftData. At 500 items, in-memory filtering is instantaneous, so
SQLite/FTS5 would be unjustified complexity. If search ever outgrows this, `Store` can be
reimplemented without touching the UI — that is the point of the boundary.

---

## 4. Data flow

### Capture

1. Timer fires every **0.2 s** and reads `NSPasteboard.general.changeCount`.
   macOS provides no clipboard-change notification; polling is the only option and is what every
   clipboard manager does. At 0.2 s the cost is negligible and the delay imperceptible.
2. If the count is unchanged, stop.
3. **If the count matches one this app caused, skip it** (see §5.3).
4. Read the pasteboard. Prefer richest available: image → RTF → plain text.
5. Apply privacy filters (§5.2). Rejected content is dropped and never written anywhere.
6. Apply dedupe (§5.1).
7. Write to `Store`. Image bytes go to
   `~/Library/Application Support/Stash/images/<uuid>.png`; the database stores the path.

### Paste

1. ⌘⇧V fires. `PanelController` records the current frontmost application.
2. Panel appears **without activating** (`NSPanel`, `.nonactivatingPanel`), so the previous app
   keeps focus.
3. User filters and selects; Enter confirms.
4. Item is written to `NSPasteboard`, and the resulting `changeCount` is recorded as
   self-caused.
5. Panel closes, focus is restored to the recorded application.
6. ⌘V is synthesised via `CGEvent`.

---

## 5. Detailed behaviour

### 5.1 Deduplication

Re-copying something already in history **promotes the existing row to the top** and updates its
timestamp. It does not create a second entry. This is what makes a 500-item history usable —
without it, repeatedly copying the same snippet floods the list.

Equality is by content hash:
- Text and rich text: hash of the string
- Images: hash of the image bytes

A promoted item keeps its pinned state and its original creation date (a separate field from the
"last copied" timestamp used for ordering).

### 5.2 Privacy filtering

Two independent filters, both applied before anything is persisted:

**Concealed/transient markers.** Skip if the pasteboard carries `org.nspasteboard.ConcealedType`
or `org.nspasteboard.TransientType`. Well-behaved password managers set these.

**Application exclude list.** Apps are identified by **bundle identifier**, not display name.

> **Known limitation:** `NSPasteboard` does not report which application wrote to it. The source
> is inferred from `NSWorkspace.shared.frontmostApplication` at the moment `changeCount` changes.
> This is a heuristic. A copy performed by a background app, or one occurring during an app
> switch, may be attributed to the wrong application. The exclude list is therefore best-effort
> and must not be presented to the user as a guarantee.

Neither filter affects the system clipboard. ⌘C and ⌘V behave normally for excluded content; it
is simply not recorded.

### 5.3 Ignoring the app's own writes

When the app writes to the pasteboard (pasting from the panel), it stores the resulting
`changeCount`. The monitor compares against that value and skips exactly that change. Without
this, pasting from history would immediately re-record the item.

### 5.4 Retention and eviction

Two independent budgets:

- **Item cap:** 500 unpinned items. Oldest by last-copied timestamp evicted first.
- **Image budget:** ~500 MB of image files. Oldest image files evicted first when exceeded.

**Pinned items are exempt from both.** A pinned image is never evicted by the image budget, and
its file is never deleted while the pin exists.

Evicting an image row deletes its backing file. An orphaned file with no row, or a row whose file
is missing, is reconciled at launch (§6).

### 5.5 Hotkey

**Default: ⌘⇧V**, and it is user-configurable in Settings.

> **Accepted trade-off, stated explicitly:** ⌘⇧V is the standard "Paste and Match Style" shortcut
> in most macOS text applications. A global hotkey takes precedence, so binding it here shadows
> that shortcut system-wide for as long as the app runs. This is a deliberate, accepted choice —
> the hotkey was specifically requested. Users who want paste-and-match-style back should rebind
> to **⌥⌘V**, which is the recommended alternative and collides with nothing standard.

Registration uses Carbon `RegisterEventHotKey`. It remains the only reliable global hotkey API on
macOS and requires no special permission.

### 5.6 Permissions

**Accessibility** is required *only* to synthesise the ⌘V keystroke when pasting. It is not needed
for clipboard monitoring, the hotkey, or storage. macOS will prompt on first paste. Every tool
that pastes into other applications requires this.

---

## 6. Error handling

| Condition | Behaviour |
|---|---|
| Accessibility permission denied | Panel still works. Selecting an item copies it to the clipboard; a one-time explainer says to press ⌘V manually and how to grant permission. Never a silent failure. |
| Image file missing for a row | Row renders a placeholder. Reconciled at next launch: rows with no file are removed, files with no row are deleted. |
| Database corrupt or unreadable | Move aside to `Stash-corrupt-<date>`, start with a fresh store, surface a notice. Never crash-loop. |
| Hotkey registration fails (already taken) | Surface in Settings with the conflict named. Never fail silently. |
| Image exceeds a sane per-item limit | Skip recording it rather than storing an enormous file. Log the reason. |

---

## 7. Testing

**Unit-testable (the majority of the logic):**
- `ClipboardMonitor` content extraction and type preference, against a fake pasteboard
- Privacy filters — concealed markers, bundle-ID exclusion
- Dedupe: promotion, hashing, pin preservation
- `Store`: cap enforcement, image budget, pin exemption, search, eviction

**Manual testing only:**
- Global hotkey capture
- Focus restoration and synthesised paste
- Accessibility permission prompt and denial path
- Liquid Glass appearance

Global hotkeys, focus behaviour and Accessibility cannot be meaningfully automated. Stating this
plainly rather than implying full coverage.

---

## 8. Storage layout

```
~/Library/Application Support/Stash/
├── Stash.store           SwiftData database
└── images/
    └── <uuid>.png        one file per image item
```

**SwiftData schema versioning is enabled from v1**, so the first schema change is a normal
migration rather than a rewrite.

---

## 9. Out of scope for MVP

Files and folders · iCloud or cross-device sync · snippets and templates · OCR on images ·
text transforms (case, formatting) · multiple boards · sharing or export · analytics · auto-update

---

## 10. Environment

- macOS 26.5.2, Apple Silicon
- Xcode 26.6, Swift 6.3.3
- Deployment target macOS 26 (Liquid Glass requires it)
- No third-party dependencies
