# Plan de vérification TMDB et publication

1. Reproduire dans `app/test/autonomous/metadata_test.dart` la collision
   TV/film, un homonyme animé, un mauvais IMDb et les variantes de logos.
2. Partager la validation de la page principale dans `metadata.dart` entre
   les galeries, les épisodes, la recherche des API et les anciennes fiches.
   Réutiliser les correspondances typées de `season_index.dart` et vérifier
   les candidats de remplacement avant toute requête de galerie.
3. Tester la migration v13 → v14 sur disque avec visuels UHD et corrections
   du profil, puis appliquer le nettoyage dans `database.dart`.
4. Vérifier les fiches publiques réelles, l'analyse Flutter, la suite avec
   le moteur embarqué et le rendu des captures du README. Publier sur main
   et contrôler l'archive Apple Silicon fournie par GitHub Actions.
