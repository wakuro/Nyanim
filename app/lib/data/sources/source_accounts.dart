import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/config/app_config.dart';
import '../remote/api_client.dart';
import '../repositories/auth_repository_impl.dart';
import 'plugins.dart';

/// Chaque couple profil/instance possède sa propre session, même lorsque
/// l'utilisateur héberge le contenu sur le domaine du compte Nyanim.
class SourceAccounts {
  SourceAccounts(this._secure, this._profile);
  final FlutterSecureStorage _secure;
  final String _profile;
  final _stores = <String, TokenStorage>{};
  final _clients = <String, ApiClient>{};

  String _key(SourcePlugin p) =>
      'source:$_profile:${p.id}:${apiOrigin(p.url!)}';
  TokenStorage storage(SourcePlugin plugin) {
    final key = _key(plugin);
    return _stores.putIfAbsent(
      key,
      () => TokenStorage(_secure, serverUrl: key),
    );
  }

  Future<bool> connected(SourcePlugin plugin) async =>
      plugin.url != null && await storage(plugin).session != null;

  Future<ApiClient> client(SourcePlugin plugin) async {
    final store = storage(plugin);
    final session = await store.session;
    final key = _key(plugin);
    final current = _clients[key];
    if (current != null && current.activeSession == session) return current;
    current?.dio.close(force: true);
    final client = ApiClient(
      config: AppConfig(
        apiBaseUrl: apiOrigin(plugin.url!),
        environment: AppEnvironment.prod,
      ),
      tokenStorage: store,
      session: session,
    );
    client.dio.options.followRedirects = false;
    client.dio.options.receiveTimeout = const Duration(seconds: 12);
    return _clients[key] = client;
  }

  Future<void> login(SourcePlugin plugin, String email, String password) async {
    final api = await client(plugin);
    final result = await AuthRepositoryImpl(
      dio: api.dio,
      tokenStorage: storage(plugin),
    ).login(email.trim(), password);
    if (result.isErr) throw result.errorOrNull!;
  }

  Future<void> clear(SourcePlugin plugin) async {
    if (plugin.url == null) return;
    _clients.remove(_key(plugin))?.dio.close(force: true);
    await storage(plugin).clear();
  }

  void dispose() {
    for (final client in _clients.values) {
      client.dio.close(force: true);
    }
    for (final store in _stores.values) {
      store.dispose();
    }
  }
}
