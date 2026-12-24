# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · **Deutsch** · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia-App-Symbol" width="128"></p>

PickVia hilft dir unter macOS dabei, für jeden Weblink, jeden E-Mail-Link und jede Datei die richtige App zu wählen.

PickVia v2.0.0 ist mit Apple Developer ID signiert und notarisiert und bietet ein Einzel-Symbol-DMG mit automatischer Doppelklick-Installation, integrierte signierte Sparkle-2-Updates, eine überarbeitete native macOS-Oberfläche, neu gestaltetes Datei-Routing, experimentelle Safari-Profile sowie 12 synchronisierte Sprachen. Die Bildschirmfotos zeigen die englische Oberfläche.

Unter macOS 26 oder neuer ist Liquid Glass standardmäßig aktiviert und lässt sich unter Allgemein → Verhalten sofort auf klassische Materialien und umrahmte Tasten umstellen. macOS 14–15 nutzen das klassische Erscheinungsbild. Die Einstellungen laufen in einem separaten `PickViaSettings`-Hilfsprozess, damit Speicher- und CPU-Verbrauch im Hintergrund minimal bleiben.

[Website](https://kiteretsu903.github.io/pick-via/) · [Öffentliche Versionen](https://github.com/kiteretsu903/pick-via/releases) · [Versionshinweise v2.0.0](../../docs/releases/v2.0.0.md)

## Sprachen

PickVia ist in App, Website und README vollständig in 12 Sprachen lokalisiert, einschließlich Rechts-nach-links-Layout für Arabisch.

## Download

[PickVia v2.0.0 herunterladen](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.0/PickVia-v2.0.0.dmg) · [Alle Versionen](https://github.com/kiteretsu903/pick-via/releases)

PickVia erfordert macOS 14 Sonoma oder neuer auf Apple Silicon.

## Installation

1. Öffne `PickVia-v2.0.0.dmg` und klicke doppelt auf **PickVia**, um die App automatisch in **Programme** zu installieren und zu starten.
2. Folge der 3-Schritte-Einführung, um PickVia als HTTP/HTTPS-Handler einzurichten und installierte Browser zu erkennen.
3. Mail-Einrichtung, experimentelle Safari-Profile und Datei-Routing sind optional und jederzeit in den Einstellungen konfigurierbar.

PickVia v2.0.0 ist mit Apple Developer ID signiert und von Apple notarisiert und öffnet sich direkt ohne Gatekeeper-Umwege.

## Weblinks und einfache Regeln

Wähle einen aktivierten Browser, ein erkanntes Profil oder einen unterstützten Privatmodus. In den Browser-Einstellungen sorgen Hauptschalter pro Browser, einklappbare deaktivierte Bereiche sowie Sortieren per Drag-and-drop oder Pfeiltasten für Übersicht. Gewähre Profilzugriff nur bei Bedarf über das geführte **Dateien & Ordner**-HUD (aktualisiert für macOS 27.3+); der Zugriff lässt sich jederzeit wieder entziehen.

Lass dich jedes Mal fragen oder lege ein Standardziel mit geordneten Ausnahmen für Domain, Pfad, Quell-App oder Sondertasten fest. Die erste passende Ausnahme gewinnt. **Link testen** erklärt das Ergebnis lokal, ohne eine App zu öffnen oder eine Netzwerkanfrage zu senden.

Nutze Maus, Pfeiltasten, Ziffern oder zugewiesene Einzeltasten-Kurzbefehle, Return und Escape. Die Auswahl startet mit neutraler Tastaturmarkierung. Den ursprünglichen Weblink kannst du kopieren.

`pickvia://open?url=…` wendet die gespeicherten Regeln an; `pickvia://choose?url=…` fragt für diese Anfrage nach. Kodiere das Ziel prozentkodiert als einzelnen Abfragewert. Das Öffnen aus der Zwischenablage akzeptiert explizite HTTP/HTTPS-Links. Normales Webseiten-Handoff bleibt unterstützt.

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="PickVia-Browserauswahl mit fiktiven Browserprofilen" width="900"></p>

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

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="PickVia-Mailauswahl mit fiktiven E-Mail-Daten" width="900"></p>

## Apps nach Dateiformat wählen

Füge in den neu gestalteten zweispaltigen **Dateien**-Einstellungen eine Dateiendung oder einen gängigen Inhaltstyp hinzu und wähle zwischen **Schnellauswahl** und **Benutzerdefiniert**. Standard-Apps werden automatisch vorausgefüllt, und **Alle festlegen** gleicht mehrere Dateitypen auf einmal an. Lege Reihenfolge und Einzeltasten-Kurzbefehle fest und entscheide, ob jedes Mal gefragt oder direkt mit einer Standard-App geöffnet wird. Eine passende Dateiendung hat Vorrang vor einem allgemeinen Inhaltstyp.

Nutze im Finder **Öffnen mit → PickVia** oder lege PickVia als Handler für konfigurierte Typen fest. PickVia übergibt die Originaldatei unverändert an die gewählte App. Beim Abbrechen wird nichts gesendet; ist eine Datei oder App nicht verfügbar, kannst du wiederherstellen oder abbrechen.

<p align="center"><img src="../../docs/screenshots/pickvia-files-settings@2x.png" alt="PickVia-Dateieinstellungen mit Schnellauswahl und benutzerdefiniertem Routing" width="780"></p>

## Updates

PickVia nutzt Sparkle 2 (`2.11.0`) mit Ed25519-Signaturprüfung gegen einen statischen `appcast.xml`-Feed auf GitHub Pages. Automatische Update-Prüfungen erheben keinerlei Telemetrie, senden keine personenbezogenen Daten, Links, Nutzungs- oder Gerätedaten und lassen sich jederzeit in den **Über**-Einstellungen deaktivieren. Manuelle Prüfungen sind über **Nach Updates suchen** möglich.

## Datenschutz

- Das Routing erfolgt lokal. PickVia speichert keinen Verlauf geöffneter Links, Mail-Inhalte oder Dateien.
- Einstellungen und Profilzugriffs-Freigaben bleiben auf diesem Mac. Die Profilerkennung liest nur die zur Identifikation nötigen Metadaten, keinen Browserverlauf, keine Cookies, gespeicherten Passwörter oder Seiteninhalte.
- Gewählte Links und Dateien werden direkt an die gewählte App übergeben. Webmail wird vom empfangenden Browser und Anbieter verarbeitet.
- Optionale automatische oder manuelle Update-Prüfungen laden lediglich die statische Datei `appcast.xml` von GitHub Pages mit eingebetteten Versionshinweisen. Es gibt kein Konto, keine Werbung, kein Tracking und keine Telemetrie.

Entferne Profilfreigaben in den Browser-Einstellungen, wenn du sie nicht mehr brauchst. Siehe die [Datenschutzerklärung](https://kiteretsu903.github.io/pick-via/privacy.html).

## Lokal bauen

Verwende `PICKVIA_SIGNING_IDENTITY` oder die von Git ignorierte Fingerabdruckdatei `.signing-identity` zusammen mit `scripts/build-app.sh`. Ein lokaler Apple-Development- oder Ad-hoc-Build unterscheidet sich von dem mit Developer ID signierten und notarisierten öffentlichen Download.

## Lizenz

MIT. Siehe [LICENSE](../../LICENSE).
