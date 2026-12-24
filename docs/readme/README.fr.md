# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · **Français** · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="Icône de l’application PickVia" width="128"></p>

PickVia vous aide à choisir la bonne application pour chaque lien web, lien e-mail ou fichier sur macOS.

PickVia v2.0.0 est signée avec un Apple Developer ID et notariée par Apple, et propose un DMG à icône unique avec installation automatique par double-clic, des mises à jour signées Sparkle 2 intégrées, une interface macOS native repensée, un routage des fichiers refondu, la prise en charge expérimentale des profils Safari et 12 langues synchronisées. Les captures d’écran montrent l’interface en anglais.

Sur macOS 26 ou version ultérieure, Liquid Glass est activé par défaut et peut être désactivé dans Général → Comportement pour retrouver des matériaux classiques et des boutons bordés. macOS 14–15 utilisent l’apparence classique. Les Réglages s’exécutent dans un processus auxiliaire séparé `PickViaSettings` afin de garder une empreinte mémoire et CPU minimale en arrière-plan.

[Site web](https://kiteretsu903.github.io/pick-via/) · [Versions publiques](https://github.com/kiteretsu903/pick-via/releases) · [Notes de version v2.0.0](../../docs/releases/v2.0.0.md)

## Langues

PickVia est localisée en 12 langues dans l’application, le site web et le README, y compris la prise en charge de la mise en page de droite à gauche (RTL) pour l’arabe.

## Téléchargement

[Télécharger PickVia v2.0.0](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.0/PickVia-v2.0.0.dmg) · [Toutes les versions](https://github.com/kiteretsu903/pick-via/releases)

PickVia nécessite macOS 14 Sonoma ou version ultérieure sur Apple Silicon.

## Installation

1. Ouvrez `PickVia-v2.0.0.dmg` et double-cliquez sur **PickVia** pour l’installer automatiquement dans **Applications** et le lancer.
2. Suivez la présentation en 3 étapes pour définir PickVia comme gestionnaire HTTP/HTTPS et détecter les navigateurs installés.
3. La configuration de la messagerie, les profils Safari expérimentaux et le routage des fichiers sont facultatifs et réglables à tout moment dans les Réglages.

PickVia v2.0.0 est signée avec un Developer ID et notariée par Apple : elle s’ouvre directement sans contournement de quarantaine Gatekeeper.

## Liens web et règles simples

Choisissez un navigateur activé, un profil détecté ou un mode privé pris en charge. Dans les réglages Navigateurs, utilisez les interrupteurs principaux par navigateur, les sections désactivées repliables et la réorganisation par glisser-déposer ou flèches pour garder votre liste claire. Accordez l’accès aux profils uniquement au besoin via le guide HUD **Fichiers et dossiers** (mis à jour pour macOS 27.3+) ; cet accès peut être révoqué à tout moment.

Demandez à chaque fois, ou choisissez une destination habituelle et ajoutez des exceptions ordonnées par domaine, chemin, app source ou touches de modification. La première exception correspondante l’emporte. **Tester un lien** explique le résultat localement sans ouvrir d’application ni effectuer de requête réseau.

Utilisez la souris, les flèches, les chiffres ou des raccourcis à une seule touche attribués, Entrée et Échap. Le sélecteur démarre sur une sélection clavier neutre et vous pouvez copier le lien web d’origine.

`pickvia://open?url=…` applique les règles enregistrées ; `pickvia://choose?url=…` demande pour cette requête. Encodez la destination en pourcentage en une seule valeur de requête. L’ouverture depuis le presse-papiers accepte les liens HTTP/HTTPS explicites. Le Handoff habituel des pages web reste pris en charge.

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="Sélecteur de navigateur PickVia avec des profils fictifs" width="900"></p>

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

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="Sélecteur de messagerie PickVia avec des données fictives" width="900"></p>

## Choisir une app selon le format de fichier

Dans les réglages **Fichiers** repensés à deux colonnes, ajoutez une extension ou un type de contenu courant et choisissez entre les modes **Sélection rapide** et **Personnalisé**. Les apps par défaut sont pré-remplies automatiquement et l’action groupée **Tout définir** permet d’aligner plusieurs types rapidement. Définissez l’ordre des apps et les raccourcis à une touche, puis choisissez de demander à chaque fois ou d’ouvrir avec une app par défaut. Une correspondance d’extension prévaut sur un type de contenu général.

Depuis le Finder, utilisez **Ouvrir avec → PickVia** ou définissez PickVia comme gestionnaire des types configurés. PickVia transmet le fichier d’origine intact à l’app choisie. Annuler n’envoie rien ; si un fichier ou une app est indisponible, vous pouvez récupérer ou annuler.

<p align="center"><img src="../../docs/screenshots/pickvia-files-settings@2x.png" alt="Réglages Fichiers de PickVia présentant les modes Sélection rapide et Personnalisé" width="780"></p>

## Mises à jour

PickVia utilise Sparkle 2 (`2.11.0`) avec vérification de signature Ed25519 pour consulter un flux statique `appcast.xml` hébergé sur GitHub Pages. Les vérifications automatiques ne collectent aucune télémétrie, n’envoient aucune donnée personnelle, aucun lien ni aucune donnée d’utilisation ou d’appareil, et peuvent être désactivées à tout moment dans **À propos**. Vous pouvez aussi vérifier manuellement via **Rechercher des mises à jour**.

## Confidentialité

- Le routage est local. PickVia ne conserve aucun historique des liens ouverts, du contenu des e-mails ou des fichiers.
- Les réglages et autorisations d’accès aux profils restent sur ce Mac. La détection de profils ne lit que les métadonnées nécessaires à leur identification, jamais l’historique de navigation, les cookies, les mots de passe enregistrés ou le contenu des pages.
- Les liens et fichiers sélectionnés sont remis directement à l’app choisie. Le webmail est géré par le navigateur récepteur et le fournisseur.
- Les vérifications automatiques optionnelles ou manuelles récupèrent uniquement le fichier statique `appcast.xml` depuis GitHub Pages avec des notes de version intégrées. Aucun compte, aucune publicité, aucun suivi ni télémétrie.

Supprimez les autorisations de profil dans les réglages Navigateurs lorsqu’elles ne sont plus nécessaires. Consultez la [Politique de confidentialité](https://kiteretsu903.github.io/pick-via/privacy.html).

## Compiler localement

Utilisez `PICKVIA_SIGNING_IDENTITY` ou le fichier d’empreinte `.signing-identity` ignoré par Git avec `scripts/build-app.sh`. Une compilation locale Apple Development ou ad hoc est distincte du téléchargement public signé par Developer ID et notarié.

## Licence

MIT. Voir [LICENSE](../../LICENSE).
