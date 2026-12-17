import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/episode.dart';
import '../../../shared/widgets/clay/clay_field.dart';
import '../catalog_controller.dart';
import 'confirm_restore.dart';
import 'metadata_editor.dart' show MetadataEditorDialog, MetadataFieldGroup;

/// Corriger **un** épisode : son titre, son résumé, sa date, sa durée.
///
/// Mêmes principes que l'éditeur d'œuvre (voir `metadata_editor.dart`) : le
/// champ est pré-rempli par ce qui est déjà corrigé, l'invite montre en gris
/// ce que dit le catalogue, et seul ce qu'on écrit part au serveur. Sans
/// cette séparation, enregistrer une fois figerait l'épisode de TMDB en
/// corrections manuelles, et son résumé ne serait plus jamais complété.
Future<void> showEpisodeMetadataEditor(
  BuildContext context,
  WidgetRef ref, {
  required Episode episode,
  required String animeId,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _EpisodeDialog(episode: episode, animeId: animeId),
  );
}

class _EpisodeDialog extends ConsumerStatefulWidget {
  const _EpisodeDialog({required this.episode, required this.animeId});

  final Episode episode;
  final String animeId;

  @override
  ConsumerState<_EpisodeDialog> createState() => _EpisodeDialogState();
}

class _EpisodeDialogState extends ConsumerState<_EpisodeDialog> {
  final _titre = TextEditingController();
  final _resume = TextEditingController();
  final _date = TextEditingController();
  final _duree = TextEditingController();
  late final Map<String, String?> _initial;

  Map<String, String?> _valeurs() => {
    'title': _texte(_titre),
    'synopsis': _texte(_resume),
    'air_date': _texte(_date),
    'duration_minutes': _texte(_duree),
  };
  bool _pret = false;
  bool _envoi = false;
  String? _erreur;
  String? _erreurDate;
  String? _erreurDuree;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void dispose() {
    _titre.dispose();
    _resume.dispose();
    _date.dispose();
    _duree.dispose();
    super.dispose();
  }

  Future<void> _charger() async {
    if (_erreur != null) setState(() => _erreur = null);
    final result = await ref
        .read(catalogRepositoryProvider)
        .getEpisodeOverride(widget.episode.id);
    if (!mounted) return;
    result.when(
      ok: (o) => setState(() {
        _titre.text = o.title ?? '';
        _resume.text = o.synopsis ?? '';
        _date.text = o.airDate == null ? '' : _jour(o.airDate!);
        _duree.text = o.durationMinutes?.toString() ?? '';
        _initial = _valeurs();
        _pret = true;
      }),
      err: (failure) => setState(() {
        _erreur = failure.message;
      }),
    );
  }

  static String _jour(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';

  /// « 12/09/2026 », tel qu'on l'écrit en France — ou « 2026-09-12 », tel
  /// qu'on le colle depuis TMDB. Nul si la saisie ne ressemble à aucun des
  /// deux, ce que l'appelant distingue d'un champ vide.
  static DateTime? _lireDate(String saisie) {
    final fr = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(saisie);
    if (fr != null) {
      final (j, m, a) = (
        int.parse(fr.group(1)!),
        int.parse(fr.group(2)!),
        int.parse(fr.group(3)!),
      );
      final d = DateTime(a, m, j);
      // `DateTime` accepte le 31/02 et le reporte en mars : on refuse
      // plutôt que d'enregistrer une autre date que celle tapée.
      return d.day == j && d.month == m ? d : null;
    }
    return DateTime.tryParse(saisie);
  }

  static String? _texte(TextEditingController c) {
    final v = c.text.trim();
    return v.isEmpty ? null : v;
  }

  Future<void> _enregistrer() async {
    if (!_pret || _envoi) return;
    final changements = _valeurs()..removeWhere((k, v) => _initial[k] == v);
    if (changements.isEmpty) {
      Navigator.pop(context);
      return;
    }
    final saisieDate = changements['air_date'];
    final saisieDuree = changements['duration_minutes'];
    final date = saisieDate == null ? null : _lireDate(saisieDate);
    final duree = saisieDuree == null ? null : int.tryParse(saisieDuree);

    setState(() {
      _erreurDate = saisieDate != null && date == null
          ? 'Date attendue sous la forme JJ/MM/AAAA'
          : null;
      _erreurDuree = saisieDuree != null && (duree == null || duree < 0)
          ? 'Un nombre de minutes'
          : null;
    });
    if (_erreurDate != null || _erreurDuree != null) return;

    final navigateur = Navigator.of(context);
    setState(() => _envoi = true);

    final result = await ref.read(editDetailProvider)(
      widget.animeId,
      (repo) => repo.setEpisodeOverride(
        widget.episode.id,
        animeId: widget.animeId,
        title: changements['title'],
        synopsis: changements['synopsis'],
        airDate: date,
        durationMinutes: duree,
        // Un champ vidé rend la main au catalogue — sans quoi le serveur
        // comprendrait « ne pas y toucher » et garderait l'ancienne valeur.
        reset: [
          for (final nom in changements.keys)
            if (changements[nom] == null) nom,
        ],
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

  Future<void> _restaurerTout(String titre) async {
    if (!_pret || _envoi) return;
    final navigateur = Navigator.of(context);
    setState(() => _envoi = true);
    final confirmed = await confirmRestore(
      context,
      title: titre,
      episode: true,
    );
    if (!mounted) return;
    if (!confirmed) {
      setState(() => _envoi = false);
      return;
    }
    final result = await ref.read(editDetailProvider)(
      widget.animeId,
      (repo) =>
          repo.clearEpisodeOverride(widget.episode.id, animeId: widget.animeId),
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

  @override
  Widget build(BuildContext context) {
    // L'épisode complet vient de la fiche quand elle est chargée : ouvert
    // depuis « Continuer à regarder », l'éditeur ne reçoit qu'un squelette,
    // sans résumé ni date à montrer en invite.
    final e =
        ref
            .watch(animeDetailProvider(widget.animeId))
            .valueOrNull
            ?.episodes
            .where((x) => x.id == widget.episode.id)
            .firstOrNull ??
        widget.episode;
    final numero =
        'S${e.seasonNumber.toString().padLeft(2, '0')}'
        ' · É${e.episodeNumber.toString().padLeft(2, '0')}';

    return MetadataEditorDialog(
      title: 'Métadonnées de l\'épisode — $numero',
      description:
          'Vos corrections restent prioritaires pour cet épisode et ce profil. '
          'Videz un champ pour reprendre la valeur du catalogue.',
      constraints: const BoxConstraints(maxWidth: 620, maxHeight: 640),
      ready: _pret,
      busy: _envoi,
      error: _erreur,
      onRetry: _charger,
      onRestore: () => _restaurerTout(e.titleFr ?? e.title ?? numero),
      onSave: _enregistrer,
      fields: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClayTextField(
            controller: _titre,
            label: 'Titre',
            hintText: e.titleFr ?? e.title,
          ),
          const SizedBox(height: Space.sm),
          ClayTextField(
            controller: _resume,
            label: 'Résumé',
            hintText: e.frenchSummary,
            maxLines: 5,
          ),
          const SizedBox(height: Space.sm),
          MetadataFieldGroup(
            children: [
              ClayTextField(
                controller: _date,
                label: 'Date de diffusion',
                hintText: e.airDate == null ? 'JJ/MM/AAAA' : _jour(e.airDate!),
                errorText: _erreurDate,
              ),
              ClayTextField(
                controller: _duree,
                label: 'Durée (min)',
                hintText: e.durationSeconds == null
                    ? null
                    : '${e.durationSeconds! ~/ 60}',
                keyboardType: TextInputType.number,
                errorText: _erreurDuree,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
