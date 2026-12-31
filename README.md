# PickVia

<!-- Generated language navigation -->
**English** | [简体中文](docs/readme/README.zh-Hans.md) | [繁體中文](docs/readme/README.zh-Hant.md) | [日本語](docs/readme/README.ja.md) | [한국어](docs/readme/README.ko.md) | [Español](docs/readme/README.es.md) | [Français](docs/readme/README.fr.md) | [Deutsch](docs/readme/README.de.md) | [Português (Brasil)](docs/readme/README.pt-BR.md) | [Русский](docs/readme/README.ru.md) | [العربية](docs/readme/README.ar.md) | [हिन्दी](docs/readme/README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="Support/Icons/PickViaArtwork.png" width="96" alt="PickVia app icon">
</p>

<p align="center"><strong>PickVia</strong> is a free, open-source macOS app that routes web links, email links, and files to the browser, profile, mail app, or editor you choose.</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>Download v2.0.3</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">Website</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">All Features</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">Releases</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/en/browser-chooser-dark.webp"><img src="site/assets/screenshots/en/browser-chooser.webp" alt="PickVia browser chooser displaying Chrome, Firefox, Brave profiles, Private mode, and Safari with single-key shortcuts" width="900"></picture>
</p>

Pick a browser, profile, or Private window with the mouse, arrow keys, or single-key shortcuts.

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/en/rules-settings-dark.webp"><img src="site/assets/screenshots/en/rules-settings.webp" alt="PickVia Routing and Test window showing domain exceptions and Try a link preview"></picture>
      <br><strong>Rules and Profiles</strong><br>
      Set a usual browser and add ordered exceptions by domain, path, source app, or modifier key. Test rules locally with <strong>Try a link</strong>, or trigger routing with <code>pickvia://</code>.
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/en/mail-chooser-dark.webp"><img src="site/assets/screenshots/en/mail-chooser.webp" alt="PickVia mail chooser displaying Apple Mail, Microsoft Outlook, and Thunderbird"></picture>
      <br><strong>Mail and Webmail</strong><br>
      Open <code>mailto:</code> links in installed mail apps or Gmail, Outlook, and Fastmail in any browser profile. Recipients, subjects, and message text stay hidden by default.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/en/files-settings-dark.webp"><img src="site/assets/screenshots/en/files-settings.webp" alt="PickVia Files settings showing per-extension defaults, picker apps, shortcuts, and ordering"></picture>
      <br><strong>Files</strong><br>
      Set a default app or ask each time by extension or content type, or open from Finder with <strong>Open With</strong>. Files pass through unchanged.
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/en/settings-dark.webp"><img src="site/assets/screenshots/en/settings.webp" alt="PickVia Browsers settings showing master toggles, profiles, Private mode, and Routing and Test"></picture>
      <br><strong>Browser Settings</strong><br>
      Toggle browsers, discover profiles, reorder targets, and assign single-key shortcuts in one native Settings window.
    </td>
  </tr>
</table>

## Browser support

| Browser family | Ordinary opening | Profiles and Private |
| --- | --- | --- |
| Safari and Safari Technology Preview | Supported | Ordinary links; experimental Safari profiles (opt-in) |
| DuckDuckGo | Supported | Managed Private environment on compatible unsandboxed builds |
| Chrome/Chromium, Edge, Brave and Vivaldi editions | Supported | Discovered profiles and supported Private combinations |
| Firefox editions | Supported | Discovered profiles and supported Private combinations |
| Opera, Arc and Orion | Supported | Ordinary app-level links |

Experimental Safari profiles are opt-in in Browser Settings (Safari Private windows are not supported). DuckDuckGo Private uses isolated disposable state that PickVia cleans up after exit.

## Installation

Requires a Mac with Apple Silicon running macOS 14 Sonoma or later. Liquid Glass is used on macOS 26 or later, with a classic appearance toggle in Settings.

Open [PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg) and double-click **PickVia** to install it into Applications and launch.

Routing stays local with zero telemetry, profile discovery reads only local profile metadata (never history, cookies, or passwords), and optional Sparkle 2 updates use Ed25519 signature verification.

## Build locally

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

Set `PICKVIA_SIGNING_IDENTITY` or put your certificate SHA-1 in the ignored `.signing-identity` file. A local Apple Development or ad-hoc build is distinct from the Developer ID signed and notarized public download.

---

[All Features](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [Changelog](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [Privacy Policy](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [MIT License](LICENSE)
