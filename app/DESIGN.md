# Nyanim — système de design

Claymorphisme **retenu** + interface spatiale, sur une teinte unique.

> Ce document décrit les règles. Le code correspondant est dans
> `lib/core/theme/` (jetons et palette) et `lib/shared/widgets/`
> (primitives). Aucun écran ne définit ses propres couleurs ni ses propres
> ombres.

---

## Palettes

```
#643E5B    →    HSL 314° · 23 % · 32 %
```

C'est la graine de **Prune**, la palette par défaut (`AppPalette.kSeed`).
Océan, Sauge, Ambre, Iris, Corail, Lagon et Ardoise suivent la même échelle.
Pour chaque palette, le fond,
les surfaces, le texte et les boutons sont dérivés de sa graine ; les
couleurs de statut gardent leur sens d'une palette à l'autre.

En mode clair **Brume**, `AppPalette.fromSeed` donne aux surfaces une même
saturation : 10 % + 23 % de celle de la graine, bornée entre 12 et 22 %.
Selon la palette, la luminance relative du fond de page baisse de 25 à 31 %
par rapport à l'ancien mode clair. Le tableau indique la **luminosité HSL**.

| Rôle | Sombre (défaut) | Brume | Usage |
|---|---|---|---|
| `voidBg` | 4,5 % | 75 % | arrière-plan du lecteur, voiles |
| `surfaceSunken` | 5,8 % | 77,3 % | creux : champ, piste de curseur |
| `canvas` | 7,8 % | 80,5 % | fond de page |
| `surface` | 11,8 % | 83,4 % | bloc de contenu |
| `surfaceRaised` | 15,8 % | 86 % | carte, bouton au repos |
| `surfaceHigh` | 20,5 % | 88,3 % | panneau flottant, menu |
| `brand` | graine | graine | couleur de la palette |
| `brandBright` | 44 % | 40 % | logo survolé, accents lourds |
| `accent` | 66 % | 45 % | états actifs, traits fins |
| `accentSoft` | 81,5 % | 69,5 % | **boutons primaires** |
| `accentGlow` | 90,5 % | 81,5 % | halos, survol du bouton primaire |
| `onAccent` | 11,5 % | 12,5 % | libellé du bouton primaire |
| `textHigh` | 96,5 % | 13,8 % | texte principal |
| `textMid` | 74,5 % | 27,7 % | texte secondaire |
| `textLow` | 59 % | 29 % | texte discret, indications des champs |
| `hairline` | 30 % | 69,5 % | filet de séparation |
| `clayLight` | 42 % | 89,5 % | reflet teinté |
| `clayShadow` | 2,5 % | 51,8 % | ombre teintée |

Dans Brume, le contraste des textes sur la page et dans les champs, ainsi que
celui des libellés des boutons primaires, atteint au moins **4,5:1**. Le niveau
de `textLow` tient compte du bord le plus sombre du dégradé des champs de Lagon.

**Paramètres → Apparence** applique la palette et le mode d’affichage à toute
l’application et mémorise le choix sur cet appareil.

La couleur d'ambiance d'une œuvre (`color_hex` d'AniList) n'est jamais
utilisée telle quelle : `AppPalette.harmonize` la ramène dans la teinte
du thème actif. Sans ça, un anime orange vif fait tache dans une page prune.

---

## Le claymorphisme, et où il s'arrête

**La lumière vient toujours du haut-gauche.** Deux widgets éclairés de deux
côtés différents sur le même écran, et la profondeur s'effondre.

Trois états de matière, une seule primitive (`ClaySurface`) :

| Relief | Ce que ça dit | Où |
|---|---|---|
| `raised` | « ceci sort du fond, on peut le presser » | boutons, cartes, panneaux |
| `flat` | « ceci est du fond » | grandes zones, lignes au repos |
| `inset` | « ceci est creusé : on écrit, on règle, c'est enclenché » | champs, pistes, puce sélectionnée |

Dans Brume, le dégradé en relief varie de +1,3 à −2,2 points de luminosité
HSL autour de la couleur de base. En creux, il va de −2,2 points à la base.

Les boutons texte et icônes utilisent `ClaySurface(control: true)`. Même au
premier plan, leur ombre reste à (+2, +3) points au maximum et leur reflet à
(−1, −2). Ce plafond est appliqué après le calcul de la profondeur.

L'ombre interne n'existe pas dans Flutter : elle est peinte à la main
(`_InnerShadowPainter`) en floutant le complément du rectangle arrondi.

### Ce qui n'est PAS en pâte à modeler

C'est la règle la plus importante du système, et celle qu'on enfreint en
premier quand on ajoute un écran :

- **les affiches et les bandeaux** — un rail de vingt affiches moulées en
  clay donne une page de galets où plus aucune illustration ne ressort ;
- **les étiquettes** (`1080p`, `VOSTFR`, `2024`) — une fiche en compte cinq à
  dix ;
- **le texte de contenu** — aucun effet, jamais ;
- **les lignes de liste au repos** — elles ne prennent du relief qu'au survol.

Le claymorphisme habille **les commandes**, pas le contenu. Le seul endroit
où il s'exprime pleinement est le lecteur : sur une image en mouvement, un
contrôle plat disparaît.

---

## L'interface spatiale

La profondeur n'est pas décorative, elle est **typée** (`Depth`) : chaque
plan a un facteur de parallaxe et une échelle d'ombre, et aucun widget ne
choisit ses valeurs à la main.

```
background  parallaxe 0,14   ombre ×0     décor, bandeau flouté, halos
content     parallaxe 0,34   ombre ×0,7   affiches, rails, texte
raised      parallaxe 0,55   ombre ×1,0   cartes survolées, boutons
floating    parallaxe 0,78   ombre ×1,5   panneaux, menus
overlay     parallaxe 0      ombre ×1,9   barre de navigation, lecteur
```

Trois mécanismes seulement :

- **`SpatialStage` + `ParallaxLayer`** — la scène suit le pointeur, les plans
  se décalent proportionnellement à leur profondeur. La position transite par
  un `ValueNotifier`, pas par `setState` : reconstruire le carrousel à chaque
  micro-déplacement coûterait les 60 ips que l'effet est censé mettre en
  valeur.
- **`TiltCard`** — inclinaison 3D au survol, plafonnée à ~3°. Au-delà, c'est
  un gadget de démo et le texte des vignettes devient illisible.
- **`AmbientBackdrop`** — bandeau très flouté + deux halos + voile dégradé.
  C'est ce qui donne du volume à la page sans une seule ombre supplémentaire.

---

## Mouvement

Cinq durées, trois courbes, définies une fois (`Motion`) :

| | | |
|---|---|---|
| `instant` | 90 ms | enfoncement d'un bouton |
| `fast` | 180 ms | survol, changement d'état |
| `base` | 320 ms | ouverture d'un panneau |
| `slow` | 620 ms | mouvement de scène |
| `carousel` | 9 s | rotation du héros |

Une interface où chaque animation a sa propre durée paraît brouillonne même
quand chaque animation prise isolément est correcte.

---

## Inventaire des composants

```
lib/shared/widgets/
├── clay/
│   ├── clay_surface.dart    ★ la primitive — relief, profondeur, halo
│   ├── clay_tappable.dart     survol + enfoncement + curseur bureau
│   ├── clay_button.dart       ClayButton (5 variantes) · ClayIconButton
│   ├── clay_chip.dart         ClayChip · ClayBadge · SwarmDot
│   ├── clay_field.dart        ClayTextField (toujours creusé)
│   └── clay_progress.dart     ClayProgressBar · ClayScrubBar
├── spatial/
│   ├── spatial_stage.dart     SpatialStage · ParallaxLayer · TiltCard
│   └── ambient_backdrop.dart  l'atmosphère de page
├── media/
│   ├── smart_image.dart       vide teinté, jamais gris
│   ├── poster_card.dart       vignette 2:3 + survol
│   └── media_rail.dart        rangée horizontale + flèches bureau
└── app_shell.dart             barre haute, catégories, recherche, synchro
```

Une seule variante `ClayVariant.primary` par écran : le ton très clair du
bouton principal ne fonctionne que s'il est rare.

---

## Règles d'écran

**Galerie sur téléphone** — remplir le cadre 2:3 par recadrage centré, sans
étirement ni bandes vides. Centrer la carte principale entre deux
affiches inclinées. Placer le titre et les actions sous l’image, à droite en
paysage. Le balayage et l’appui sur une voisine changent la sélection ; un
appui au centre ouvre la fiche. Une œuvre sans affiche reste dans les rangées.
La navigation du bas donne accès à Accueil, Explorer, Planning et Bibliothèque.

**Carrousel sur tablette et ordinateur** — se peint sur le **bandeau** (`banner_image_url`),
jamais sur l'affiche. Une image 2:3 étirée en pleine largeur se repère
immédiatement. Sans bandeau, on floute l'affiche pour le décor et on montre
l'affiche à sa vraie proportion dans le cartouche de droite. La rotation
s'arrête sous le pointeur.

**« Continuer à regarder »** — format 16:9 contrairement aux autres rails :
ce qu'on reprend n'est pas une œuvre mais **un épisode à une seconde
précise**. Placé juste sous le héros, avant la découverte.

**Fiche** — une œuvre = un écran. « Changer de source » n'apparaît que si
`source_count > 1`.

**Lecteur** — la santé du swarm est visible en permanence ; le panneau de
sources sépare visuellement la bascule instantanée (`inline_audio_tracks`)
du téléchargement d'une autre release (`languages_requiring_switch`).

---

## Voir l'interface sans serveur

```bash
flutter run -d macos --dart-define=DEMO=true
```

Le mode démonstration remplit les **vraies** tables drift avec un catalogue
fictif et ne substitue que deux dépendances (authentification et catalogue
distant). Tout le reste — DAO, jointure « Continuer à regarder », outbox —
est le code de production : une régression visible en démonstration est une
vraie régression.

Les images sont absentes de ce jeu de données : les dégradés teintés que
vous voyez à leur place sont exactement ceux qu'affiche l'application en
attendant une image réelle.
