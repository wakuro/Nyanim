<p align="center">
  <img src="app/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_512.png" width="96" alt="">
</p>
<h1 align="center">Nyanim</h1>
<p align="center">Des animés et des films d’animation en VOSTFR ou en VF.<br>Ta bibliothèque et tes reprises restent sur ton appareil, sans compte.</p>
<p align="center">
  <a href="#installer-nyanim-sur-mac">Installer sur Mac</a> ·
  <a href="https://github.com/wakuro/Nyanim/actions/workflows/build-macos.yml">Builds macOS</a> ·
  <a href="app/README.md#mise-en-route">Compiler l’application</a>
</p>

![Accueil de Nyanim avec le film No Game No Life Zero](docs/images/accueil.jpg)

## Au premier lancement

Choisis la **VOSTFR** ou la **VF**, puis sélectionne **trois à cinq œuvres que tu as déjà vues et aimées**. Dix-huit affiches sont disponibles hors ligne. La recherche complète cette sélection avec les titres du catalogue. Ces choix personnalisent tes recommandations et rejoignent les œuvres terminées de ta bibliothèque sans modifier ton temps de visionnage ni écraser une reprise. Si tu as déjà un profil sur cet appareil, tu retrouves directement ton accueil.

![Langue de lecture, choix des œuvres et compte facultatif sur téléphone](docs/images/premier-lancement.jpg)

Tu peux **continuer sans compte**. Pour retrouver ton suivi sur plusieurs appareils, indique l’adresse HTTPS de ton [serveur de compte Nyanim](SERVER.md#comment-les-applications-se-connectent) au premier lancement ou depuis ton profil. Aucun serveur public n’est configuré par défaut. [Voir le premier lancement sur Mac](docs/images/premier-lancement-mac.jpg).

## Qu’est-ce que je regarde ce soir ?

La **recherche** affiche dès la première lettre les titres déjà vérifiés sur ton appareil. Les autres résultats arrivent à mesure que les sources confirment la VOSTFR. Dès l’ouverture de Nyanim, le **Planning** recharge les sorties enregistrées pour ton profil et vérifie en priorité celles du jour.

Pour les séries reconnues par l’index de Nyanim, une seule affiche regroupe les saisons. Sur la fiche, touche le nom de la saison pour choisir une autre saison ou partie disponible. Chacune garde ses épisodes vus, sa position de lecture et ses corrections. L’[index embarqué](app/tool/series_index.py) utilise les correspondances TVDB et TMDB de [Fribb/anime-lists](https://github.com/Fribb/anime-lists).

Tu as vu les huit épisodes disponibles d’une saison qui en comptera douze ? La série quitte l’accueil. Elle revient dans **À suivre** dès que le neuvième est disponible en VOSTFR. Tu peux toujours la retrouver dans ta bibliothèque.

Pour découvrir les sorties de la semaine, **Derniers épisodes sortis** regroupe les publications VOSTFR de Tsundere-Raws. Une série y apparaît une seule fois, même si l’épisode existe en plusieurs qualités.

Nyanim vérifie les sorties toutes les cinq minutes, même en cours de lecture ou quand la fenêtre est réduite. Si le système suspend l’application, la vérification reprend au réveil.

En bas d’une fiche de film, fais défiler **Films similaires** pour découvrir jusqu’à 12 films disponibles en VOSTFR, choisis selon leurs genres et tes goûts. Clique sur une affiche pour ouvrir la fiche et appuie sur **Échap** pour revenir au film précédent.

## Reprendre un épisode

Nyanim utilise **mpv** pour tous les épisodes et films, sur téléphone comme sur ordinateur. La fiche indique où tu t’es arrêté et les versions disponibles pour chaque épisode. Nyanim commence à chercher les sources dès l’ouverture de la fiche. Tu peux choisir la VF par défaut ou changer de version en cours de lecture sans perdre ta place.

Dès que **Passer le générique de fin** apparaît, l’épisode ou le film est marqué comme vu. Sans générique identifié, Nyanim attend la fin de la vidéo. Si un autre animé similaire est disponible en VOSTFR, sa lecture démarre après 15 secondes. Choisis **Annuler** pour rester sur le générique ou **Retour** pour retrouver l’accueil à jour.

![Fiche de Frieren avec reprise du deuxième épisode à 9 min 32 s et choix des sources par épisode](docs/images/fiche.jpg)

## Ma bibliothèque

Garde les films à voir pour plus tard, filtre tes favoris ou retrouve une série en cours. Sous chaque affiche, la barre indique ta progression dans la saison. Tu peux aussi corriger un titre, changer une affiche ou choisir un autre fond depuis la fiche.

![Bibliothèque de Nyanim avec les filtres séries, films et favoris et la progression sous les affiches](docs/images/bibliotheque.jpg)

## Installer Nyanim sur Mac

La version de test fonctionne sur **Mac Apple Silicon, à partir de macOS 12**.

1. Ouvre les [builds macOS](https://github.com/wakuro/Nyanim/actions/workflows/build-macos.yml?query=branch%3Amain+status%3Asuccess) et sélectionne la dernière compilation réussie.
2. Dans **Artifacts**, télécharge `Nyanim-<version>-macOS.zip`. GitHub demande une connexion pour télécharger les archives de test.
3. Décompresse l’archive et glisse **Nyanim.app** dans **Applications**. Si macOS bloque l’ouverture, consulte le [guide d’Apple](https://support.apple.com/fr-fr/102445).

Au premier lancement, le profil invité est prêt. Nyaa.si et le moteur de lecture sont inclus. Une connexion Internet est nécessaire pour découvrir les titres et lancer une vidéo. La lecture locale utilise le réseau pair à pair et peut partager des données avec d’autres utilisateurs.

## Nyanim sur téléphone

<img src="docs/images/galerie-mobile.jpg" width="290" alt="Accueil de Nyanim sur téléphone : galerie d’affiches avec Frieren au centre et navigation en bas">

Sur téléphone, balaie les affiches ou touche celle d’à côté pour la centrer. Touche l’affiche centrale pour ouvrir la fiche. Un appui long sur **Ma liste** permet de changer le statut ou d’ajouter un favori. Les onglets **Accueil**, **Explorer**, **Planning** et **Bibliothèque** restent en bas de l’écran.

![Fiche, Explorer, Planning, Bibliothèque et Profil sur téléphone, avec des données de démonstration](docs/images/plein-cadre.jpg)

Depuis la fiche, fais défiler les épisodes de la saison. Dans **Explorer**, filtre par genre ou par format. Le **Planning** distingue les horaires estimés. Retrouve tes séries et tes films dans **Bibliothèque**, et ton historique en touchant l’icône du profil depuis l’accueil.

Sur Android ARM64 et iPhone, le lecteur intégré utilise le réseau pair à pair. Les autres pairs voient ton adresse IP et la lecture peut consommer beaucoup de données mobiles. Une API personnelle reste facultative. Touche la vidéo pour afficher les commandes, touche deux fois à gauche ou à droite pour reculer ou avancer de dix secondes. Le geste de retour te ramène à l’écran précédent.

**Android ARM64 :** [télécharge la dernière version de test](https://nightly.link/wakuro/Nyanim/workflows/build-mobile.yml/main/Nyanim-1.0.2-Android-arm64.zip), extrais le fichier `.apk` du ZIP et ouvre-le sur ton téléphone. L’APK utilise une clé de test temporaire : pour conserver les données locales entre mises à jour, compile avec la même clé.

**iPhone :** les [compilations mobiles](https://github.com/wakuro/Nyanim/actions/workflows/build-mobile.yml) vérifient la version iOS sans signature. L’installation sur iPhone nécessite une signature dans Xcode.

## Autres plateformes et documentation

Le client Windows prend aussi en charge la lecture locale.

- [Compiler le client Flutter et lancer les tests](app/README.md#mise-en-route)
- [Héberger une API personnelle ou synchroniser le suivi entre appareils](SERVER.md)
- [Administrer le serveur](docs/ADMIN_GUIDE.md) et [comprendre la synchronisation](contracts/sync-protocol.md)

Les fiches s’appuient sur [AniList](https://anilist.co/), [ani.zip](https://ani.zip/), [Fribb/anime-lists](https://github.com/Fribb/anime-lists), [TMDB](https://www.themoviedb.org/) et [TheTVDB](https://thetvdb.com/). Les visuels appartiennent à leurs ayants droit respectifs.
