# ADR 0002 — Le curseur de delta est une révision, pas un horodatage

**Statut** : accepté · **Date** : 2026-08-30

## Contexte

Un appareil demande « ce qui a changé depuis mon dernier passage ». Le choix du
curseur détermine si des données peuvent être perdues.

## Décision

Un compteur **monotone par utilisateur** (`UserSyncCursor.revision`),
incrémenté sous verrou à chaque lot, et estampillé sur chaque ligne écrite. Le
delta filtre sur `revision > curseur`.

## Pourquoi pas `updated_at`

Un appareil hors-ligne depuis deux heures pousse des états portant des
horodatages **passés**. Avec un filtre `updated_at > curseur`, l'autre
appareil — dont le curseur est plus récent — ne verrait jamais ces lignes :
elles sont plus anciennes que son curseur, alors qu'elles viennent d'être
écrites.

La perte serait **silencieuse** : aucune erreur, aucun conflit, simplement une
progression qui ne remonte jamais. C'est exactement le défaut que le système
existe pour empêcher.

`server_updated_at` ne suffit pas non plus : deux transactions concurrentes
peuvent valider dans un ordre différent de leur horodatage de début, et un
lecteur passerait à côté d'une ligne déjà comptée comme lue.

## Conséquences

- Les lots d'un même utilisateur sont sérialisés par le verrou sur la ligne
  curseur. Contention négligeable (un utilisateur, quelques appareils), et
  elle simplifie l'arbitrage.
- Le curseur est opaque pour le client : un entier à conserver et à renvoyer.
- Index obligatoire `(user_id, revision)` sur les deux tables de synchro :
  c'est lui qui sert **tous** les delta-pull.
- `updated_at` conserve son rôle d'arbitre LWW, distinct du rôle de curseur.
