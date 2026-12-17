# Nyanim — Profil local de la bêta

**Objectif** — Démarrer sur la bibliothèque locale existante, sans compte ni serveur de suivi. Les API de lecture restent indépendantes du profil.

**Architecture** — Flutter, Riverpod, GoRouter et Drift. Utiliser `guestDatabaseFile` et les préférences existantes. Ne jamais importer ni supprimer les anciennes bases de comptes.

### 1. Démarrage et navigation

- [x] Dans `app/test/features/onboarding/first_run_test.dart`, simuler `account.server` et vérifier que le démarrage n'écoute aucune session. Dans `app/test/core/router/app_router_test.dart`, couvrir les anciens liens de connexion et d'inscription.
- [x] Vérifier que les liens ouvrent encore la connexion avant la correction.
- [x] Dans `lib/main.dart`, supprimer la restauration de serveur et de session. Dans `lib/core/di/providers.dart` et `lib/core/router/app_router.dart`, supprimer le choix du serveur et rediriger les anciens liens vers `needsOnboarding ? '/onboarding/language' : '/home'`.

### 2. Parcours local

- [x] Dans `test/autonomous/profile_test.dart` et `test/features/library_profile_phone_test.dart`, vérifier l'absence de connexion sur chaque format et l'accès aux préférences.
- [x] Dans `lib/features/onboarding/first_run.dart`, enregistrer directement les 3 à 5 choix via `FirstRunStore.save` puis `firstRunLibraryProvider`. Retirer les actions de compte des profils et des paramètres.
- [x] Depuis `app`, lancer `flutter analyze --no-pub` et `flutter test --no-pub`. Vérifier le retour, les goûts, les reprises et l'isolation des sources de lecture.
