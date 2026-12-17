import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_config.dart';

/// Identité d'une connexion : deux connexions au même compte partagent le
/// fichier SQLite, mais jamais leurs requêtes en vol.
class AccountSession {
  AccountSession._({
    required this.userId,
    required this.deviceId,
    required this.databaseFile,
    required this._needsOnboarding,
    required this._accessToken,
    required this._refreshToken,
  });

  final String userId;
  final String deviceId;
  final String databaseFile;
  bool _needsOnboarding;
  bool get needsOnboarding => _needsOnboarding;
  final _cancelToken = CancelToken();
  final _requestTokens = <CancelToken>{};
  String _accessToken;
  String _refreshToken;

  bool get isClosed => _cancelToken.isCancelled;
  Future<void> get onClose => _cancelToken.whenCancel;

  void _close(String reason) {
    _cancelToken.cancel(reason);
    for (final token in _requestTokens) {
      token.cancel(reason);
    }
    _requestTokens.clear();
  }
}

/// Un seul enregistrement sécurisé par serveur : identité et jetons sont
/// remplacés ensemble. Les anciennes clés globales ne désignent aucun serveur.
class TokenStorage {
  TokenStorage(this._storage, {required String serverUrl})
    : _serverKey = sha256
          .convert(utf8.encode(serverUrl.replaceFirst(RegExp(r'/+$'), '')))
          .toString();

  final FlutterSecureStorage _storage;
  final String _serverKey;
  final _sessions = StreamController<AccountSession?>.broadcast(sync: true);
  AccountSession? _session;
  Future<void> _writes = Future.value();
  late final Future<void> _restored = _restore();
  bool _disposed = false;

  String get _key => 'anima.session.$_serverKey';

  late final Future<String> installation = _installation();
  Future<String> _installation() async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'installation.$_serverKey';
    final saved = prefs.getString(key);
    if (saved != null) return saved;
    final random = Random.secure();
    final id = base64UrlEncode(List.generate(24, (_) => random.nextInt(256)));
    if (!await prefs.setString(key, id)) {
      throw StateError('Installation non enregistrée');
    }
    return id;
  }

  Future<AccountSession?> get session async {
    await _restored;
    return _session;
  }

  Stream<AccountSession?> get sessionChanges => Stream.multi((listener) {
    var changed = false;
    final subscription = _sessions.stream.listen((session) {
      changed = true;
      listener.add(session);
    }, onDone: listener.close);
    listener.onCancel = subscription.cancel;
    unawaited(
      session.then((session) {
        if (!changed && !_disposed) listener.add(session);
      }),
    );
  });

  String databaseFor(String userId) {
    final scope = sha256.convert(utf8.encode('$_serverKey:$userId'));
    return 'anima-account-$scope.sqlite';
  }

  AccountSession _account({
    required String userId,
    required String deviceId,
    required String accessToken,
    required String refreshToken,
    bool needsOnboarding = false,
  }) {
    return AccountSession._(
      userId: userId,
      deviceId: deviceId,
      accessToken: accessToken,
      refreshToken: refreshToken,
      needsOnboarding: needsOnboarding,
      databaseFile: databaseFor(userId),
    );
  }

  Future<void> _restore() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || _disposed) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      _session = _account(
        userId: data['user_id'] as String,
        deviceId: data['device_id'] as String,
        accessToken: data['access_token'] as String,
        refreshToken: data['refresh_token'] as String,
        needsOnboarding: data['needs_onboarding'] == true,
      );
    } on Exception {
      // Un trousseau indisponible laisse l'écran de connexion accessible.
    } on TypeError {
      // Un enregistrement incomplet ne désigne aucun compte utilisable.
    }
  }

  Future<T> _write<T>(Future<T> Function() operation) {
    final result = _writes.then((_) async {
      await _restored;
      return operation();
    });
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _persist(AccountSession session, String access, String refresh) {
    return _storage.write(
      key: _key,
      value: jsonEncode({
        'user_id': session.userId,
        'device_id': session.deviceId,
        'access_token': access,
        'refresh_token': refresh,
        'needs_onboarding': session.needsOnboarding,
      }),
    );
  }

  Future<bool> save({
    required String userId,
    required String accessToken,
    required String refreshToken,
    required String deviceId,
    bool needsOnboarding = false,
    bool Function()? isCurrentAttempt,
  }) => _write(() async {
    if (_disposed || isCurrentAttempt?.call() == false) return false;
    final previous = _session;
    final next = _account(
      userId: userId,
      deviceId: deviceId,
      accessToken: accessToken,
      refreshToken: refreshToken,
      needsOnboarding: needsOnboarding,
    );
    await _persist(next, accessToken, refreshToken);
    if (isCurrentAttempt?.call() == false) {
      // Une autre tentative a commencé pendant l'écriture du trousseau.
      if (previous == null) {
        await _storage.delete(key: _key);
      } else {
        await _persist(previous, previous._accessToken, previous._refreshToken);
      }
      return false;
    }
    if (_disposed) return false;
    _replace(next);
    return true;
  });

  Future<void> finishOnboarding(AccountSession expected) => _write(() async {
    if (!identical(_session, expected) || expected.isClosed) {
      throw StateError('Session fermée');
    }
    expected._needsOnboarding = false;
    try {
      await _persist(expected, expected._accessToken, expected._refreshToken);
    } catch (_) {
      expected._needsOnboarding = true;
      rethrow;
    }
  });

  Future<bool> rotate({
    required AccountSession expected,
    required String accessToken,
    required String refreshToken,
  }) => _write(() async {
    if (!identical(_session, expected) || expected.isClosed) return false;
    await _persist(expected, accessToken, refreshToken);
    expected._accessToken = accessToken;
    expected._refreshToken = refreshToken;
    return !expected.isClosed;
  });

  Future<String?> clear({AccountSession? expected}) => _write(() async {
    final previous = _session;
    if (_disposed ||
        previous == null ||
        (expected != null && !identical(previous, expected))) {
      return null;
    }
    previous._close('Session fermée');
    await _storage.delete(key: _key);
    if (!_disposed) _replace(null);
    return previous._refreshToken;
  });

  void _replace(AccountSession? next) {
    _session?._close('Session fermée');
    _session = next;
    _sessions.add(next);
  }

  Future<void> dispose() {
    _disposed = true;
    _session?._close('Application fermée');
    _session = null;
    return _sessions.close();
  }
}

/// dio + intercepteur de rafraîchissement JWT : 401 -> refresh -> rejoue la
/// requête une seule fois. Les appels `/api/auth/*` échappent à
/// l'intercepteur pour éviter une boucle.
class ApiClient {
  ApiClient({
    required AppConfig config,
    required this._tokenStorage,
    this._session,
  }) : dio = Dio(
         BaseOptions(
           baseUrl: config.apiBaseUrl,
           connectTimeout: const Duration(seconds: 10),
           // Quarante-cinq secondes, et non vingt.
           //
           // Le serveur enrichit son catalogue par vagues : pendant une
           // cartographie nocturne, une réponse à froid peut demander une
           // vingtaine de secondes. Le délai précédent tombait pile dans
           // cette fenêtre — et l'écran de connexion affichait un échec pour
           // une requête qui allait aboutir.
           //
           // C'est un plafond, pas une attente : une requête qui répond en
           // deux cents millisecondes n'en coûte pas plus pour autant.
           receiveTimeout: const Duration(seconds: 45),
         ),
       ) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path == '/api/auth/login' ||
              options.path == '/api/auth/register') {
            try {
              options.headers['X-Device-Install-Id'] =
                  await _tokenStorage.installation;
              options.headers['X-Device-Platform'] = Platform.operatingSystem;
            } catch (e) {
              handler.reject(DioException(requestOptions: options, error: e));
              return;
            }
          }
          final session = _session;
          if (session != null) {
            if (session.isClosed) {
              handler.reject(_closedRequest(options));
              return;
            }
            options.cancelToken ??= session._cancelToken;
            if (options.path != '/api/auth/refresh') {
              // Les anciens serveurs répondent 200 avec une fiche publique
              // si le jeton a expiré. Ne jamais la mettre en cache personnel.
              if (options.method == 'GET' &&
                  (options.path == '/api/home' ||
                      options.path == '/api/search' ||
                      options.path == '/api/anime' ||
                      options.queryParameters['compact'] == true) &&
                  await validAccessToken() == null) {
                handler.reject(_closedRequest(options));
                return;
              }
              options.headers['Authorization'] =
                  'Bearer ${session._accessToken}';
            }
          }
          handler.next(options);
        },
        onResponse: (response, handler) {
          if (_session?.isClosed ?? false) {
            handler.reject(_closedRequest(response.requestOptions));
          } else {
            handler.next(response);
          }
        },
        onError: (error, handler) async {
          final response = error.response;
          final options = error.requestOptions;
          if (response?.statusCode == 401 &&
              options.path != '/api/auth/refresh' &&
              options.extra[_retried] != true &&
              _session != null &&
              !_session!.isClosed) {
            try {
              final retried = await _retryWithRefresh(options);
              if (retried != null) {
                handler.resolve(retried);
                return;
              }
            } on DioException catch (retryError) {
              handler.next(retryError);
              return;
            }
          }
          handler.next(error);
        },
      ),
    );
  }

  final Dio dio;
  AccountSession? get activeSession => _session;
  final TokenStorage _tokenStorage;
  final AccountSession? _session;
  Completer<bool>? _refreshInFlight;

  static const _retried = 'anima.retried';

  Future<Response<T>> get<T>(
    String path, {
    Future<void>? untilCancelled,
  }) async {
    if (untilCancelled == null) return dio.get<T>(path);

    final token = CancelToken();
    _session?._requestTokens.add(token);
    unawaited(untilCancelled.then((_) => token.cancel('Demande annulée')));
    try {
      return await dio.get<T>(path, cancelToken: token);
    } finally {
      _session?._requestTokens.remove(token);
    }
  }

  DioException _closedRequest(RequestOptions options) => DioException(
    requestOptions: options,
    type: DioExceptionType.cancel,
    error: 'Session fermée',
  );

  /// Un jeton d'accès **encore valide**, quitte à le renouveler d'abord.
  ///
  /// L'intercepteur ne rafraîchit que sur un 401, donc uniquement en
  /// réaction à une requête HTTP. Le WebSocket, lui, porte son jeton dans
  /// l'URL de connexion : il n'a aucun 401 à intercepter, et se reconnectait
  /// indéfiniment avec un jeton périmé. D'où ce point d'entrée, qui vérifie
  /// l'expiration avant de rendre le jeton.
  Future<String?> validAccessToken() async {
    final session = _session;
    if (session == null || session.isClosed) return null;
    if (!_isExpired(session._accessToken)) return session._accessToken;
    if (!await _refresh(session) || session.isClosed) return null;
    return session._accessToken;
  }

  /// Lit `exp` du JWT sans vérifier la signature — c'est le serveur qui
  /// valide ; ici on cherche seulement à éviter un aller-retour inutile.
  ///
  /// Une minute de marge : un jeton qui expire pendant l'établissement de la
  /// connexion serait refusé à l'arrivée.
  static bool _isExpired(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return true;
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final exp = (payload as Map<String, dynamic>)['exp'];
      if (exp is! int) return true;
      final expiry = DateTime.fromMillisecondsSinceEpoch(
        exp * 1000,
        isUtc: true,
      );
      return expiry.isBefore(
        DateTime.now().toUtc().add(const Duration(minutes: 1)),
      );
    } catch (_) {
      // Jeton illisible : le traiter comme périmé force un renouvellement,
      // ce qui est toujours préférable à une connexion vouée à l'échec.
      return true;
    }
  }

  Future<Response<dynamic>?> _retryWithRefresh(RequestOptions options) async {
    final session = _session!;
    // Un autre appel a pu renouveler le jeton entre l'envoi et le 401.
    if (options.headers['Authorization'] == 'Bearer ${session._accessToken}' &&
        !await _refresh(session)) {
      return null;
    }
    if (session.isClosed || options.cancelToken?.isCancelled == true) {
      return null;
    }
    return dio.fetch<dynamic>(
      options.copyWith(extra: {...options.extra, _retried: true}),
    );
  }

  /// Une seule requête de rafraîchissement en vol même si plusieurs appels
  /// échouent simultanément avec 401.
  ///
  /// Deux règles, apprises à la dure :
  ///
  /// **On enregistre les deux jetons.** Le serveur pratique la rotation :
  /// chaque échange consomme le jeton présenté et en rend un neuf. Garder
  /// l'ancien, c'est le représenter au tour suivant — un rejeu, du point de
  /// vue du serveur, qui révoque alors toute la lignée. Voir
  /// [TokenStorage.rotate].
  ///
  /// **Seul un refus explicite ferme la session.** Un délai dépassé ou un
  /// serveur momentanément muet ne prouve rien sur la validité des jetons ;
  /// les effacer déconnecterait pour une coupure de réseau de trois
  /// secondes, en perdant au passage ce qui n'a pas encore été synchronisé.
  Future<bool> _refresh(AccountSession session) async {
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight.future;

    final completer = Completer<bool>();
    _refreshInFlight = completer;
    try {
      final response = await dio.post<Map<String, dynamic>>(
        '/api/auth/refresh',
        data: {'refresh_token': session._refreshToken},
        cancelToken: session._cancelToken,
      );
      final data = response.data;
      if (data == null) {
        completer.complete(false);
        return false;
      }
      final tokens = data['tokens'] as Map<String, dynamic>? ?? data;
      final accessToken = tokens['access_token'] as String?;
      final rotated = tokens['refresh_token'] as String?;
      if (accessToken == null || rotated == null) {
        completer.complete(false);
        return false;
      }
      final rotatedInSession = await _tokenStorage.rotate(
        expected: session,
        accessToken: accessToken,
        refreshToken: rotated,
      );
      completer.complete(rotatedInSession);
      return rotatedInSession;
    } on DioException catch (e) {
      // 401 : jeton rejoué, expiré ou lignée révoquée — la session est
      // bel et bien finie, il faut se reconnecter. Tout le reste (réseau,
      // 5xx, délai) est passager : on garde les jetons et on retentera.
      final code = e.response?.statusCode;
      completer.complete(false);
      if (code == 401 || code == 403) {
        try {
          await _tokenStorage.clear(expected: session);
        } on Exception {
          // La session en mémoire est déjà fermée.
        }
      }
      return false;
    } catch (_) {
      completer.complete(false);
      return false;
    } finally {
      _refreshInFlight = null;
    }
  }
}
