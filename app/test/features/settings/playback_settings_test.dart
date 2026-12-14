import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/preview/demo_overrides.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/repositories/settings_repository_impl.dart';
import 'package:anima/features/settings/advanced/advanced_settings_screen.dart';
import 'package:anima/features/settings/settings_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Dio dio;
  late List<RequestOptions> requests;
  late Map<String, dynamic> preferences;
  bool failRead = false;
  bool failSave = false;
  Completer<void>? waitSave;
  Completer<void>? waitRead;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dio = Dio();
    requests = [];
    failRead = false;
    failSave = false;
    waitSave = null;
    waitRead = null;
    preferences = {
      'preferred_langs': ['vf'],
      'preferred_resolutions': ['720p'],
      'preferred_codecs': ['av1'],
      'min_seeders': 25,
      'data_saver': false,
    };
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (r, h) async {
          requests.add(r);
          if (r.method == 'GET') await waitRead?.future;
          if (r.method == 'PATCH') await waitSave?.future;
          if ((r.method == 'GET' && failRead) ||
              (r.method == 'PATCH' && failSave)) {
            h.reject(
              DioException(
                requestOptions: r,
                type: DioExceptionType.connectionError,
              ),
            );
            return;
          }
          if (r.method == 'PATCH') {
            preferences.addAll(r.data as Map<String, dynamic>);
          }
          h.resolve(
            Response(
              requestOptions: r,
              statusCode: 200,
              data: Map.of(preferences),
            ),
          );
        },
      ),
    );
  });

  Future<void> tap(WidgetTester t, String label) async {
    if (find.text(label).evaluate().isEmpty) {
      await t.scrollUntilVisible(
        find.text(label),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    }
    final chip = find.widgetWithText(FilterChip, label);
    final target = chip.evaluate().isEmpty ? find.text(label).last : chip;
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester t, {
    bool advanced = false,
    bool demo = false,
    double scale = 1,
    List<Override>? overrides,
  }) async {
    await t.pumpWidget(
      ProviderScope(
        overrides:
            overrides ??
            [
              apiClientProvider.overrideWith(
                (_) => throw StateError('Le widget doit passer par le dépôt'),
              ),
              if (demo)
                ...demoOverrides()
              else
                settingsRepositoryProvider.overrideWithValue(
                  SettingsRepositoryImpl(dio: dio),
                ),
            ],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: advanced
                ? const AdvancedSettingsScreen()
                : const SettingsScreen(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    if (!advanced) {
      expect(find.text('Lecture'), findsOneWidget);
      await tap(t, 'Lecture');
    }
  }

  testWidgets(
    'Lecture préchargée, modifiable même pendant une relecture lente',
    (t) async {
      await open(t);
      await tap(t, 'Fermer');
      waitRead = Completer<void>();
      await t.tap(find.text('Lecture'));
      await t.pump();
      expect(find.widgetWithText(ChoiceChip, 'VF'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 200));
      expect(requests.where((r) => r.method == 'GET'), hasLength(2));
      await t.tap(find.text('Économie de données'));
      await t.pump();
      waitRead!.complete();
      await t.pumpAndSettle();
      expect(
        t.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
    },
  );

  testWidgets('la démo conserve les choix à la réouverture sans API distante', (
    t,
  ) async {
    await open(t, demo: true);
    await tap(t, 'Économie de données');
    await tap(t, 'Enregistrer');
    await tap(t, 'Lecture');
    expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    expect(requests, isEmpty);
  });

  testWidgets('Lecture reste accessible à 320 pixels et texte 200 %', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 700);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await open(t, scale: 2);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('changer de dépôt pendant la relecture interdit toute écriture', (
    t,
  ) async {
    final first = SettingsRepositoryImpl(dio: dio);
    final next = SettingsRepositoryImpl(dio: dio);
    final account = StateProvider<bool>((_) => true);
    await open(
      t,
      overrides: [
        settingsRepositoryProvider.overrideWith(
          (ref) => ref.watch(account) ? first : next,
        ),
        apiClientProvider.overrideWith(
          (_) => throw StateError('Pas de PATCH direct'),
        ),
      ],
    );
    await tap(t, 'Économie de données');
    waitRead = Completer<void>();
    await t.tap(find.text('Enregistrer'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1));
    expect(requests.where((r) => r.method == 'GET'), hasLength(2));
    ProviderScope.containerOf(t.element(find.byType(AlertDialog)))
            .read(account.notifier)
            .state =
        false;
    waitRead!.complete();
    await t.pumpAndSettle();
    expect(requests.where((r) => r.method == 'PATCH'), isEmpty);
    expect(find.text('Préférences de lecture enregistrées.'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('la version préférée remplace le choix précédent en un geste', (
    t,
  ) async {
    await open(t);
    await tap(t, 'VOSTFR');
    expect(
      t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'VF')).selected,
      isFalse,
    );
    expect(find.textContaining('Sinon, VF'), findsOneWidget);
    await tap(t, 'Enregistrer');
    expect(requests.singleWhere((r) => r.method == 'PATCH').data, {
      'preferred_langs': ['vostfr'],
    });
  });

  testWidgets('charge le compte et envoie uniquement le champ modifié', (
    t,
  ) async {
    await open(t);
    expect(
      t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'VF')).selected,
      isTrue,
    );
    expect(
      t.widget<FilterChip>(find.widgetWithText(FilterChip, '720p')).selected,
      isTrue,
    );
    await tap(t, 'Économie de données');
    preferences['preferred_resolutions'] = ['480p'];
    await tap(t, 'Enregistrer');
    expect(requests.singleWhere((r) => r.method == 'PATCH').data, {
      'data_saver': true,
    });
    expect(find.text('Préférences de lecture enregistrées.'), findsOneWidget);
  });

  test(
    'le dépôt transmet false et les langues, sans les autres champs',
    () async {
      preferences['data_saver'] = true;
      final result = await SettingsRepositoryImpl(
        dio: dio,
      ).updatePlaybackPreferences(preferredLangs: ['vostfr'], dataSaver: false);
      expect(requests.single.method, 'PATCH');
      expect(requests.single.path, '/api/settings/preferences');
      expect(requests.single.data, {
        'preferred_langs': ['vostfr'],
        'data_saver': false,
      });
      final model = result.valueOrNull!;
      expect(model.dataSaver, isFalse);
      expect(model.preferredLangs, ['vostfr']);
      expect(model.preferredCodecs, ['av1']);
      expect(model.minSeeders, 25);
    },
  );

  testWidgets('un échec se réessaie sans effacer les choix', (t) async {
    failRead = true;
    await open(t);
    failRead = false;
    await tap(t, 'Réessayer');
    await tap(t, 'Économie de données');
    failSave = true;
    await tap(t, 'Enregistrer');
    expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    failSave = false;
    await tap(t, 'Enregistrer');
    expect(find.text('Préférences de lecture enregistrées.'), findsOneWidget);
  });

  testWidgets('un conflit sur la même préférence bloque son écrasement', (
    t,
  ) async {
    await open(t);
    await tap(t, 'Fermer');
    final old = Completer<void>();
    waitRead = old;
    await tap(t, 'Lecture');
    waitRead = null;
    await tap(t, '1080p');
    preferences['preferred_resolutions'] = ['480p'];
    await tap(t, 'Enregistrer');
    expect(requests.where((r) => r.method == 'PATCH'), isEmpty);
    await t.ensureVisible(find.text('Recharger les préférences'));
    await t.pumpAndSettle();
    await t.tap(find.text('Recharger les préférences'));
    await t.pump(const Duration(milliseconds: 150));
    preferences['preferred_resolutions'] = ['720p'];
    old.complete();
    await t.pumpAndSettle();
    expect(
      t.widget<FilterChip>(find.widgetWithText(FilterChip, '480p')).selected,
      isTrue,
    );
  });

  testWidgets('le reset avancé exige un accord explicite', (t) async {
    await open(t, advanced: true);
    await tap(t, 'Réinitialiser');
    expect(requests, isEmpty);
    expect(find.textContaining('sur cet appareil'), findsWidgets);
    expect(find.textContaining('sur tous vos appareils'), findsNothing);
    await tap(t, 'Annuler');
    expect(requests, isEmpty);
    await tap(t, 'Réinitialiser');
    await tap(t, 'Confirmer la réinitialisation');
    expect(requests.single.path, '/api/settings/preferences/reset');
  });

  testWidgets(
    'une seule priorité à la fois et protection du brouillon à la fermeture',
    (t) async {
      await open(t);
      await tap(t, 'VF');
      expect(find.textContaining('Sinon, VOSTFR'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Enregistrer'),
            )
            .onPressed,
        isNull,
      );
      await tap(t, 'VOSTFR');
      await tap(t, 'Fermer');
      await tap(t, 'Continuer à modifier');
      expect(
        t
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'VOSTFR'))
            .selected,
        isTrue,
      );
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(t, 'Abandonner les modifications');
      expect(find.byType(AlertDialog), findsNothing);
      expect(requests.where((r) => r.method == 'PATCH'), isEmpty);
    },
  );

  testWidgets(
    'un enregistrement en attente bloque les modifications et doubles envois',
    (t) async {
      await open(t);
      await tap(t, 'Économie de données');
      waitSave = Completer<void>();
      await t.tap(find.text('Enregistrer'));
      await t.pump();
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Enregistrement…'),
            )
            .onPressed,
        isNull,
      );
      expect(
        t.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNull,
      );
      waitSave!.complete();
      await t.pumpAndSettle();
      expect(requests.where((r) => r.method == 'PATCH'), hasLength(1));
    },
  );
}
