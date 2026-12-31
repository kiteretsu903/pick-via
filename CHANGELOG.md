# Changelog

## v2.0.3 - 2026-12-31

- Fixed an issue that could cause macOS to show an App Management warning about PickVia when opening links in browsers such as Chrome, Brave, Firefox, or Zen.

## v2.0.2 - 2026-12-27

- Improved permission guides with smoother animations and easier navigation.
- Made Safari profile setup clearer and easier to follow.

## v2.0.1 - 2026-12-27

- A more compact introduction adapts to your window size and shows how to open a link in the browser or profile you choose. You can set PickVia as your default browser during setup or later in Settings.
- Choose when to look for browser profiles. PickVia explains what it reads before you grant access. You can still open links without granting access.
- Pause or replay animated instructions for folder and Safari access on your version of macOS. The Safari guide shows how to limit access to Safari where supported.
- The menu bar now reflects permissions revoked while you set up several browsers. PickVia also refreshes saved folder access and restores available Safari profiles after a restart.
- Fixed an issue that could prevent you from turning on Open at Login for the first time.

## v2.0.0 - 2026-12-23

Major redesign with Developer ID signing, Apple notarization, signed Sparkle 2
auto-updates, overhauled Files routing, experimental Safari profiles, and
12 synced languages.

- **Signed, notarized, single-icon DMG installer**: `PickVia-v2.0.0.dmg` is
  Developer ID signed and Apple notarized. Open the DMG and double-click PickVia
  to install into Applications and launch without Gatekeeper quarantine
  workarounds.
- **Built-in Sparkle 2 auto-updates**: Uses Sparkle 2 (`2.11.0`) with Ed25519
  signatures over a static `appcast.xml` feed hosted on GitHub Pages. Checks
  collect zero telemetry and send no personal, link, usage, or device data;
  automatic checks can be turned off in Settings.
- **Redesigned native macOS UI**: Liquid Glass appearance on macOS 26+ (can be
  switched back to classic appearance in General settings), 24pt squircle
  Settings sidebar, and a split `PickViaSettings` helper process that keeps
  resident memory and CPU usage low.
- **Overhauled Files routing**: Two-column Files settings with Quick Pick and
  Custom modes, default app seeding, batch Set All, single-key shortcuts, and
  Finder Open With routing.
- **Experimental Safari profile routing**: Opt-in Safari profile discovery and
  routing with macOS 27.3 `System & App Protection Override` scoped permission
  guidance and upfront privacy disclosure (Safari Private automation is not
  supported).
- **Orientation and permission guidance**: New 3-step Orientation flow and a
  redesigned `Files & Folders` permission guide HUD for macOS 27.3+.
- **Browser Settings upgrades**: Per-browser master toggles, collapsible
  disabled sections, and drag or arrow reordering.
- **12 synced languages**: Full localization across the app, website, and README
  (`ar`, `de`, `en`, `es`, `fr`, `hi`, `ja`, `ko`, `pt-BR`, `ru`, `zh-Hans`,
  `zh-Hant`).

## v1.4

Add separate browser editions and normal routing for Opera, Arc, Orion and Safari
Technology Preview. Associate Firefox profiles with their recorded browser edition
when the metadata identifies it, and fix normalized temporary-path handling.

## v1.3 - 2026-08-20

Added DuckDuckGo as a browser choice, with a private option on supported builds.

- Choose ordinary or private DuckDuckGo from the same chooser.
- Private mode uses isolated disposable state, needs no browser extension or
  Accessibility permission, and is limited to supported official
  direct-download builds.

## v1.2 - 2026-08-18

Added Google Chrome Beta as a separate browser, with its own profiles and
normal or private choices.

## v1.1 - 2026-08-14

Added per-link mail app selection for `mailto:` links.

- Pick from installed mail apps and manage their order in Mail Settings.
- PickVia does not preview or save recipients, subjects, message bodies, or the
  original mail link.

## v1.0 - 2026-08-14

First public release, packaged as a drag-to-Applications DMG.

- Choose a browser, profile, or supported private mode for each web link.
- Supports Safari, Chrome, Chromium, Edge, Brave, Vivaldi, and Firefox on
  macOS 14 or later.
