import 'dart:convert';

import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/plugins.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  setUp(() {
    db = AppDatabase.inMemory();
    addTearDown(db.close);
  });
  test(
    'Nyaa est actif par défaut, sa suppression survit à la réouverture',
    () async {
      final store = PluginStore(db, localOnly: true);
      final nyaa = (await store.all()).single;
      expect(nyaa.enabled, isTrue);
      expect(nyaa.uploader, 'Tsundere-Raws');
      await store.save(nyaa.change(deleted: true));
      expect(
        (await PluginStore(db, localOnly: true).all()).single.deleted,
        isTrue,
      );
      expect(await db.syncOutboxDao.pendingBatch(), isEmpty);
    },
  );
  test(
    'un ancien fournisseur synchronisé ne remplace jamais la priorité intégrée',
    () async {
      final store = PluginStore(db, localOnly: true);
      await store.receive({
        ...SourcePlugin.nyaa().change(enabled: false).toJson(),
        'uploader': 'Autre',
      });
      final plugin = (await store.all()).single;
      expect(plugin.enabled, isFalse);
      expect(plugin.uploader, 'Tsundere-Raws');
    },
  );
  test('adresse et identifiants restent sur cet appareil, restauration sans connexion', () async {
    final store = PluginStore(db, localOnly: false);
    final plugin = SourcePlugin.api('https://prive.example');
    await store.save(plugin);
    final payload = (await db.syncOutboxDao.pendingBatch()).single.payloadJson;
    expect(payload, isNot(contains('prive')));
    expect((await store.all()).last.url, 'https://prive.example');
    final other = AppDatabase.inMemory();
    addTearDown(other.close);
    final copy = PluginStore(other, localOnly: false);
    await copy.receive(jsonDecode(payload));
    expect((await copy.all()).last.ready, isFalse);
    await copy.configure(plugin);
    expect((await copy.all()).last.toJson(), plugin.toJson());
    expect((await copy.all()).last.url, plugin.url);
    await copy.receive({...plugin.toJson(), 'is_deleted': true});
    await expectLater(copy.configure(plugin), throwsStateError);
    expect((await copy.all()).last.url, isNull);
    await store.receive({...plugin.toJson(), 'enabled': false});
    expect((await store.all()).last.url, plugin.url);
    expect((await store.all()).last.enabled, isFalse);
    expect(await other.syncOutboxDao.pendingBatch(), isEmpty);
  });
  test('les liens privés ne contiennent ni chemin exécutable ni secrets', () {
    for (final url in [
      'https://u:p@api.example',
      'https://api.example/api.js',
      'https://api.example?token=abcd',
      'http://api.example',
      'file:///etc',
    ]) {
      expect(() => SourcePlugin.api(url), throwsFormatException);
    }
  });
}
