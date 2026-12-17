import 'package:flutter/foundation.dart' show kReleaseMode;

enum AppEnvironment { dev, prod }

/// Configuration figée à la compilation via `--dart-define`.
///
/// Le build autonome n'a pas de serveur de compte par défaut.
/// Pour tester la synchronisation avec une pile locale, utiliser
/// `--dart-define=API_BASE_URL=http://localhost:8000`.
class AppConfig {
  const AppConfig({
    required this.apiBaseUrl,
    required this.environment,
    this.demo = false,
  });

  factory AppConfig.fromEnvironment() {
    const apiBaseUrl = String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: 'https://sync.invalid',
    );
    const envName = String.fromEnvironment(
      'APP_ENV',
      defaultValue: kReleaseMode ? 'prod' : 'dev',
    );
    // `--dart-define=DEMO=true` : jeu de données local, aucun appel réseau.
    // Sert à travailler l'interface sans lancer la pile serveur.
    const demo = bool.fromEnvironment('DEMO');
    return AppConfig(
      apiBaseUrl: apiBaseUrl,
      environment: envName == 'prod' ? AppEnvironment.prod : AppEnvironment.dev,
      demo: demo,
    );
  }

  final String apiBaseUrl;
  final AppEnvironment environment;

  bool get hasAccountServer {
    final uri = Uri.tryParse(apiBaseUrl);
    return uri != null &&
        uri.host.isNotEmpty &&
        !uri.host.endsWith('.invalid') &&
        (uri.scheme == 'https' || uri.scheme == 'http');
  }

  AppConfig withServer(String url) =>
      AppConfig(apiBaseUrl: url, environment: environment, demo: demo);

  /// Mode maquette : catalogue en mémoire, authentification factice, aucune
  /// connexion temps réel. Jamais activé dans une compilation de production.
  final bool demo;

  String get wsBaseUrl => apiBaseUrl
      .replaceFirst('http://', 'ws://')
      .replaceFirst('https://', 'wss://');

  bool get isProd => environment == AppEnvironment.prod;
}
