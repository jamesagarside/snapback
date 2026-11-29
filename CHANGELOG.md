# Changelog

All notable changes to SnapBack are documented here. Every release must have
an entry — the release workflow refuses to ship a tag that has no section in
this file or whose version doesn't match `obj.version` in the Spoon.

## Unreleased

### Added
- **Chrome profiles are told apart on restore**: with more than one profile in
  use, Chrome appends the profile to the window title (`Inbox - Google Chrome —
  Work`); SnapBack stores that suffix as the window's identity and strips it
  from the title it saves. The separator is matched as a range — typographic
  dash or plain `-`, whichever the build uses — and the browser name against
  known names, so `Chrome` vs `Google Chrome` doesn't matter. A window belonging
  to another profile is excluded from matching entirely, so a restore can't hand
  the work window's frame to the personal window. Nothing to configure.
- **Tab fingerprints as a second signal**: for Chromium windows without a
  profile suffix, the tab titles are read from the accessibility tree — the tab
  strip only, never page content — and compared by overlap: a matching tier of
  its own, ahead of title matching. Toggle under `SB → Match Chrome Profiles by
  Tabs` (on by default).
- **`spoon.SnapBack.identityHook`**: return a stable key for any window whose
  app needs one (iTerm sessions, Finder windows). It replaces the built-in key
  and is matched within the same app.
- New pure modules under test: `identity.lua` (profile parsing, hashing,
  fingerprints, overlap scoring) and `browser.lua` (budgeted AX tab reader, per
  app cooldown after repeated misses).
- Restore alerts report how many windows were matched under a profile identity.

### Changed
- Identity is a constraint on every matching tier, not a tier of its own: a
  recycled window ID or a lucky title can no longer cross profiles. A saved
  window that knows its identity prefers candidates that share it, and windows
  that can name themselves are assigned first, so an anonymous window can't take
  the only window of a profile.
- The tab reader is skipped on restore when the saved profile has no tab
  evidence, and never walks into a window's web content.

### Fixed
- Restores no longer mix up Chrome windows that belong to different profiles.

## v0.6.0 — 2026-07-06

### Added
- **Auto-restore on dock, undock, and wake**: display changes are debounced
  and the matching profile is restored per the Auto-Restore Mode setting
  (Automatic / Prompt / Disabled) — the setting previously had no effect.
- **Menubar minimap**: the dropdown opens with a to-scale map of the current
  display arrangement with the active profile's saved windows drawn in;
  clicking it restores the profile.
- **Cyclic snapping walks screens column by column**: pressing Left/Right on
  an already-snapped window carries it to the *near* half of the adjacent
  screen, so repeated presses traverse the whole setup half-by-half.
- **Hotkeys cheat sheet** in the menubar, derived from the action registry.
- **One-line installer** (`scripts/install.sh`).
- CI: syntax check + 59-test plain-Lua suite on every push and PR.

### Changed
- **Rebranded AutoArrange → SnapBack**: new URL scheme `hammerspoon://snapback`
  (legacy `windowlayout` still works), storage moved to `~/.hammerspoon/snapback/`
  with automatic one-time migration, menubar `SB:`.
- Internals split into focused modules (profile store, snap geometry, smart
  matching, action registry, minimap) with the pure logic under test.

### Fixed
- Menubar menu no longer freezes into a static snapshot after changing
  Auto-Restore mode.
- Up/Down hotkeys now snap to top/bottom halves, matching the menu (they
  previously maximized/minimized while the menu items snapped).
- Fuzzy window matching no longer lets titles that normalize to nothing
  (clocks, counters) match any window at high confidence.
- All `hs.spaces` calls are guarded — Spaces trouble on newer macOS degrades
  a restore instead of aborting it, and failures are reported in the alert.
- Switching profiles validates the name, so a Stream Deck URL typo can't
  activate a brand-new empty profile.
- Snap-cycle detection uses a sub-second clock; the 2-second window is real.
- Removed the disabled drag-to-edge watcher (unsafe as written) and the
  broken "Edit Config File..." menu item (now "Open Data Folder...").

## v0.5.0 — 2026-04-21

Initial public release (as AutoArrange).

- Window snapping: halves, quarters, thirds, two-thirds, center, maximize.
- Layout profiles per display configuration with save/restore and
  best-effort Spaces support.
- Stream Deck / automation via `hammerspoon://windowlayout` URLs.
- GitHub Actions release workflow packaging the Spoon.
