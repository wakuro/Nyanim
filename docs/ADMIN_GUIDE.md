# Guide d'administration — gérer les flux

Ce guide s'adresse à quelqu'un qui **n'a jamais ouvert une base de données**.
Aucune commande SQL n'est nécessaire, et il n'y en aura jamais.

---

## À quoi sert un « flux »

Nyanim ne stocke aucune vidéo. Il lit des **flux** publiés par des équipes de
sous-titrage, y trouve les nouveaux épisodes, et range automatiquement le tout
dans le catalogue.

Le flux livré par défaut est celui de Tsundere-Raws :

```
https://nyaa.si/?page=rss&u=Tsundere-Raws
```

Vous pouvez le remplacer, en ajouter d'autres, ou en désactiver un — sans
jamais toucher au code.

---

## Ajouter un flux

1. Panel d'administration → **Flux** → *Ajouter*.
2. Un **nom** (ce que vous voulez : « Tsundere-Raws », « Team Sous-titres »).
3. L'**adresse** du flux, copiée-collée.
4. Choisissez **quoi récupérer** (voir juste en dessous).
5. Cliquez sur **Tester** — *avant* d'enregistrer.

### « Dernières publications » ou « Catalogue complet » ?

C'est le seul réglage qui demande une décision. Il y a une bonne réponse dans
la plupart des cas : **catalogue complet**.

| | Dernières publications | Catalogue complet |
|---|---|---|
| Ce que vous obtenez | Les **75 dernières** sorties | **Tout** l'historique du compte |
| Poids sur le site | Une requête | Plusieurs dizaines, espacées |
| À utiliser pour | Suivre un flux déjà rattrapé | Un flux qu'on vient d'ajouter |

Pourquoi 75 et pas plus ? Ce n'est pas un choix de Nyanim : le format de flux
utilisé par ces sites s'arrête là. On peut lui demander « la page suivante »,
il répond poliment… en renvoyant exactement la même page. Mesuré sur le flux
de référence : les 75 mêmes entrées, deux fois.

Le mode « catalogue complet » passe par les pages du site, qui elles
fonctionnent normalement. Sur le compte de référence, cinq pages suffisent à
récupérer **375 releases là où le flux en donnait 75**.

Vous pouvez changer d'avis à tout moment dans les réglages du flux :
l'adresse n'a pas besoin d'être ressaisie, Nyanim la convertit automatiquement.

### Le bouton « Tout récupérer »

Sur un flux réglé en *catalogue complet*, un bouton **Tout récupérer**
apparaît. Il lance le rattrapage en tâche de fond.

- Cela prend **plusieurs minutes**. Vous pouvez fermer la page.
- L'état du flux se met à jour tout seul.
- **Vous pouvez relancer sans crainte.** Nyanim s'arrête dès qu'il retombe
  sur ce qu'elle connaît déjà : le deuxième lancement coûte une requête, pas
  quarante. Rien n'est jamais dupliqué.

Sur un flux réglé en *dernières publications*, le bouton explique en clair
pourquoi il ne peut rien faire, plutôt que d'échouer en silence.

### Le bouton « Tester » : la partie importante

Nyanim lit les dix premiers éléments et vous montre **ce qui va se passer** :

| Titre reçu | Anime détecté | Saison | Épisode | Langue | Qualité |
|---|---|---|---|---|---|
| `The Worlds Strongest Rearguard S01E09 SUBFRENCH 1080p…` | The Worlds Strongest Rearguard | 1 | 9 | VOSTFR | 1080p |
| `Chainsmoker Cat S01E07 MULTi 1080p NF…` | Chainsmoker Cat | 1 | 7 | VF + VOSTFR | 1080p |

Avec une phrase de résumé :

> **10 éléments lus, 4 œuvres reconnues, 1 à vérifier.**

- Les titres sont correctement découpés → enregistrez.
- La colonne « Anime détecté » est vide ou fantaisiste → **n'enregistrez
  pas**. Ce flux utilise une autre convention de nommage : voir
  *Profils d'analyse* plus bas.

Rien n'est écrit en base tant que vous n'avez pas enregistré.

---

## Lire les voyants d'état

| Voyant | Signification | Que faire |
|---|---|---|
| **Fonctionne normalement** | Dernière collecte réussie | Rien |
| **Le site ne répond pas** | Site injoignable ou trop lent | Attendre ; Nyanim réessaie automatiquement avec des intervalles croissants |
| **Format non reconnu** | La réponse n'est pas un flux valide | Vérifier l'adresse dans un navigateur |
| **Adresse refusée** | Domaine hors liste autorisée | Voir *Autoriser un nouveau site* |
| **Jamais collecté** | Flux tout neuf | Attendre le prochain cycle, ou *Collecter maintenant* |

Nyanim collecte automatiquement **toutes les 15 minutes**. Un flux qui échoue à
répétition est espacé progressivement — marteler un site qui ne répond pas ne
le fera pas répondre, mais fera bannir notre adresse.

---

## La file « À vérifier »

Parfois, Nyanim ne sait pas à quel anime rattacher un titre. Plutôt que de
deviner — et risquer d'afficher les épisodes d'une série sous le titre d'une
autre — il met le cas de côté.

Panel → **À vérifier** :

> **`Kimi no Koto ga Daidaidaidaidaisuki na 100 nin no Kanojo 3rd Season`**
> Saison 3 · Épisode 9 · VOSTFR · 1080p — **rencontré 12 fois**
>
> Ce titre ressemble à :
> 1. The 100 Girlfriends Who Really Really… — 94 %
> 2. 100 Girlfriends Season 2 — 71 %
>
> [Choisir 1] [Choisir 2] [Ignorer]

Un clic suffit. **Le cas ne se représentera plus jamais** : Nyanim retient
l'association définitivement.

Les titres les plus fréquents sont affichés en premier — c'est volontaire :
résoudre un titre vu 12 fois débloque douze épisodes d'un coup.

*Ignorer* sert aux contenus hors sujet (bandes-annonces, contenus non
pertinents).

---

## Comprendre le regroupement

Un même épisode est souvent publié en plusieurs versions : 1080p et 720p,
VOSTFR et MULTi, x264 / H.265 / AV1.

Nyanim les **regroupe automatiquement**. Sur le flux de référence :

```
75 fichiers publiés  →  35 épisodes  →  32 fiches d'anime
```

L'utilisateur voit **une seule fiche** par anime. Les autres versions ne sont
proposées que s'il ouvre le sélecteur de source dans le lecteur.

> **Indicateur de bonne santé.** Panel → *Statistiques* → « sources par
> épisode ». Autour de **2**, tout va bien. Proche de **1**, c'est que le
> regroupement échoue et que des épisodes se dupliquent : vérifiez la file
> « À vérifier ».

### VF, VOSTFR, MULTi

- **VOSTFR / SUBFRENCH** — voix japonaises, sous-titres français.
- **MULTi** — les deux pistes dans le même fichier. L'utilisateur bascule en
  français **instantanément**, sans rien retélécharger.
- **VF** — voix françaises uniquement.

Nyanim lit ces mentions dans le titre et les expose au lecteur.

---

## Autoriser un nouveau site

Par sécurité, Nyanim ne va chercher des flux que sur une liste de sites
autorisés. C'est ce qui empêche qu'une adresse malveillante transforme le
serveur en relais vers son propre réseau interne.

Pour en ajouter un, modifiez la variable d'environnement `FEED_ALLOWED_HOSTS`
et redémarrez :

```
FEED_ALLOWED_HOSTS=nyaa.si,www.nyaa.si,autre-site.example
```

C'est la **seule** opération de ce guide qui demande un redémarrage.

---

## Profils d'analyse

Un « profil » décrit la façon dont un releaser nomme ses fichiers. Celui de
Tsundere-Raws est livré et sert par défaut.

Si le bouton *Tester* montre des titres mal découpés, c'est qu'il faut un
autre profil. Panel → **Profils** → *Dupliquer* le profil existant, puis
ajuster. Aucun redéploiement : les règles sont des données.

C'est l'opération la plus technique du panel — elle est rarement nécessaire.

---

## Flux personnels des utilisateurs

Chaque utilisateur peut ajouter jusqu'à **5 flux** dans ses paramètres
avancés. Ils sont soumis aux mêmes règles de sécurité, et **leur contenu
n'est visible que par eux** : le catalogue public n'est jamais affecté.

---

## Questions fréquentes

**Un anime apparaît en double.**
Deux fiches ont été créées pour la même œuvre. Ouvrez « À vérifier » : le
titre y attend probablement. Sinon, signalez-le — un alias manque.

**Un épisode n'apparaît pas.**
Vérifiez le voyant du flux, puis « À vérifier ». Sinon, *Collecter
maintenant* force un cycle immédiat.

**Puis-je supprimer le flux par défaut ?**
Oui. Sans aucun flux actif, le catalogue cesse simplement de se mettre à jour ;
rien n'est perdu.

**Le retrait d'un contenu ?**
Panel → *Retraits*. L'entrée est masquée immédiatement, sans intervention
technique.

## Héberger l’API sans diffuser la vidéo

Les builds desktop récupèrent les sources auprès de l’API et lisent via
WebTorrent sur l’ordinateur. Sur un VPS dédié aux builds desktop, démarrez
`api worker-arq worker-procrastinate` dans `server/docker-compose.prod.yml` :
Compose démarre leurs dépendances (PostgreSQL, PgBouncer, Redis et migrations).
Le service `streamer` et son secret ne sont nécessaires qu’aux clients qui
préparent leur lecture côté serveur, notamment les clients mobiles actuels.

## Compiler la version autonome macOS

Le workflow **Build macOS** démarre sur `main` ou depuis **Actions → Run workflow**.
Il produit `Nyanim Autonome.app` pour Apple Silicon, avec une signature ad hoc et
le moteur WebTorrent. Aucune clé de distribution n’est nécessaire. Le canal
de mise à jour automatique n’est pas configuré dans cette archive de test.

Le téléchargement automatique sur iOS, Android et Windows dépend du canal
qui distribue le binaire (App Store/TestFlight, Google Play ou MSIX). Ces
canaux ne sont pas provisionnés par le workflow macOS.
