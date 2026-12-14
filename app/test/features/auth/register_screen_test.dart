import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/auth_repository.dart';
import 'package:anima/features/auth/register_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

void main() {
  late MockAuthRepository repository;

  const user = User(
    id: 'u1',
    email: 'new@anima.fr',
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
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const RegisterScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('affiche les champs et le bouton de création', (tester) async {
    await pump(tester);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('register_display_name')), findsOneWidget);
    expect(find.byKey(const Key('register_email')), findsOneWidget);
    expect(find.byKey(const Key('register_password')), findsOneWidget);
    expect(find.byKey(const Key('register_confirm_password')), findsOneWidget);
    expect(find.text('Créer mon compte'), findsOneWidget);
  });

  testWidgets(
    'refuse un envoi avec un e-mail invalide ou un mot de passe trop court',
    (tester) async {
      await pump(tester);

      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('register_email')),
          matching: find.byType(TextField),
        ),
        'pas-un-email',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('register_password')),
          matching: find.byType(TextField),
        ),
        'court',
      );
      await tester.tap(find.text('Créer mon compte'));
      await tester.pump();

      expect(find.text('Adresse e-mail invalide'), findsOneWidget);
      expect(find.text('Mot de passe trop court'), findsOneWidget);
      verifyNever(() => repository.register(any(), any(), any()));
    },
  );

  testWidgets('un envoi valide appelle AuthRepository.register', (
    tester,
  ) async {
    when(
      () => repository.register(
        'new@anima.fr',
        'un-mot-de-passe-solide',
        'Nouveau',
      ),
    ).thenAnswer(
      (_) async => const Result<(User, AuthTokens, bool), AppFailure>.ok((
        user,
        tokens,
        true,
      )),
    );
    await pump(tester);

    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('register_display_name')),
        matching: find.byType(TextField),
      ),
      'Nouveau',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('register_email')),
        matching: find.byType(TextField),
      ),
      'new@anima.fr',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('register_password')),
        matching: find.byType(TextField),
      ),
      'un-mot-de-passe-solide',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('register_confirm_password')),
        matching: find.byType(TextField),
      ),
      'un-mot-de-passe-solide',
    );
    await tester.tap(find.text('Créer mon compte'));
    await tester.pump();

    verify(
      () => repository.register(
        'new@anima.fr',
        'un-mot-de-passe-solide',
        'Nouveau',
      ),
    ).called(1);
  });
}
