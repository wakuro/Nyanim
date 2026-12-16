# Films similaires — Plan d’intégration

**Objectif :** Afficher jusqu'à 12 films similaires en bas des fiches de films de Nyanim.

**Architecture:** Classer les films de `browseIndexProvider` avec les préférences de `heroTasteProvider`. Confier la navigation et la présentation aux composants d'affiches de l'accueil.

**Technologies :** Flutter, Riverpod, Drift, GoRouter.

## Contraintes

- VOSTFR confirmée par une source active, corrections locales respectées.
- Aucun doublon avec la fiche ou « Dans le même univers ». Aucune rangée vide.
- Utiliser les commandes Flutter depuis `app/`.

---

### 1. Sélection des films

- [x] Dans `app/test/autonomous/local_catalog_test.dart`, injecter des films et des preuves VOSTFR dans la base en mémoire. Vérifier les préférences et la limite de 12, puis la disparition des recommandations sur le même abonnement après désactivation de la source.
- [x] Exécuter `flutter test --no-pub test/autonomous/local_catalog_test.dart --plain-name 'films similaires'` avant et après intégration du classement : échec initial puis succès.
- [x] Dans `app/lib/features/catalog/similar_films.dart`, regrouper les identifiants du même film, comparer les genres français et anglais hors Animation, départager par goûts puis par note et exclure les œuvres rejetées ou déjà affichées.

### 2. Carrousel et validation

- [x] Dans `app/test/features/catalog_journey_test.dart`, tester la position sous les œuvres liées, la navigation et Échap, les flèches, le glissement sur fenêtre de 320 px à 200 % et la disparition de la section si l'index se vide.
- [x] Exécuter `flutter test --no-pub test/features/catalog_journey_test.dart --plain-name 'Films similaires'` avant et après intégration.
- [x] Dans `app/lib/features/catalog/catalog_screen.dart`, insérer `_SimilarFilms` avant la marge finale. Dans `app/lib/features/catalog/film_details.dart`, utiliser les cartes et le défilement de l'accueil avec `context.push('/catalog/${card.id}', extra: card)`.
- [x] Exécuter `flutter analyze --no-pub`, `flutter test --no-pub` et `git diff --check` avant publication sur `main`.

Après publication, contrôler l’archive produite par le workflow macOS.
