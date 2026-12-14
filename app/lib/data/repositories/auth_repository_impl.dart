import 'dart:async';

import 'package:dio/dio.dart';

import '../../core/result.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/auth_repository.dart';
import '../remote/api_client.dart';
import '../remote/dto/auth_dto.dart';
import '../remote/failures.dart';
import 'local_settings.dart';

class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl({required this._dio, required this._tokenStorage});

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
      return await _handleAuthResponse(response.data!, attempt);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<(User, AuthTokens, bool), AppFailure>> register(
    String email,
    String password,
    String? displayName,
  ) async {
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
      return await _handleAuthResponse(response.data!, attempt);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  Future<Result<(User, AuthTokens, bool), AppFailure>> _handleAuthResponse(
    Map<String, dynamic> json,
    int attempt,
  ) async {
    final dto = AuthResponseDto.fromJson(json);
    final needsOnboarding =
        dto.needsOnboarding &&
        (await LocalSettingsRepository(
              _tokenStorage.databaseFor(dto.user.id),
            ).getPreferences()).valueOrNull?.onboardingCompleted !=
            true;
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
