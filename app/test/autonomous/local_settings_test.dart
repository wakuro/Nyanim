import 'package:anima/data/repositories/local_settings.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('un ancien profil conserve sa première préférence française', () async {
    final settings = LocalSettingsRepository('ancien');
    await settings.updatePlaybackPreferences(
      preferredLangs: ['vosta', 'vf', 'vostfr'],
    );
    expect((await settings.getPreferences()).valueOrNull!.preferredLangs, [
      'vf',
    ]);
    await settings.updatePlaybackPreferences(preferredLangs: ['vosta']);
    expect((await settings.getPreferences()).valueOrNull!.preferredLangs, [
      'vostfr',
    ]);
  });

  test(
    'réouverture et modification partielle sans mélanger les profils',
    () async {
      final guest = LocalSettingsRepository('guest');
      final account = LocalSettingsRepository('account');
      final saved = await guest.updatePreferences(
        const Preferences(
          preferredLangs: ['vf'],
          preferredResolutions: ['720p'],
          preferredCodecs: ['av1'],
          maxFileSizeMb: 900,
          minSeeders: 3,
          dataSaver: true,
          preferMultiAudio: true,
        ),
      );
      expect(saved.isOk, isTrue);
      final reopened = LocalSettingsRepository('guest');
      await reopened.updatePlaybackPreferences(dataSaver: false);
      final prefs = (await guest.getPreferences()).valueOrNull!;
      expect(prefs.preferredLangs, ['vf']);
      expect(prefs.preferredResolutions, ['720p']);
      expect(prefs.preferredCodecs, ['av1']);
      expect(prefs.maxFileSizeMb, 900);
      expect(prefs.minSeeders, 3);
      expect(prefs.preferMultiAudio, isTrue);
      expect(prefs.dataSaver, isFalse);
      expect((await account.getPreferences()).valueOrNull!.preferredLangs, [
        'vostfr',
      ]);
    },
  );

  test(
    'réinitialiser la lecture conserve l’accueil terminé et les autres profils',
    () async {
      final guest = LocalSettingsRepository('guest');
      final account = LocalSettingsRepository('account');
      await guest.updatePlaybackPreferences(dataSaver: true);
      await account.completeOnboarding(
        preferredLangs: ['vf'],
        preferredResolutions: ['480p'],
        dataSaver: true,
      );
      final saved = (await account.getPreferences()).valueOrNull!;
      expect(saved.onboardingCompleted, isTrue);
      expect(saved.preferredLangs, ['vf']);
      expect(saved.preferredResolutions, ['480p']);
      expect(saved.dataSaver, isTrue);
      expect((await account.resetPreferences()).isOk, isTrue);
      final reset = (await account.getPreferences()).valueOrNull!;
      expect(reset.onboardingCompleted, isTrue);
      expect(reset.preferredLangs, ['vostfr']);
      expect(reset.preferredResolutions, ['1080p']);
      expect(reset.dataSaver, isFalse);
      expect((await guest.getPreferences()).valueOrNull!.dataSaver, isTrue);
    },
  );

  test(
    'un ancien aperçu RSS renvoie vers les sources sans stocker l’adresse',
    () async {
      final result = await LocalSettingsRepository('guest')
          .previewFeed('https://private.invalid');
      expect(result.errorOrNull?.message, contains('Sources et extensions'));
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    },
  );

  test(
    'un document illisible peut être réinitialisé sans effacer le reste',
    () async {
      final guest = LocalSettingsRepository('guest');
      await guest.updatePlaybackPreferences(dataSaver: true);
      final store = await SharedPreferences.getInstance();
      await store.setString(store.getKeys().single, 'invalide');
      await store.setString('appearance', 'ocean:light');
      expect((await guest.getPreferences()).isErr, isTrue);
      expect((await guest.resetPreferences()).isOk, isTrue);
      expect((await guest.getPreferences()).valueOrNull!.dataSaver, isFalse);
      expect(store.getString('appearance'), 'ocean:light');
    },
  );
}
