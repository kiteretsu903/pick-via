# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · **Français** · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="Icône de l’application PickVia" width="128"></p>

PickVia vous aide à choisir la bonne application pour un lien web, un lien de messagerie ou un fichier.

**La prochaine version, recentrée sur les fonctions essentielles, est en développement sur cette branche.** Le téléchargement public reste la [v1.5.1](https://github.com/kiteretsu903/pick-via/releases/tag/v1.5.1) ; il ne comprend pas toutes les modifications décrites ci-dessous. Les captures montrent l’interface anglaise.

Dans la prochaine version, Liquid Glass est activé par défaut à partir de macOS 26. Désactivez-le dans Général → Comportement pour utiliser les matériaux classiques et les boutons à bordure. Le choix prend effet immédiatement ; macOS 14–15 utilisent l’apparence classique.

[Site web](https://kiteretsu903.github.io/pick-via/) · [Versions publiques](https://github.com/kiteretsu903/pick-via/releases) · [Préparation de la publication](../../docs/releases/refocus-readiness.md)

## Langues

Les ressources existantes de l’application et du site couvrent 80 langues, avec les dispositions de droite à gauche correspondantes. Ce README est disponible en 12 langues. Les nouveaux écrans et les écrans conservés sont en cours de vérification pour la prochaine version.

## Téléchargement

[Télécharger la version publique actuelle](https://github.com/kiteretsu903/pick-via/releases/latest).

PickVia cible macOS 14 Sonoma ou une version ultérieure sur Apple Silicon.

## Installation

1. Ouvrez le DMG téléchargé et faites glisser **PickVia** dans **Applications**.
2. Ouvrez PickVia et suivez l’assistant d’accueil pour le définir comme gestionnaire HTTP/HTTPS.
3. La configuration du courrier est facultative.

La prochaine version permet aussi de sélectionner PickVia dans le menu **Ouvrir avec** du Finder pour un fichier ; cette nouveauté ne fait pas partie du téléchargement public actuel.

Le téléchargement actuel, la v1.5.1, utilise un certificat Apple Development et n’est pas notarié. Si macOS le bloque, consultez sa page de publication et utilisez **Confidentialité et sécurité → Ouvrir quand même** uniquement si vous faites confiance à la source. La prochaine version n’est pas encore une version publique notariée.

## Liens web et règles simples

Choisissez un navigateur activé, un profil détecté ou un mode privé pris en charge. Activez, masquez, renommez et réordonnez les destinations dans les réglages des navigateurs. Accordez l’accès aux profils lorsque vous en avez besoin ; vous pourrez le retirer par la suite.

Demandez un choix à chaque fois, ou sélectionnez une destination habituelle et ajoutez des exceptions ordonnées pour un domaine, un chemin, une application source ou des touches de modification. La première exception correspondante s’applique. **Essayer un lien** explique le résultat localement, sans ouvrir d’application ni effectuer de requête réseau.

Utilisez la souris, les touches fléchées, les chiffres ou les raccourcis à une touche attribués, Entrée et Échap. Le sélecteur commence avec une sélection clavier neutre. Vous pouvez copier le lien web d’origine.

`pickvia://open?url=…` applique les règles enregistrées ; `pickvia://choose?url=…` demande un choix pour cette requête. Encodez la destination en pourcentage dans une seule valeur de paramètre. L’ouverture depuis le presse-papiers accepte les liens HTTP/HTTPS explicites. Le transfert Handoff ordinaire de pages web reste pris en charge.

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="Sélecteur de navigateur PickVia avec des profils de navigateur fictifs" width="900"></p>

## Navigateurs pris en charge

Ce tableau décrit les fonctions conservées. La vérification native finale est suivie dans la [préparation de la publication](../../docs/releases/refocus-readiness.md) ; il ne signifie pas que chaque version de navigateur et chaque état de démarrage a été validé.

| Famille de navigateurs | Ouverture ordinaire | Profils et navigation privée |
| --- | --- | --- |
| Safari et Safari Technology Preview | Conservée | Liens ordinaires uniquement |
| DuckDuckGo | Conservée | Environnement privé géré sur les versions compatibles sans sandbox |
| Éditions de Chrome/Chromium, Edge, Brave et Vivaldi | Conservée | Profils détectés et combinaisons privées prises en charge |
| Éditions de Firefox | Conservée | Profils détectés et combinaisons privées prises en charge |
| Opera, Arc et Orion | Conservée | Liens ordinaires au niveau de l’application |

Le mode privé de DuckDuckGo utilise des données temporaires séparées. PickVia les isole des données ordinaires et nettoie les données dont il est responsable après l’arrêt du processus du navigateur, y compris lors de la récupération après un redémarrage ultérieur de PickVia. Si le lancement privé échoue, la requête reste en attente ; aucune fenêtre ordinaire n’est ouverte silencieusement.

L’automatisation des profils et du mode privé de Safari, ainsi que les applications web Safari, sont retirées de la prochaine version. Les destinations Safari existantes associées à un profil seront indisponibles, sans devenir silencieusement des destinations Safari ordinaires. Sélectionnez explicitement une autre destination. L’ouverture ordinaire dans Safari est conservée.

## Courrier et Webmail

Choisissez parmi les applications `mailto:` installées. Le sélecteur masque par défaut les destinataires, l’objet et le texte du message. Les destinations de messagerie sélectionnent une application, pas un compte ni une identité au sein de cette application.

La prochaine version conserve les destinations intégrées Gmail, Outlook professionnel ou scolaire, Outlook.com et Fastmail dans le navigateur ou le profil choisi. La prise en charge se limite aux champs que chaque fournisseur peut correctement renseigner ; les liens Outlook avec Cc/Cci nécessitent une autre destination. Vérifiez le brouillon avant l’envoi. Les URL des brouillons peuvent apparaître dans l’historique du navigateur destinataire.

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="Sélecteur de messagerie PickVia avec des données de courrier fictives" width="900"></p>

## Choisir des applications par format de fichier

Dans **Fichiers**, ajoutez une extension ou un type de contenu courant, puis choisissez les applications proposées pour ce format. Définissez leur ordre et leurs raccourcis à une touche, puis choisissez entre demander à chaque fois et utiliser une application par défaut. Une correspondance par extension est prioritaire sur un type de contenu général.

Dans le Finder, utilisez **Ouvrir avec → PickVia**. PickVia transmet le fichier d’origine à l’application choisie. Annuler n’envoie rien ; si le fichier ou l’application est indisponible, vous pouvez corriger le problème ou annuler. Les réglages de format enregistrés restent actifs après un redémarrage.

Enregistrer ces réglages ne modifie pas les associations par défaut du Finder. Vous pouvez modifier explicitement une association dans le Finder. Les dossiers, les actions sur le dossier parent, l’impression, le traitement propre aux exécutables et les règles complexes sur les fichiers sortent du périmètre de la prochaine version.

## Confidentialité

- Le routage est local. PickVia ne conserve aucun historique des liens ouverts, du contenu des courriers ou des fichiers.
- Les réglages et les autorisations d’accès aux profils restent sur ce Mac. La détection lit les métadonnées nécessaires pour identifier les profils, sans lire l’historique de navigation, les cookies, les mots de passe enregistrés ni le contenu des pages.
- Les liens et fichiers sélectionnés sont transmis à l’application choisie. Le Webmail est traité par le navigateur destinataire et son fournisseur.
- La recherche manuelle de mises à jour contacte GitHub. Il n’y a aucune requête de mise à jour au démarrage, aucun compte, aucune publicité ni télémétrie.

Retirez les autorisations de profil dans les réglages des navigateurs lorsque vous n’en avez plus besoin. Consultez la [Politique de confidentialité](https://kiteretsu903.github.io/pick-via/privacy.html), y compris la notice sur la prochaine version.

## Compilation locale

Utilisez `PICKVIA_SIGNING_IDENTITY` ou le fichier d’empreinte `.signing-identity`, ignoré par Git, avec `scripts/build-app.sh`. Une compilation locale Apple Development ou ad hoc se distingue d’un téléchargement public notarié. Les vérifications de publication restantes et les exigences de signature externes sont consignées dans la [préparation de la publication](../../docs/releases/refocus-readiness.md).

## Licence

MIT. Voir [LICENSE](../../LICENSE).
