import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/taste/taste_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockCatalogRepository extends Mock implements CatalogRepository {}

TasteSuggestion suggestion(String title, {String? animeId, int tmdbId = 0}) =>
    TasteSuggestion(tmdbId: tmdbId, title: title, animeId: animeId);

AnimeCard card(String id) => AnimeCard(
  id: id,
  canonicalTitle: 'Œuvre $id',
  kind: 'tv',
  status: 'finished',
);

void main() {
  late MockCatalogRepository repository;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repository = MockCatalogRepository();
    when(() => repository.getTaste())
        .thenAnswer((_) async => const Result.ok(TasteSelection()));

    container = ProviderContainer(
      overrides: [catalogRepositoryProvider.overrideWithValue(repository)],
    );
    // Garde le provider `autoDispose` en vie le temps du test.
    container.listen(tasteControllerProvider, (_, __) {});
    addTearDown(container.dispose);
  });

  TasteController controller() =>
      container.read(tasteControllerProvider.notifier);
  TasteState state() => container.read(tasteControllerProvider);

  test('une œuvre citée aimée puis rejetée change de camp', () {
    controller().toggle(card('a'), loveIt: true);
    expect(state().loved.map((c) => c.id), ['a']);

    controller().toggle(card('a'), loveIt: false);
    // Elle ne doit surtout pas figurer des deux côtés : le profil serait
    // contradictoire, et le serveur trancherait sans que l'écran le montre.
    expect(state().loved, isEmpty);
    expect(state().disliked.map((c) => c.id), ['a']);
  });

  test('recliquer sur le même camp retire l\'œuvre', () {
    controller().toggle(card('a'), loveIt: true);
    controller().toggle(card('a'), loveIt: true);
    expect(state().loved, isEmpty);
  });

  test('le sixième « j\'adore » est refusé, et se dit', () {
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      controller().toggle(card(id), loveIt: true);
    }
    expect(state().loved, hasLength(kTasteMaxPerSide));

    controller().toggle(card('f'), loveIt: true);
    expect(state().loved, hasLength(kTasteMaxPerSide));
    expect(state().error, isNotNull);
    // Le plafond d'un camp ne bloque pas l'autre.
    controller().toggle(card('f'), loveIt: false);
    expect(state().disliked.map((c) => c.id), ['f']);
  });

  test('le rejet seul ne suffit pas à valider', () {
    controller().toggle(card('a'), loveIt: false);
    // Sans « j'aime », il n'y a rien pour orienter les recommandations.
    expect(state().canSubmit, isFalse);

    controller().toggle(card('b'), loveIt: true);
    expect(state().canSubmit, isTrue);
  });

  test('aucun rejet n\'est exigé pour valider', () {
    controller().toggle(card('a'), loveIt: true);
    expect(state().disliked, isEmpty);
    expect(state().canSubmit, isTrue);
  });

  test('l\'envoi transmet les identifiants des deux camps', () async {
    when(
      () => repository.setTaste(
        lovedIds: any(named: 'lovedIds'),
        dislikedIds: any(named: 'dislikedIds'),
      ),
    ).thenAnswer((_) async => const Result.ok(TasteSelection()));

    controller().toggle(card('a'), loveIt: true);
    controller().toggle(card('z'), loveIt: false);
    await controller().submit();

    verify(() => repository.setTaste(lovedIds: ['a'], dislikedIds: ['z']))
        .called(1);
    expect(state().saved, isTrue);
  });

  test(
    'un échec d\'envoi laisse la sélection intacte et l\'explique',
    () async {
      when(
        () => repository.setTaste(
          lovedIds: any(named: 'lovedIds'),
          dislikedIds: any(named: 'dislikedIds'),
        ),
      ).thenAnswer(
        (_) async =>
            const Result.err(AppFailure(code: 'x', message: 'Serveur muet')),
      );

      controller().toggle(card('a'), loveIt: true);
      await controller().submit();

      expect(state().saved, isFalse);
      expect(state().error, 'Serveur muet');
      // La saisie ne doit pas être perdue : c'est tout le travail de l'écran.
      expect(state().loved.map((c) => c.id), ['a']);
    },
  );

  // ── Suggestions venues de TMDB ───────────────────────────────────────────
  test('une œuvre déjà au catalogue est citée sans aller-retour', () async {
    await controller().pick(suggestion('Frieren', animeId: 'a'), loveIt: true);

    expect(state().loved.map((c) => c.id), ['a']);
    // Elle est déjà chez nous : demander au serveur de la créer serait un
    // aller-retour pour rien.
    verifyNever(() => repository.pickTaste(any()));
  });

  test('une œuvre absente du catalogue y entre avant d\'être citée', () async {
    when(() => repository.pickTaste(1429))
        .thenAnswer((_) async => Result.ok(card('importe')));

    await controller().pick(suggestion('Shingeki', tmdbId: 1429), loveIt: true);

    verify(() => repository.pickTaste(1429)).called(1);
    expect(state().loved.map((c) => c.id), ['importe']);
    expect(state().resolving, isNull);
  });

  test('un import raté ne cite rien et s\'explique', () async {
    when(() => repository.pickTaste(any())).thenAnswer(
      (_) async =>
          const Result.err(AppFailure(code: 'x', message: 'TMDB muet')),
    );

    await controller().pick(suggestion('Inconnu', tmdbId: 7), loveIt: true);

    expect(state().loved, isEmpty);
    expect(state().error, 'TMDB muet');
    expect(state().resolving, isNull);
  });

  test('le plafond se vérifie avant l\'import, pas après', () async {
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      controller().toggle(card(id), loveIt: true);
    }

    await controller().pick(suggestion('De trop', tmdbId: 9), loveIt: true);

    // Importer une œuvre pour lui refuser sa place ensuite laisserait une
    // fiche orpheline derrière chaque clic de trop.
    verifyNever(() => repository.pickTaste(any()));
    expect(state().error, isNotNull);
  });
}
