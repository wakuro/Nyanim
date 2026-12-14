# ADR 0001 — L'arbitrage LWW se fait dans Postgres

**Statut** : accepté · **Date** : 2026-08-30

## Contexte

Trois appareils écrivent l'état de lecture d'un même utilisateur, parfois
hors-ligne, sans autorité au moment de l'écriture. Il faut réconcilier.

## Décision

La résolution se fait dans un unique `INSERT … ON CONFLICT DO UPDATE`, avec un
prédicat de fraîcheur et des expressions `CASE`/`GREATEST` par champ. Le
serveur ne lit jamais la ligne avant de l'écrire.

## Alternatives écartées

**Lire, comparer en Python, réécrire.** Perd des données dès que deux
appareils synchronisent à quelques millisecondes d'intervalle : les deux
lisent la même valeur, les deux la réécrivent, la première écriture
disparaît. Un verrou pessimiste corrigerait le problème mais sérialiserait
toutes les synchronisations d'un même utilisateur pour la durée d'un
aller-retour applicatif.

**CRDT.** Correct et élégant, mais impose un état de fusion par champ, plus
lourd à stocker et à transporter, pour un gain nul ici : nos conflits sont
rares et un arbitrage temporel est acceptable pour une position de lecture.

## Conséquences

- Aucune fenêtre de *lost update*, sans verrou applicatif.
- Tout un lot part en un seul aller-retour réseau.
- La logique de fusion est exprimée en SQL : moins lisible qu'en Python, d'où
  les commentaires denses dans `sync_service.py` et les tests qui vérifient la
  forme du SQL émis.
- Un compteur ne peut pas se réconcilier ainsi : `total_watch_time_seconds`
  utilise `GREATEST` et une table append-only. Voir ADR 0002.
