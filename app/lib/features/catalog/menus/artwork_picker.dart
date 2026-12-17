import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/result.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/sources/metadata.dart';
import '../../../domain/entities/anime.dart';
import '../../../domain/entities/episode.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/clay/clay_surface.dart';
import '../../../shared/widgets/media/smart_image.dart';
import '../catalog_controller.dart';

/// Choisir l'affiche, la bannière ou le logo d'une œuvre.
///
/// Le profil conserve l'URL originale. Les aperçus utilisent le CDN réduit.
Future<void> showArtworkPicker(
  BuildContext context,
  WidgetRef ref, {
  required AnimeCard card,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ArtworkDialog(source: _SourceOeuvre(card)),
  );
}

/// Choisir la vignette d'**un** épisode — et non l'affiche de son œuvre.
Future<void> showEpisodeArtworkPicker(
  BuildContext context,
  WidgetRef ref, {
  required Episode episode,
  required String animeId,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ArtworkDialog(source: _SourceEpisode(episode, animeId)),
  );
}

typedef _Onglet = ({String kind, String libelle, double ratio});

/// L'état chargé d'un sélecteur, quelle que soit sa source.
class _Jeu {
  const _Jeu({required this.images, required this.restaurables});

  final List<AnimeArtwork> images;

  /// Les types dont l'image en place n'est plus celle du catalogue.
  final Set<String> restaurables;
}

/// Ce qui distingue le sélecteur d'une œuvre de celui d'un épisode.
///
/// Tout le reste — la grille, le retour visuel, la gestion d'erreur — est
/// commun, et c'est voulu : les deux boîtes de dialogue se ressemblent à
/// l'écran, elles doivent aussi se comporter pareil.
abstract class _Source {
  String get titre;
  String get animeId;
  bool get publique =>
      RegExp(r'^(anilist|tmdb:(tv|movie)):[1-9]\d*$').hasMatch(animeId);
  Future<List<AnimeArtwork>> variantes(MetadataClient client);
  List<_Onglet> get onglets;

  /// Deux types occupent-ils le même emplacement ? Retenir une bannière
  /// comme vignette d'épisode doit décocher la vignette précédente, alors
  /// qu'une affiche et une bannière d'œuvre sont indépendantes.
  bool memeEmplacement(String a, String b);

  /// Ce qu'annonce le sélecteur une fois l'image remplacée.
  String confirmation(String kind);

  Future<Result<_Jeu, AppFailure>> charger(WidgetRef ref);
  Future<Result<void, AppFailure>> retenir(WidgetRef ref, AnimeArtwork image);
  Future<Result<void, AppFailure>> restaurer(WidgetRef ref, String kind);
}

class _SourceOeuvre extends _Source {
  _SourceOeuvre(this.card);

  final AnimeCard card;

  @override
  String get animeId => card.id;

  @override
  Future<List<AnimeArtwork>> variantes(MetadataClient client) =>
      client.artworkChoices(card.id, movie: card.isMovie);

  @override
  String get titre => 'Images — ${card.displayTitle}';

  @override
  List<_Onglet> get onglets => const [
    (kind: 'poster', libelle: 'Affiche', ratio: MediaRatio.poster),
    (kind: 'backdrop', libelle: 'Bannière', ratio: MediaRatio.backdrop),
    (kind: 'logo', libelle: 'Logo', ratio: 2.4),
  ];

  @override
  bool memeEmplacement(String a, String b) => a == b;

  @override
  String confirmation(String kind) => switch (kind) {
    'poster' => 'Affiche remplacée',
    'backdrop' => 'Bannière remplacée',
    _ => 'Logo remplacé',
  };

  @override
  Future<Result<_Jeu, AppFailure>> charger(WidgetRef ref) async {
    final result = await ref
        .read(catalogRepositoryProvider)
        .getAnimeArtwork(card.id);
    return result.map(
      (jeu) => _Jeu(
        images: [
          for (final i in jeu.images)
            if (!publique ||
                i.kind != 'backdrop' ||
                i.selected ||
                i.fullUrl == jeu.defaultBannerImageUrl)
              i,
        ],
        restaurables: {
          if (jeu.coverImageUrl != jeu.defaultCoverImageUrl) 'poster',
          if (jeu.bannerImageUrl != jeu.defaultBannerImageUrl) 'backdrop',
          if (jeu.logoImageUrl != jeu.defaultLogoImageUrl) 'logo',
        },
      ),
    );
  }

  @override
  Future<Result<void, AppFailure>> retenir(
    WidgetRef ref,
    AnimeArtwork image,
  ) async {
    return ref.read(editDetailProvider)(
      card.id,
      (repo) => repo.setAnimeOverride(
        card.id,
        coverPath: image.kind == 'poster' ? image.path : null,
        bannerPath: image.kind == 'backdrop' ? image.path : null,
        logoPath: image.kind == 'logo' ? image.path : null,
      ),
    );
  }

  @override
  Future<Result<void, AppFailure>> restaurer(WidgetRef ref, String kind) async {
    final champ = switch (kind) {
      'poster' => 'cover_image_url',
      'backdrop' => 'banner_image_url',
      _ => 'logo_image_url',
    };
    return ref.read(editDetailProvider)(
      card.id,
      (repo) => repo.setAnimeOverride(card.id, reset: [champ]),
    );
  }
}

class _SourceEpisode extends _Source {
  _SourceEpisode(this.episode, this.animeId);

  final Episode episode;
  @override
  final String animeId;

  @override
  Future<List<AnimeArtwork>> variantes(MetadataClient client) =>
      client.artworkChoices(animeId, episodeId: episode.id);

  @override
  String get titre {
    final numero =
        'S${episode.seasonNumber.toString().padLeft(2, '0')}'
        ' · É${episode.episodeNumber.toString().padLeft(2, '0')}';
    final nom = episode.titleFr ?? episode.title;
    return nom == null ? 'Vignette — $numero' : 'Vignette — $numero · $nom';
  }

  @override
  List<_Onglet> get onglets => const [
    (
      kind: 'still',
      libelle: 'Vignettes de l\'épisode',
      ratio: MediaRatio.thumbnail,
    ),
    (
      kind: 'backdrop',
      libelle: 'Bannières de l\'œuvre',
      ratio: MediaRatio.backdrop,
    ),
  ];

  /// Un seul emplacement : l'épisode n'a qu'une vignette, qu'elle vienne de
  /// ses propres images ou des bannières de l'œuvre.
  @override
  bool memeEmplacement(String a, String b) => true;

  @override
  String confirmation(String kind) => 'Vignette remplacée';

  @override
  Future<Result<_Jeu, AppFailure>> charger(WidgetRef ref) async {
    final result = await ref
        .read(catalogRepositoryProvider)
        .getEpisodeArtwork(episode.id);
    return result.map(
      (jeu) => _Jeu(
        images: jeu.images,
        restaurables: {
          if (jeu.stillImageUrl != jeu.defaultStillImageUrl) ...{
            'still',
            'backdrop',
          },
        },
      ),
    );
  }

  @override
  Future<Result<void, AppFailure>> retenir(
    WidgetRef ref,
    AnimeArtwork image,
  ) async {
    return ref.read(editDetailProvider)(
      animeId,
      (repo) => repo.setEpisodeOverride(
        episode.id,
        animeId: animeId,
        stillPath: image.path,
      ),
    );
  }

  @override
  Future<Result<void, AppFailure>> restaurer(WidgetRef ref, String kind) async {
    return ref.read(editDetailProvider)(
      animeId,
      (repo) => repo.setEpisodeOverride(
        episode.id,
        animeId: animeId,
        reset: const ['still_image_url'],
      ),
    );
  }
}

class _ArtworkDialog extends ConsumerStatefulWidget {
  const _ArtworkDialog({required this.source});

  final _Source source;

  @override
  ConsumerState<_ArtworkDialog> createState() => _ArtworkDialogState();
}

class _ArtworkDialogState extends ConsumerState<_ArtworkDialog> {
  int _onglet = 0;
  _Jeu? _jeu;
  int _lecture = 0;
  bool _recherche = false;
  List<AnimeArtwork> _variantes = const [];

  /// Échec du chargement initial : sans grille, il n'y a rien d'autre à
  /// montrer que le message.
  String? _erreurChargement;

  /// Échec d'un choix : la grille reste, le message s'affiche en dessous.
  /// Remplacer toute la grille par l'erreur, comme avant, faisait disparaître
  /// les images au moment précis où l'on voulait réessayer.
  String? _erreurChoix;

  /// Chemin de l'image en cours de rapatriement. Le serveur télécharge
  /// l'original — plusieurs mégaoctets — avant de répondre : sans marque sur
  /// la vignette cliquée, rien ne bougeait pendant ces secondes-là, et l'on
  /// ne savait même pas si le clic avait pris.
  String? _enCours;
  bool _restauration = false;

  /// Dernier remplacement réussi, pour le dire en toutes lettres.
  String? _confirmation;

  bool get _occupe => _enCours != null || _restauration;

  @override
  void initState() {
    super.initState();
    _charger();
    if (widget.source.publique) _chercher();
  }

  Future<void> _chercher() async {
    _recherche = true;
    final images = await widget.source.variantes(ref.read(metadataProvider));
    if (!mounted) return;
    setState(() {
      _recherche = false;
      _variantes = images;
      if (_jeu case final jeu?) _jeu = _fusion(jeu);
    });
  }

  // Le réseau apporte uniquement les variantes. La sélection et la possibilité
  // de restaurer viennent toujours de la dernière lecture du profil.
  _Jeu _fusion(_Jeu jeu) {
    final images = <(String, String), AnimeArtwork>{};
    (String, String) key(AnimeArtwork i) => (
      widget.source is _SourceEpisode ? 'still' : i.kind,
      artworkFileKey(i.fullUrl),
    );
    for (final i in jeu.images) {
      if (i.selected || !images.containsKey(key(i))) images[key(i)] = i;
    }
    for (final i in _variantes) {
      final k = key(i);
      images[k] = i.copyWith(selected: images[k]?.selected ?? false);
    }
    return _Jeu(
      images: images.values.toList()..sort(compareArtwork),
      restaurables: jeu.restaurables,
    );
  }

  Future<void> _charger() async {
    final lecture = ++_lecture;
    final result = await widget.source.charger(ref);
    if (!mounted || _lecture != lecture) return;
    result.when(
      ok: (jeu) => setState(() {
        _jeu = _fusion(jeu);
        _erreurChargement = null;
      }),
      err: (failure) => setState(() {
        // Une grille déjà affichée reste plus utile qu'un message : on ne
        // la remplace que si l'on n'avait encore rien.
        if (_jeu == null) {
          _erreurChargement = failure.message;
        } else {
          _erreurChoix = failure.message;
        }
      }),
    );
  }

  Future<void> _retenir(AnimeArtwork image) async {
    if (_occupe || image.selected) return;
    _lecture++;
    setState(() {
      _enCours = image.path;
      _erreurChoix = null;
      _confirmation = null;
    });
    final result = await widget.source.retenir(ref, image);
    if (!mounted) return;
    result.when(
      ok: (_) {
        final jeu = _jeu!;
        setState(() {
          _enCours = null;
          _confirmation = widget.source.confirmation(image.kind);
          // Le choix se voit **tout de suite**, sans attendre la relecture :
          // elle confirmera la même chose un instant plus tard.
          _jeu = _Jeu(
            images: [
              for (final i in jeu.images)
                widget.source.memeEmplacement(i.kind, image.kind)
                    ? i.copyWith(selected: i.path == image.path)
                    : i,
            ],
            restaurables: {
              ...jeu.restaurables,
              for (final o in widget.source.onglets)
                if (widget.source.memeEmplacement(o.kind, image.kind)) o.kind,
            },
          );
        });
        _charger();
      },
      err: (failure) => setState(() {
        _enCours = null;
        _erreurChoix = failure.message;
      }),
    );
  }

  Future<void> _restaurer(String kind) async {
    if (_occupe) return;
    _lecture++;
    setState(() {
      _restauration = true;
      _erreurChoix = null;
      _confirmation = null;
    });
    final result = await widget.source.restaurer(ref, kind);
    if (!mounted) return;
    setState(() => _restauration = false);
    result.when(
      ok: (_) {
        setState(() => _confirmation = 'Image d\'origine restaurée');
        _charger();
      },
      err: (failure) => setState(() => _erreurChoix = failure.message),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final source = widget.source;
    final jeu = _jeu;
    final onglet = source.onglets[_onglet];
    final images =
        jeu?.images.where((i) => i.kind == onglet.kind).toList() ??
        const <AnimeArtwork>[];

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(Space.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940, maxHeight: 720),
        child: ClaySurface(
          color: p.surface,
          depth: Depth.floating,
          borderRadius: Radii.rLg,
          padding: const EdgeInsets.all(Space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      source.titre,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Fermer',
                  ),
                ],
              ),
              const SizedBox(height: Space.md),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < source.onglets.length; i++) ...[
                      ClayButton(
                        label: source.onglets[i].libelle,
                        onPressed: () => setState(() => _onglet = i),
                        variant: i == _onglet
                            ? ClayVariant.primary
                            : ClayVariant.ghost,
                      ),
                      const SizedBox(width: Space.xs),
                    ],
                    if (jeu?.restaurables.contains(onglet.kind) ?? false)
                      ClayButton(
                        label: 'Restaurer',
                        icon: Icons.restore_rounded,
                        variant: ClayVariant.ghost,
                        onPressed: _occupe
                            ? null
                            : () => _restaurer(onglet.kind),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: Space.md),
              if (_recherche && jeu != null) const LinearProgressIndicator(),
              Expanded(
                child: _erreurChargement != null
                    ? _Message(texte: _erreurChargement!)
                    : jeu == null || images.isEmpty && _recherche
                    ? const Center(child: CircularProgressIndicator())
                    : images.isEmpty
                    ? _Message(
                        texte: onglet.kind == 'still'
                            ? 'Aucune vignette disponible pour cet '
                                  'épisode. Les bannières de l\'œuvre peuvent '
                                  'en tenir lieu.'
                            : 'Aucune variante disponible de ce type '
                                  'pour cette œuvre.',
                      )
                    : GridView.builder(
                        key: ValueKey(onglet.kind),
                        padding: const EdgeInsets.only(right: Space.xs),
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: onglet.kind == 'poster'
                              ? 150
                              : 300,
                          mainAxisSpacing: Space.sm,
                          crossAxisSpacing: Space.sm,
                          mainAxisExtent:
                              (onglet.kind == 'poster' ? 150 : 270) /
                                  onglet.ratio +
                              8 +
                              MediaQuery.textScalerOf(context).scale(54),
                        ),
                        itemCount: images.length,
                        itemBuilder: (context, i) {
                          final image = images[i];
                          return _Vignette(
                            image: image,
                            enCours: _enCours == image.path,
                            onTap: _occupe || image.selected
                                ? null
                                : () => _retenir(image),
                          );
                        },
                      ),
              ),
              _Statut(
                erreur: _erreurChoix,
                confirmation: _confirmation,
                enCours: _enCours != null || _restauration,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// La ligne sous la grille : ce qui se passe, ce qui a marché, ce qui a
/// échoué. Toujours présente, pour que la grille ne saute pas de quelques
/// pixels à chaque message.
class _Statut extends StatelessWidget {
  const _Statut({this.erreur, this.confirmation, required this.enCours});

  final String? erreur;
  final String? confirmation;
  final bool enCours;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = Theme.of(context).textTheme.bodySmall;

    IconData? icone;
    String? texte;
    var couleur = p.textLow;
    if (erreur != null) {
      (icone, texte, couleur) = (Icons.error_outline_rounded, erreur, p.danger);
    } else if (enCours) {
      (texte, couleur) = (
        'Récupération de l\'image en pleine définition…',
        p.textMid,
      );
    } else if (confirmation != null) {
      (icone, texte, couleur) = (
        Icons.check_circle_rounded,
        confirmation,
        p.accentGlow,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: SizedBox(
        height: 20,
        child: AnimatedSwitcher(
          duration: Motion.fast,
          child: texte == null
              ? const SizedBox.shrink()
              : Row(
                  key: ValueKey(texte),
                  children: [
                    if (icone == null)
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: couleur,
                        ),
                      )
                    else
                      Icon(icone, size: 16, color: couleur),
                    const SizedBox(width: Space.xs),
                    Expanded(
                      child: Text(
                        texte,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style?.copyWith(color: couleur),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Vignette extends StatefulWidget {
  const _Vignette({required this.image, required this.enCours, this.onTap});

  final AnimeArtwork image;
  final bool enCours;
  final VoidCallback? onTap;

  @override
  State<_Vignette> createState() => _VignetteState();
}

class _VignetteState extends State<_Vignette> {
  bool _survol = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final image = widget.image;
    final host = Uri.tryParse(image.fullUrl)?.host;
    final origine = switch (host) {
      'image.tmdb.org' || 'media.themoviedb.org' => 'TMDB',
      'artworks.thetvdb.com' => 'TVDB',
      's4.anilist.co' || 's.anilist.co' => 'AniList',
      null || '' => 'Catalogue',
      _ => host,
    };
    final dimensions = switch ((image.width, image.height)) {
      (final int w, final int h) => '$w × $h',
      (final int w, null) => '$w px',
      _ => null,
    };
    final langue = image.lang == 'xx' ? 'sans texte' : image.label;
    final choisie = image.selected;
    final marquee = choisie || widget.enCours;

    // Trois états qui doivent se lire d'un coup d'œil, et non au détail
    // d'un liseré d'un pixel : en place (cadre plein et pastille cochée),
    // en cours (cadre plein, image voilée, indicateur), survolée (cadre
    // éclairci). Le reste s'efface un peu quand un choix est en cours, pour
    // que la vignette cliquée ressorte.
    final cadre = marquee
        ? p.accentGlow
        : _survol && widget.onTap != null
        ? p.textMid
        : p.hairline;

    return GestureDetector(
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: widget.onTap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _survol = true),
        onExit: (_) => setState(() => _survol = false),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: Motion.fast,
                // L'image est découpée à l'arrondi du cadre et le liseré
                // peint **par-dessus**, comme sur le carrousel d'accueil.
                // Porté par `decoration`, le liseré repoussait l'image vers
                // l'intérieur de toute son épaisseur : ses coins restaient
                // carrés dans un cadre arrondi, ce qui se voyait dès les
                // 3 points de la sélection. Peint devant, son bord intérieur
                // suit l'arrondi extérieur, réduit de l'épaisseur — une
                // épaisseur égale partout, coins compris. L'image ne
                // rétrécit plus non plus au moment où on la choisit.
                clipBehavior: Clip.antiAlias,
                decoration: const BoxDecoration(borderRadius: Radii.rSm),
                foregroundDecoration: BoxDecoration(
                  borderRadius: Radii.rSm,
                  border: Border.all(color: cadre, width: marquee ? 3 : 1),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SmartImage(url: image.thumbUrl, fit: BoxFit.contain),
                    if (widget.enCours)
                      ColoredBox(
                        color: p.canvas.withValues(alpha: 0.55),
                        child: Center(
                          child: SizedBox(
                            width: 26,
                            height: 26,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: p.accentGlow,
                            ),
                          ),
                        ),
                      ),
                    if (choisie)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: p.accentGlow,
                            shape: BoxShape.circle,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: p.onAccent,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              choisie
                  ? 'Actuelle · $langue'
                  : widget.enCours
                  ? 'Application…'
                  : langue,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: marquee ? p.accentGlow : p.textLow,
                fontWeight: marquee ? FontWeight.w600 : null,
              ),
            ),
            Text(
              dimensions == null ? origine : '$origine · $dimensions',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: p.textMid),
            ),
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.texte});

  final String texte;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Text(
        texte,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: context.palette.textLow),
      ),
    ),
  );
}
