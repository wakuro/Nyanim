<p align="center">
  <img src="app/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_512.png" width="96" alt="">
</p>
<h1 align="center">Nyanim</h1>
<p align="center"><strong>Bêta 0.5.0 en préparation</strong><br>Découvre des animés et des films d’animation en VOSTFR ou en VF, puis reprends ta lecture là où tu l’as laissée.</p>
<p align="center">
  <a href="#essayer-la-bêta">Essayer la bêta</a> ·
  <a href="CHANGELOG.md">Historique des versions</a> ·
  <a href="app/README.md#mise-en-route">Compiler l’application</a>
</p>

![Accueil de Nyanim avec le film No Game No Life Zero](docs/images/accueil.jpg)

## Un profil sur ton appareil

Nyanim conserve ta bibliothèque, ton historique, tes reprises et tes préférences sur l’appareil que tu utilises. **La bêta fonctionne sans compte.** Elle ne propose ni inscription ni synchronisation entre appareils. Aucune adresse de serveur n’est à saisir.

Choisis la **VOSTFR** ou la **VF**, puis sélectionne **trois à cinq œuvres que tu as déjà vues et aimées**. Dix-huit affiches sont disponibles hors ligne. La recherche complète cette sélection avec les titres du catalogue. Ces choix personnalisent tes recommandations et rejoignent les œuvres terminées de ta bibliothèque sans modifier ton temps de visionnage ni écraser une reprise. Si tu as déjà un profil sur cet appareil, tu retrouves directement ton accueil.

Appuie sur **Terminer** pour ouvrir l’accueil. Tu peux modifier tes choix depuis **Mon profil**. Nyaa.si est déjà activé. Si tu utilises une API personnelle pour la lecture, ajoute-la dans **Paramètres → Sources et extensions**.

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

Garde les films à voir pour plus tard, filtre tes favoris ou retrouve une série en cours. Pour les séries regroupées, la progression tient compte des saisons connues. Tu peux aussi corriger un titre, changer une affiche ou choisir un autre fond depuis la fiche.

![Bibliothèque de Nyanim avec les filtres séries, films et favoris et la progression sous les affiches](docs/images/bibliotheque.jpg)

## Essayer la bêta

La première série d’archives **0.5.0** est en préparation. Lorsqu’elle sera disponible, ouvre [Nyanim bêta dans GitHub Actions](https://github.com/wakuro/Nyanim/actions/workflows/beta.yml) et consulte les fichiers de la section **Artifacts**. GitHub peut demander une connexion pour les télécharger.

| Plateforme | Installation prévue |
| --- | --- |
| macOS 12 ou plus récent, Apple Silicon | Décompresse le ZIP puis glisse `Nyanim.app` dans Applications. La signature de test est locale. Consulte le [guide d’Apple](https://support.apple.com/fr-fr/102445) si macOS bloque l’ouverture. |
| Windows x64 | Extrais le dossier complet puis lance `Nyanim.exe` en gardant les fichiers voisins. |
| Android ARM64 | Extrais l’APK et ouvre-le sur ton téléphone. La signature des versions de test peut varier. Si Android refuse une mise à jour, désinstaller l’ancienne application efface le profil local. |
| iOS | Le ZIP contient une application non signée destinée aux tests de développement. L’installation sur iPhone nécessite une signature Apple avec Xcode. |

Internet est nécessaire pour consulter les nouveautés et lancer une vidéo. La lecture intégrée utilise le réseau pair à pair. Les autres pairs voient ton adresse IP et les échanges peuvent consommer des données mobiles.

## Nyanim sur téléphone

<img src="docs/images/galerie-mobile.jpg" width="290" alt="Accueil de Nyanim sur téléphone : galerie d’affiches avec Frieren au centre et navigation en bas">

Sur l’accueil, le logo, la recherche et le profil restent en haut de l’écran quand tu fais défiler les rangées. Les onglets **Accueil**, **Explorer**, **Planning** et **Bibliothèque** restent en bas.

Balaie les affiches ou touche celle d’à côté pour la centrer. Touche l’affiche centrale pour ouvrir la fiche. Un appui long sur **Ma liste** permet de changer le statut ou d’ajouter un favori.

Depuis la fiche, fais défiler les épisodes de la saison. Dans **Explorer**, filtre par genre ou par format. Le **Planning** distingue les horaires estimés. Retrouve tes séries et tes films dans **Bibliothèque**, et ton historique en touchant l’icône du profil depuis l’accueil.

Touche la vidéo pour afficher les commandes. Touche deux fois à gauche ou à droite pour reculer ou avancer de dix secondes. Le geste de retour te ramène à l’écran précédent.

## Participer aux tests

Pour [signaler un problème](https://github.com/wakuro/Nyanim/issues), précise la version, ton appareil et les étapes pour le reproduire. Pour un souci de fiche ou de lecture, ajoute le titre, la saison, l’épisode et la langue choisie.

- [Compiler le client Flutter et lancer les tests](app/README.md#mise-en-route)
- [Héberger une API personnelle de lecture](SERVER.md)

Les fiches s’appuient sur [AniList](https://anilist.co/), [ani.zip](https://ani.zip/), [Fribb/anime-lists](https://github.com/Fribb/anime-lists), [TMDB](https://www.themoviedb.org/) et [TheTVDB](https://thetvdb.com/). Les visuels appartiennent à leurs ayants droit respectifs.
