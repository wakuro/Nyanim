import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/menus/episode_metadata_editor.dart';
import 'package:anima/features/catalog/menus/metadata_editor.dart';
import 'package:anima/shared/widgets/clay/clay_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Repo extends Mock implements CatalogRepository {}

const card = AnimeCard(
  id: 'a',
  canonicalTitle: 'Mon anime',
  kind: 'tv',
  status: 'finished',
);
const ep = Episode(
  id: 'e',
  seasonNumber: 1,
  episodeNumber: 2,
  titleFr: 'Mon épisode',
);

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  for (final episode in [false, true]) {
    final name = episode ? 'épisode' : 'œuvre';
    late _Repo repo;
    var reads = 0;
    var restores = 0;

    Future<void> open(
      WidgetTester t, {
      bool failRead = false,
      bool narrow = false,
    }) async {
      reads = 0;
      restores = 0;
      repo = _Repo();
      when(() => repo.getAnime('a'))
          .thenAnswer((_) async => Result.err(AppFailure.unknown('hors test')));
      when(() => repo.getEpisodeOverride('e')).thenAnswer(
        (_) async => ++reads == 1 && failRead
            ? Result.err(AppFailure.network('Lecture impossible'))
            : const Result.ok(
                EpisodeOverride(episodeId: 'e', title: 'Personnel'),
              ),
      );
      when(() => repo.getAnimeOverride('a')).thenAnswer(
        (_) async => ++reads == 1 && failRead
            ? Result.err(AppFailure.network('Lecture impossible'))
            : const Result.ok(AnimeOverride(animeId: 'a', title: 'Personnel')),
      );
      Future<Result<void, AppFailure>> restore() async => ++restores == 1
          ? Result.err(AppFailure.network('Restauration impossible'))
          : const Result.ok(null);
      when(() => repo.clearEpisodeOverride('e', animeId: 'a'))
          .thenAnswer((_) => restore());
      when(() => repo.clearAnimeOverride('a')).thenAnswer((_) => restore());
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = narrow
          ? const Size(320, 640)
          : const Size(1200, 900);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [catalogRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(
            theme: AppTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
              child: child!,
            ),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => episode
                      ? showEpisodeMetadataEditor(
                          context,
                          ref,
                          episode: ep,
                          animeId: 'a',
                        )
                      : showMetadataEditor(context, ref, card: card),
                  child: const Text('Ouvrir'),
                ),
              ),
            ),
          ),
        ),
      );
      await _tap(t, find.text('Ouvrir'));
    }

    testWidgets(
      '$name : un échec de lecture interdit de modifier des données inconnues ; réessayer les recharge',
      (t) async {
        await open(t, failRead: true);
        expect(find.text('Lecture impossible'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        for (final label in ['Enregistrer', 'Tout restaurer']) {
          final actions = t.widgetList<ClayButton>(
            find.widgetWithText(ClayButton, label),
          );
          expect(actions.where((a) => a.onPressed != null), isEmpty);
        }
        await _tap(t, find.text('Réessayer'));
        expect(
          t.widget<TextField>(find.byType(TextField).first).controller!.text,
          'Personnel',
        );
        expect(reads, 2);
      },
    );

    testWidgets(
      '$name : annuler ne restaure rien, une panne conserve le brouillon, une nouvelle confirmation réussit',
      (t) async {
        await open(t);
        final recent = ProviderScope.containerOf(t.element(find.text('Ouvrir')))
            .read(recentDetailsProvider);
        recent['a'] = const Anime(
          id: 'a',
          canonicalTitle: 'Personnel',
          kind: 'tv',
          status: 'finished',
          episodes: [],
        );
        await t.enterText(find.byType(TextField).first, 'Brouillon');
        final all = find.text('Tout restaurer');
        await _tap(t, all);
        expect(restores, 0);
        expect(
          find.textContaining(episode ? '« Mon épisode »' : '« Mon anime »'),
          findsOneWidget,
        );
        await _tap(
          t,
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Annuler'),
          ),
        );
        expect(restores, 0);
        await _tap(t, all);
        await _tap(t, find.text('Restaurer'));
        expect(find.text('Restauration impossible'), findsOneWidget);
        expect(recent['a']?.canonicalTitle, 'Personnel');
        expect(
          t.widget<TextField>(find.byType(TextField).first).controller!.text,
          'Brouillon',
        );
        await _tap(t, all);
        await _tap(t, find.text('Restaurer'));
        expect(restores, 2);
        expect(recent['a'], isNull);
        expect(all, findsNothing);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      '$name : effacer son titre ne réinitialise aucune autre correction',
      (t) async {
        await open(t);
        if (episode) {
          when(
            () => repo.setEpisodeOverride(
              'e',
              animeId: 'a',
              reset: any(named: 'reset'),
            ),
          ).thenAnswer((_) async => const Result.ok(null));
        } else {
          when(() => repo.setAnimeOverride('a', reset: any(named: 'reset')))
              .thenAnswer((_) async => const Result.ok(null));
        }
        await t.enterText(find.byType(TextField).first, '');
        await _tap(t, find.text('Enregistrer'));
        final changed = episode
            ? verify(
                () => repo.setEpisodeOverride(
                  'e',
                  animeId: 'a',
                  reset: captureAny(named: 'reset'),
                ),
              )
            : verify(
                () => repo.setAnimeOverride(
                  'a',
                  reset: captureAny(named: 'reset'),
                ),
              );
        expect(changed.captured.single, ['title']);
      },
    );

    testWidgets(
      '$name : les actions sont accessibles à 320 × 640, texte 200 %',
      (t) async {
        await open(t, narrow: true);
        for (final label in ['Tout restaurer', 'Enregistrer', 'Annuler']) {
          final target = find.text(label);
          await t.ensureVisible(target);
          await t.pumpAndSettle();
          expect(target.hitTestable(), findsOneWidget);
        }
        await _tap(t, find.text('Annuler'));
        expect(find.byType(Dialog), findsNothing);
        expect(t.takeException(), isNull);
      },
    );
  }
}
