# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | **Français** | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="Icône de l’application PickVia" width="128"></p>

PickVia dirige chaque lien web, e-mail et fichier vers le navigateur, le profil, la messagerie ou l’éditeur de votre choix sur macOS.

Sur macOS 26 ou ultérieur, PickVia utilise Liquid Glass par défaut et peut revenir à l’apparence macOS classique à tout moment dans Général → Comportement. macOS 14–15 utilisent l’apparence classique.

[Site web](https://kiteretsu903.github.io/pick-via/) | [Versions publiques](https://github.com/kiteretsu903/pick-via/releases) | [Notes de version v2.0.1](../../docs/releases/v2.0.1.md)

## Langues

PickVia est localisée en 12 langues dans l’application, le site web et le README, y compris la prise en charge de la mise en page de droite à gauche (RTL) pour l’arabe.

## Téléchargement

[Télécharger PickVia v2.0.1](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.1/PickVia-v2.0.1.dmg) | [Toutes les versions](https://github.com/kiteretsu903/pick-via/releases)

PickVia nécessite macOS 14 Sonoma ou version ultérieure sur Apple Silicon.

## Installation

1. Ouvrez `PickVia-v2.0.1.dmg` et double-cliquez sur **PickVia** pour l’installer automatiquement dans **Applications** et le lancer.
2. Choisissez vos navigateurs à l’écran. Vous pourrez définir PickVia comme navigateur par défaut plus tard.
3. La configuration de la messagerie, les profils Safari expérimentaux et le routage des fichiers sont facultatifs et réglables à tout moment dans les Réglages.

## Liens web et règles simples

Choisissez un navigateur activé, un profil détecté ou un mode privé pris en charge. Dans les réglages Navigateurs, utilisez les interrupteurs principaux par navigateur, les sections désactivées repliables et la réorganisation par glisser-déposer ou flèches pour garder votre liste claire. Pour utiliser les profils d’un navigateur, cliquez sur **Rechercher des profils**. PickVia recherche les noms et identifiants des profils dans les réglages du navigateur. L’app ne lit ni votre historique, ni vos mots de passe, ni vos cookies.

Demandez à chaque fois, ou choisissez une destination habituelle et ajoutez des exceptions ordonnées par domaine, chemin, app source ou touches de modification. La première exception correspondante l’emporte. **Tester un lien** explique le résultat localement sans ouvrir d’application ni effectuer de requête réseau.

Utilisez la souris, les flèches, les chiffres ou des raccourcis à une seule touche attribués, Entrée et Échap. Le sélecteur démarre sur une sélection clavier neutre et vous pouvez copier le lien web d’origine.

`pickvia://open?url=…` applique les règles enregistrées ; `pickvia://choose?url=…` demande pour cette requête. Encodez la destination en pourcentage en une seule valeur de requête. L’ouverture depuis le presse-papiers accepte les liens HTTP/HTTPS explicites. Le Handoff habituel des pages web reste pris en charge.

<p align="center"><img src="../../site/assets/screenshots/fr/browser-chooser.webp" alt="Sélecteur de navigateur PickVia avec des profils fictifs" width="900"></p>

## Navigateurs pris en charge

| Famille de navigateurs | Ouverture normale | Profils et mode privé |
| --- | --- | --- |
| Safari et Safari Technology Preview | Pris en charge | Liens ordinaires ; profils Safari expérimentaux (optionnels) |
| DuckDuckGo | Pris en charge | Environnement privé géré sur les versions compatibles hors sandbox |
| Éditions Chrome/Chromium, Edge, Brave et Vivaldi | Pris en charge | Profils détectés et modes privés pris en charge |
| Éditions Firefox | Pris en charge | Profils détectés et modes privés pris en charge |
| Opera, Arc et Orion | Pris en charge | Liens ordinaires au niveau de l’app |

DuckDuckGo Privé utilise un état séparé et jetable. PickVia le tient isolé des données ordinaires et nettoie son état dédié à la fermeture du navigateur, y compris avec récupération après un redémarrage ultérieur de PickVia. Un lancement privé échoué reste sur la demande en cours et n’ouvre jamais silencieusement une fenêtre normale.

Le routage expérimental des profils Safari est optionnel dans les réglages Navigateurs. Safari ne proposant pas d’API publique de profils, PickVia affiche un avertissement de confidentialité préalable et vous guide pour accorder une autorisation ciblée dans **Contournement de la protection du système et des apps** sous macOS 27.3+ (ou **Accessibilité** sur les versions antérieures de macOS). L’automatisation de la navigation privée Safari n’est pas prise en charge.

## Messagerie et webmail

Choisissez parmi les applications `mailto:` installées. Le sélecteur masque par défaut destinataires, objets et contenu des messages. Les cibles de messagerie sélectionnent une application, pas un compte ni une identité dans cette application.

PickVia inclut également des destinations intégrées pour Gmail, Outlook professionnel ou scolaire, Outlook.com et Fastmail dans le navigateur ou profil choisi. La prise en charge est limitée aux champs que chaque fournisseur peut préremplir correctement ; les liens Outlook avec Cc/Cci nécessitent une autre cible. Vérifiez le brouillon avant l’envoi ; les URL de brouillon peuvent apparaître dans l’historique du navigateur récepteur.

<p align="center"><img src="../../site/assets/screenshots/fr/mail-chooser.webp" alt="Sélecteur de messagerie PickVia avec des données fictives" width="900"></p>

## Choisir une app selon le format de fichier

Dans les réglages **Fichiers** repensés à deux colonnes, ajoutez une extension ou un type de contenu courant et choisissez entre les modes **Sélection rapide** et **Personnalisé**. Les apps par défaut sont pré-remplies automatiquement et l’action groupée **Tout définir** permet d’aligner plusieurs types rapidement. Définissez l’ordre des apps et les raccourcis à une touche, puis choisissez de demander à chaque fois ou d’ouvrir avec une app par défaut. Une correspondance d’extension prévaut sur un type de contenu général.

Depuis le Finder, utilisez **Ouvrir avec → PickVia** ou définissez PickVia comme gestionnaire des types configurés. PickVia transmet le fichier d’origine intact à l’app choisie. Annuler n’envoie rien ; si un fichier ou une app est indisponible, vous pouvez récupérer ou annuler.

<p align="center"><img src="../../site/assets/screenshots/fr/files-settings.webp" alt="Réglages Fichiers de PickVia présentant les modes Sélection rapide et Personnalisé" width="780"></p>

## Mises à jour

PickVia prend en charge les mises à jour automatiques et manuelles intégrées, sans aucune télémétrie ni envoi de données personnelles, liens, usages ou informations d’appareil. Vous pouvez désactiver la vérification automatique à tout moment dans les réglages **À propos** ou vérifier manuellement avec **Rechercher les mises à jour**.

## Confidentialité

- Le routage est local. PickVia ne conserve aucun historique des liens ouverts, du contenu des e-mails ou des fichiers.
- Les réglages et autorisations d’accès aux profils restent sur ce Mac. La détection de profils ne lit que les métadonnées nécessaires à leur identification, jamais l’historique de navigation, les cookies, les mots de passe enregistrés ou le contenu des pages.
- Les liens et fichiers sélectionnés sont remis directement à l’app choisie. Le webmail est géré par le navigateur récepteur et le fournisseur.
- Les vérifications facultatives automatiques ou manuelles utilisent Sparkle 2 avec vérification de signature Ed25519 sur un fichier statique `appcast.xml` hébergé sur GitHub Pages, avec notes de version intégrées uniquement. Il n’y a ni compte, ni publicité, ni suivi, ni télémétrie.

Supprimez les autorisations de profil dans les réglages Navigateurs lorsqu’elles ne sont plus nécessaires. Consultez la [Politique de confidentialité](https://kiteretsu903.github.io/pick-via/privacy.html).

## Compiler localement

Utilisez `PICKVIA_SIGNING_IDENTITY` ou le fichier d’empreinte `.signing-identity` ignoré par Git avec `scripts/build-app.sh`. Une compilation locale Apple Development ou ad hoc est distincte du téléchargement public signé par Developer ID et notarié.

## Licence

MIT. Voir [LICENSE](../../LICENSE).
