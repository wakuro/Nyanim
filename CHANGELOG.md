# Versions de Nyanim

## 0.6.1 bêta

- La recherche affiche les fiches dès la réponse d’AniList. Tu peux les ouvrir pendant la vérification des sources VOSTFR.
- Le menu des saisons affiche les saisons identifiées même quand les épisodes sont encore en cours de recherche. Les liens d’AniList complètent les saisons et parties absentes de l’index local.
- La recherche regroupe les saisons reliées et garde les séries dérivées séparées. Une recherche précise ouvre la saison demandée.

## 0.6.0 bêta

- Au générique, le lecteur propose la suite de la série ou le prochain titre de « À suivre » si l’épisode y figurait. Un refus coupe l’enchaînement et laisse une suggestion similaire. À la fin de la vidéo, retour à l’accueil.
- Les galeries d’images proposent plusieurs affiches, fonds, logos et vignettes. Les visuels français ou sans texte et les meilleures résolutions passent en premier.
- Nyaa.si reconnaît davantage de titres alternatifs, de saisons et de parties. La veille consulte les nouvelles sorties chaque minute tant que le système le permet.
- « À suivre » réagit aux confirmations VOSTFR de l’épisode attendu, y compris pendant la lecture.
- Les recommandations et le carrousel varient d’une visite à l’autre selon les goûts et les suggestions déjà affichées.
- La reprise est prioritaire dans la file de préparation. Sur ordinateur, le moteur évite de parcourir un dossier de téléchargement neuf.
- Les chargements, transitions, survols et retours tactiles tiennent compte de la réduction des animations.

## 0.5.0 bêta

La série 0.5 ouvre le cycle de bêta publique. Les anciennes archives de test portant le numéro 1.0.2 précèdent cette bêta.

- Le premier lancement se fait en deux étapes. Choisis la langue puis trois à cinq œuvres terminées pour personnaliser l’accueil.
- Le profil local réunit bibliothèque, historique, reprises et préférences. La bêta ne propose plus de connexion à un serveur de comptes.
- Sur téléphone, le logo, la recherche et le profil restent en haut de l’accueil pendant le défilement. Le fond de la Galerie se prolonge derrière les commandes.
- Les saisons reconnues partagent une fiche et une progression globale. Les épisodes et les reprises restent associés à leur saison.
- La recherche présente les titres déjà vérifiés dès la première lettre. Le planning se prépare à l’ouverture avec priorité aux sorties du jour.
- Le lecteur mpv et la source Nyaa.si sont intégrés. Les sources personnelles de lecture restent facultatives.

## Numérotation et compilations

Les correctifs incrémentent le troisième numéro. Les évolutions importantes ouvrent une nouvelle série de bêta.

La version commune se trouve dans `app/pubspec.yaml`. Augmenter le numéro après `+` à chaque livraison. Le lancement manuel compile les quatre archives. Une étiquette comme `v0.5.0-beta` ou `v0.5.0-beta.2` les publie aussi dans GitHub Releases et Packages avec leurs empreintes SHA-256.
