# Accueil, sources et visuels — Implementation Plan

**Goal:** Anticiper la lecture, personnaliser les rangées et fiabiliser les images.

**Architecture:** Le catalogue partage le cache de sources par épisode avec le lecteur. Les vues observent les progressions du profil. La sélection des visuels vérifie la provenance et classe les candidats avant leur mise en cache.

**Tech Stack:** Dart, Flutter, Drift, Riverpod, Dio.

## Global Constraints

Utiliser le profil actif, garder les choix manuels, respecter l'économie de données, les preuves VOSTFR par épisode et la rangée Tsundere-Raws. Exécuter depuis `app/`.

### Task 1. Visuels

- [ ] `test/autonomous/metadata_test.dart` : opposer logo opaque, transparent, corrompu et doublon du fond ; comparer affiches françaises et étrangères. `flutter test --no-pub test/autonomous/metadata_test.dart` doit révéler l'absence de classement.
- [ ] `lib/data/sources/{artwork,metadata,catalog_enrichment}.dart` et `lib/shared/widgets/media/smart_image.dart` : enrichir `PublicArtwork`, classer les candidats liés à la bonne œuvre et conserver le meilleur original. Dans `lib/data/local/daos/catalog_cache_dao.dart`, conserver l'enrichissement sauf correction manuelle. Vérifier `expect(result.logo, frenchLogo)` et le remplacement du cache puis relancer les tests.

### Task 2. Interactions

- [ ] `test/features/library_action_test.dart` et tests des vignettes : simuler l'entrée puis la sortie de souris, vérifier `expect(find.byIcon(Icons.play_arrow_rounded), findsNothing)` au repos. Vérifier que le chevron et le libellé partagent le même fond.
- [ ] `lib/features/catalog/widgets/library_action.dart`, `lib/features/home/widgets/continue_watching_rail.dart`, `lib/shared/widgets/media/poster_card.dart` : un état de survol par surface, actions clavier et menu tactile. `flutter test --no-pub test/features/library_action_test.dart` et tests de survol.

### Task 3. Progression et accueil

- [ ] `test/features/home_adaptive_test.dart` et tests de progression : tester `expect(4 / 12, closeTo(.333, .001))` sur la valeur rendue, 8/8 puis 8/9 et film terminé. Établir l'échec avant changement.
- [ ] `lib/features/home/{home_controller,home_screen,category_screen}.dart` et `lib/features/browse/browse_screen.dart` : agréger le suivi par œuvre et les preuves précises, filtrer seulement les rangées d'accueil et leurs grilles, observer les changements et compléter les rangées. Relancer `flutter test --no-pub test/features/home_adaptive_test.dart` et tests de progression.

### Task 4. Préchargement

- [ ] `test/autonomous/local_catalog_test.dart` : contrôler le nombre de recherches en ouvrant une fiche préchargée, la désactivation et la réouverture. `flutter test --no-pub test/autonomous/local_catalog_test.dart` doit montrer la seconde requête.
- [ ] `lib/data/sources/{local_catalog,availability,catalog_enrichment}.dart` : enregistrer les résultats exacts horodatés, partager les demandes avec `getEpisodeSources`, rétablir les routes et reclasser. `lib/features/catalog/{catalog_controller,catalog_screen,widgets/episode_tile}.dart` : observer les compteurs ; démarrer la file depuis l'accueil et prioriser les fiches. Relancer les tests ciblés.

### Task 5. Intégration

- [ ] Mettre à jour `README.md`. Vérifier `flutter analyze --no-pub`, `flutter test --no-pub -j 3`, `git diff --check`, le dépôt public et les workflows de `main`.
