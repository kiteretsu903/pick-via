# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | **Deutsch** | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="PickVia-App-Symbol">
</p>

<p align="center"><strong>PickVia</strong> ist eine kostenlose Open-Source-App für macOS, die Weblinks, E-Mail-Links und Dateien an den gewählten Browser, das Profil, die Mail-App oder den Editor weiterleitet.</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>v2.0.3 laden</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">Website</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">Alle Funktionen</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">Releases</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/de/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/de/browser-chooser.webp" alt="PickVia-Browserauswahl mit Chrome, Firefox, Brave-Profilen, Privatmodus und Safari samt Einzeltasten-Kurzbefehlen" width="900"></picture>
</p>

Wähle Browser, Profil oder privates Fenster per Maus, Pfeiltasten oder Einzeltasten-Kurzbefehl.

## Funktionen

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/de/rules-settings-dark.webp"><img src="../../site/assets/screenshots/de/rules-settings.webp" alt="PickVia-Fenster Weiterleitung und Test mit Domain-Ausnahmen und Vorschau für Link ausprobieren"></picture>
      <br><strong>Regeln und Profile</strong><br>
      Lege einen Standardbrowser fest und ergänze geordnete Ausnahmen nach Domain, Pfad, Quell-App oder Sondertaste. Teste Regeln lokal mit <strong>Link ausprobieren</strong> oder starte das Routing über <code>pickvia://</code>.
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/de/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/de/mail-chooser.webp" alt="PickVia-Mailauswahl mit Apple Mail, Microsoft Outlook und Thunderbird"></picture>
      <br><strong>Mail und Webmail</strong><br>
      Öffne <code>mailto:</code>-Links in installierten Mail-Apps oder mit Gmail, Outlook und Fastmail in einem beliebigen Browserprofil. Empfänger, Betreffs und Nachrichtentext bleiben standardmäßig verborgen.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/de/files-settings-dark.webp"><img src="../../site/assets/screenshots/de/files-settings.webp" alt="PickVia-Dateieinstellungen mit Standard-Apps pro Endung, Auswahl-Apps, Kurzbefehlen und Reihenfolge"></picture>
      <br><strong>Dateien</strong><br>
      Lege pro Dateiendung oder Inhaltstyp eine Standard-App fest oder lass dich jedes Mal fragen, oder öffne aus dem Finder über <strong>Öffnen mit</strong>. Dateien werden unverändert übergeben.
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/de/settings-dark.webp"><img src="../../site/assets/screenshots/de/settings.webp" alt="PickVia-Browsereinstellungen mit Hauptschaltern, Profilen, Privatmodus sowie Weiterleitung und Test"></picture>
      <br><strong>Browser-Einstellungen</strong><br>
      Aktiviere Browser, erkenne Profile, sortiere Ziele um und vergib Einzeltasten-Kurzbefehle in einem nativen Einstellungsfenster.
    </td>
  </tr>
</table>

## Browser-Unterstützung

| Browser-Familie | Normales Öffnen | Profile und Privatmodus |
| --- | --- | --- |
| Safari und Safari Technology Preview | Unterstützt | Normale Links; experimentelle Safari-Profile (optional) |
| DuckDuckGo | Unterstützt | Verwaltete Privatumgebung auf kompatiblen Builds ohne Sandbox |
| Chrome/Chromium-, Edge-, Brave- und Vivaldi-Editionen | Unterstützt | Erkannte Profile und unterstützte Privat-Kombinationen |
| Firefox-Editionen | Unterstützt | Erkannte Profile und unterstützte Privat-Kombinationen |
| Opera, Arc und Orion | Unterstützt | Normale Links auf App-Ebene |

Experimentelle Safari-Profile sind in den Browser-Einstellungen optional aktivierbar (private Safari-Fenster werden nicht unterstützt). DuckDuckGo Privat nutzt einen isolierten, temporären Zustand, den PickVia nach dem Beenden bereinigt.

## Installation

Erfordert einen Mac mit Apple Silicon und macOS 14 Sonoma oder neuer. Ab macOS 26 wird Liquid Glass verwendet, mit Umschalter für das klassische Erscheinungsbild in den Einstellungen.

Öffne [PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg) und klicke doppelt auf **PickVia**, um die App in Programme zu installieren und zu starten.

Das Routing bleibt lokal ohne Telemetrie, die Profilerkennung liest nur lokale Profil-Metadaten (niemals Verlauf, Cookies oder Passwörter) und optionale Sparkle-2-Updates nutzen eine Ed25519-Signaturprüfung.

## Lokal bauen

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

Setze `PICKVIA_SIGNING_IDENTITY` oder hinterlege den SHA-1-Fingerabdruck deines Zertifikats in der von Git ignorierten Datei `.signing-identity`. Ein lokaler Apple-Development- oder Ad-hoc-Build unterscheidet sich von dem mit Developer ID signierten und notarisierten öffentlichen Download.

---

[Alle Funktionen](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [Änderungsprotokoll](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [Datenschutzerklärung](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [MIT-Lizenz](../../LICENSE)
