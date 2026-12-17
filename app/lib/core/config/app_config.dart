import 'package:flutter/foundation.dart' show kReleaseMode;

enum AppEnvironment { dev, prod }

/// Configuration figée à la compilation via `--dart-define`.
///
/// La bêta utilise uniquement le profil local. Les sources de lecture
/// personnelles créent chacune leur propre configuration.
class AppConfig {
  const AppConfig({
    required this.apiBaseUrl,
    required this.environment,
    this.demo = false,
  });

  factory AppConfig.fromEnvironment() {
    const envName = String.fromEnvironment(
      'APP_ENV',
      defaultValue: kReleaseMode ? 'prod' : 'dev',
    );
    // `--dart-define=DEMO=true` : jeu de données local, aucun appel réseau.
    // Sert à travailler l'interface sans lancer la pile serveur.
    const demo = bool.fromEnvironment('DEMO');
    return AppConfig(
      apiBaseUrl: 'https://sync.invalid',
      environment: envName == 'prod' ? AppEnvironment.prod : AppEnvironment.dev,
      demo: demo,
    );
  }

  final String apiBaseUrl;
  final AppEnvironment environment;

  /// Mode maquette : catalogue en mémoire, authentification factice, aucune
  /// connexion temps réel. Jamais activé dans une compilation de production.
  final bool demo;

  String get wsBaseUrl => apiBaseUrl
      .replaceFirst('http://', 'ws://')
      .replaceFirst('https://', 'wss://');

  bool get isProd => environment == AppEnvironment.prod;
}
