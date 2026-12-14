import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/auth_repository.dart';
import 'package:anima/features/auth/login_screen.dart';
import 'package:anima/features/auth/register_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Repository extends Mock implements AuthRepository {}

typedef _Response = Result<(User, AuthTokens, bool), AppFailure>;

void main() {
  late _Repository repository;
  const email = 'lea@example.fr';
  const password = ' ma phrase secrète ';
  final fields = find.byType(TextField);

  setUp(() => repository = _Repository());

  Future<void> pump(
    WidgetTester tester,
    Widget screen, {
    bool small = false,
  }) async {
    tester.view.physicalSize = small
        ? const Size(320, 568)
        : const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: small ? AppTheme.light() : AppTheme.dark(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: small ? 2 : 1,
            child: child!,
          ),
          home: screen,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final register in [false, true]) {
    final screen = register ? const RegisterScreen() : const LoginScreen();
    final name = register ? 'Inscription' : 'Connexion';
    final address = fields.at(register ? 1 : 0);
    final secret = fields.at(register ? 2 : 1);
    final submit = find.text(register ? 'Créer mon compte' : 'Se connecter');

    testWidgets('$name : deux Entrées, une requête, reprise sans ressaisie', (
      tester,
    ) async {
      final pending = Completer<_Response>();
      Future<_Response> request() => register
          ? repository.register(email, password, 'Léa')
          : repository.login(email, password);
      when(request).thenAnswer((_) => pending.future);
      await pump(tester, screen);
      if (register) await tester.enterText(fields.first, 'Léa');
      await tester.enterText(address, ' $email ');
      await tester.enterText(secret, password);
      if (register) await tester.enterText(fields.last, password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.showKeyboard(fields.last);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      verify(request).called(1);
      pending.complete(
        _Response.err(
          AppFailure.network('SocketException: failed host lookup'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('SocketException'), findsNothing);
      expect(find.textContaining('Vérifiez votre connexion'), findsOneWidget);
      expect(tester.widget<TextField>(address).controller!.text, ' $email ');
      expect(tester.widget<TextField>(secret).controller!.text, password);
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      verify(request).called(1);
    });

    testWidgets(
      '$name : au clavier, révéler puis masquer sans changer la saisie',
      (tester) async {
        await pump(tester, screen);
        await tester.enterText(secret, password);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Afficher le mot de passe'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Masquer le mot de passe'), findsOneWidget);
        final field = tester.widget<TextField>(secret);
        expect(field.obscureText, isFalse);
        expect(field.controller!.text, password);
        expect(field.autocorrect, isFalse);
        expect(field.enableSuggestions, isFalse);
        expect(
          field.autofillHints,
          contains(
            register ? AutofillHints.newPassword : AutofillHints.password,
          ),
        );
        expect(
          tester.widget<TextField>(address).autofillHints,
          contains(AutofillHints.username),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(secret).obscureText, isTrue);
      },
    );

    testWidgets(
      '$name : à 320 px et 200 %, retour au premier champ en erreur',
      (tester) async {
        await pump(tester, screen, small: true);
        expect(tester.takeException(), isNull);
        await tester.enterText(address, 'lea@');
        await tester.pumpAndSettle();
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.text('Adresse e-mail invalide').hitTestable(),
          findsOneWidget,
        );
        expect(tester.widget<TextField>(address).focusNode!.hasFocus, isTrue);
        await tester.enterText(address, email);
        await tester.pumpAndSettle();
        expect(find.text('Adresse e-mail invalide'), findsNothing);
        verifyNever(() => repository.login(any(), any()));
        verifyNever(() => repository.register(any(), any(), any()));
      },
    );
  }

  testWidgets('Identifiants refusés : corriger et effacer le message périmé', (
    tester,
  ) async {
    when(() => repository.login(email, password)).thenAnswer(
      (_) async => const _Response.err(
        AppFailure(
          code: 'unauthenticated',
          statusCode: 401,
          message: 'Unauthorized',
        ),
      ),
    );
    await pump(tester, const LoginScreen());
    await tester.enterText(fields.first, email);
    await tester.enterText(fields.last, password);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Vérifiez votre adresse e-mail'),
      findsOneWidget,
    );
    await tester.enterText(fields.last, 'corrigé');
    await tester.pump();
    expect(find.textContaining('Vérifiez votre adresse e-mail'), findsNothing);
    expect(tester.widget<TextField>(fields.first).controller!.text, email);
  });

  testWidgets(
    'Inscription : le conflit propose de se connecter et garde les champs',
    (tester) async {
      when(() => repository.register(email, password, null)).thenAnswer(
        (_) async => const _Response.err(
          AppFailure(code: 'conflict', statusCode: 409, message: 'Conflict'),
        ),
      );
      await pump(tester, const RegisterScreen(), small: true);
      await tester.enterText(fields.at(1), email);
      await tester.enterText(fields.at(2), password);
      await tester.enterText(fields.last, password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Connectez-vous').hitTestable(),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(fields.last).controller!.text, password);
    },
  );

  testWidgets(
    'Inscription : Suivant passe à la confirmation, qui reste masquée',
    (tester) async {
      await pump(tester, const RegisterScreen());
      await tester.enterText(fields.at(2), password);
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(fields.last).focusNode!.hasFocus, isTrue);
      await tester.tap(find.byTooltip('Afficher le mot de passe'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
      await tester.tap(find.byTooltip('Afficher la confirmation'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(fields.last).obscureText, isFalse);
    },
  );

  for (final (failure, message) in [
    (
      AppFailure.network('Le serveur met trop de temps à répondre. Réessayez.'),
      'trop de temps',
    ),
    (
      AppFailure.unknown('Impossible d’enregistrer la session. Réessayez.'),
      'enregistrer la session',
    ),
    (
      const AppFailure(
        code: 'unauthenticated',
        message: 'Ce compte est désactivé.',
      ),
      'compte est désactivé',
    ),
    (
      const AppFailure(code: 'rate_limited', message: 'Too many requests'),
      'Patientez',
    ),
  ]) {
    testWidgets('Connexion : raison de l’échec — $message', (tester) async {
      when(() => repository.login(email, password))
          .thenAnswer((_) async => _Response.err(failure));
      await pump(tester, const LoginScreen());
      await tester.enterText(fields.first, email);
      await tester.enterText(fields.last, password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.textContaining(message), findsOneWidget);
    });
  }
}
