# Stash

A macOS clipboard history manager. Personal use.

⌘V stays the system paste. ⌘⇧V opens a Liquid Glass panel of recent clipboard items —
search, filter by type, pin favourites — and Enter pastes the selection into the app you
were in.

Captures text, rich text and images. Persistent history, ~500 items. Skips content that
password managers flag as concealed.

**Design spec:** [`docs/superpowers/specs/2026-07-28-clipboard-manager-design.md`](docs/superpowers/specs/2026-07-28-clipboard-manager-design.md)

## Requirements

macOS 26+ (Liquid Glass), Xcode 26+, Swift 6.3+. No third-party dependencies.
