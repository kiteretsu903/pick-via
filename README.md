# PickVia

<!-- Generated language navigation -->
**English** · [简体中文](docs/readme/README.zh-Hans.md) · [繁體中文](docs/readme/README.zh-Hant.md) · [日本語](docs/readme/README.ja.md) · [한국어](docs/readme/README.ko.md) · [Español](docs/readme/README.es.md) · [Français](docs/readme/README.fr.md) · [Deutsch](docs/readme/README.de.md) · [Português (Brasil)](docs/readme/README.pt-BR.md) · [Русский](docs/readme/README.ru.md) · [العربية](docs/readme/README.ar.md) · [हिन्दी](docs/readme/README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="Support/Icons/PickViaArtwork.png" alt="PickVia app icon" width="128"></p>

PickVia helps you choose the right app for a web link, email link, or file on macOS.

PickVia v2.0.0 is Developer ID signed and Apple notarized, with a single-icon double-click installer DMG, built-in Sparkle 2 signed updates, a redesigned native macOS interface, overhauled Files routing, experimental Safari profile support, and 12 synced languages. Screenshots show the English interface.

On macOS 26 or later, Liquid Glass is enabled by default and can be toggled off in General → Behavior for classic materials and bordered buttons. macOS 14–15 use the classic appearance. Settings run in a separate `PickViaSettings` helper process so resident memory and CPU stay minimal in the background.

[Website](https://kiteretsu903.github.io/pick-via/) · [Public releases](https://github.com/kiteretsu903/pick-via/releases) · [v2.0.0 release notes](docs/releases/v2.0.0.md)

## Languages

PickVia is localized across 12 languages in the app, website, and README, including right-to-left layout support for Arabic.

## Download

[Download PickVia v2.0.0](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.0/PickVia-v2.0.0.dmg) · [All releases](https://github.com/kiteretsu903/pick-via/releases)

PickVia requires macOS 14 Sonoma or later on Apple Silicon.

## Install

1. Open `PickVia-v2.0.0.dmg` and double-click **PickVia** to automatically install it into **Applications** and launch.
2. Follow the 3-step orientation to set PickVia as your HTTP/HTTPS handler and discover installed browsers.
3. Mail setup, experimental Safari profiles, and Files routing are optional and can be configured anytime in Settings.

PickVia v2.0.0 is Developer ID signed and notarized by Apple, so it opens directly without Gatekeeper quarantine workarounds.

## Web links and simple rules

Choose an enabled browser, discovered profile, or supported Private mode. In Browser Settings, use per-browser master toggles, collapsible disabled sections, and drag or arrow reordering to keep your list tidy. Grant profile access only when needed through the guided **Files & Folders** HUD (updated for macOS 27.3+); access can be removed later.

Ask each time, or choose a usual destination and add ordered exceptions for a domain, path, source app, or modifier keys. The first matching exception wins. **Try a link** explains the result locally without opening an app or making a network request.

Use the mouse, arrow keys, number or assigned single-key shortcuts, Return, and Escape. The chooser starts with a neutral keyboard selection. You can copy the original web link.

`pickvia://open?url=…` applies the saved rules; `pickvia://choose?url=…` asks for that request. Percent-encode the destination as one query value. Clipboard opening accepts explicit HTTP/HTTPS links. Ordinary webpage Handoff remains supported.

<p align="center"><img src="docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="PickVia browser chooser with synthetic browser profiles" width="900"></p>

## Browser support

| Browser family | Ordinary opening | Profiles and Private |
| --- | --- | --- |
| Safari and Safari Technology Preview | Supported | Ordinary links; experimental Safari profiles (opt-in) |
| DuckDuckGo | Supported | Managed Private environment on compatible unsandboxed builds |
| Chrome/Chromium, Edge, Brave and Vivaldi editions | Supported | Discovered profiles and supported Private combinations |
| Firefox editions | Supported | Discovered profiles and supported Private combinations |
| Opera, Arc and Orion | Supported | Ordinary app-level links |

DuckDuckGo Private uses separate disposable state. PickVia keeps it separate from ordinary data and cleans its owned state after the browser process exits, including recovery after a later PickVia restart. A failed Private launch stays in the current request; it does not silently open an ordinary window.

Experimental Safari profile routing is opt-in in Browser Settings. Because Safari has no public profile API, PickVia shows an upfront privacy disclosure and guides you through granting scoped permission in **System & App Protection Override** on macOS 27.3+ (or **Accessibility** on earlier macOS versions). Safari Private automation is not supported.

## Mail and Webmail

Choose among installed `mailto:` applications. The chooser hides recipients, subjects, and message text by default. Mail targets select an app, not an account or identity within that app.

PickVia also includes built-in Gmail, Outlook for work or school, Outlook.com, and Fastmail destinations in a selected browser or profile. Support is limited to the fields each provider can compose correctly; Outlook links with Cc/Bcc need another target. Check the draft before sending. Draft URLs may appear in the receiving browser's history.

<p align="center"><img src="docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="PickVia mail chooser using synthetic email data" width="900"></p>

## Choose apps by file format

In the redesigned two-column **Files** settings, add a file extension or common content type and choose between **Quick Pick** and **Custom** routing modes. Default apps are seeded automatically, and batch **Set All** helps align multiple file types quickly. Set app order and single-key shortcuts, then choose whether to ask each time or open with one default app. An extension match takes precedence over a general content type.

From Finder, use **Open With → PickVia** or set PickVia as the handler for configured types. PickVia passes the original file unchanged to your chosen app. Cancelling sends nothing; an unavailable file or app lets you recover or cancel.

<p align="center"><img src="docs/screenshots/pickvia-files-settings@2x.png" alt="PickVia Files settings showing Quick Pick and Custom routing modes" width="780"></p>

## Updates

PickVia uses Sparkle 2 (`2.11.0`) with Ed25519 signature verification to check a static `appcast.xml` feed hosted on GitHub Pages. Automatic update checks collect zero telemetry, send no personal, link, usage, or device data, and can be turned off anytime in **About** settings. You can also check manually with **Check for Updates**.

## Privacy

- Routing is local. PickVia keeps no history of opened links, mail content, or files.
- Settings and profile-access grants stay on this Mac. Profile discovery reads only the metadata needed to identify profiles, not browsing history, cookies, saved passwords, or page content.
- Selected links and files are delivered to the app you choose. Webmail is handled by the receiving browser and provider.
- Optional automatic or manual update checks fetch static `appcast.xml` from GitHub Pages with inline release notes only. There is no account, advertising, tracking, or telemetry.

Remove profile grants in Browser Settings when no longer needed. See the [Privacy Policy](https://kiteretsu903.github.io/pick-via/privacy.html).

## Build locally

Use `PICKVIA_SIGNING_IDENTITY` or the ignored `.signing-identity` fingerprint file with `scripts/build-app.sh`. A local Apple Development or ad-hoc build is distinct from the Developer ID signed and notarized public download.

## License

MIT. See [LICENSE](LICENSE).
