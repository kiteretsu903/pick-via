# PickVia

<!-- Generated language navigation -->
**English** · [简体中文](docs/readme/README.zh-Hans.md) · [繁體中文](docs/readme/README.zh-Hant.md) · [日本語](docs/readme/README.ja.md) · [한국어](docs/readme/README.ko.md) · [Español](docs/readme/README.es.md) · [Français](docs/readme/README.fr.md) · [Deutsch](docs/readme/README.de.md) · [Português (Brasil)](docs/readme/README.pt-BR.md) · [Русский](docs/readme/README.ru.md) · [العربية](docs/readme/README.ar.md) · [हिन्दी](docs/readme/README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="Support/Icons/PickViaArtwork.png" alt="PickVia app icon" width="128"></p>

PickVia helps you choose the right app for a web link, email link, or file.

**The refocused next version is in development on this branch.** The public download remains [v1.5.1](https://github.com/kiteretsu903/pick-via/releases/tag/v1.5.1); it does not include all the changes described below. Screenshots show the English interface.

In the next version, Liquid Glass is enabled by default on macOS 26 or later. Turn it off in General → Behavior to use classic materials and bordered buttons. The choice applies immediately; macOS 14–15 use the classic appearance.

[Website](https://kiteretsu903.github.io/pick-via/) · [Public releases](https://github.com/kiteretsu903/pick-via/releases) · [Release preparation](docs/releases/refocus-readiness.md)

## Languages

The existing app and website resources cover 80 languages, including right-to-left layouts. This README is available in 12 languages. New and retained screens are being checked as part of the next version.

## Download

[Download the current public release](https://github.com/kiteretsu903/pick-via/releases/latest).

PickVia targets macOS 14 Sonoma or later on Apple Silicon.

## Install

1. Open the downloaded DMG and drag **PickVia** to **Applications**.
2. Open PickVia and follow the welcome flow to set it as the HTTP/HTTPS handler.
3. Mail setup is optional.

The next version also supports selecting PickVia from Finder’s **Open With** menu for a file; that addition is not part of the current public download.

The current v1.5.1 download uses an Apple Development certificate and is not notarized. If macOS blocks it, review its release page and use the system’s **Privacy & Security → Open Anyway** control only if you trust the source. The next version is not yet a notarized public release.

## Web links and simple rules

Choose an enabled browser, discovered profile, or supported Private mode. Enable, hide, rename and reorder destinations in Browser Settings. Grant profile access only when you need it; access can be removed later.

Ask each time, or choose a usual destination and add ordered exceptions for a domain, path, source app or modifier keys. The first matching exception wins. **Try a link** explains the result locally without opening an app or making a network request.

Use the mouse, arrow keys, number or assigned single-key shortcuts, Return and Escape. The chooser starts with a neutral keyboard selection. You can copy the original web link.

`pickvia://open?url=…` applies the saved rules; `pickvia://choose?url=…` asks for that request. Percent-encode the destination as one query value. Clipboard opening accepts explicit HTTP/HTTPS links. Ordinary webpage Handoff remains supported.

<p align="center"><img src="docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="PickVia browser chooser with synthetic browser profiles" width="900"></p>

## Browser support

This table describes the retained scope. Final native verification is tracked in [release preparation](docs/releases/refocus-readiness.md); it is not a claim that every browser version and startup state has passed.

| Browser family | Ordinary opening | Profiles and Private |
| --- | --- | --- |
| Safari and Safari Technology Preview | Retained | Ordinary links only |
| DuckDuckGo | Retained | Managed Private environment on compatible unsandboxed builds |
| Chrome/Chromium, Edge, Brave and Vivaldi editions | Retained | Discovered profiles and supported Private combinations |
| Firefox editions | Retained | Discovered profiles and supported Private combinations |
| Opera, Arc and Orion | Retained | Ordinary app-level links |

DuckDuckGo Private uses separate disposable state. PickVia keeps it separate from ordinary data and cleans its owned state after the browser process exits, including recovery after a later PickVia restart. A failed Private launch stays in the current request; it does not silently open an ordinary window.

Safari Profile/Private automation and Safari Web Apps are leaving the next version. Existing Safari profile destinations will be unavailable rather than silently becoming ordinary Safari targets. Select another destination explicitly. Ordinary Safari opening remains.

## Mail and Webmail

Choose among installed `mailto:` applications. The chooser hides recipients, subjects and message text by default. Mail targets select an app, not an account or identity within that app.

The next version retains built-in Gmail, Outlook for work or school, Outlook.com and Fastmail destinations in a selected browser/profile. Support is limited to the fields each provider can compose correctly; Outlook links with Cc/Bcc need another target. Check the draft before sending. Draft URLs may appear in the receiving browser’s history.

<p align="center"><img src="docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="PickVia mail chooser using synthetic email data" width="900"></p>

## Choose apps by file format

In **Files**, add an extension or common content type and choose the apps offered for it. Set their order and single-key shortcuts, then choose whether to ask each time or use one app by default. An extension match takes precedence over a general content type.

From Finder, use **Open With → PickVia**. PickVia passes the original file to your chosen app. Cancelling sends nothing; an unavailable file or app gives you a choice to recover or cancel. Saved format settings continue to work after restart.

Saving these settings does not change Finder’s default associations. You can change an association explicitly through Finder. Folders, parent-folder actions, printing, executable-specific handling and complex file rules are outside the next version’s scope.

## Privacy

- Routing is local. PickVia keeps no history of opened links, mail content or files.
- Settings and profile-access grants stay on this Mac. Profile discovery reads the metadata needed to identify profiles, not browsing history, cookies, saved passwords or page content.
- Selected links and files are delivered to the app you choose. Webmail is handled by the receiving browser and provider.
- Checking for updates manually contacts GitHub. There is no startup update request, account, advertising or telemetry.

Remove profile grants in Browser Settings when no longer needed. See the [Privacy Policy](https://kiteretsu903.github.io/pick-via/privacy.html), including the next-version notice.

## Build locally

Use `PICKVIA_SIGNING_IDENTITY` or the ignored `.signing-identity` fingerprint file with `scripts/build-app.sh`. A local Apple Development or ad-hoc build is distinct from a notarized public download. The remaining release checks and external signing requirements are recorded in [release preparation](docs/releases/refocus-readiness.md).

## License

MIT. See [LICENSE](LICENSE).
