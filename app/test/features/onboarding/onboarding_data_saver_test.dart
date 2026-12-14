import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/settings_repository.dart';
import 'package:anima/features/onboarding/onboarding_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Repository extends Mock implements SettingsRepository {}

void main() {
  testWidgets(
    'la troisième étape mène aux goûts et bloque les doubles envois',
    (t) async {
      final repo = _Repository();
      final pending = Completer<Result<Preferences, AppFailure>>();
      when(
        () => repo.completeOnboarding(
          preferredLangs: any(named: 'preferredLangs'),
          preferredResolutions: any(named: 'preferredResolutions'),
          dataSaver: true,
        ),
      ).thenAnswer((_) => pending.future);
      await t.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(home: OnboardingDataSaverScreen()),
        ),
      );
      await t.tap(find.byType(Switch));
      await t.pump();
      expect(find.text('Continuer'), findsOneWidget);
      await t.tap(find.text('Continuer'));
      await t.pump();
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(
        t.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNull,
      );
      pending.complete(Result.err(AppFailure.network('Hors ligne')));
      await t.pumpAndSettle();
      expect(find.text('Hors ligne'), findsOneWidget);
      expect(
        t.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
    },
  );
}
