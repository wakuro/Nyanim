# Ingestion : de 75 fichiers à 32 fiches

Comment un flux RSS devient un catalogue propre.

---

## Le problème, chiffré

Analyse du flux de référence `https://nyaa.si/?page=rss&u=Tsundere-Raws` :

```
75 releases  →  35 épisodes uniques  →  32 œuvres
```

Sans regroupement, le catalogue afficherait **75 fiches** au lieu de 32, avec
« Chainsmoker Cat » présent trois fois. C'est précisément ce que ce pipeline
existe pour empêcher.

---

## La grammaire des titres

Vérifiée sur 100 % des 75 éléments :

```
<Titre> <SxxExx|EPxxxx|(Année)> <LANG> [AD] <RES> <SRC> WEB-DL <AUDIO> <CODEC>-<Groupe> (<tags + synonymes>)
```

```
The Worlds Strongest Rearguard S01E09 SUBFRENCH 1080p CR WEB-DL AAC2.0
  x264-Tsundere-Raws (VOSTFR, Sekai Saikyou no Kouei Meikyuukoku no Shinjin Tansakusha)
```

### Axes de variation

| Axe | Valeurs observées |
|---|---|
| Langue | `MULTi`, `SUBFRENCH` |
| Résolution | `1080p` (42), `720p` (32), `900p` (1) |
| Codec | `x264`, `H.264`, `x265`, `H.265`, `AV1` |
| Plateforme | `CR` (55), `ADN` (19), `NF` (9), `DSNP` (3) |
| Audio | `AAC2.0`, `DDP5.1` |
| Numérotation | `SxxExx` (66), `EPxxxx` (2), film `(Année)` (7) |

---

## Trois observations qui ont façonné la conception

### 1. `MULTi` n'est pas une langue, c'est un conteneur multi-pistes

Un `MULTi` embarque VF **et** VOSTFR. Conséquence directe côté lecteur :

- source `MULTi` → changer de langue = **bascule de piste locale**,
  instantanée ;
- source `SUBFRENCH` → passer en VF = **autre torrent** à télécharger.

Le backend expose donc `audio_langs[]` et `sub_langs[]`, jamais un simple
libellé. Confondre les deux gestes déclencherait un téléchargement de
plusieurs centaines de mégaoctets là où l'utilisateur attend un clic.

### 2. La parenthèse finale contient les titres romaji

`(VOSTFR, Sekai Saikyou no Kouei Meikyuukoku no Shinjin Tansakusha)` — une
fois les étiquettes de langue retirées, il reste les **synonymes officiels**.
C'est la meilleure clé de rapprochement AniList disponible, et elle est
fournie gratuitement par le flux.

Piège : le flux glisse aussi des mentions techniques parmi les synonymes.
`Multi Subs` apparaît dans la parenthèse de RILAKKUMA **et** de HELL MODE.
Traité comme un synonyme, il ferait converger deux séries sans rapport — une
fusion erronée, bien plus grave qu'un doublon. D'où la liste `TECHNICAL_TAGS`.

### 3. En P2P, la meilleure qualité n'est pas le meilleur choix

*Chainsmoker Cat* S01E07, en 1080p :

| Codec | Taille | Seeders |
|---|---|---|
| AV1 | 247 Mo | **26** |
| H.265 | 259 Mo | 35 |
| H.264 | 969 Mo | **82** |

L'AV1 est objectivement supérieur — quatre fois plus léger. Mais avec 26
pairs, il démarre moins bien. Le score de sélection est donc un **produit** :
pertinence × santé du swarm.

---

## Deux façons d'acquérir les releases

Le flux RSS de Nyaa rend **75 entrées, et jamais davantage**. Il accepte un
numéro de page, puis l'ignore : `?page=rss&u=X&p=2` renvoie exactement les
mêmes 75 `infoHash` que `p=1`. Vérifié, pas supposé.

Les pages de listing, elles, paginent réellement : `/user/X?p=2` rend 75
entrées **disjointes** de la page 1, et la pagination court encore au-delà de
la page 40. Mesure en conditions réelles sur le compte de référence :

| Mode | Releases obtenues |
|---|---|
| RSS | 75 |
| Listing, 5 pages | **375** (dont 300 hors de portée du RSS) |

Tout le catalogue antérieur aux 75 dernières publications est donc
structurellement inaccessible en RSS. C'est ce que corrige
`anima/integrations/nyaa_scrape.py`.

### Ce que ce second mode ne change pas

**Rien en aval.** Les deux clients rendent le même `FeedItem` — mêmes champs,
mêmes types, `info_hash` en minuscules. La normalisation a lieu à la
frontière du réseau, et nulle part ailleurs ; le parseur de titres, le
rapprochement et le dédoublonnage n'ont pas été touchés d'une ligne.

Le contrat est explicite (`anima/integrations/feed_client.py`) et vérifié par
mypy : une source qui s'en écarterait casserait au typage, pas en production
au milieu d'une collecte.

`to_rss_xml()` boucle la boucle : les items collectés se re-sérialisent en un
document RSS que `parse_feed()` relit à l'identique. Un test vérifie
l'égalité champ par champ — les deux chemins sont donc interchangeables, et
ce qui entre en base est exactement ce qu'un flux RSS aurait produit.

### Bonne conduite

Lire quarante pages d'affilée sans précaution, c'est se faire bloquer — et le
mériter. Le collecteur impose une seconde entre deux pages, plafonne le
nombre de pages par passe, s'annonce avec un `User-Agent` identifiable, et
s'arrête dès qu'une page n'apporte plus rien de nouveau : un second
rattrapage coûte **une** requête, pas quarante.

---

## Le pipeline

```
FeedSource → fetch → parse → normalize → match → upsert épisode → upsert release
                ↑                          ↓
           ETag / 304            PendingMatch si ambigu
```

### Dédoublonnage à trois niveaux

C'est **Postgres** qui garantit le regroupement, pas le code Python :

| Contrainte | Effet |
|---|---|
| `releases.info_hash` UNIQUE | jamais deux fois le même torrent |
| `episodes (anime_id, season, episode)` UNIQUE | les 2-4 variantes d'un S01E09 pointent vers **un** épisode |
| `anime_aliases.normalized_title` UNIQUE | « The Worlds Strongest Rearguard » et « Sekai Saikyou… » → **une** œuvre |

### Rapprochement, du moins cher au plus cher

1. **Table d'alias** — égalité exacte sur titre normalisé. Aucun appel réseau.
   C'est le cas courant une fois le système rodé.
2. **AniList** — sur échec : recherche distante, score de similarité
   (`rapidfuzz`), cohérence de format. Au-dessus du seuil (0,86), l'œuvre est
   créée et **tous** les libellés rencontrés deviennent des alias. Le système
   apprend : le même titre ne repassera plus jamais par ici.
3. **File humaine** — en dessous du seuil, on refuse de deviner et on dépose
   un `PendingMatch`. L'administration tranche en un clic.

### Idempotence

`info_hash` étant unique, relancer une collecte cent fois ne crée aucun
doublon : les entrées connues se replient sur une mise à jour des compteurs de
swarm. C'est exactement ce qui autorise un worker *at-least-once* comme arq,
sans garantie transactionnelle sur la file.

---

## Cas particuliers, tous présents dans le flux réel

| Cas | Exemple | Traitement |
|---|---|---|
| Numérotation absolue | `Detective Conan EP1211` | mappé vers saison/épisode via `absolute_offset` |
| Film millésimé | `Summer Wars (2009)` | `kind=MOVIE`, épisode unique |
| Saison dans le synonyme | `… 3rd Season` | rattaché à la bonne `AnimeSeason` |
| Codecs équivalents | `x264` ≡ `H.264` | normalisés en `h264` |
| Résolution non standard | `900p` | rangé avec la classe inférieure (`720p`) |
| Apostrophes | `World's` ≡ `Worlds` | supprimées, pas remplacées par une espace |
| Mention technique | `Multi Subs` | écartée des synonymes |

---

## Profils d'analyse

Les règles d'extraction sont **des données** (`ParserProfile.rules`, JSONB),
pas du code. Ajouter un releaser aux conventions différentes se fait depuis le
panel, sans redéploiement. Le profil `nyaa-tsundere-raws` est livré en dur et
sert de modèle à dupliquer.

---

## Vérifier que ça marche

```bash
cd server && uv run pytest tests/unit/test_parser.py -v
```

L'assertion centrale : **75 → 35 → 32**. Elle échoue si le regroupement
régresse dans un sens (doublons) comme dans l'autre (fusions erronées).

Contre une vraie base :

```bash
cd server && uv run pytest tests/integration/test_ingestion_pipeline.py -v
```

Indicateur d'exploitation : `avg_sources_per_episode` (panel → Statistiques).
Autour de **2**, le regroupement fonctionne. Proche de **1**, il échoue.
