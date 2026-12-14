import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../core/result.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/settings_repository.dart';

/// Une instance par profil. Le contrôle avant écriture contourne ce cache.
final playbackCacheProvider = Provider(
  (ref) => PlaybackCache(ref.watch(settingsRepositoryProvider)),
);

class PlaybackCache {
  PlaybackCache(this._repository);
  final SettingsRepository _repository;
  Future<Result<Preferences, AppFailure>>? _pending;
  Preferences? _value;
  Preferences? get value => _value;
  DateTime? _preloaded;
  int _revision = 0;

  Future<Result<Preferences, AppFailure>> refresh() =>
      _pending ??= _read(_revision);

  Future<Result<Preferences, AppFailure>> _read(int revision) async {
    try {
      final result = await _repository.getPreferences();
      if (revision == _revision && result.isOk) _value = result.valueOrNull;
      return result;
    } finally {
      if (revision == _revision) _pending = null;
    }
  }

  bool get _fresh =>
      _preloaded != null &&
      DateTime.now().difference(_preloaded!) < const Duration(seconds: 30);

  Future<void> preload() async {
    if (_fresh) return;
    final revision = _revision;
    final result = await refresh();
    if (revision == _revision && result.isOk) _preloaded = DateTime.now();
  }

  bool consumePreload() {
    final ready = _fresh;
    _preloaded = null;
    return ready;
  }

  void saved(Preferences? prefs) {
    _revision++;
    _pending = null;
    _preloaded = null;
    _value = prefs;
  }
}
