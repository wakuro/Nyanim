import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/anime.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/clay/clay_field.dart';
import '../../../shared/widgets/clay/clay_surface.dart';
import '../catalog_controller.dart';
import 'confirm_restore.dart';

/// Corriger la fiche d'une œuvre.
///
/// La correction est **posée par-dessus** le catalogue, jamais écrite
/// dedans : celui-ci reste ce que TMDB nous dit, et se resynchronise sans
/// rien effacer de ce qu'on a saisi. C'est aussi ce qui permet à
/// « Restaurer » d'être une suppression plutôt qu'une réécriture — on ne
/// peut pas se tromper en restaurant.
///
/// Le piège de ce genre d'éditeur
/// ------------------------------
/// Pré-remplir les champs avec ce qu'affiche la fiche, puis tout
/// réenregistrer, fige **toute** la fiche de TMDB en corrections manuelles :
/// l'œuvre cesse alors d'être rafraîchie, et l'on ne s'en aperçoit que des
/// mois plus tard, devant une fiche qui n'a plus bougé.
///
/// D'où deux sources distinctes : le champ est pré-rempli par ce qui est
/// **déjà corrigé**, et l'invite montre en gris ce que dit le catalogue. On
/// voit donc du premier coup d'œil ce qui a été touché, et seul ce qu'on a
/// effectivement écrit part au serveur.
Future<void> showMetadataEditor(
  BuildContext context,
  WidgetRef ref, {
  required AnimeCard card,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _MetadataDialog(card: card),
  );
}

const _kinds = {
  'tv': 'Anime',
  'movie': 'Film',
  'ova': 'OAV',
  'ona': 'ONA',
  'special': 'Spécial',
};

const _statuses = {
  'releasing': 'En cours',
  'finished': 'Terminé',
  'not_yet_released': 'À venir',
  'cancelled': 'Annulé',
  'hiatus': 'En pause',
};

const _seasons = {
  'winter': 'Hiver',
  'spring': 'Printemps',
  'summer': 'Été',
  'fall': 'Automne',
};

/// Les champs de saisie libre, et l'ordre dans lequel on les vide.
const _textFields = [
  'title',
  'tagline',
  'synopsis',
  'season_year',
  'number_of_episodes',
  'episode_run_time',
  'average_score',
  'studios',
  'genres',
  'color_hex',
];

class _MetadataDialog extends ConsumerStatefulWidget {
  const _MetadataDialog({required this.card});

  final AnimeCard card;

  @override
  ConsumerState<_MetadataDialog> createState() => _MetadataDialogState();
}

class _MetadataDialogState extends ConsumerState<_MetadataDialog> {
  final _champs = {for (final nom in _textFields) nom: TextEditingController()};
  String? _kind;
  String? _status;
  String? _seasonName;
  late final Map<String, String?> _initial;

  Map<String, String?> _valeurs() => {
    for (final nom in _textFields) nom: _texte(nom),
    'kind': _kind,
    'status': _status,
    'season_name': _seasonName,
  };
  bool _pret = false;
  bool _envoi = false;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void dispose() {
    for (final c in _champs.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _charger() async {
    if (_erreur != null) setState(() => _erreur = null);
    final result = await ref
        .read(catalogRepositoryProvider)
        .getAnimeOverride(widget.card.id);
    if (!mounted) return;
    result.when(
      ok: (o) => setState(() {
        _champs['title']!.text = o.title ?? '';
        _champs['tagline']!.text = o.tagline ?? '';
        _champs['synopsis']!.text = o.synopsis ?? '';
        _champs['season_year']!.text = o.seasonYear?.toString() ?? '';
        _champs['number_of_episodes']!.text =
            o.numberOfEpisodes?.toString() ?? '';
        _champs['episode_run_time']!.text = o.episodeRunTime?.toString() ?? '';
        _champs['average_score']!.text =
            scoreOnTen(o.averageScore)?.toString() ?? '';
        _champs['studios']!.text = o.studios?.join(', ') ?? '';
        _champs['genres']!.text = o.genres?.join(', ') ?? '';
        _champs['color_hex']!.text = o.colorHex ?? '';
        _kind = o.kind;
        _status = o.status;
        _seasonName = o.seasonName;
        _initial = _valeurs();
        _pret = true;
      }),
      err: (failure) => setState(() {
        _erreur = failure.message;
      }),
    );
  }

  String? _texte(String nom) {
    final v = _champs[nom]!.text.trim();
    return v.isEmpty ? null : v;
  }

  List<String>? _liste(String nom) =>
      _texte(nom)
          ?.split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();

  Future<void> _enregistrer() async {
    if (!_pret || _envoi) return;
    // Une autre fenêtre peut avoir modifié la fiche depuis son ouverture.
    final changements = _valeurs()..removeWhere((k, v) => _initial[k] == v);
    if (changements.isEmpty) {
      Navigator.pop(context);
      return;
    }
    final raw = changements['average_score'];
    final score = double.tryParse((raw ?? '').replaceAll(',', '.'));
    if (raw != null &&
        (score == null || !score.isFinite || score < 0 || score > 10)) {
      setState(() => _erreur = 'Saisis une note entre 0 et 10.');
      return;
    }
    final navigateur = Navigator.of(context);
    setState(() => _envoi = true);

    // Un champ vidé rend la main au catalogue. Sans ce `reset`, le serveur
    // comprendrait « ne pas y toucher » et la correction précédente
    // survivrait à son effacement — on ne pourrait plus jamais revenir en
    // arrière champ par champ.
    final aRendre = <String>[
      for (final nom in changements.keys)
        if (changements[nom] == null) nom,
    ];

    final result = await ref.read(editDetailProvider)(
      widget.card.id,
      (repo) => repo.setAnimeOverride(
        widget.card.id,
        title: changements['title'],
        tagline: changements['tagline'],
        synopsis: changements['synopsis'],
        kind: changements['kind'],
        status: changements['status'],
        seasonName: changements['season_name'],
        seasonYear: int.tryParse(changements['season_year'] ?? ''),
        numberOfEpisodes: int.tryParse(changements['number_of_episodes'] ?? ''),
        episodeRunTime: int.tryParse(changements['episode_run_time'] ?? ''),
        averageScore: score,
        studios: changements.containsKey('studios') ? _liste('studios') : null,
        genres: changements.containsKey('genres') ? _liste('genres') : null,
        colorHex: changements['color_hex'],
        reset: aRendre,
      ),
    );
    if (!mounted) return;
    setState(() => _envoi = false);
    result.when(
      ok: (_) {
        navigateur.pop();
      },
      err: (failure) => setState(() => _erreur = failure.message),
    );
  }

  Future<void> _restaurerTout() async {
    if (!_pret || _envoi) return;
    final navigateur = Navigator.of(context);
    setState(() => _envoi = true);
    final confirmed = await confirmRestore(
      context,
      title: widget.card.displayTitle,
      episode: false,
    );
    if (!mounted) return;
    if (!confirmed) {
      setState(() => _envoi = false);
      return;
    }
    final result = await ref.read(editDetailProvider)(
      widget.card.id,
      (repo) => repo.clearAnimeOverride(widget.card.id),
    );
    if (!mounted) return;
    result.when(
      ok: (_) {
        navigateur.pop();
      },
      err: (failure) => setState(() {
        _envoi = false;
        _erreur = failure.message;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    // La fiche déjà chargée sert d'invite : elle montre en gris ce que dit
    // le catalogue, sans que cette valeur ne devienne jamais une correction.
    final fiche = ref.watch(animeDetailProvider(widget.card.id)).valueOrNull;

    return MetadataEditorDialog(
      title: 'Métadonnées',
      description:
          'Vos corrections restent prioritaires pour ce profil, même après une mise à jour. '
          'Videz un champ pour reprendre la valeur du catalogue.',
      constraints: const BoxConstraints(maxWidth: 780, maxHeight: 760),
      ready: _pret,
      busy: _envoi,
      error: _erreur,
      onRetry: _charger,
      onRestore: _restaurerTout,
      onSave: _enregistrer,
      fields: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Section('Identité'),
          _champ('title', 'Titre', widget.card.displayTitle),
          const SizedBox(height: Space.sm),
          _champ('tagline', 'Accroche', fiche?.tagline),
          const SizedBox(height: Space.sm),
          _champ('synopsis', 'Synopsis', fiche?.synopsis, lignes: 5),
          const SizedBox(height: Space.lg),
          const _Section('Classement'),
          MetadataFieldGroup(
            children: [
              _choix(
                'Nature',
                _kinds,
                _kind,
                fiche?.kind,
                (v) => setState(() => _kind = v),
              ),
              _choix(
                'Statut',
                _statuses,
                _status,
                fiche?.status,
                (v) => setState(() => _status = v),
              ),
            ],
          ),
          const SizedBox(height: Space.sm),
          MetadataFieldGroup(
            children: [
              _choix(
                'Saison',
                _seasons,
                _seasonName,
                fiche?.seasonName,
                (v) => setState(() => _seasonName = v),
              ),
              _champ('season_year', 'Année', fiche?.seasonYear?.toString()),
            ],
          ),
          const SizedBox(height: Space.lg),
          const _Section('Diffusion'),
          MetadataFieldGroup(
            children: [
              _champ(
                'number_of_episodes',
                'Épisodes',
                fiche?.numberOfEpisodes?.toString(),
              ),
              _champ(
                'episode_run_time',
                'Durée (min)',
                // TMDB peut annoncer plusieurs formats ;
                // corriger à la main, c'est en imposer un.
                fiche?.episodeRunTime.firstOrNull?.toString(),
              ),
              _champ(
                'average_score',
                'Note / 10',
                ratingLabel(fiche?.averageScore),
              ),
            ],
          ),
          const SizedBox(height: Space.lg),
          const _Section('Production'),
          _champ('studios', 'Studios', fiche?.studios.join(', ')),
          const SizedBox(height: Space.sm),
          _champ('genres', 'Genres', _genresDe(fiche)),
          const SizedBox(height: Space.sm),
          _champ('color_hex', 'Teinte (#RRGGBB)', fiche?.colorHex),
          const SizedBox(height: Space.xs),
          Text(
            'Studios et genres se séparent par des virgules.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: context.palette.textLow),
          ),
        ],
      ),
    );
  }

  static String? _genresDe(Anime? fiche) {
    final noms = fiche?.genres ?? const <String>[];
    return noms.isEmpty ? null : noms.join(', ');
  }

  Widget _champ(String nom, String libelle, String? invite, {int lignes = 1}) =>
      ClayTextField(
        controller: _champs[nom],
        label: libelle,
        hintText: invite,
        maxLines: lignes,
      );

  /// Un choix parmi une liste courte, avec le retour à TMDB comme option.
  ///
  /// Rendre la main au catalogue doit être **visible** : un menu qu'on ne
  /// peut que renseigner condamne à garder pour toujours ce qu'on a corrigé
  /// une fois par erreur.
  Widget _choix(
    String libelle,
    Map<String, String> options,
    String? valeur,
    String? defaut,
    ValueChanged<String?> onChanged,
  ) {
    final p = context.palette;
    final surTmdb = defaut == null
        ? 'Selon le catalogue'
        : '${options[defaut] ?? defaut} (catalogue)';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            libelle,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: p.textMid),
          ),
        ),
        ClaySurface(
          relief: ClayRelief.inset,
          depth: Depth.content,
          color: p.surfaceSunken,
          borderRadius: Radii.rMd,
          border: Border.all(color: p.hairline),
          padding: const EdgeInsets.symmetric(horizontal: Space.md),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String?>(
              value: valeur,
              itemHeight: null,
              isExpanded: true,
              dropdownColor: p.surfaceHigh,
              borderRadius: Radii.rMd,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: p.textHigh),
              hint: Text(
                surTmdb,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: p.textLow),
              ),
              items: [
                DropdownMenuItem(
                  value: null,
                  child: Text(surTmdb, style: TextStyle(color: p.textLow)),
                ),
                for (final e in options.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.titre);

  final String titre;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.sm),
    child: Text(
      titre,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: context.palette.accentGlow),
    ),
  );
}

/// Les deux éditeurs gardent les actions à portée sur bureau. Avec un clavier
/// ouvert ou du grand texte, l’ensemble défile pour ne pas écraser le formulaire.
class MetadataEditorDialog extends StatelessWidget {
  const MetadataEditorDialog({
    super.key,
    required this.title,
    required this.description,
    required this.constraints,
    required this.fields,
    required this.ready,
    required this.busy,
    required this.error,
    required this.onRestore,
    required this.onSave,
    required this.onRetry,
  });

  final String title;
  final String description;
  final BoxConstraints constraints;
  final Widget fields;
  final bool ready;
  final bool busy;
  final String? error;
  final VoidCallback onRestore;
  final VoidCallback onSave;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final header = [
      Text(title, style: theme.textTheme.titleLarge),
      const SizedBox(height: Space.xxs),
      Text(
        description,
        style: theme.textTheme.bodySmall?.copyWith(color: p.textLow),
      ),
      const SizedBox(height: Space.lg),
    ];
    final content = ready
        ? IgnorePointer(
            ignoring: busy,
            child: ExcludeFocus(excluding: busy, child: fields),
          )
        : error == null
        ? const Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Chargement des métadonnées',
            ),
          )
        : const SizedBox.shrink();
    final footer = [
      if (error != null) ...[
        const SizedBox(height: Space.sm),
        Semantics(
          liveRegion: true,
          child: Text(
            error!,
            style: theme.textTheme.bodySmall?.copyWith(color: p.danger),
          ),
        ),
      ],
      const SizedBox(height: Space.lg),
      Wrap(
        spacing: Space.xs,
        runSpacing: Space.xs,
        children: [
          if (ready)
            ClayButton(
              label: 'Tout restaurer',
              icon: Icons.restore_rounded,
              variant: ClayVariant.ghost,
              wrapLabel: true,
              onPressed: busy ? null : onRestore,
            ),
          ClayButton(
            label: 'Annuler',
            variant: ClayVariant.ghost,
            wrapLabel: true,
            onPressed: busy ? null : () => Navigator.pop(context),
          ),
          if (ready)
            ClayButton(
              label: 'Enregistrer',
              variant: ClayVariant.primary,
              wrapLabel: true,
              onPressed: busy ? null : onSave,
            )
          else if (error != null)
            ClayButton(
              label: 'Réessayer',
              variant: ClayVariant.primary,
              wrapLabel: true,
              onPressed: onRetry,
            ),
        ],
      ),
    ];
    return PopScope(
      canPop: !busy,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.all(
          MediaQuery.sizeOf(context).width < 600 ? Space.sm : Space.xl,
        ),
        child: ConstrainedBox(
          constraints: constraints,
          child: ClaySurface(
            color: p.surface,
            depth: Depth.floating,
            borderRadius: Radii.rLg,
            padding: const EdgeInsets.all(Space.md),
            child: LayoutBuilder(
              builder: (context, size) {
                final scaler = MediaQuery.textScalerOf(context);
                if (size.maxWidth < scaler.scale(500) ||
                    size.maxHeight < scaler.scale(420)) {
                  return SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [...header, content, ...footer],
                    ),
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...header,
                    Flexible(child: SingleChildScrollView(child: content)),
                    ...footer,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class MetadataFieldGroup extends StatelessWidget {
  const MetadataFieldGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width =
          (constraints.maxWidth - Space.sm * (children.length - 1)) /
          children.length;
      final stacked = width < MediaQuery.textScalerOf(context).scale(150);
      return Wrap(
        spacing: Space.sm,
        runSpacing: Space.sm,
        children: [
          for (final child in children)
            SizedBox(
              width: stacked ? constraints.maxWidth : width,
              child: child,
            ),
        ],
      );
    },
  );
}
