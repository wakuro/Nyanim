# Disponibilité VOSTFR — plan de réalisation

**Objectif :** Afficher les œuvres confirmées en VOSTFR et réserver les sorties aux épisodes de Tsundere-Raws.

**Architecture:** Le client Nyaa rapproche les publications des cartes par saison et épisode. Le catalogue filtre avant de diffuser les résultats et relit les confirmations locales selon les sources actives. Les diffusions brutes alimentent le suivi uniquement.

**Technologies :** Flutter, Dart, Dio, XML, HTML, Drift, Riverpod.

## Contraintes

Sept jours, vingt cartes sur l’accueil, VF seule et MULTI ambigu exclus. Aucun changement de bibliothèque, de progression ou de préférences du lecteur. Commandes dans `app/`.

---

### 1. Publications vérifiées

- [x] Dans `test/autonomous/nyaa_test.dart`, injecter des flux avec VF, MULTI, saisons, doublons, lots et retard. Vérifier `expect(result.episodeNumbers[card.id], 11)` quand le 12 est diffusé. Lancer `flutter test --no-pub test/autonomous/nyaa_test.dart` avant et après.
- [x] Dans `lib/data/sources/{nyaa,nyaa_release,nyaa_availability}.dart`, ajouter `published` et `available`. Lire le flux du compte puis ses pages datées, rejeter les numéros ambigus, trier par première date de publication du dernier épisode. Vérifier les autres groupes par lots de titres, avec contrôle local des alias.

### 2. Catalogue et cache

- [x] Reproduire les cartes sans preuve dans `test/autonomous/local_catalog_test.dart` avec `expect(await catalog.watchHomeSections().first, isEmpty)` ; tester les changements de source et les épisodes de retard. Exécuter `flutter test --no-pub test/autonomous/local_catalog_test.dart` avant et après.
- [x] Dans `lib/data/local/database.dart`, créer la table locale des confirmations datées et migrer v11. Vérifier `dart run build_runner build` puis `flutter test --no-pub test/data/database_migration_test.dart`.
- [x] Dans `lib/data/sources/{local_catalog,availability}.dart`, filtrer accueil, recherche immédiate et complète, index, pages et calendrier ; vérifier les pistes des API via `lib/domain/version_policy.dart`. Proposer `watchNextEpisodes()` en vérifiant le numéro choisi par le DAO. Conserver les preuves valides hors ligne, jamais une ancienne section brute.

### 3. Affichage et publication

- [x] Dans `lib/features/home/{home_controller,home_screen,category_screen}.dart` et `lib/features/search/browse_index.dart`, brancher les vues sur le catalogue filtré. Dans `test/features/home_adaptive_test.dart`, simuler `repo.categoryPage('top_month', 2)` et vérifier la reprise après erreur. Lancer `flutter test --no-pub test/features/home_adaptive_test.dart`.
- [x] Actualiser `README.md`, comparer les correspondances au flux réel, exécuter `flutter analyze --no-pub`, `flutter test --no-pub -j 3` et `git diff --check`.

La publication sur `main` déclenche les workflows **Vérifications** et **Build macOS**. Vérifier leur lancement pour la révision publiée.
