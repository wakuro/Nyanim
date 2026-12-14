import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/auth_repository.dart';
import 'package:anima/features/auth/auth_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

void main() {
  late MockAuthRepository repository;
  late ProviderContainer container;

  const user = User(
    id: 'u1',
    email: 'a@a.fr',
    role: 'member',
    isEmailVerified: false,
  );
  const tokens = AuthTokens(
    accessToken: 'a',
    refreshToken: 'r',
    expiresIn: 3600,
    deviceId: 'd',
  );

  setUp(() {
    repository = MockAuthRepository();
    container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(repository)],
    );
    // Les providers `.autoDispose` sont détruits sans auditeur actif : un
    // `listen` vide les garde vivants pour la durée du test.
    container.listen(loginControllerProvider, (_, __) {});
    container.listen(registerControllerProvider, (_, __) {});
    addTearDown(container.dispose);
  });

  group('LoginController', () {
    test(
      'succès avec onboarding requis positionne needsOnboardingProvider à vrai',
      () async {
        when(() => repository.login('a@a.fr', 'motdepasse12')).thenAnswer(
          (_) async => const Result<(User, AuthTokens, bool), AppFailure>.ok((
            user,
            tokens,
            true,
          )),
        );

        await container
            .read(loginControllerProvider.notifier)
            .submit('a@a.fr', 'motdepasse12');

        final state = container.read(loginControllerProvider);
        expect(state, isA<LoginSuccess>());
        expect((state as LoginSuccess).needsOnboarding, isTrue);
        expect(container.read(needsOnboardingProvider), isTrue);
      },
    );

    test(
      'succès sans onboarding requis laisse needsOnboardingProvider à faux',
      () async {
        when(() => repository.login('a@a.fr', 'motdepasse12')).thenAnswer(
          (_) async => const Result<(User, AuthTokens, bool), AppFailure>.ok((
            user,
            tokens,
            false,
          )),
        );

        await container
            .read(loginControllerProvider.notifier)
            .submit('a@a.fr', 'motdepasse12');

        expect(container.read(needsOnboardingProvider), isFalse);
      },
    );

    test('échec ne touche pas needsOnboardingProvider', () async {
      when(() => repository.login(any(), any())).thenAnswer(
        (_) async => const Result<(User, AuthTokens, bool), AppFailure>.err(
          AppFailure(
            code: 'invalid_credentials',
            message: 'Identifiants invalides',
          ),
        ),
      );

      await container
          .read(loginControllerProvider.notifier)
          .submit('a@a.fr', 'faux');

      expect(container.read(loginControllerProvider), isA<LoginFailed>());
      expect(container.read(needsOnboardingProvider), isFalse);
    });

    test('un envoi encore en vol au démontage du conteneur ne plante pas '
        '(course de démontage)', () async {
      // Conteneur dédié, distinct de celui du `setUp` : ce dernier garde
      // volontairement `loginControllerProvider` vivant via `listen`,
      // exactement ce qu'on veut éviter ici pour pouvoir le détruire
      // pendant que la requête est encore en vol.
      final raceContainer = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(repository)],
      );

      final completer =
          Completer<Result<(User, AuthTokens, bool), AppFailure>>();
      when(
        () => repository.login(any(), any()),
      ).thenAnswer((_) => completer.future);

      final notifier = raceContainer.read(loginControllerProvider.notifier);
      final submitFuture = notifier.submit('a@a.fr', 'motdepasse12');

      // Simule l'utilisateur qui quitte l'écran (ex. lien « déjà un
      // compte ? ») avant que le serveur ait répondu : le provider
      // `.autoDispose` — et donc son `StateNotifier` — est détruit alors
      // que `_useCase(...)` est encore en attente.
      raceContainer.dispose();
      expect(notifier.mounted, isFalse);

      completer.complete(
        const Result<(User, AuthTokens, bool), AppFailure>.ok((
          user,
          tokens,
          true,
        )),
      );

      await expectLater(submitFuture, completes);
    });
  });

  group('RegisterController', () {
    test(
      'succès transmet needsOnboarding et appelle le dépôt avec le nom affiché',
      () async {
        when(
          () => repository.register('new@a.fr', 'motdepasse123', 'Nouveau'),
        ).thenAnswer(
          (_) async => const Result<(User, AuthTokens, bool), AppFailure>.ok((
            user,
            tokens,
            true,
          )),
        );

        await container
            .read(registerControllerProvider.notifier)
            .submit('new@a.fr', 'motdepasse123', 'Nouveau');

        final state = container.read(registerControllerProvider);
        expect(state, isA<RegisterSuccess>());
        expect((state as RegisterSuccess).needsOnboarding, isTrue);
        expect(container.read(needsOnboardingProvider), isTrue);
        verify(
          () => repository.register('new@a.fr', 'motdepasse123', 'Nouveau'),
        ).called(1);
      },
    );

    test('échec expose le message d\'erreur', () async {
      when(() => repository.register(any(), any(), any())).thenAnswer(
        (_) async => const Result<(User, AuthTokens, bool), AppFailure>.err(
          AppFailure(code: 'email_taken', message: 'Adresse déjà utilisée'),
        ),
      );

      await container
          .read(registerControllerProvider.notifier)
          .submit('dup@a.fr', 'motdepasse123', null);

      final state = container.read(registerControllerProvider);
      expect(state, isA<RegisterFailed>());
      expect((state as RegisterFailed).message, 'Adresse déjà utilisée');
    });

    test('un envoi encore en vol au démontage du conteneur ne plante pas '
        '(course de démontage)', () async {
      final raceContainer = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(repository)],
      );

      final completer =
          Completer<Result<(User, AuthTokens, bool), AppFailure>>();
      when(
        () => repository.register(any(), any(), any()),
      ).thenAnswer((_) => completer.future);

      final notifier = raceContainer.read(registerControllerProvider.notifier);
      final submitFuture = notifier.submit(
        'new@a.fr',
        'motdepasse123',
        'Nouveau',
      );

      // Simule l'utilisateur qui quitte l'écran d'inscription (ex. lien
      // « déjà un compte ? ») avant que le serveur ait répondu.
      raceContainer.dispose();
      expect(notifier.mounted, isFalse);

      completer.complete(
        const Result<(User, AuthTokens, bool), AppFailure>.ok((
          user,
          tokens,
          true,
        )),
      );

      await expectLater(submitFuture, completes);
    });
  });
}
