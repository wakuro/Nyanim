import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/settings_repository.dart';
import 'package:anima/features/onboarding/onboarding_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockSettingsRepository extends Mock implements SettingsRepository {}

void main() {
  late MockSettingsRepository repository;
  late ProviderContainer container;

  setUp(() {
    repository = MockSettingsRepository();
    container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    container.listen(onboardingControllerProvider, (_, __) {});
    addTearDown(container.dispose);
  });

  test('un envoi réussi vide needsOnboardingProvider et marque done', () async {
    when(
      () => repository.completeOnboarding(
        preferredLangs: any(named: 'preferredLangs'),
        preferredResolutions: any(named: 'preferredResolutions'),
        dataSaver: any(named: 'dataSaver'),
      ),
    ).thenAnswer(
      (_) async => const Result<Preferences, AppFailure>.ok(Preferences()),
    );
    container.read(needsOnboardingProvider.notifier).state = true;

    await container.read(onboardingControllerProvider.notifier).submit();

    expect(container.read(onboardingControllerProvider).done, isTrue);
    expect(container.read(needsOnboardingProvider), isFalse);
  });

  test('un échec laisse needsOnboardingProvider inchangé', () async {
    when(
      () => repository.completeOnboarding(
        preferredLangs: any(named: 'preferredLangs'),
        preferredResolutions: any(named: 'preferredResolutions'),
        dataSaver: any(named: 'dataSaver'),
      ),
    ).thenAnswer(
      (_) async => const Result<Preferences, AppFailure>.err(
        AppFailure(code: 'server_error', message: 'Indisponible'),
      ),
    );
    container.read(needsOnboardingProvider.notifier).state = true;

    await container.read(onboardingControllerProvider.notifier).submit();

    expect(container.read(onboardingControllerProvider).error, 'Indisponible');
    expect(container.read(needsOnboardingProvider), isTrue);
  });
}
