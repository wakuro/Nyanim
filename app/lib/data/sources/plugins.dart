import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../../domain/version_policy.dart';
import '../local/database.dart';

String _id() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String apiOrigin(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    throw const FormatException(
      'Saisissez l’adresse HTTPS du serveur, sans chemin ni identifiants.',
    );
  }
  return uri.origin;
}

/// Conserver l'origine du visuel même si l'œuvre possède une clé partagée.
String? sourceArtwork(SourcePlugin plugin, String? url) {
  if (url == null || url.isEmpty) return null;
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return Uri(
    scheme: 'nyanim-art',
    host: plugin.id,
    queryParameters: {'origin': plugin.url!, 'url': url},
  ).toString();
}

String? resolveArtwork(String? value, Iterable<SourcePlugin> plugins) {
  if (value == null) return null;
  if (!value.startsWith('nyanim-art:')) {
    // Les anciens chemins NAS ne prouvent pas que leur instance est active.
    if (value.contains('/media/') &&
        Uri.tryParse(value)?.path.startsWith('/media/') == true) {
      return null;
    }
    return value;
  }
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  final origin = uri.queryParameters['origin'];
  if (!plugins.any(
    (p) => p.active && !p.isNyaa && p.id == uri.host && p.url == origin,
  )) {
    return null;
  }
  final url = Uri.tryParse(uri.queryParameters['url'] ?? '');
  return url != null &&
          url.scheme == 'https' &&
          url.host.isNotEmpty &&
          url.userInfo.isEmpty
      ? url.toString()
      : null;
}

class SourcePlugin {
  const SourcePlugin._(
    this.id,
    this.enabled,
    this.priority,
    this.deleted,
    this.updatedAt,
    this.url,
  );
  factory SourcePlugin.nyaa() =>
      SourcePlugin._('nyaa', true, 0, false, DateTime.utc(2000), null);
  factory SourcePlugin.api(String url) => SourcePlugin._(
    _id(),
    true,
    1,
    false,
    DateTime.now().toUtc(),
    apiOrigin(url),
  );

  final String id;
  final bool enabled, deleted;
  final int priority;
  // Champ du contrat V2 conservé pour les anciens clients uniquement.
  String get uploader => isNyaa ? preferredGroup : '';
  final DateTime updatedAt;
  final String? url;
  bool get isNyaa => id == 'nyaa';
  bool get ready => isNyaa || url != null;
  bool get active => ready && enabled && !deleted;

  SourcePlugin change({
    bool? enabled,
    int? priority,
    bool? deleted,
    String? url,
  }) {
    return SourcePlugin._(
      id,
      enabled ?? this.enabled,
      priority ?? this.priority,
      deleted ?? this.deleted,
      DateTime.now().toUtc(),
      url == null ? this.url : apiOrigin(url),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': isNyaa ? 'nyaa' : 'api',
    'priority': priority,
    'uploader': uploader,
    'enabled': enabled,
    'is_deleted': deleted,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  factory SourcePlugin.fromJson(Map<String, dynamic> json, {String? url}) {
    final id = json['id'] as String;
    final uploader = json['uploader'] as String;
    if ((id == 'nyaa'
            ? json['kind'] != 'nyaa'
            : json['kind'] != 'api' ||
                  !RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) ||
        !RegExp(r'^[A-Za-z0-9_-]{0,64}$').hasMatch(uploader)) {
      throw const FormatException('Source inconnue.');
    }
    return SourcePlugin._(
      id,
      json['enabled'] as bool,
      json['priority'] as int,
      json['is_deleted'] as bool,
      DateTime.parse(json['updated_at'] as String),
      url,
    );
  }
}

class PluginStore {
  PluginStore(this.db, {required this.localOnly});
  final AppDatabase db;
  final bool localOnly;

  List<SourcePlugin> _list(List<SourcePluginData> rows) {
    final result = [
      for (final row in rows)
        SourcePlugin.fromJson(jsonDecode(row.portable), url: row.localUrl),
    ];
    if (!result.any((p) => p.isNyaa)) result.add(SourcePlugin.nyaa());
    return result..sort(
      (a, b) => a.priority == b.priority
          ? a.id.compareTo(b.id)
          : a.priority.compareTo(b.priority),
    );
  }

  Future<List<SourcePlugin>> all() async =>
      _list(await db.select(db.sourcePlugins).get());
  Stream<List<SourcePlugin>> watch() =>
      db.select(db.sourcePlugins).watch().map(_list);

  /// La connexion à une instance ne doit jamais réémettre son ancien état.
  Future<void> configure(SourcePlugin plugin) => db.transaction(() async {
    final current = (await all())
        .where((p) => p.id == plugin.id && !p.deleted && !p.isNyaa)
        .firstOrNull;
    if (current == null || plugin.url == null) {
      throw StateError('Instance supprimée');
    }
    if (current.url != plugin.url) await _forgetAliases(plugin.id);
    await (db.update(db.sourcePlugins)..where((t) => t.id.equals(plugin.id)))
        .write(SourcePluginsCompanion(localUrl: Value(plugin.url)));
  });

  Future<int> _forgetAliases(String id) =>
      (db.delete(db.sourceAliases)..where((t) => t.instance.equals(id))).go();

  Future<void> save(SourcePlugin plugin) => db.transaction(() async {
    final json = jsonEncode(plugin.toJson());
    await _write(plugin, json, Value(plugin.deleted ? null : plugin.url));
    if (localOnly) return;
    await db.syncOutboxDao.enqueue(
      SyncOutboxCompanion.insert(
        entityType: OutboxEntityType.plugin,
        entityKey: plugin.id,
        payloadJson: json,
        clientRequestId: 'plugin-${_id()}',
      ),
    );
  });

  Future<void> receive(Map<String, dynamic> json) async {
    final plugin = SourcePlugin.fromJson(json);
    await _write(
      plugin,
      jsonEncode(plugin.toJson()),
      plugin.deleted ? const Value(null) : const Value.absent(),
    );
  }

  Future<void> _write(
    SourcePlugin plugin,
    String json,
    Value<String?> url,
  ) async {
    if (plugin.deleted) await _forgetAliases(plugin.id);
    await db
        .into(db.sourcePlugins)
        .insertOnConflictUpdate(
          SourcePluginsCompanion.insert(
            id: plugin.id,
            portable: json,
            localUrl: url,
          ),
        );
  }
}
