<p align="center">
  <img src="assets/logo.svg" alt="SnapBack — macOS window layout manager" width="120">
</p>

<h1 align="center">SnapBack</h1>

<p align="center"><strong>Your windows, back where they belong.</strong></p>

<p align="center">
  <a href="https://github.com/jamesagarside/snapback/releases"><img src="https://img.shields.io/github/v/release/jamesagarside/snapback" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platform-macOS-blue" alt="Platform: macOS">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/jamesagarside/snapback" alt="License: Apache-2.0"></a>
  <img src="https://img.shields.io/badge/built%20on-Hammerspoon-8b5cf6" alt="Built on Hammerspoon">
</p>

You unplug your MacBook from your monitors and every window piles onto the laptop screen. You plug back in — or your displays simply wake from sleep — and macOS has shuffled everything. SnapBack fixes that: it remembers a window layout for **every display setup** you use (desk, office, laptop-only) and puts everything back automatically when your screens change.

<p align="center">
  <img src="assets/snapback-story.png" alt="1: docked at your desk, the layout is saved as a profile. 2: unplug and macOS piles every window onto the laptop screen. 3: plug back in and SnapBack restores the matching profile automatically." width="880">
</p>

Built on [Hammerspoon](https://www.hammerspoon.org/). Free and open source.

## Why SnapBack

* **Layout profiles per display setup**: Each monitor configuration gets its own saved layouts. Multiple named profiles per setup (e.g. "Coding", "Meeting").
* **Auto-restore on dock, undock, and wake**: When your display configuration changes, SnapBack restores the matching layout — automatically, after a prompt, or never (your choice, in the menubar).
* **Smart window matching**: Finds your windows even when titles change (Chrome tabs, editors), falling back from exact ID → tab evidence → title → fuzzy → same-app matching.
* **Multiple Chrome profiles kept apart**: Chrome runs every profile in one process, so its windows share an application name and often a title. SnapBack saves the profile Chrome puts in the window title and refuses to hand a frame to a window from another profile.
* **Snapping included**: Halves, thirds, two-thirds, quarters, center, maximize — with hotkeys and a menubar menu. Press Left/Right twice to throw a window to the previous/next screen. Zero animation delay.
* **Automation-friendly**: Trigger everything from a Stream Deck, Shortcuts, or scripts via `hammerspoon://` URLs.
* **Spaces support (best-effort)**: Attempts to remember which Space a window belongs to. macOS APIs for Spaces are private and can be unreliable on recent macOS versions.

Everything lives in the menubar. The map at the top of the menu is your actual display arrangement, drawn to scale, with the active profile's saved windows in place — so you can see what will snap back before it does:

<p align="center">
  <img src="assets/menubar-dropdown.png" alt="The SnapBack menubar dropdown: a to-scale map of the current three-display arrangement with saved windows drawn in, snapping actions with their hotkeys, and profile switching with a Default and a Desk profile." width="450">
</p>

## Installation

### One-line install

```sh
curl -fsSL https://raw.githubusercontent.com/jamesagarside/snapback/main/scripts/install.sh | bash
```

This installs Hammerspoon (via Homebrew) if you don't have it, installs SnapBack, and wires it into your Hammerspoon config. It's idempotent — re-run it any time to upgrade. On first install, grant Hammerspoon Accessibility permission when macOS prompts (System Settings → Privacy & Security → Accessibility).

### Manual install

1. Install [Hammerspoon](https://www.hammerspoon.org/) and grant it Accessibility permission (System Settings → Privacy & Security → Accessibility).
2. Download **SnapBack.spoon.zip** from the [latest release](https://github.com/jamesagarside/snapback/releases) and unzip it.
3. Double-click `SnapBack.spoon` (Hammerspoon installs it), or move it to `~/.hammerspoon/Spoons/` manually.
4. Add this to your `~/.hammerspoon/init.lua`:

```lua
hs.loadSpoon("SnapBack")
spoon.SnapBack:start()
```

5. Reload Hammerspoon.

## Quick start (the travel workflow)

1. At your desk with everything plugged in, arrange your windows how you like them.
2. Press `⌃⌥⌘ S` (or menubar **SB** → *Save Current Layout*).
3. That's it. Unplug, work from the sofa, plug back in — SnapBack notices the displays returned and puts every window back. Do the same once for your laptop-only layout and it restores that when you undock, too.

Auto-restore behaviour is configurable under **SB → Auto-Restore Mode**: *Automatic*, *Prompt* (ask first), or *Disabled* (restore manually with `⌃⌥⌘ ⌫`).

## Hotkeys

Default base modifiers: **⌃⌥⌘** (Ctrl + Alt + Cmd) — customizable via **SB → Set Base Modifiers...**.

| Action | Key | Description |
| :--- | :--- | :--- |
| **Save Layout** | `S` | Save current window positions to the active profile |
| **Restore Layout** | `R` or `⌫` | Restore the active profile |
| **Left / Right Half** | `←` / `→` | Snap to half; keep pressing to walk across screens half-by-half |
| **Top / Bottom Half** | `↑` / `↓` | Snap to top/bottom half (matches the menu; use macOS `⌘M` to minimize) |
| **Corners** | `U` `I` `J` `K` | Top-left / top-right / bottom-left / bottom-right quarter |
| **Thirds** | `D` `F` `G` | Left / center / right third |
| **Two-Thirds** | `E` `T` | Left / right two-thirds |
| **Center** | `C` | Center window at 70% size |
| **Maximize** | `⏎` | Full screen frame |

## Multiple Chrome profiles

Chrome runs every profile inside one process: every window reports the same application name, and the title is only the active tab's title — which two profiles routinely share ("New Tab", "Gmail"). App plus title therefore can't say which window is which, and a restore would swap their frames.

SnapBack saves an **identity** with each window and treats it as a constraint on matching: a window known to belong to a different profile is never eligible for that saved frame, no matter how well its title scores, and a saved window that knows its profile prefers the windows that share it. Two sources of identity, in order:

* **Chrome's profile suffix.** With more than one profile in use, Chrome appends the profile to the window title (`Inbox - Google Chrome — Work`). SnapBack reads that suffix as the profile key and strips it from the stored title. Nothing to configure.
* **Tab fingerprints.** Each Chromium window's tab titles are read from the accessibility tree — the tab strip only, never page content — so windows can be paired by what they have open (at least two tabs on the smaller side, 50% containment). Tabs come and go between saving and restoring, so this is evidence rather than a key: it is a matching tier of its own, consulted before title matching, and unreadable windows fall back to the normal cascade. Turn it off under **SB → Match Chrome Profiles by Tabs**.

For apps whose windows need a different key (iTerm sessions, Finder windows), supply one:

```lua
spoon.SnapBack.identityHook = function(win, app)
    -- return a string that is stable for this window across restores, or nil
end
```

Whatever the hook returns replaces the built-in key, and is matched within the same app.

## Automation / Stream Deck

| Action | URL |
| :--- | :--- |
| Restore active profile | `hammerspoon://snapback?action=restore` |
| Switch to profile and restore | `hammerspoon://snapback?action=restore&profile=Name` |
| Save active profile | `hammerspoon://snapback?action=save` |
| Save to a named profile | `hammerspoon://snapback?action=save&profile=Name` |
| List profiles | `hammerspoon://snapback?action=list` |

(The legacy `hammerspoon://windowlayout` scheme still works.)

## Data & privacy

Layouts and settings are stored as plain JSON in `~/.hammerspoon/snapback/` (menubar → *Open Data Folder...*). Nothing leaves your machine.

## Supported platforms

| Platform | Status |
| :--- | :--- |
| macOS 14 Sonoma | Developed and tested |
| macOS 13 Ventura / macOS 15 Sequoia | Expected to work (anything recent Hammerspoon supports) — not regularly tested, reports welcome |

Requires [Hammerspoon](https://www.hammerspoon.org/) (free) and Accessibility permission — that's how any macOS window manager moves windows.

## Known limitations

* **Spaces**: Moving windows between Spaces relies on private macOS APIs and may fail silently on some macOS versions; windows on non-visible Spaces may not be capturable.
* **Chromium profiles**: the profile key comes from the suffix Chrome puts in the window title when more than one profile is in use. If your Chrome build doesn't add it, SnapBack falls back to tab fingerprints, which can't separate two profiles with near-identical tab sets (or single-tab windows) — set `spoon.SnapBack.identityHook` if you need a hard key.
* **Display identity**: Profiles are currently keyed by display IDs that can occasionally change across reboots; migration to stable UUIDs is planned.

## Alternatives

Looking for a free, open-source alternative to Magnet? For snapping alone, [Rectangle](https://rectangleapp.com/) is excellent and simpler to install. SnapBack is for people whose window arrangement gets destroyed by docking, undocking, or display sleep and who want it to come back on its own — plus Stream Deck/URL automation, per-display-setup layout profiles, and the hackability of Hammerspoon underneath.

## Changelog

Release history lives in [CHANGELOG.md](CHANGELOG.md). Every release must have an entry — the release workflow refuses to tag a version whose changelog entry or `obj.version` is missing, so the docs can't fall behind the releases.

## License

Apache-2.0 — see [LICENSE](LICENSE).
