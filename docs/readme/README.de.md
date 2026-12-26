# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | **Deutsch** | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia-App-Symbol" width="128"></p>

PickVia leitet jeden Weblink, jede E-Mail und jede Datei auf macOS direkt an den gewünschten Browser, das Profil, die Mail-App oder den Editor weiter.

Ab macOS 26 nutzt PickVia standardmäßig Liquid Glass und lässt sich unter Allgemein → Verhalten jederzeit auf das klassische macOS-Erscheinungsbild umstellen. macOS 14–15 verwenden das klassische Erscheinungsbild.

[Website](https://kiteretsu903.github.io/pick-via/) | [Öffentliche Versionen](https://github.com/kiteretsu903/pick-via/releases) | [Versionshinweise v2.0.1](../../docs/releases/v2.0.1.md)

## Sprachen

PickVia ist in App, Website und README vollständig in 12 Sprachen lokalisiert, einschließlich Rechts-nach-links-Layout für Arabisch.

## Download

[PickVia v2.0.1 herunterladen](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.1/PickVia-v2.0.1.dmg) | [Alle Versionen](https://github.com/kiteretsu903/pick-via/releases)

PickVia erfordert macOS 14 Sonoma oder neuer auf Apple Silicon.

## Installation

1. Öffne `PickVia-v2.0.1.dmg` und klicke doppelt auf **PickVia**, um die App automatisch in **Programme** zu installieren und zu starten.
2. Wähle deine Browser aus. Du kannst PickVia auch später als Standardbrowser festlegen.
3. Mail-Einrichtung, experimentelle Safari-Profile und Datei-Routing sind optional und jederzeit in den Einstellungen konfigurierbar.

## Weblinks und einfache Regeln

Wähle einen aktivierten Browser, ein erkanntes Profil oder einen unterstützten Privatmodus. In den Browser-Einstellungen sorgen Hauptschalter pro Browser, einklappbare deaktivierte Bereiche sowie Sortieren per Drag-and-drop oder Pfeiltasten für Übersicht. Wähle **Profile suchen**, wenn du Profile eines Browsers verwenden möchtest. PickVia sucht in den Browsereinstellungen nach Profilnamen und IDs. Verlauf, Passwörter und Cookies werden nicht gelesen.

Lass dich jedes Mal fragen oder lege ein Standardziel mit geordneten Ausnahmen für Domain, Pfad, Quell-App oder Sondertasten fest. Die erste passende Ausnahme gewinnt. **Link testen** erklärt das Ergebnis lokal, ohne eine App zu öffnen oder eine Netzwerkanfrage zu senden.

Nutze Maus, Pfeiltasten, Ziffern oder zugewiesene Einzeltasten-Kurzbefehle, Return und Escape. Die Auswahl startet mit neutraler Tastaturmarkierung. Den ursprünglichen Weblink kannst du kopieren.

`pickvia://open?url=…` wendet die gespeicherten Regeln an; `pickvia://choose?url=…` fragt für diese Anfrage nach. Kodiere das Ziel prozentkodiert als einzelnen Abfragewert. Das Öffnen aus der Zwischenablage akzeptiert explizite HTTP/HTTPS-Links. Normales Webseiten-Handoff bleibt unterstützt.

<p align="center"><img src="../../site/assets/screenshots/de/browser-chooser.webp" alt="PickVia-Browserauswahl mit fiktiven Browserprofilen" width="900"></p>

## Browser-Unterstützung

| Browser-Familie | Normales Öffnen | Profile und Privatmodus |
| --- | --- | --- |
| Safari und Safari Technology Preview | Unterstützt | Normale Links; experimentelle Safari-Profile (optional) |
| DuckDuckGo | Unterstützt | Verwaltete Privatumgebung auf kompatiblen Builds ohne Sandbox |
| Chrome/Chromium-, Edge-, Brave- und Vivaldi-Editionen | Unterstützt | Erkannte Profile und unterstützte Privat-Kombinationen |
| Firefox-Editionen | Unterstützt | Erkannte Profile und unterstützte Privat-Kombinationen |
| Opera, Arc und Orion | Unterstützt | Normale Links auf App-Ebene |

DuckDuckGo Privat nutzt einen getrennten, temporären Zustand. PickVia hält ihn von regulären Daten getrennt und bereinigt den eigenen Zustand nach dem Beenden des Browserprozesses, einschließlich Wiederherstellung nach einem späteren PickVia-Neustart. Ein fehlgeschlagener Privatstart bleibt in der aktuellen Anfrage und öffnet kein reguläres Fenster im Hintergrund.

Das experimentelle Safari-Profil-Routing lässt sich in den Browser-Einstellungen optional einschalten. Da Safari keine öffentliche Profil-API bietet, zeigt PickVia vorab einen Datenschutzhinweis und führt dich durch die gezielte Freigabe unter **System- & App-Schutz-Ausnahme** ab macOS 27.3+ (oder **Bedienungshilfen** auf älteren macOS-Versionen). Automatisierung für Safari Privat wird nicht unterstützt.

## Mail und Webmail

Wähle unter installierten `mailto:`-Apps. Die Auswahl verbirgt Empfänger, Betreffs und Nachrichtentext standardmäßig. Mail-Ziele wählen eine App, kein Konto und keine Identität innerhalb dieser App.

PickVia bietet zudem integrierte Ziele für Gmail, Outlook für Beruf oder Schule, Outlook.com und Fastmail im gewählten Browser oder Profil. Die Unterstützung beschränkt sich auf die Felder, die der jeweilige Anbieter korrekt übernehmen kann; Outlook-Links mit Cc/Bcc benötigen ein anderes Ziel. Prüfe den Entwurf vor dem Senden. Entwurfs-URLs können im Verlauf des empfangenden Browsers erscheinen.

<p align="center"><img src="../../site/assets/screenshots/de/mail-chooser.webp" alt="PickVia-Mailauswahl mit fiktiven E-Mail-Daten" width="900"></p>

## Apps nach Dateiformat wählen

Füge in den neu gestalteten zweispaltigen **Dateien**-Einstellungen eine Dateiendung oder einen gängigen Inhaltstyp hinzu und wähle zwischen **Schnellauswahl** und **Benutzerdefiniert**. Standard-Apps werden automatisch vorausgefüllt, und **Alle festlegen** gleicht mehrere Dateitypen auf einmal an. Lege Reihenfolge und Einzeltasten-Kurzbefehle fest und entscheide, ob jedes Mal gefragt oder direkt mit einer Standard-App geöffnet wird. Eine passende Dateiendung hat Vorrang vor einem allgemeinen Inhaltstyp.

Nutze im Finder **Öffnen mit → PickVia** oder lege PickVia als Handler für konfigurierte Typen fest. PickVia übergibt die Originaldatei unverändert an die gewählte App. Beim Abbrechen wird nichts gesendet; ist eine Datei oder App nicht verfügbar, kannst du wiederherstellen oder abbrechen.

<p align="center"><img src="../../site/assets/screenshots/de/files-settings.webp" alt="PickVia-Dateieinstellungen mit Schnellauswahl und benutzerdefiniertem Routing" width="780"></p>

## Updates

PickVia unterstützt automatische und manuelle In-App-Updates ganz ohne Telemetrie und ohne Übermittlung persönlicher Daten, Links, Nutzungs- oder Gerätedaten. Automatische Prüfungen lassen sich jederzeit in den **Über**-Einstellungen deaktivieren oder manuell über **Nach Updates suchen** starten.

## Datenschutz

- Das Routing erfolgt lokal. PickVia speichert keinen Verlauf geöffneter Links, Mail-Inhalte oder Dateien.
- Einstellungen und Profilzugriffs-Freigaben bleiben auf diesem Mac. Die Profilerkennung liest nur die zur Identifikation nötigen Metadaten, keinen Browserverlauf, keine Cookies, gespeicherten Passwörter oder Seiteninhalte.
- Gewählte Links und Dateien werden direkt an die gewählte App übergeben. Webmail wird vom empfangenden Browser und Anbieter verarbeitet.
- Optionale automatische oder manuelle Update-Prüfungen nutzen Sparkle 2 mit Ed25519-Signaturprüfung gegen eine statische `appcast.xml`-Datei auf GitHub Pages mit reinen Inline-Versionshinweisen. Es gibt weder Konten noch Werbung, Tracking oder Telemetrie.

Entferne Profilfreigaben in den Browser-Einstellungen, wenn du sie nicht mehr brauchst. Siehe die [Datenschutzerklärung](https://kiteretsu903.github.io/pick-via/privacy.html).

## Lokal bauen

Verwende `PICKVIA_SIGNING_IDENTITY` oder die von Git ignorierte Fingerabdruckdatei `.signing-identity` zusammen mit `scripts/build-app.sh`. Ein lokaler Apple-Development- oder Ad-hoc-Build unterscheidet sich von dem mit Developer ID signierten und notarisierten öffentlichen Download.

## Lizenz

MIT. Siehe [LICENSE](../../LICENSE).
