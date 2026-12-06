# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · **Deutsch** · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia-App-Symbol" width="128"></p>

PickVia hilft dir, die passende App für einen Weblink, E-Mail-Link oder eine Datei zu wählen.

**Die auf die wesentlichen Funktionen konzentrierte nächste Version wird auf diesem Branch entwickelt.** Der öffentliche Download bleibt [v1.5.1](https://github.com/kiteretsu903/pick-via/releases/tag/v1.5.1); er enthält nicht alle unten beschriebenen Änderungen. Die Bildschirmfotos zeigen die englische Oberfläche.

In der nächsten Version ist Liquid Glass ab macOS 26 standardmäßig aktiviert. Unter Allgemein → Verhalten lässt es sich für klassische Materialien und umrandete Tasten ausschalten. Die Änderung gilt sofort; macOS 14–15 verwenden das klassische Erscheinungsbild.

[Website](https://kiteretsu903.github.io/pick-via/) · [Öffentliche Versionen](https://github.com/kiteretsu903/pick-via/releases) · [Veröffentlichung vorbereiten](../../docs/releases/refocus-readiness.md)

## Sprachen

Die vorhandenen App- und Website-Ressourcen decken 80 Sprachen ab, einschließlich der entsprechenden Rechts-nach-links-Layouts. Diese README ist in 12 Sprachen verfügbar. Neue und beibehaltene Ansichten werden für die nächste Version geprüft.

## Download

[Aktuelle öffentliche Version herunterladen](https://github.com/kiteretsu903/pick-via/releases/latest).

PickVia richtet sich an macOS 14 Sonoma oder neuer auf Apple Silicon.

## Installation

1. Öffne das heruntergeladene DMG und ziehe **PickVia** nach **Programme**.
2. Öffne PickVia und folge der Begrüßungseinrichtung, um es als HTTP-/HTTPS-Handler festzulegen.
3. Die Mail-Einrichtung ist optional.

Die nächste Version unterstützt auch die Auswahl von PickVia im Finder-Menü **Öffnen mit** für eine Datei; diese neue Funktion ist im aktuellen öffentlichen Download nicht enthalten.

Der aktuelle Download v1.5.1 verwendet ein Apple Development-Zertifikat und ist nicht notarisiert. Falls macOS ihn blockiert, prüfe die Veröffentlichungsseite und verwende **Datenschutz & Sicherheit → Dennoch öffnen** nur, wenn du der Quelle vertraust. Die nächste Version ist noch keine notarisierte öffentliche Veröffentlichung.

## Weblinks und einfache Regeln

Wähle einen aktivierten Browser, ein erkanntes Profil oder einen unterstützten Privatmodus. In den Browser-Einstellungen kannst du Ziele aktivieren, ausblenden, umbenennen und neu anordnen. Gewähre Profilzugriff nur bei Bedarf; du kannst ihn später wieder entziehen.

Lass jedes Mal nachfragen oder wähle ein übliches Ziel und füge geordnete Ausnahmen für eine Domain, einen Pfad, eine Quell-App oder Modifikatortasten hinzu. Die erste passende Ausnahme gilt. **Link ausprobieren** erklärt das Ergebnis lokal, ohne eine App zu öffnen oder eine Netzwerkanfrage zu senden.

Verwende die Maus, Pfeiltasten, Zahlen oder zugewiesene Einzeltasten, die Eingabetaste und Escape. Die Auswahl beginnt mit einer neutralen Tastaturauswahl. Du kannst den ursprünglichen Weblink kopieren.

`pickvia://open?url=…` wendet die gespeicherten Regeln an; `pickvia://choose?url=…` fragt für diese Anfrage nach. Kodiere das Ziel mit Prozentkodierung als einzelnen Abfragewert. Das Öffnen aus der Zwischenablage akzeptiert eindeutige HTTP-/HTTPS-Links. Gewöhnliches Handoff für Webseiten bleibt unterstützt.

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="PickVia-Browserauswahl mit synthetischen Browserprofilen" width="900"></p>

## Browser-Unterstützung

Diese Tabelle beschreibt den beibehaltenen Umfang. Die abschließende native Prüfung wird unter [Veröffentlichung vorbereiten](../../docs/releases/refocus-readiness.md) dokumentiert; die Tabelle behauptet nicht, dass jede Browserversion und jeder Startzustand geprüft wurde.

| Browserfamilie | Gewöhnliches Öffnen | Profile und Privatmodus |
| --- | --- | --- |
| Safari und Safari Technology Preview | Beibehalten | Nur gewöhnliche Links |
| DuckDuckGo | Beibehalten | Verwaltete private Umgebung auf kompatiblen Builds ohne Sandbox |
| Editionen von Chrome/Chromium, Edge, Brave und Vivaldi | Beibehalten | Erkannte Profile und unterstützte Privatmodus-Kombinationen |
| Firefox-Editionen | Beibehalten | Erkannte Profile und unterstützte Privatmodus-Kombinationen |
| Opera, Arc und Orion | Beibehalten | Gewöhnliche Links auf App-Ebene |

DuckDuckGo Privat verwendet getrennte temporäre Daten. PickVia trennt sie von gewöhnlichen Daten und bereinigt seine eigenen Daten nach dem Ende des Browserprozesses, einschließlich der Wiederherstellung nach einem späteren Neustart von PickVia. Bei einem fehlgeschlagenen privaten Start bleibt die aktuelle Anfrage offen; es wird nicht stillschweigend ein gewöhnliches Fenster geöffnet.

Die Automatisierung von Safari-Profilen und dem Safari-Privatmodus sowie Safari-Web-Apps entfallen in der nächsten Version. Vorhandene Safari-Profilziele werden nicht verfügbar sein, statt stillschweigend zu gewöhnlichen Safari-Zielen zu werden. Wähle ausdrücklich ein anderes Ziel. Gewöhnliches Öffnen in Safari bleibt erhalten.

## Mail und Webmail

Wähle zwischen installierten `mailto:`-Apps. Die Auswahl verbirgt Empfänger, Betreff und Nachrichtentext standardmäßig. Mail-Ziele wählen eine App, kein Konto und keine Identität innerhalb dieser App.

Die nächste Version behält integrierte Ziele für Gmail, Outlook für Arbeit oder Schule, Outlook.com und Fastmail im gewählten Browser oder Profil. Unterstützt werden nur Felder, die der jeweilige Anbieter korrekt in einen Entwurf übernehmen kann; Outlook-Links mit Cc/Bcc benötigen ein anderes Ziel. Prüfe den Entwurf vor dem Senden. Entwurfs-URLs können im Verlauf des empfangenden Browsers erscheinen.

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="PickVia-Mail-Auswahl mit synthetischen E-Mail-Daten" width="900"></p>

## Apps nach Dateiformat wählen

Füge unter **Dateien** eine Erweiterung oder einen gängigen Inhaltstyp hinzu und wähle die dafür angebotenen Apps. Lege Reihenfolge und Einzeltasten fest und entscheide dann, ob jedes Mal gefragt oder standardmäßig eine App verwendet wird. Eine passende Erweiterung hat Vorrang vor einem allgemeinen Inhaltstyp.

Verwende im Finder **Öffnen mit → PickVia**. PickVia übergibt die ursprüngliche Datei an die gewählte App. Abbrechen sendet nichts; wenn Datei oder App nicht verfügbar sind, kannst du das Problem beheben oder abbrechen. Gespeicherte Formateinstellungen bleiben nach einem Neustart wirksam.

Das Speichern dieser Einstellungen ändert die Standardzuordnungen des Finders nicht. Eine Zuordnung kannst du ausdrücklich im Finder ändern. Ordner, Aktionen für übergeordnete Ordner, Drucken, die Sonderbehandlung ausführbarer Dateien und komplexe Dateiregeln gehören nicht zum Umfang der nächsten Version.

## Datenschutz

- Die Weiterleitung erfolgt lokal. PickVia speichert keinen Verlauf geöffneter Links, Mail-Inhalte oder Dateien.
- Einstellungen und Profilzugriffsrechte bleiben auf diesem Mac. Die Profilerkennung liest die zur Erkennung nötigen Metadaten, nicht den Browserverlauf, Cookies, gespeicherte Passwörter oder Seiteninhalte.
- Ausgewählte Links und Dateien werden an die gewählte App übergeben. Webmail wird vom empfangenden Browser und Anbieter verarbeitet.
- Eine manuelle Updateprüfung kontaktiert GitHub. Es gibt keine Updateanfrage beim Start, kein Konto, keine Werbung und keine Telemetrie.

Entferne Profilzugriffsrechte in den Browser-Einstellungen, wenn du sie nicht mehr benötigst. Siehe die [Datenschutzerklärung](https://kiteretsu903.github.io/pick-via/privacy.html), einschließlich des Hinweises zur nächsten Version.

## Lokal bauen

Verwende `PICKVIA_SIGNING_IDENTITY` oder die ignorierte Fingerabdruckdatei `.signing-identity` mit `scripts/build-app.sh`. Ein lokaler Apple Development- oder Ad-hoc-Build ist von einem notarisierten öffentlichen Download zu unterscheiden. Die verbleibenden Veröffentlichungstests und externen Signieranforderungen stehen unter [Veröffentlichung vorbereiten](../../docs/releases/refocus-readiness.md).

## Lizenz

MIT. Siehe [LICENSE](../../LICENSE).
