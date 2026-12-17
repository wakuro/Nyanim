# Nyanim — client Flutter

Nyanim s'ouvre sur l'accueil sans compte. L'appareil interroge directement
AniList pour le catalogue et le planning, ani.zip pour les correspondances
et les vignettes, TMDB pour les textes et les fonds, et Nyaa.si pour les
versions vidéo. Les requêtes vers
ces fournisseurs nécessitent une connexion Internet. La bibliothèque, les
reprises et les fiches déjà en cache restent consultables hors ligne.

La bêta utilise exclusivement le profil local. Le premier lancement demande
la langue et trois à cinq œuvres terminées. Les anciennes bases de comptes
restent séparées. Aucune session de compte n’est restaurée au démarrage.

### Accueil et fiches

L'accueil, Explorer, le planning et la recherche n'affichent que les films
et saisons dont une source active confirme la VOSTFR pour au moins un épisode.
Une VF seule ou un MULTI sans sous-titres français confirmés ne suffit pas.
Les confirmations locales sont valables 24 heures. La bibliothèque, l'historique
et les reprises restent accessibles même si la source est désactivée.

L'accueil et ses grilles masquent les films et saisons terminés. Une série
à jour revient dès que l'épisode suivant est confirmé en VOSTFR. Par exemple,
après 8 épisodes vus sur 8 disponibles, la diffusion du 9ᵉ ne suffit pas.
Les autres cartes indiquent le nombre d'épisodes terminés et, si le total
de la saison est connu, la progression (4 sur 12 : 33,3 %). Les films et
les reprises conservent une progression en temps de lecture.

**Voir tout** ouvre la grille de chaque catégorie. Pour les tendances, les
animés de la saison et les films populaires, la suite se charge à l'approche
du bas de page. Les autres grilles affichent la liste complète disponible
sur l'appareil, y compris les résultats des instances personnelles.

**À suivre** apparaît sous les reprises quand une série déjà regardée a eu
une diffusion cette semaine. La carte propose l'épisode qui suit le dernier
terminé, même si plusieurs sont sortis depuis. Sa VOSTFR doit être disponible
chez Tsundere-Raws ou un autre groupe. Si le 11 manque, la carte attend le 11
au lieu de proposer le 12. Dès la première position de
lecture enregistrée, il passe dans **Continuer à regarder**. Les deux rangées
utilisent les mêmes vignettes horizontales et le suivi du profil actif.

**Derniers épisodes sortis**, juste après le top 10, présente les vingt
dernières sorties VOSTFR du compte **Tsundere-Raws** sur Nyaa. **Voir tout**
donne accès aux publications vérifiées des sept derniers jours. Une seule carte
par série indique l'épisode effectivement publié et l'heure locale de publication.
Les encodages supplémentaires, les films et les intégrales sont exclus de ce
classement. L'accueil se rafraîchit toutes les quinze minutes.

Sur les sorties, les reprises et **À suivre**, les commandes apparaissent au
survol ou au focus clavier. Le temps et la barre des reprises restent visibles.
**Échap** ferme d'abord la boîte de dialogue ouverte, puis effectue un retour
depuis une fiche, une grille ou une sous-page des paramètres.

Le titre français de TMDB est prioritaire. Le synopsis de l'œuvre peut se
rabattre sur le texte d'origine. Les résumés d'épisodes s'affichent uniquement
en français, quelle que soit la langue de l'appareil. Les corrections
personnelles sont prioritaires. Nyanim privilégie les affiches françaises
détaillées et les fonds natifs d'au moins 3840 × 2160. Un aperçu peut précéder
le fond définitif. Les logos sont comparés selon leur provenance, leur langue,
leur netteté et leur résolution. En l'absence de logo fiable, le titre est
affiché en texte.

Les pages publiques françaises de TMDB sont consultées sans clé, en vérifiant
le type, le genre Animation et l’identité de l’œuvre avant d’ouvrir les galeries.
Un numéro de série peut désigner un tout autre film. Si nécessaire, Nyanim
recherche le film par ses titres publics et confirme le résultat avec IMDb.
Les logos français passent avant les versions en caractères latins, puis
japonaises. Pour les suites, l’index public
[Fribb/anime-lists](https://github.com/Fribb/anime-lists) précise la saison et
les décalages de numérotation. Les vignettes TVDB arrivent indépendamment des
résumés TMDB, chargés par saison. Les compléments des fiches vérifiées sont
conservés localement et peuvent être actualisés après trois jours.

### Configurer une source

Dans **Paramètres → Sources et extensions**, ajoutez une instance avec son
adresse HTTPS (ex. `https://api.exemple.fr`), sans chemin, paramètres ou
identifiants. Utilisez les identifiants de cette instance pour les opérations
protégées, dont la lecture. Chaque instance peut être configurée, déplacée,
désactivée et supprimée indépendamment. Deux profils ou deux instances sur le
même domaine utilisent des sessions distinctes.

Une instance peut aussi être ajoutée par manifeste JSON :

```json
{"kind":"api","url":"https://api.exemple.fr"}
```

Les manifestes ne téléchargent aucun code. Les adresses et les identifiants
des API de lecture restent sur cet appareil.

Nyaa.si est intégré et actif dès la première ouverture, sans formulaire.
Sa désactivation et sa suppression sont respectées ; la réinstallation
se fait depuis **Sources et extensions**. Le moteur torrent embarqué
fonctionne sur macOS, Windows, Android ARM64 et iPhone. Les API personnelles
restent disponibles dans les réglages.

La recherche affiche les premières fiches disponibles pendant que les autres
sources répondent. Si le catalogue ne reconnaît pas le titre, le plugin actif
cherche aussi les alias du flux RSS, d'abord chez Tsundere-Raws. Par exemple,
`jujustu kaisen` et `JJK` permettent de retrouver `Jujutsu Kaisen`. Les titres
du flux servent à rechercher des fiches, jamais à fusionner leurs identités.
Pour les suites, les coordonnées TVDB vérifiées via ani.zip permettent de
chercher une saison, un épisode ou un numéro absolu, sans déplacer la reprise.

Dès l'accueil, Nyanim recherche les versions des reprises, des épisodes à
suivre, des sorties et des cartes affichées. Ouvrir une fiche donne la priorité
à la reprise et aux épisodes visibles, puis au reste de la saison par lots de
six. La file limite le préchargement à trois épisodes en parallèle. Le mode
économie de données désactive ce préchargement, qui ne lance aucun flux vidéo.
Les références sont conservées six heures par profil, source et épisode, puis
reclassées selon vos préférences à la lecture. Une panne peut être relancée
depuis la tuile. Une confirmation VOSTFR de la série ne vaut pas un décompte
des sources d'un épisode.

### Choisir une version

**Paramètres → Lecture** propose une seule priorité. Par défaut et après
réinitialisation, Nyanim cherche une VOSTFR puis une VF. Choisir la VF
inverse cet ordre. Les anciens profils gardent leur premier choix français.
Pour chaque version, Nyanim privilégie Tsundere-Raws, les autres publications
francophones puis les MULTI compatibles. Une mention MULTI seule ne suffit pas.

**Lire** lance la version recommandée. **Choisir la source** sur la carte
de l’épisode et **Sources et langues** dans le lecteur permettent de changer
de version. Un fichier MULTI proposant les deux versions apparaît sur deux
lignes, pour choisir directement la VOSTFR ou la VF. Seules les pistes
confirmées restent proposées une fois le fichier ouvert.
Le choix reste local à cet épisode. Le lecteur conserve la session
et le repère de reprise, vérifie les pistes avant de démarrer et reprend le
classement automatique si la version choisie n’est plus disponible.

Clients natifs macOS (Apple Silicon uniquement), Windows, iOS et Android. Ce document décrit les
**décisions d'architecture**.

> Les commandes d'analyse et de test figurent dans la [mise en route](#mise-en-route).

> Interface : les règles visuelles (palette dérivée de `#643E5B`,
> claymorphisme retenu, plans de profondeur, inventaire des composants)
> vivent dans [`DESIGN.md`](DESIGN.md).

> Frontière avec le serveur : le seul contrat partagé est
> [`../contracts/openapi.json`](../contracts/openapi.json), régénéré par
> `make openapi`. Les builds desktop embarquent également la passerelle
> `server/streamer/` dans un processus distinct.

---

## Le principe qui commande tout : offline-first

L'application **n'attend jamais le réseau pour écrire**. Mettre un épisode en
pause dans le métro doit fonctionner exactement comme au salon.

```
       UI (Riverpod)
            │  lit / écrit
            ▼
   Repository (domain)
            │
       ┌────┴────┐
       ▼         ▼
   drift      Outbox            ← source de vérité LOCALE
  (SQLite)   (file d'envoi)
                 │  au retour du réseau
                 ▼
           POST /api/sync/v2/state
                  │
           GET /api/sync/v2/delta ◄──── autres appareils
```

Conséquences directes, à ne pas contourner :

1. **drift est la source de vérité de l'UI.** Aucun écran ne lit l'API
   directement. Un écran qui affiche un *spinner* réseau au démarrage est un
   bug d'architecture, pas un problème de performance.
2. **Seul le compte alimente la file d'envoi.** Pour le suivi et les plugins,
   la même transaction écrit dans Drift et dans la file. Le visiteur écrit
   uniquement dans `nyanim-guest.sqlite`. La démo utilise `anima-demo.sqlite`.
3. **Le serveur peut refuser.** Sa réponse contient des `conflicts` avec la
   valeur serveur : le client l'applique telle quelle, sans discuter. C'est le
   serveur qui arbitre — voir
   [`../contracts/sync-protocol.md`](../contracts/sync-protocol.md).

---

## Arborescence

```
app/
├── pubspec.yaml
├── lib/
│   ├── main.dart
│   ├── core/
│   │   ├── config/          # environnements, URL d'API
│   │   ├── di/              # providers Riverpod racine
│   │   ├── router/          # go_router, routes typées
│   │   ├── theme/           # design tokens, thèmes clair/sombre
│   │   └── result.dart      # Result<T, E> — pas d'exceptions en couche métier
│   ├── data/
│   │   ├── local/
│   │   │   ├── database.dart      # Drift : suivi, cache et file d'envoi
│   │   │   └── daos/              # un DAO par agrégat
│   │   ├── sources/              # agrégation locale, adaptateurs et import
│   │   ├── remote/
│   │   │   ├── api_client.dart    # dio + intercepteur de rafraîchissement
│   │   │   ├── ws_client.dart     # compatibilité V1
│   │   │   └── dto/               # Freezed et json_serializable
│   │   └── repositories/          # implémentations offline-first
│   ├── domain/
│   │   ├── entities/        # objets métier purs, sans dépendance
│   │   ├── repositories/    # interfaces
│   │   └── usecases/
│   ├── features/
│   │   ├── onboarding/      # ★ langue + qualité, 1ʳᵉ connexion
│   │   ├── auth/
│   │   ├── home/            # sections locales et reprise
│   │   ├── catalog/         # fiche anime UNIQUE
│   │   ├── library/         # bibliothèque, statuts, statistiques
│   │   ├── player/          # ★ lecteur + sélecteur de source
│   │   ├── profile/
│   │   └── settings/
│   │       └── sources_screen.dart  # sources et extensions
│   └── shared/
│       ├── widgets/
│       └── extensions/
└── test/
```

---

## Points d'attention par fonctionnalité

### Onboarding (`features/onboarding/`)

Langue, qualité, économie de données et goûts sont enregistrés localement
par profil. Le serveur du compte ne reçoit pas les choix de lecture.

### Fiche anime (`features/catalog/`)

Les versions sont recherchées à la demande : le sélecteur est accessible même
si la fiche ne connaît pas encore leur nombre. Une fiche AniList ne bascule
vers une API personnelle que si le type TMDB et les coordonnées de l'épisode
correspondent. Un titre seul ne suffit pas. Les corrections restent locales.
Les images d'une API ne sont chargées que pour l'instance et l'origine actives ;
les anciens chemins `/media/` sans provenance connue sont masqués.

### Lecteur (`features/player/`) — le point le plus subtil

Les versions agrégées distinguent **deux gestes** :

| Champ | Signification | Ce que fait l'UI |
|---|---|---|
| `inline_audio_tracks` | Pistes présentes dans le fichier en cours (MULTi) | Bascule **instantanée**, aucun téléchargement |
| `languages_requiring_switch` | Langues disponibles sur une **autre** release | Changement de torrent : prévenir, puis reprendre à la même seconde |

Présenter les deux dans la même liste laisserait croire qu'un simple bouton
suffit, alors qu'un téléchargement de plusieurs centaines de mégaoctets
démarre.

Chaque source porte `swarm_health` (`excellent` / `good` / `fair` / `poor`) :
affichez-le. En P2P, une source magnifique sans pairs ne se lit pas, et
l'utilisateur doit pouvoir en juger.

La version vidéo, les pistes, les magnets et les liens de lecture restent
sur l'appareil. Une reprise sur un autre appareil recherche de nouveau une
version lisible, à la position synchronisée.

### Paramètres avancés (`features/settings/advanced/`)

La réinitialisation des réglages de lecture conserve les sources et le suivi.

---

## Synchronisation côté client (désactivée dans la bêta)

Les détails suivants documentent le protocole existant pour le développement.
La bêta n’ouvre aucune session et ne lance pas l’ordonnanceur de synchronisation.

Chaque couple serveur/compte a son fichier SQLite : bibliothèque,
progressions, cache, outbox et curseur. Drift v10 reprend les identifiants
historiques et les mutations en attente des bases par compte, puis réinitialise
le curseur. Le passage de v10 à v11 ajoute les textes français, les studios,
les informations de qualité des fonds et les numéros de diffusion dans le
cache local, en conservant le curseur et l'outbox. La v12 ajoute les preuves
de disponibilité VOSTFR, propres à l'appareil et exclues de la synchronisation.
La v13 ajoute le cache local des versions et déclenche une nouvelle évaluation
des visuels publics sans effacer les corrections personnelles.
Côté serveur, appliquer
la migration `0016_portable_sync` avant
d'utiliser la V2. Une instance V1 seule laisse la file en attente. Voir le
[protocole](../contracts/sync-protocol.md) pour les limites de la transition.

```
Démarrage
  ├─ lire drift → afficher immédiatement (jamais d'attente réseau)
  └─ si connecté : vider l'outbox → POST /api/sync/v2/state

À chaque modification du suivi connecté
  ├─ écrire drift + outbox (une seule transaction locale)
  └─ déclencher une synchro différée (~2 s d'anti-rebond)

Au démarrage, puis toutes les minutes et après une erreur avec délai progressif
  └─ après envoi : GET /api/sync/v2/delta?since=<curseur>
```

Les deltas transportent le suivi et la configuration portable des plugins.
Les fiches manquantes sont récupérées depuis les fournisseurs de contenu.
Le serveur du compte n'est jamais sélectionné implicitement comme source.

Trois règles à ne pas enfreindre côté client :

- **Conserver `next_sync_token` en base locale**, pas en mémoire. C'est le
  curseur ; le perdre force un rattrapage complet.
- **Garder un `client_session_id` stable**, même en changeant de version.
  L'application et le serveur ne comptent que les secondes supplémentaires
  réellement jouées depuis le dernier cumul de la session.
- **Ne pas corriger l'horloge de l'appareil.** Le serveur rabat les
  horodatages trop en avance et le signale par `clock_skew_detected` : montrez
  un avertissement, ne trichez pas.

---

## Choix techniques

| Besoin | Retenu | Pourquoi |
|---|---|---|
| État | Riverpod | Providers testables, pas de `BuildContext` en couche métier |
| Base locale | drift | SQL typé à la compilation, migrations, requêtes réactives |
| Réseau | dio | Intercepteurs (rafraîchissement de jeton, `request_id`) |
| DTO | Freezed et json_serializable | Frontière V2 vérifiée par les tests du contrat |
| Navigation | go_router | Liens profonds, indispensable pour « reprendre l'épisode » |
| Torrent | **local** | WebTorrent sur ordinateur ou [anacrolix/torrent](https://github.com/anacrolix/torrent/tree/v1.66.2) (MPL 2.0) sur mobile rejoint l'essaim et sert les plages HTTP à mpv sur `127.0.0.1`. Les pairs voient l'adresse IP de l'appareil. |

---

## Mise en route

Utilisez Flutter 3.47 ou plus récent (Dart 3.13 minimum).

```bash
cd app
flutter pub get --enforce-lockfile
dart run build_runner build
flutter analyze --no-pub
flutter test --no-pub
```

`flutter run` suffit pour démarrer avec le profil local. Les API personnelles
de lecture se configurent dans **Paramètres → Sources et extensions**.

Les archives desktop de CI contiennent Node et le moteur WebTorrent. Pour
essayer la lecture depuis `flutter run` sur Mac ou Windows, ajoutez
`--dart-define=NYANIM_STREAMER_DIR=/chemin/absolu/vers/le/moteur`. Ce dossier
doit contenir `node` (ou `node.exe`), `server.js`, `video.js`, `package.json`
et les `node_modules` de `server/streamer` installés pour la machine avec
Node 22. Une application sans moteur empaqueté affiche une erreur de lecture.

La lecture nécessite **libmpv** via `NativePlayer` de `media_kit`. Sous Linux, avec `libmpv2` et `ffmpeg` installés, `bash tool/mpv_test.sh` génère une vidéo de test puis vérifie le décodage H.264, le choix VOSTFR, le passage à la VF et le déplacement dans la vidéo avec libmpv. Si les deux variables `NYANIM_TEST_MOBILE` et `NYANIM_TEST_RUNTIME` sont définies, le test passe aussi par le flux HTTP du moteur mobile.

Pour les appareils mobiles, installez Go (version indiquée dans `mobile_stream/go.mod`). Depuis `app/`, avant la compilation Flutter, exécutez `bash mobile_stream/build.sh android` avec `ANDROID_HOME` et le NDK 28.2.13676358, ou `bash mobile_stream/build.sh ios` sur Mac avec Xcode pour un iPhone ARM64. Le simulateur iOS n'embarque pas le moteur. Le script produit des bibliothèques locales ignorées par Git.

`go -C mobile_stream test -tags nosqlite,purego_utp ./...` vérifie la sélection dans les lots. Pour le test de lecture sur Linux, compilez `go -C mobile_stream build -tags nosqlite,purego_utp -buildmode=c-shared -o /tmp/libnyanim.so .`. Lancez `flutter test test/data/local_torrent_engine_test.dart` avec `NYANIM_TEST_MOBILE=/tmp/libnyanim.so`, `NYANIM_TEST_RUNTIME` pointant vers le moteur Node installé et `NYANIM_TEST_FILM` pointant vers un court MKV de test de plus de trois secondes. Ce test compare le décodage FFmpeg du fichier et du flux après un déplacement.

### Vérifications de la branche autonome

Les tests Flutter couvrent notamment les migrations, le profil local, les
écrans adaptatifs, l'import répété, les appels sortants et la reprise à 12:34.
Définir `NYANIM_TEST_RUNTIME` avec le dossier du moteur pour inclure son test
d'intégration. Les tests serveur utilisent PostgreSQL et Redis. Le RSS Nyaa
et les requêtes de métadonnées ont aussi été vérifiés en ligne. Les tests du
routage vers l'API personnelle utilisent des réponses HTTP simulées. Les
parcours complets sur Mac, Windows, iPhone et Android restent à valider sur
appareil avant publication.
