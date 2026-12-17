import 'dart:async';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/result.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/auth_repository.dart';
import '../remote/api_client.dart';
import '../remote/dto/auth_dto.dart';
import '../remote/failures.dart';
import 'local_settings.dart';
import 'first_run_store.dart';

class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl({
    required this._dio,
    required this._tokenStorage,
    this.guestProfile,
  });

  // Absent pour les connexions aux sources personnelles de lecture.
  final String? guestProfile;

  final Dio _dio;
  final TokenStorage _tokenStorage;
  int _authAttempt = 0;

  @override
  Future<bool> get isAuthenticated async =>
      (await _tokenStorage.session) != null;

  @override
  Stream<bool> get authStateChanges =>
      _tokenStorage.sessionChanges.map((session) => session != null);

  @override
  Future<Result<(User, AuthTokens, bool), AppFailure>> login(
    String email,
    String password,
  ) async {
    final attempt = ++_authAttempt;
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/auth/login',
        data: LoginRequestDto(email: email, password: password).toJson(),
      );
      return await _handleAuthResponse(
        response.data,
        attempt,
        registering: false,
      );
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<(User, AuthTokens, bool), AppFailure>> register(
    String email,
    String password,
    String? displayName, {
    bool useGuestChoices = false,
  }) async {
    final attempt = ++_authAttempt;
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/auth/register',
        data: {
          'email': email,
          'password': password,
          if (displayName != null) 'display_name': displayName,
        },
      );
      return await _handleAuthResponse(
        response.data,
        attempt,
        registering: true,
        useGuestChoices: useGuestChoices,
      );
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  Future<Result<(User, AuthTokens, bool), AppFailure>> _handleAuthResponse(
    Map<String, dynamic>? json,
    int attempt, {
    required bool registering,
    bool useGuestChoices = false,
  }) async {
    final AuthResponseDto dto;
    try {
      dto = AuthResponseDto.fromJson(json ?? const {});
    } on TypeError {
      return const Result.err(
        AppFailure(
          code: 'incompatible_server',
          message: 'Ce serveur ne reconnaît pas les comptes Nyanim. Vérifiez son adresse.',
        ),
      );
    }
    final profile = _tokenStorage.databaseFor(dto.user.id);
    var needsOnboarding = dto.needsOnboarding;
    if (attempt == _authAttempt && (guestProfile != null || needsOnboarding)) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final existing =
            prefs.containsKey('local.taste.$profile') ||
            prefs.containsKey('playback.$profile');
        if (existing) {
          needsOnboarding = false;
        } else if (guestProfile != null && (!registering || useGuestChoices)) {
          await _initializePreferences(
            prefs,
            dto,
            profile,
            registering,
            attempt,
          );
          if (prefs.containsKey('local.taste.$profile')) {
            needsOnboarding = false;
          }
        }
      } catch (_) {
        // Une coupure pendant la configuration ne doit pas perdre la session.
      }
    }
    try {
      final saved = await _tokenStorage.save(
        userId: dto.user.id,
        accessToken: dto.tokens.accessToken,
        refreshToken: dto.tokens.refreshToken,
        deviceId: dto.tokens.deviceId,
        needsOnboarding: needsOnboarding,
        isCurrentAttempt: () => attempt == _authAttempt,
      );
      if (!saved) {
        return Result.err(
          AppFailure.unknown('Tentative de connexion remplacée.'),
        );
      }
    } on Exception {
      return Result.err(
        AppFailure.unknown('Impossible d’enregistrer la session. Réessayez.'),
      );
    }
    final user = User(
      id: dto.user.id,
      email: dto.user.email,
      displayName: dto.user.displayName,
      avatarUrl: dto.user.avatarUrl,
      role: dto.user.role,
      isEmailVerified: dto.user.isEmailVerified,
    );
    final tokens = AuthTokens(
      accessToken: dto.tokens.accessToken,
      refreshToken: dto.tokens.refreshToken,
      expiresIn: dto.tokens.expiresIn,
      deviceId: dto.tokens.deviceId,
      tokenType: dto.tokens.tokenType,
    );
    return Result.ok((user, tokens, needsOnboarding));
  }

  Future<void> _initializePreferences(
    SharedPreferences prefs,
    AuthResponseDto dto,
    String profile,
    bool registering,
    int attempt,
  ) async {
    final options = Options(
      headers: {'Authorization': 'Bearer ${dto.tokens.accessToken}'},
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: false,
    );
    if (registering) {
      final guest = guestProfile!;
      final source = (await LocalSettingsRepository(
        guest,
      ).getPreferences()).valueOrNull;
      final ids = (prefs.getStringList('local.taste.$guest') ?? [])
          .where((id) => id.startsWith('+'))
          .map((id) => id.substring(1))
          .toList();
      if (source?.onboardingCompleted != true ||
          ids.length < 3 ||
          ids.length > 5 ||
          attempt != _authAttempt) {
        return;
      }
      final cards = FirstRunStore.cards(prefs, guest);
      if (!ids.every(cards.containsKey)) return;
      final language = source!.preferredLangs.first;
      await FirstRunStore.submit(_dio, language, ids, options: options);
      if (attempt == _authAttempt) {
        await FirstRunStore.save(profile, language, [
          for (final id in ids) cards[id]!,
        ]);
      }
    } else if (!dto.needsOnboarding) {
      final data = (await _dio.get<Map<String, dynamic>>(
        '/api/onboarding/status',
        options: options,
      )).data;
      if (data == null ||
          data['onboarding_completed'] != true ||
          attempt != _authAttempt) {
        return;
      }
      final ids =
          (data['initial_likes'] as List?)?.whereType<String>().toSet() ?? {};
      final language = Preferences.preferredVersion(
        (data['preferred_langs'] as List).whereType<String>(),
      );
      if (ids.length >= 3 && ids.length <= 5) {
        await prefs.setStringList('local.taste.$profile', [
          for (final id in ids) '+$id',
        ]);
      }
      await LocalSettingsRepository(profile).completeOnboarding(
        preferredLangs: [language],
        preferredResolutions:
            (data['preferred_resolutions'] as List?)
                ?.whereType<String>()
                .toList() ??
            ['1080p'],
        dataSaver: data['data_saver'] == true,
      );
    }
  }

  @override
  Future<Result<Unit, AppFailure>> logout() async {
    ++_authAttempt;
    final String? refreshToken;
    try {
      refreshToken = await _tokenStorage.clear();
    } on Exception {
      return Result.err(
        AppFailure.unknown(
          'Impossible d’effacer la session. Réessayez de vous déconnecter.',
        ),
      );
    }
    if (refreshToken != null) {
      try {
        await _dio.post<void>(
          '/api/auth/logout',
          data: {'refresh_token': refreshToken},
        );
      } on DioException {
        // La session locale est déjà fermée, même hors ligne.
      }
    }
    return const Result.ok(Unit.value);
  }

  AppFailure _toFailure(DioException e) {
    return failureFromDio(e);
  }
}
