/// La session ne doit pas se détruire d'elle-même.
///
/// Ce qui se passait
/// -----------------
/// Le serveur pratique la rotation : chaque échange consomme le jeton de
/// renouvellement présenté et en émet un neuf. Le client n'enregistrait que
/// le jeton d'accès et gardait l'ancien jeton de renouvellement — donc le
/// représentait au tour suivant.
///
/// Le serveur ne peut pas distinguer un client négligent d'un jeton volé :
/// il traite le rejeu comme un vol et révoque **toute la lignée**. La base
/// de production en portait la trace, encore et encore, à quinze minutes
/// d'intervalle — la durée de vie d'un jeton d'accès :
///
///     15:00:24 | consommé | révoqué | reuse_detected
///     15:15:31 |          | révoqué | reuse_detected
///
/// Deux renouvellements après chaque connexion, soit une demi-heure, la
/// session était morte. Et personne ne l'apprenait : les identifiants
/// effacés, l'application continuait d'afficher ses écrans, chaque requête
/// partant sans autorisation. Les épisodes ne se lançaient plus, les
/// modifications s'entassaient, et rien à l'écran n'en disait la raison.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anima/core/config/app_config.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/repositories/auth_repository_impl.dart';
import 'package:anima/data/repositories/first_run_store.dart';
import 'package:anima/data/repositories/local_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un trousseau en mémoire.
class _Trousseau implements FlutterSecureStorage {
  final valeurs = <String, String>{};
  bool suppressionEnPanne = false;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => valeurs[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      valeurs.remove(key);
    } else {
      valeurs[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (suppressionEnPanne) throw Exception('Trousseau indisponible');
    valeurs.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Ce que le serveur répondra à `/api/auth/refresh`.
typedef _Reponse = ({int code, Map<String, dynamic>? corps, bool reseauKo});

class _Serveur implements HttpClientAdapter {
  _Serveur(this.reponse);

  _Reponse reponse;
  int appels = 0;
  final requetes = <RequestOptions>[];
  final premierAppel = Completer<void>();
  Completer<void>? attente;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    appels++;
    requetes.add(options);
    if (!premierAppel.isCompleted) premierAppel.complete();
    await attente?.future;
    if (reponse.reseauKo) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'réseau coupé',
      );
    }
    return ResponseBody.fromString(
      jsonEncode(reponse.corps ?? const <String, dynamic>{}),
      reponse.code,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Un jeton d'accès déjà expiré : c'est ce qui déclenche le renouvellement.
String _jetonPerime() {
  String segment(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final exp =
      DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch ~/
      1000;
  return '${segment({'alg': 'HS256'})}.${segment({'exp': exp})}.signature';
}

void main() {
  late _Trousseau trousseau;
  late TokenStorage stockage;
  const config = AppConfig(
    apiBaseUrl: 'https://exemple.test',
    environment: AppEnvironment.dev,
  );

  setUp(() async {
    trousseau = _Trousseau();
    stockage = TokenStorage(trousseau, serverUrl: config.apiBaseUrl);
    addTearDown(stockage.dispose);
    await stockage.save(
      userId: 'compte-a',
      accessToken: _jetonPerime(),
      refreshToken: 'renouvellement-1',
      deviceId: 'appareil',
    );
  });

  test('inscription : transférer les goûts sans refaire le parcours, restaurer sur un nouveau profil, préserver les modifications locales', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final cards = starterCards.values.take(3).toList();
    await FirstRunStore.save('guest', 'vf', cards);
    // Modifier ses goûts plus tard n'est pas une déclaration de visionnage.
    final later = [for (final id in starterCards.keys.skip(3).take(3)) '+$id'];
    await prefs.setStringList('local.taste.guest', later);
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    Map<String, dynamic>? synced;
    bool legacy = false;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final signingUp = request.path.endsWith('/register');
          if (request.path.startsWith('/api/auth/')) {
            final email = (request.data as Map)['email'];
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'needs_onboarding': signingUp,
                  'user': {
                    'id': email,
                    'email': email,
                    'role': 'user',
                    'is_email_verified': true,
                  },
                  'tokens': {
                    'access_token': 'access',
                    'refresh_token': 'refresh',
                    'device_id': 'd',
                    'expires_in': 900,
                  },
                },
              ),
            );
          } else {
            expect(request.headers['Authorization'], 'Bearer access');
            if (request.method == 'POST') {
              if (legacy &&
                  (request.data as Map).containsKey('initial_likes')) {
                handler.reject(
                  DioException(
                    requestOptions: request,
                    response: Response(
                      requestOptions: request,
                      statusCode: 422,
                      data: {
                        'detail': [
                          {
                            'type': 'extra_forbidden',
                            'loc': ['body', 'initial_likes'],
                          },
                        ],
                      },
                    ),
                  ),
                );
                return;
              }
              synced = request.data as Map<String, dynamic>;
            }
            handler.resolve(
              Response(
                requestOptions: request,
                data: {...?synced, 'onboarding_completed': true},
              ),
            );
          }
        },
      ),
    );
    final auth = AuthRepositoryImpl(
      dio: dio,
      tokenStorage: stockage,
      guestProfile: 'guest',
    );
    const email = 'new@example.org';
    final profile = stockage.databaseFor(email);
    expect(
      (await auth.register(
        email,
        'password',
        null,
        useGuestChoices: true,
      )).valueOrNull!.$3,
      isFalse,
    );
    expect(synced?['preferred_langs'], ['vf', 'vostfr']);
    expect(synced?['initial_likes'], cards.map((c) => c.id).toList());
    expect(
      prefs.getStringList('local.taste.$profile'),
      [for (final card in cards) '+${card.id}'],
    );
    expect(prefs.getStringList('local.taste.guest'), later);
    final other = 'other@example.org';
    expect(
      (await auth.register(other, 'password', null)).valueOrNull!.$3,
      isTrue,
    );
    expect(
      prefs.containsKey('local.taste.${stockage.databaseFor(other)}'),
      isFalse,
    );
    final existing = 'existing@example.org';
    await prefs.setStringList('local.taste.${stockage.databaseFor(existing)}', [
      '-anilist:1',
    ]);
    expect(
      (await auth.register(existing, 'password', null)).valueOrNull!.$3,
      isFalse,
    );
    expect(
      prefs.getStringList('local.taste.${stockage.databaseFor(existing)}'),
      ['-anilist:1'],
    );
    final current = synced;
    legacy = true;
    expect(
      (await auth.register(
        'old@example.org',
        'password',
        null,
        useGuestChoices: true,
      )).valueOrNull!.$3,
      isFalse,
    );
    expect(synced, {
      'preferred_langs': ['vf', 'vostfr'],
    });
    synced = current;
    await prefs.clear();
    await auth.login(email, 'password');
    expect(
      (await LocalSettingsRepository(
        profile,
      ).getPreferences()).valueOrNull!.preferredLangs,
      ['vf'],
    );
    expect(prefs.getStringList('local.taste.$profile'), hasLength(3));
    expect(FirstRunStore.initialIds(prefs, profile), cards.map((c) => c.id));
    await prefs.setStringList('local.taste.$profile', []);
    await auth.login(email, 'password');
    expect(prefs.getStringList('local.taste.$profile'), isEmpty);
  });

  test('le parcours du compte reprend après interruption puis reste terminé après rotation du jeton', () async {
    await stockage.save(
      userId: 'initial',
      deviceId: 'phone',
      accessToken: 'access',
      refreshToken: 'refresh',
      needsOnboarding: true,
    );
    Future<bool> restart() async {
      final restored = TokenStorage(trousseau, serverUrl: config.apiBaseUrl);
      addTearDown(restored.dispose);
      return (await restored.session)!.needsOnboarding;
    }

    expect(await restart(), isTrue);
    final session = (await stockage.session)!;
    await stockage.finishOnboarding(session);
    await stockage.rotate(
      expected: session,
      accessToken: 'new',
      refreshToken: 'next',
    );
    expect(await restart(), isFalse);
  });

  Future<ApiClient> client(_Serveur serveur) async {
    final client = ApiClient(
      config: config,
      tokenStorage: stockage,
      session: await stockage.session,
    );
    client.dio.httpClientAdapter = serveur;
    addTearDown(() => client.dio.close(force: true));
    return client;
  }

  String? refreshEnregistre() => trousseau.valeurs.isEmpty
      ? null
      : (jsonDecode(trousseau.valeurs.values.single) as Map)['refresh_token']
            as String?;

  test('le serveur reconnaît la même installation après redémarrage, sans identifiant commun entre serveurs', () async {
    SharedPreferences.setMockInitialValues({});
    Future<String> install(AppConfig config, String route) async {
      final storage = TokenStorage(trousseau, serverUrl: config.apiBaseUrl);
      addTearDown(storage.dispose);
      final api = ApiClient(config: config, tokenStorage: storage);
      addTearDown(() => api.dio.close(force: true));
      api.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) => handler.resolve(
            Response(requestOptions: request, statusCode: 200),
          ),
        ),
      );
      final response = await api.dio.post<void>(route);
      final headers = response.requestOptions.headers;
      expect(headers['X-Device-Platform'], isNotEmpty);
      expect(headers['X-Device-Install-Id'], isNotEmpty);
      return headers['X-Device-Install-Id'] as String;
    }

    final first = await install(config, '/api/auth/register');
    expect(await install(config, '/api/auth/login'), first);
    expect(
      await install(
        const AppConfig(
          apiBaseUrl: 'https://second.test',
          environment: AppEnvironment.dev,
        ),
        '/api/auth/login',
      ),
      isNot(first),
    );
  });

  test('une fiche ne peut pas remplacer le cache personnel avec un jeton expiré même sur un ancien serveur', () async {
    final serveur = _Serveur((
      code: 200,
      corps: {'access_token': 'frais', 'refresh_token': 'suite'},
      reseauKo: false,
    ));
    final api = await client(serveur);
    await api.dio.get<dynamic>(
      '/api/anime/a',
      queryParameters: {'compact': true},
    );
    expect(serveur.requetes.map((r) => r.path), [
      '/api/auth/refresh',
      '/api/anime/a',
    ]);
    expect(serveur.requetes.last.headers['Authorization'], 'Bearer frais');
  });

  for (final closeSession in [false, true]) {
    test('une requête avec annulation locale s’arrête à la fermeture '
        '${closeSession ? 'de la session' : 'du lecteur'}', () async {
      final response = Completer<void>();
      final serveur = _Serveur((code: 200, corps: {}, reseauKo: false))
        ..attente = response;
      addTearDown(response.complete);
      final api = await client(serveur);
      final cancelled = Completer<void>();
      final request = api.get<dynamic>(
        '/api/episodes/id/sources',
        untilCancelled: cancelled.future,
      );
      final assertion = expectLater(
        request.timeout(const Duration(seconds: 2)),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      await serveur.premierAppel.future;
      if (closeSession) {
        await stockage.clear();
      } else {
        cancelled.complete();
        expect((await stockage.session)?.isClosed, isFalse);
      }
      await assertion;
    });
  }

  test(
    'une déconnexion n’est confirmée qu’après effacement du trousseau',
    () async {
      final old = (await stockage.session)!;
      final dio = Dio();
      final serveur = _Serveur((code: 204, corps: null, reseauKo: false));
      dio.httpClientAdapter = serveur;
      addTearDown(() => dio.close(force: true));
      final auth = AuthRepositoryImpl(dio: dio, tokenStorage: stockage);
      trousseau.suppressionEnPanne = true;

      expect((await auth.logout()).isErr, isTrue);
      expect(await stockage.session, same(old));
      expect(old.isClosed, isTrue);
      expect(serveur.appels, 0);

      trousseau.suppressionEnPanne = false;
      expect((await auth.logout()).isOk, isTrue);
      expect(await stockage.session, isNull);
      expect(trousseau.valeurs, isEmpty);
      expect(serveur.appels, 1);
      final restarted = TokenStorage(trousseau, serverUrl: config.apiBaseUrl);
      addTearDown(restarted.dispose);
      expect(await restarted.session, isNull);
    },
  );

  test(
    'une réponse de connexion tardive ne remplace pas la dernière session',
    () async {
      final oldStarted = Completer<void>();
      SharedPreferences.setMockInitialValues({});
      final finishOld = Completer<void>();
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            final email =
                (request.data as Map<String, dynamic>)['email'] as String;
            if (email == 'ancien@example.test') {
              oldStarted.complete();
              await finishOld.future;
            }
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'needs_onboarding': true,
                  'user': {
                    'id': email,
                    'email': email,
                    'role': 'user',
                    'is_email_verified': true,
                  },
                  'tokens': {
                    'access_token': 'access',
                    'refresh_token': 'refresh',
                    'device_id': 'device',
                    'expires_in': 900,
                  },
                },
              ),
            );
          },
        ),
      );
      final auth = AuthRepositoryImpl(dio: dio, tokenStorage: stockage);
      final old = auth.login('ancien@example.test', 'password');
      await oldStarted.future;
      expect(
        (await auth.login('nouveau@example.test', 'password')).isOk,
        isTrue,
      );
      finishOld.complete();

      expect((await old).isErr, isTrue);
      expect((await stockage.session)?.userId, 'nouveau@example.test');
      final session = (await stockage.session)!;
      expect(session.needsOnboarding, isTrue);
      await LocalSettingsRepository(session.databaseFile).completeOnboarding(
        preferredLangs: ['vf'],
        preferredResolutions: ['1080p'],
        dataSaver: false,
      );
      expect(
        (await auth.login('nouveau@example.test', 'password')).valueOrNull!.$3,
        isFalse,
      );
      expect((await stockage.session)!.needsOnboarding, isFalse);
      expect(
        (await auth.login('autre@example.test', 'password')).valueOrNull!.$3,
        isTrue,
      );
    },
  );

  test(
    'le jeton de renouvellement émis par le serveur remplace l\'ancien',
    () async {
      final serveur = _Serveur((
        code: 200,
        corps: {
          'access_token': 'acces-2',
          'refresh_token': 'renouvellement-2',
          'token_type': 'Bearer',
          'expires_in': 900,
          'device_id': 'appareil',
        },
        reseauKo: false,
      ));

      final jeton = await (await client(serveur)).validAccessToken();

      expect(jeton, 'acces-2');
      // Le point de tout l'incident : sans cette ligne, le tour suivant
      // représentait « renouvellement-1 », déjà consommé.
      expect(refreshEnregistre(), 'renouvellement-2');
    },
  );

  test('une coupure réseau ne déconnecte pas', () async {
    // Trois secondes sans réseau ne prouvent rien sur la validité des
    // jetons. Les effacer ferait perdre au passage tout ce qui n'a pas
    // encore été synchronisé.
    final serveur = _Serveur((code: 0, corps: null, reseauKo: true));
    final fermetures = <AccountSession?>[];
    final subscription = stockage.sessionChanges.listen(fermetures.add);
    addTearDown(subscription.cancel);

    final jeton = await (await client(serveur)).validAccessToken();

    expect(jeton, isNull, reason: 'la tentative échoue, et c\'est tout');
    expect(refreshEnregistre(), 'renouvellement-1');
    await Future<void>.delayed(Duration.zero);
    expect(fermetures, [isA<AccountSession>()]);
  });

  test('un refus explicite ferme la session, et le dit', () async {
    // Lignée révoquée, jeton expiré : là, il faut vraiment se reconnecter.
    // Encore faut-il que l'application l'apprenne — c'est ce silence qui
    // laissait tourner une application sans session.
    final serveur = _Serveur((
      code: 401,
      corps: {'detail': 'Cette session a été invalidée.'},
      reseauKo: false,
    ));
    final annonces = <AccountSession?>[];
    final subscription = stockage.sessionChanges.listen(annonces.add);
    addTearDown(subscription.cancel);

    final jeton = await (await client(serveur)).validAccessToken();

    expect(jeton, isNull);
    expect(trousseau.valeurs, isEmpty);
    await Future<void>.delayed(Duration.zero);
    expect(annonces, [isA<AccountSession>(), null]);
  });

  test('une réponse sans jeton de renouvellement est refusée', () async {
    // Mieux vaut échouer que garder un couple dépareillé : un jeton d'accès
    // neuf avec un jeton de renouvellement déjà consommé ramènerait
    // exactement au rejeu qu'on cherche à éviter.
    final serveur = _Serveur((
      code: 200,
      corps: {'access_token': 'acces-2', 'expires_in': 900},
      reseauKo: false,
    ));

    expect(await (await client(serveur)).validAccessToken(), isNull);
    expect(refreshEnregistre(), 'renouvellement-1');
  });

  test(
    'un renouvellement en vol ne peut pas écraser la session suivante',
    () async {
      final attente = Completer<void>();
      final serveur = _Serveur((
        code: 200,
        corps: {
          'access_token': 'ancien-acces',
          'refresh_token': 'ancien-refresh',
        },
        reseauKo: false,
      ))..attente = attente;
      final ancienClient = await client(serveur);
      final pending = ancienClient.validAccessToken();
      await serveur.premierAppel.future;

      await stockage.clear();
      await stockage.save(
        userId: 'compte-b',
        accessToken: 'nouvel-acces',
        refreshToken: 'nouveau-refresh',
        deviceId: 'nouvel-appareil',
      );
      attente.complete();

      expect(await pending, isNull);
      expect((await stockage.session)?.userId, 'compte-b');
      expect(refreshEnregistre(), 'nouveau-refresh');
      await expectLater(
        ancienClient.dio.get('/api/sync/delta'),
        throwsA(isA<DioException>()),
      );
      expect(serveur.appels, 1);
    },
  );

  test(
    'une reconnexion retrouve le même fichier pour le même serveur et compte',
    () async {
      final directory = await Directory.systemTemp.createTemp('anima-test-');
      addTearDown(() => directory.delete(recursive: true));
      AppDatabase open(String file) => AppDatabase.forTesting(
        NativeDatabase(File('${directory.path}/$file')),
      );

      final first = (await stockage.session)!;
      final legacy = open('anima.sqlite');
      await legacy.syncOutboxDao.writeCursor(999);
      await legacy.close();
      final dbA = open(first.databaseFile);
      await dbA.syncOutboxDao.writeCursor(42);
      await dbA.syncOutboxDao.enqueue(
        SyncOutboxCompanion.insert(
          entityType: OutboxEntityType.episodeProgress,
          entityKey: 'episode-a',
          payloadJson: '{}',
          clientRequestId: 'requete-a',
        ),
      );
      await dbA.close();
      final restarted = TokenStorage(
        trousseau,
        serverUrl: '${config.apiBaseUrl}/',
      );
      final otherServer = TokenStorage(
        trousseau,
        serverUrl: 'https://autre.test',
      );
      addTearDown(restarted.dispose);
      addTearDown(otherServer.dispose);
      expect((await restarted.session)?.databaseFile, first.databaseFile);
      expect(await otherServer.session, isNull);

      Future<void> connect(TokenStorage storage, String userId) => storage.save(
        userId: userId,
        deviceId: 'appareil-2',
        accessToken: 'access',
        refreshToken: 'refresh',
      );
      await connect(otherServer, first.userId);
      expect(
        (await otherServer.session)?.databaseFile,
        isNot(first.databaseFile),
      );
      await connect(stockage, 'compte-b');
      expect(first.isClosed, isTrue);
      final dbB = open((await stockage.session)!.databaseFile);
      try {
        expect(await dbB.syncOutboxDao.readCursor(), isNull);
        expect(await dbB.syncOutboxDao.pendingBatch(), isEmpty);
      } finally {
        await dbB.close();
      }
      await connect(stockage, first.userId);
      final restored = open((await stockage.session)!.databaseFile);
      try {
        expect(await restored.syncOutboxDao.readCursor(), 42);
        expect(
          (await restored.syncOutboxDao.pendingBatch()).single.entityKey,
          'episode-a',
        );
      } finally {
        await restored.close();
      }
      final preserved = open('anima.sqlite');
      try {
        expect(await preserved.syncOutboxDao.readCursor(), 999);
      } finally {
        await preserved.close();
      }
    },
  );
}
