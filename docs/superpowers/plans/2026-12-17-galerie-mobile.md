# Galerie mobile — Plan de mise en œuvre

**Objectif :** Reproduire l’accueil B sur téléphone, avec navigation directe et gestes tactiles.

**Architecture:** AppShell choisit la disposition selon la fenêtre. HomeScreen fournit les cartes déjà filtrées à HeroCarousel, qui partage sélection et rotation entre la galerie et le bandeau. La galerie dessine uniquement les affiches utiles et réutilise LibraryAction.

**Outils :** Flutter, Riverpod, GoRouter, tests de widgets. Commandes depuis `app/`.

## Contraintes

Conserver Nyanim, huit palettes, Brume, le suivi, les corrections, la VOSTFR et le bureau UHD. Référence B : 390 × 844, affiche 220 × 330, voisines à 83 %, angle 6°, cibles de 48 points.

### 1. Navigation

- [x] Tester les quatre destinations, le redimensionnement, les encoches, le clavier et la synchronisation dans `test/shared/app_shell_test.dart`.
- [x] Vérifier l’échec initial des tests d’onglets avec `flutter test --no-pub test/shared/app_shell_test.dart`.
- [x] Dans `lib/shared/widgets/app_shell.dart`, intégrer l’en-tête compact et la barre inférieure à `Scaffold`, avec `SafeArea`. Relier `/home`, `/browse`, `/simulcast`, `/library`.
- [x] Relancer le test et enregistrer la navigation validée.

### 2. Sélection et gestes

- [x] Dans `test/features/home_adaptive_test.dart`, monter des cartes avec affiche sans fond et inversement. Vérifier le format 220 × 330, le balayage et les identifiants pour la lecture et la bibliothèque.
- [x] Reproduire l’absence de balayage avec `flutter test --no-pub test/features/home_adaptive_test.dart`.
- [x] Dans `home_controller.dart`, partager le classement et filtrer les affiches avant préchargement. Retirer les échecs signalés par `SmartImage` jusqu’à la prochaine actualisation réussie.
- [x] Partager la sélection entre `hero_carousel.dart` et `poster_gallery.dart`. Incliner les voisines, adapter « Ma liste » avec annulation, statut et favoris.
- [x] Vérifier de zéro à six affiches, une sélection passant au septième rang, les gestes pendant l’actualisation, la rotation hors champ et le texte à 200 %.
- [x] Adapter le choix de l’affiche française à la densité de l’écran ; conserver les corrections personnelles et la résolution de la fiche sur grand écran.

### 3. Rangées et rendu

- [x] Vérifier que la première rangée est visible et que les reprises précèdent les découvertes. Dimensionner les affiches d’après la largeur disponible, à 114 points pour 390.
- [x] Comparer les captures Flutter à 320, 390, 430 points, en paysage et sur bureau. Contrôler contraste et lisibilité dans Brume et le mode sombre.
- [x] Lancer `dart format` sur les fichiers modifiés, `flutter analyze --no-pub`, `flutter test --no-pub -j 3 -r expanded` avec le moteur de test puis `git diff --check`. Attendre zéro erreur avant intégration.
