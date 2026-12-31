# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | **Français** | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="Icône de l’application PickVia">
</p>

<p align="center"><strong>PickVia</strong> est une application macOS gratuite et open source qui dirige vos liens web, liens e-mail et fichiers vers le navigateur, le profil, la messagerie ou l’éditeur de votre choix.</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>Télécharger v2.0.3</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">Site web</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">Toutes les fonctionnalités</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">Versions</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/fr/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/fr/browser-chooser.webp" alt="Sélecteur de navigateur PickVia affichant Chrome, Firefox, des profils Brave, le mode privé et Safari avec raccourcis à une touche" width="900"></picture>
</p>

Choisissez un navigateur, un profil ou une fenêtre privée à la souris, aux flèches ou avec un raccourci à une touche.

## Fonctionnalités

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/fr/rules-settings-dark.webp"><img src="../../site/assets/screenshots/fr/rules-settings.webp" alt="Fenêtre Routage et test de PickVia présentant les exceptions de domaine et l’aperçu Essayer un lien"></picture>
      <br><strong>Règles et profils</strong><br>
      Définissez un navigateur habituel et ajoutez des exceptions ordonnées par domaine, chemin, app source ou touche de modification. Testez vos règles localement avec <strong>Essayer un lien</strong>, ou déclenchez le routage via <code>pickvia://</code>.
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/fr/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/fr/mail-chooser.webp" alt="Sélecteur de messagerie PickVia affichant Apple Mail, Microsoft Outlook et Thunderbird"></picture>
      <br><strong>Messagerie et webmail</strong><br>
      Ouvrez les liens <code>mailto:</code> dans vos apps de messagerie installées ou dans Gmail, Outlook et Fastmail avec n’importe quel profil de navigateur. Destinataires, objets et contenu restent masqués par défaut.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/fr/files-settings-dark.webp"><img src="../../site/assets/screenshots/fr/files-settings.webp" alt="Réglages Fichiers de PickVia montrant les valeurs par défaut par extension, apps du sélecteur, raccourcis et ordre"></picture>
      <br><strong>Fichiers</strong><br>
      Définissez une app par défaut ou demandez à chaque fois par extension ou type de contenu, ou ouvrez depuis le Finder avec <strong>Ouvrir avec</strong>. Les fichiers sont transmis intacts.
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/fr/settings-dark.webp"><img src="../../site/assets/screenshots/fr/settings.webp" alt="Réglages Navigateurs de PickVia présentant les interrupteurs principaux, profils, mode privé ainsi que Routage et test"></picture>
      <br><strong>Réglages Navigateurs</strong><br>
      Activez vos navigateurs, détectez leurs profils, réorganisez les cibles et attribuez des raccourcis à une touche dans une seule fenêtre de réglages native.
    </td>
  </tr>
</table>

## Navigateurs pris en charge

| Famille de navigateurs | Ouverture normale | Profils et mode privé |
| --- | --- | --- |
| Safari et Safari Technology Preview | Pris en charge | Liens ordinaires ; profils Safari expérimentaux (optionnels) |
| DuckDuckGo | Pris en charge | Environnement privé géré sur les versions compatibles hors sandbox |
| Éditions Chrome/Chromium, Edge, Brave et Vivaldi | Pris en charge | Profils détectés et modes privés pris en charge |
| Éditions Firefox | Pris en charge | Profils détectés et modes privés pris en charge |
| Opera, Arc et Orion | Pris en charge | Liens ordinaires au niveau de l’app |

Les profils Safari expérimentaux s’activent sur demande dans les réglages Navigateurs (les fenêtres privées Safari ne sont pas prises en charge). DuckDuckGo Privé utilise un état jetable isolé que PickVia nettoie après la fermeture.

## Installation

Nécessite un Mac avec Apple Silicon sous macOS 14 Sonoma ou ultérieur. Liquid Glass est utilisé à partir de macOS 26, avec une option d’apparence classique dans les Réglages.

Ouvrez [PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg) et double-cliquez sur **PickVia** pour l’installer dans Applications et le lancer.

Le routage reste local sans aucune télémétrie, la détection de profils ne lit que les métadonnées locales (jamais l’historique, les cookies ni les mots de passe) et les mises à jour facultatives Sparkle 2 utilisent une vérification de signature Ed25519.

## Compiler localement

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

Définissez `PICKVIA_SIGNING_IDENTITY` ou placez l’empreinte SHA-1 de votre certificat dans le fichier `.signing-identity` ignoré par Git. Une compilation locale Apple Development ou ad hoc est distincte du téléchargement public signé par Developer ID et notarié.

---

[Toutes les fonctionnalités](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [Journal des modifications](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [Politique de confidentialité](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [Licence MIT](../../LICENSE)
