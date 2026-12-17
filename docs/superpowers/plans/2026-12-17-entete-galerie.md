# Nyanim · intégration de l’en-tête fixe

**Objectif** Garder les commandes de la maquette A dans le dégradé de Galerie pendant tout le défilement.

**Architecture** Flutter et GoRouter. `AppShell` dessine le fond et les commandes. `HomeScreen` réserve leur hauteur hors du contenu défilant pour conserver la position du navigateur pendant les transitions.

- [x] Reproduire le recouvrement avec `flutter test --no-pub test/features/home_adaptive_test.dart --plain-name '320 points'` depuis `app`. Le contenu commençait à 39 points alors que le profil descendait à 90 points.
- [x] Dans `app/lib/shared/widgets/app_shell.dart`, ignorer le seuil de 24 points sur la Galerie. Dans `app/lib/features/home/home_screen.dart` et `app/lib/features/home/widgets/poster_gallery.dart`, déplacer les 54 points réservés hors du défilement et conserver 10 points avant l’affiche. Couvrir le chargement et le catalogue vide.
- [x] Depuis `app`, contrôler `flutter analyze --no-pub` et `flutter test --no-pub test/shared/app_shell_test.dart test/features/home_adaptive_test.dart`. Vérifier les transitions, les gestes et le mode paysage avec les onglets.
