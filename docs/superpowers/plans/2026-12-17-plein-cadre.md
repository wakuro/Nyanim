# Nyanim — Plan de livraison de Plein cadre

Adapter chaque vue à la taille du téléphone avec les données du profil. Garder les goûts hors ligne distincts du catalogue de lecture et des preuves de disponibilité VOSTFR. [Conception validée](../specs/2026-12-17-plein-cadre-design.md).

### 1. Fiche et navigation
- [x] Laisser les cinq vues gérer leur en-tête et intégrer le rail interactif d’épisodes à la fiche portrait.
- [x] Vérifier la reprise, les saisons, les grands caractères et la vue large avec les tests Flutter.

### 2. Destinations mobiles
- [x] Intégrer Explorer, Planning, Bibliothèque et Profil avec les données existantes, les contrôles avancés et les cas vides.
- [x] Vérifier les filtres, la navigation, les petites tailles et les [rendus Flutter](../../images/plein-cadre.jpg).

### 3. Premier démarrage
- [x] Vérifier l’accès invité, le retour, le minimum de trois titres, le redémarrage et la protection des profils existants.
- [x] Personnaliser les recommandations avec les genres des coups de cœur, y compris hors du flux courant.
- [x] Tester le transfert facultatif à l’inscription, la restauration du compte et le changement de serveur.

### 4. Livraison
- [x] Exécuter `flutter analyze --no-pub`, `flutter test --no-pub -j 2` et `git diff --check`.
- [x] Contrôler l’APK local, sa signature et les 20 images intégrées.
- [x] Configurer le contrôle des ressources dans les compilations Android, iOS et macOS du dépôt public.

Les [compilations publiques](https://github.com/wakuro/Nyanim/actions) indiquent le résultat pour chaque révision de `main`.
