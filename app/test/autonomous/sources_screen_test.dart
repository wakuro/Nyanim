import 'package:anima/core/di/providers.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/local/local_torrent_engine.dart';
import 'package:anima/data/sources/plugins.dart';
import 'package:anima/data/sources/source_accounts.dart';
import 'package:anima/features/settings/sources_screen.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Accounts extends Fake implements SourceAccounts {
  final calls = <String>[];
  final sessions = <(String, String?)>{};
  bool reject = false;

  @override
  Future<bool> connected(SourcePlugin plugin) async =>
      sessions.contains((plugin.id, plugin.url));

  @override
  Future<void> clear(SourcePlugin plugin) async {
    calls.add('clear ${plugin.url}');
    sessions.remove((plugin.id, plugin.url));
  }

  @override
  Future<void> login(SourcePlugin plugin, String email, String password) async {
    calls.add('login ${plugin.url} $email $password');
    if (reject) throw Exception(password);
    sessions.add((plugin.id, plugin.url));
  }
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  late PluginStore store;
  late _Accounts accounts;

  setUp(() {
    final db = AppDatabase.forTesting(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    store = PluginStore(db, localOnly: true);
    accounts = _Accounts();
    addTearDown(store.db.close);
  });

  Future<void> show(WidgetTester t, {bool compact = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = compact
        ? const Size(320, 700)
        : const Size(1100, 900);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          pluginStoreProvider.overrideWithValue(store),
          sourceAccountsProvider.overrideWithValue(accounts),
        ],
        child: MaterialApp(
          theme: compact ? AppTheme.dark() : AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
            child: child!,
          ),
          home: const Scaffold(body: SourcesScreen()),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> add(WidgetTester t, String value) async {
    await _tap(t, find.text('Ajouter une source'));
    await t.enterText(find.byType(TextField).first, value);
    await _tap(t, find.text('Enregistrer'));
  }

  testWidgets(
    'Nyaa : pas de formulaire, désactivation et réinstallation sur petit écran',
    (t) async {
      await show(t, compact: true);
      expect(find.textContaining('Tsundere-Raws'), findsNothing);
      expect(find.text('Configurer'), findsNothing);
      expect(
        find.textContaining(
          LocalTorrentEngine.supported
              ? 'Lecture locale disponible'
              : 'Lecture locale indisponible',
        ),
        findsOneWidget,
      );
      await _tap(t, find.byType(Switch));
      expect((await store.all()).single.enabled, isFalse);
      expect(find.text('Configurer'), findsNothing);
      await _tap(t, find.byTooltip('Supprimer'));
      await _tap(t, find.text('Supprimer'));
      expect((await store.all()).single.deleted, isTrue);
      await _tap(t, find.text('Réinstaller Nyaa'));
      expect((await store.all()).single.active, isTrue);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'lien et manifeste créent deux instances indépendantes, tri persistant',
    (t) async {
      await show(t);
      await add(t, 'https://api.example/');
      await add(t, '{"kind":"api","url":"https://api.example"}');
      final plugins = await store.all();
      expect(plugins.map((p) => p.url), [
        null,
        'https://api.example',
        'https://api.example',
      ]);
      expect(plugins.map((p) => p.id).toSet(), hasLength(3));
      expect(plugins.map((p) => p.priority), [0, 1, 2]);
      await _tap(t, find.byTooltip('Remonter').last);
      expect((await store.all())[1].id, plugins.last.id);
      await _tap(t, find.byTooltip('Descendre').first);
      expect((await store.all()).map((p) => p.id), [
        plugins.last.id,
        'nyaa',
        plugins[1].id,
      ]);
      expect(accounts.calls, isEmpty);
    },
  );

  testWidgets(
    'refuse les scripts et manifestes non conformes avant toute écriture',
    (t) async {
      await show(t);
      await _tap(t, find.text('Ajouter une source'));
      for (final input in [
        'http://api.example',
        'https://api.example/plugin.js',
        'https://user:pass@api.example',
        'https://api.example <script>',
        'https://api.example/plugin.js/..',
        '{"kind":"api","url":"https://api.example","script":"run"}',
        '{"kind":"api","url":"https://one.example","url":"https://two.example"}',
        '{"kind":"api","url":42}',
        '{"kind":"nyaa","uploader":"../bad"}',
        '{"kind":"nyaa"}',
        '{"kind":"other","url":"https://api.example"}',
        '{"kind":',
      ]) {
        await t.enterText(find.byType(TextField).first, input);
        await _tap(t, find.text('Enregistrer'));
        expect(find.byType(AlertDialog), findsOneWidget, reason: input);
        expect((await store.all()).single.uploader, 'Tsundere-Raws');
      }
      await t.enterText(
        find.byType(TextField).first,
        '{"kind":"nyaa","uploader":"Team_2"}',
      );
      await _tap(t, find.text('Enregistrer'));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect((await store.all()).single.uploader, 'Tsundere-Raws');
      expect(accounts.calls, isEmpty);
    },
  );

  testWidgets(
    'source restaurée : identifiants séparés, refus sans sauvegarde, changement et suppression',
    (t) async {
      final original = SourcePlugin.api('https://private.example');
      await store.receive(original.toJson());
      await show(t);
      expect(find.text('À configurer'), findsOneWidget);
      await _tap(t, find.text('Configurer').last);
      final fields = find.byType(TextField);
      expect(t.widget<TextField>(fields.last).obscureText, isTrue);
      await t.enterText(fields.first, 'https://api.example');
      await t.enterText(fields.at(1), 'test@example.org');
      await _tap(t, find.text('Enregistrer'));
      expect(accounts.calls, isEmpty);
      expect((await store.all()).last.ready, isFalse);
      await t.enterText(fields.last, 'secret');
      accounts.reject = true;
      await _tap(t, find.text('Enregistrer'));
      expect((await store.all()).last.ready, isFalse);
      expect(find.textContaining('Exception: secret'), findsNothing);
      accounts.reject = false;
      await _tap(t, find.text('Enregistrer'));
      expect((await store.all()).last.id, original.id);
      expect((await store.all()).last.url, 'https://api.example');
      expect(find.text('À configurer'), findsNothing);
      expect(find.text('Connecté'), findsOneWidget);
      accounts.calls.clear();
      await _tap(t, find.text('Configurer').last);
      expect(t.widget<TextField>(fields.last).controller!.text, isEmpty);
      await t.enterText(fields.first, 'https://other.example');
      await t.enterText(fields.at(1), 'user@example.org');
      await t.enterText(fields.last, 'new password');
      await _tap(t, find.text('Enregistrer'));
      expect(accounts.calls, [
        'login https://other.example user@example.org new password',
        'clear https://api.example',
      ]);
      expect(find.text('Connecté'), findsOneWidget);
      await _tap(t, find.byTooltip('Supprimer').last);
      await _tap(t, find.text('Supprimer'));
      expect(accounts.calls.last, 'clear https://other.example');
      expect((await store.all()).last.deleted, isTrue);
      expect(find.textContaining('other.example'), findsNothing);
    },
  );
}
