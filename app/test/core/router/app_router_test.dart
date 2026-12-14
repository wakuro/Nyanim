import 'package:anima/core/router/app_router.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveAuthRedirect', () {
    test('le visiteur accède directement à l’accueil', () {
      expect(
        resolveAuthRedirect(
          isAuthenticated: false,
          needsOnboarding: false,
          location: '/home',
        ),
        isNull,
      );
    });

    test('non authentifié sur la connexion -> aucune redirection', () {
      expect(
        resolveAuthRedirect(
          isAuthenticated: false,
          needsOnboarding: false,
          location: '/auth/login',
        ),
        isNull,
      );
    });

    test('non authentifié sur l\'inscription -> aucune redirection', () {
      expect(
        resolveAuthRedirect(
          isAuthenticated: false,
          needsOnboarding: false,
          location: '/auth/register',
        ),
        isNull,
      );
    });

    test('authentifié sur la connexion sans onboarding requis -> accueil', () {
      expect(
        resolveAuthRedirect(
          isAuthenticated: true,
          needsOnboarding: false,
          location: '/auth/login',
        ),
        '/home',
      );
    });

    test(
      'authentifié sur la connexion avec onboarding requis -> onboarding',
      () {
        expect(
          resolveAuthRedirect(
            isAuthenticated: true,
            needsOnboarding: true,
            location: '/auth/login',
          ),
          '/onboarding/language',
        );
      },
    );

    test(
      'authentifié sur l\'inscription avec onboarding requis -> onboarding',
      () {
        expect(
          resolveAuthRedirect(
            isAuthenticated: true,
            needsOnboarding: true,
            location: '/auth/register',
          ),
          '/onboarding/language',
        );
      },
    );

    test('authentifié ailleurs avec onboarding requis -> onboarding', () {
      expect(
        resolveAuthRedirect(
          isAuthenticated: true,
          needsOnboarding: true,
          location: '/home',
        ),
        '/onboarding/language',
      );
    });

    test('authentifié déjà dans l\'onboarding avec onboarding requis -> aucune redirection', () {
      expect(
        resolveAuthRedirect(
          isAuthenticated: true,
          needsOnboarding: true,
          location: '/onboarding/quality',
        ),
        isNull,
      );
    });

    test(
      'authentifié sans onboarding requis ailleurs -> aucune redirection',
      () {
        expect(
          resolveAuthRedirect(
            isAuthenticated: true,
            needsOnboarding: false,
            location: '/home',
          ),
          isNull,
        );
      },
    );
  });
}
