import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/settings_repository.dart';
import 'playback_cache.dart';
import '../catalog/catalog_controller.dart';

class PlaybackSettingsDialog extends ConsumerStatefulWidget {
  const PlaybackSettingsDialog({super.key});

  @override
  ConsumerState<PlaybackSettingsDialog> createState() =>
      _PlaybackSettingsDialogState();
}

class _PlaybackSettingsDialogState
    extends ConsumerState<PlaybackSettingsDialog> {
  Preferences? _original;
  late final SettingsRepository _repository;
  late final PlaybackCache _cache;
  int _revision = 0;
  List<String> _langs = [];
  List<String> _resolutions = [];
  bool _dataSaver = false;
  bool _busy = false;
  bool _conflict = false;
  String? _error;

  bool get _langsChanged =>
      Preferences.preferredVersion(_original!.preferredLangs) != _langs.first;
  bool get _resolutionsChanged =>
      !listEquals(_original!.preferredResolutions, _resolutions);
  bool get _saverChanged => _original!.dataSaver != _dataSaver;
  bool get _dirty =>
      _original != null &&
      (_langsChanged || _resolutionsChanged || _saverChanged);

  // Le brouillon appartient au profil qui a ouvert le dialogue. Ne pas le
  // réutiliser si le fournisseur est remplacé pendant une requête.
  bool _sameAccount() {
    if (!mounted) return false;
    if (identical(_repository, ref.read(settingsRepositoryProvider))) {
      return true;
    }
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
    return false;
  }

  @override
  void initState() {
    super.initState();
    _repository = ref.read(settingsRepositoryProvider);
    _cache = ref.read(playbackCacheProvider);
    if (_cache.value case final prefs?) _apply(prefs);
    if (!_cache.consumePreload()) _load();
  }

  void _apply(Preferences prefs) {
    _original = prefs;
    _langs = [Preferences.preferredVersion(prefs.preferredLangs)];
    _resolutions = prefs.preferredResolutions;
    _dataSaver = prefs.dataSaver;
    _conflict = false;
  }

  Future<void> _load() async {
    if (_busy) return;
    final revision = ++_revision;
    final background = _original != null && !_conflict;
    setState(() {
      _busy = !background;
      _error = null;
    });
    final result = await _cache.refresh();
    if (!_sameAccount() || revision != _revision || (background && _dirty)) {
      return;
    }
    setState(() {
      _busy = false;
      _error = result.errorOrNull?.message;
      final prefs = result.valueOrNull;
      if (prefs == null) return;
      _apply(prefs);
    });
  }

  Future<void> _save() async {
    if (_busy || !_dirty || _conflict || !_sameAccount()) return;
    _revision++;
    final original = _original!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _repository.getPreferences();
      if (!_sameAccount()) return;
      final current = result.valueOrNull;
      if (current == null) {
        setState(() => _error = result.errorOrNull!.message);
        return;
      }
      // La relecture de contrôle remplace toute lecture lancée avant l'édition.
      _cache.saved(current);
      bool conflicts(
        bool changed,
        List<String> before,
        List<String> now,
        List<String> desired,
      ) => changed && !listEquals(before, now) && !listEquals(now, desired);
      if (conflicts(
            _langsChanged,
            [Preferences.preferredVersion(original.preferredLangs)],
            [Preferences.preferredVersion(current.preferredLangs)],
            _langs,
          ) ||
          conflicts(
            _resolutionsChanged,
            original.preferredResolutions,
            current.preferredResolutions,
            _resolutions,
          )) {
        setState(() {
          _conflict = true;
          _error = 'Ces préférences ont changé. Rechargez-les avant de modifier votre choix.';
        });
        return;
      }
      final saved = await _repository.updatePlaybackPreferences(
        preferredLangs: _langsChanged ? _langs : null,
        preferredResolutions: _resolutionsChanged ? _resolutions : null,
        dataSaver: _saverChanged ? _dataSaver : null,
      );
      if (!mounted || !_sameAccount()) return;
      if (saved.isOk) {
        _cache.saved(saved.valueOrNull);
        if (_saverChanged) ref.invalidate(sourceQueueProvider);
        Navigator.of(context).pop(true);
      } else {
        setState(() => _error = saved.errorOrNull!.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close() async {
    if (_busy && _original != null) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Quitter sans enregistrer ?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Continuer à modifier'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Abandonner les modifications'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    Navigator.pop(context);
  }

  Widget _choices(
    String title,
    List<String> options,
    List<String> selected,
    ValueChanged<List<String>> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleSmall),
      Wrap(
        spacing: Space.xs,
        children: [
          for (final item in {...options, ...selected})
            FilterChip(
              label: Text(item),
              selected: selected.contains(item),
              onSelected: _busy || _conflict
                  ? null
                  : (checked) {
                      setState(() {
                        if (!checked && selected.length == 1) {
                          _error =
                              'Gardez au moins une option dans « $title ».';
                          return;
                        }
                        _error = null;
                        change(
                          checked
                              ? [...selected, item]
                              : ([...selected]..remove(item)),
                        );
                      });
                    },
            ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_dirty && (!_busy || _original == null),
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _close();
    },
    child: AlertDialog(
      scrollable: true,
      title: const Text('Lecture'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Ces préférences s’appliquent à ce profil sur cet appareil uniquement.',
            ),
            const SizedBox(height: Space.md),
            if (_original != null) ...[
              Text(
                'Version préférée',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Wrap(
                spacing: Space.xs,
                children: [
                  for (final version in ['vostfr', 'vf'])
                    ChoiceChip(
                      label: Text(version.toUpperCase()),
                      selected: _langs.first == version,
                      onSelected: _busy || _conflict
                          ? null
                          : (_) => setState(() {
                              _langs = [version];
                              _error = null;
                            }),
                    ),
                ],
              ),
              Text(
                _langs.first == 'vf'
                    ? 'Sinon, VOSTFR (audio original sous-titré en français).'
                    : 'Sinon, VF (audio français).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: Space.md),
              _choices(
                'Qualités vidéo',
                const ['2160p', '1080p', '720p', '480p'],
                _resolutions,
                (value) => _resolutions = value,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Économie de données'),
                subtitle: const Text('Privilégier les sources plus légères.'),
                value: _dataSaver,
                onChanged: _busy || _conflict
                    ? null
                    : (value) => setState(() {
                        _dataSaver = value;
                        _error = null;
                      }),
              ),
            ],
            if (_busy)
              LinearProgressIndicator(
                semanticsLabel: _original == null
                    ? 'Chargement des préférences'
                    : 'Mise à jour des préférences',
              ),
            if (_error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: TextStyle(color: context.palette.danger),
                ),
              ),
            if (!_busy && (_original == null || _conflict))
              TextButton(
                onPressed: _load,
                child: Text(
                  _conflict ? 'Recharger les préférences' : 'Réessayer',
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy && _original != null ? null : _close,
          child: const Text('Fermer'),
        ),
        if (_original != null)
          FilledButton(
            onPressed: _dirty && !_busy && !_conflict ? _save : null,
            child: Text(_busy ? 'Enregistrement…' : 'Enregistrer'),
          ),
      ],
    ),
  );
}
