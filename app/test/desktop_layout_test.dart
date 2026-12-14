import 'package:anima/core/di/providers.dart';
import 'package:anima/core/preview/demo_data.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/continue_watching.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/catalog/widgets/episode_tile.dart';
import 'package:anima/features/home/widgets/continue_watching_rail.dart';
import 'package:anima/features/home/widgets/hero_carousel.dart';
import 'package:anima/features/player/widgets/source_panel.dart';
import 'package:anima/shared/widgets/media/poster_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockSyncRepository extends Mock implements SyncRepository {}

/// Mises en page bureau.
///
/// Ces tests ne vérifient pas l'esthétique — ils vérifient qu'aucune de ces
/// vues ne déborde ni ne lève d'exception aux tailles de fenêtre réelles.
/// Un `RenderFlex overflowed` fait échouer le test, ce qui est exactement le
/// filet dont on a besoin sur une interface aussi dense.
///
/// Le `ProviderScope` est nécessaire depuis que `HeroCarousel` lit
/// `animeStateProvider` (bouton « Ma liste ») — un dépôt de synchro factice
/// suffit, aucun de ces tests n'exerce l'écriture.
Future<void> _pumpAt(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(1680, 1050),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final syncRepository = MockSyncRepository();
  when(() => syncRepository.watchAnimeStates())
      .thenAnswer((_) => Stream.value(const []));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [syncRepositoryProvider.overrideWithValue(syncRepository)],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  final cards = DemoCatalog.cards;

  group('carrousel géant', () {
    testWidgets('tient dans une fenêtre bureau large', (tester) async {
      await _pumpAt(
        tester,
        HeroCarousel(
          items: cards.take(5).toList(),
          onOpen: (_) {},
          onPlay: (_) {},
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Lire'), findsOneWidget);
      expect(find.text('Ajouter à ma liste'), findsOneWidget);
      // Les flèches de navigation n'apparaissent qu'à plusieurs œuvres.
      expect(find.byIcon(Icons.chevron_left_rounded), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    });

    testWidgets('ne déborde pas sur une fenêtre étroite', (tester) async {
      await _pumpAt(
        tester,
        HeroCarousel(
          items: cards.take(5).toList(),
          onOpen: (_) {},
          onPlay: (_) {},
        ),
        size: const Size(1100, 800),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Lire'), findsOneWidget);
    });

    testWidgets('supporte une seule œuvre sans flèches ni indicateurs', (
      tester,
    ) async {
      await _pumpAt(
        tester,
        HeroCarousel(
          items: cards.take(1).toList(),
          onOpen: (_) {},
          onPlay: (_) {},
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
    });
  });

  group('continuer à regarder', () {
    ContinueWatchingItem item({int? duration}) => ContinueWatchingItem(
      animeId: 'a',
      episodeId: 'e',
      animeTitle: 'Yoru no Kissaten',
      seasonNumber: 1,
      episodeNumber: 4,
      progressSeconds: 742,
      durationSeconds: duration,
      updatedAt: DateTime.now(),
      episodeTitle: 'Le client de trois heures',
    );

    testWidgets('affiche la reprise et sa position', (tester) async {
      await _pumpAt(
        tester,
        ContinueWatchingRail(
          items: [item(duration: 1420)],
          onResume: (_) {},
          onOpenAnime: (_) {},
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Continuer à regarder'), findsOneWidget);
      expect(
        find.text('S01 · É04 · Le client de trois heures'),
        findsOneWidget,
      );
      expect(find.text('S01 · É04'), findsNothing);
      expect(find.text('12:22'), findsOneWidget);
    });

    testWidgets('durée inconnue : aucune barre trompeuse', (tester) async {
      await _pumpAt(
        tester,
        ContinueWatchingRail(
          items: [item()],
          onResume: (_) {},
          onOpenAnime: (_) {},
        ),
      );

      expect(tester.takeException(), isNull);
      expect(item().progress, 0);
      // Pas de « il reste … min » quand on ne sait pas combien il reste.
      expect(find.textContaining('il reste'), findsNothing);
    });
  });

  group('grille d\'affiches', () {
    testWidgets('une grille dense ne déborde pas', (tester) async {
      await _pumpAt(
        tester,
        GridView.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 190,
            mainAxisSpacing: 24,
            crossAxisSpacing: 24,
            childAspectRatio: 0.50,
          ),
          itemCount: cards.length,
          itemBuilder: (context, i) => PosterCard(card: cards[i], onTap: () {}),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(PosterCard), findsWidgets);
    });
  });

  group('ligne d\'épisode', () {
    testWidgets(
      '« Choisir la source » apparaît dès que la recherche est proposée',
      (tester) async {
        final anime = DemoCatalog.animes.first;
        final single = anime.episodes.firstWhere((e) => e.sourceCount == 1);
        final multi = anime.episodes.firstWhere((e) => e.sourceCount > 1);

        // Largeur d'une cellule de la grille réelle (4 par rangée) : sans ce
        // plafond, la miniature 16:9 s'étire à la largeur de l'écran entier.
        await _pumpAt(
          tester,
          SizedBox(
            width: 320,
            child: Column(
              children: [
                EpisodeTile(
                  episode: single,
                  onPlay: () {},
                  tone: const Color(0xFF643E5B),
                ),
                EpisodeTile(
                  episode: multi,
                  onPlay: () {},
                  onChangeSource: () {},
                  tone: const Color(0xFF643E5B),
                  progress: UserEpisodeProgress(
                    episodeId: multi.id,
                    animeId: anime.id,
                    progressSeconds: 300,
                    durationSeconds: 1420,
                    updatedAt: DateTime.now(),
                  ),
                ),
              ],
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Choisir la source'), findsOneWidget);
        expect(find.text('1 SOURCE'), findsOneWidget);
        expect(find.text('3 SOURCES'), findsOneWidget);
      },
    );

    // Le test précédent laisse la tuile prendre la hauteur qu'elle veut : il
    // ne pouvait donc pas voir le débordement, qui ne survient qu'une fois la
    // hauteur imposée par la grille. Ici on reproduit cette contrainte, à
    // plusieurs largeurs de colonne, puisque c'est en se resserrant que la
    // tuile débordait.
    testWidgets('tient dans la hauteur que la grille lui impose', (
      tester,
    ) async {
      // L'épisode le plus chargé que le serveur puisse renvoyer : c'est lui
      // qui fixe `captionExtent`. Le construire à la main plutôt que de le
      // prendre dans les données de démo garantit qu'aucun champ facultatif
      // n'est absent par hasard le jour où la légende s'enrichit.
      final loaded = Episode(
        id: 'e-full',
        seasonNumber: 1,
        episodeNumber: 12,
        titleFr: 'Un titre d\'épisode passablement long qui doit être coupé',
        thumbnailUrl: 'https://example.invalid/still.jpg',
        durationSeconds: 1420,
        sourceCount: 3,
        airDate: DateTime(2026, 3, 14),
        overviewFr:
            'Un synopsis d\'épisode assez long pour occuper les deux lignes '
            'que la tuile lui accorde, et déborder au-delà si la place '
            'venait à manquer.',
        tmdbVoteAverage: 8.4,
        tmdbVoteCount: 1234,
      );

      for (final width in <double>[220, 280, 327, 420]) {
        await _pumpAt(
          tester,
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: EpisodeTile.extentFor(width),
              child: EpisodeTile(
                episode: loaded,
                onPlay: () {},
                onChangeSource: () {},
                tone: const Color(0xFF643E5B),
                progress: UserEpisodeProgress(
                  episodeId: loaded.id,
                  animeId: 'a',
                  progressSeconds: 300,
                  durationSeconds: 1420,
                  updatedAt: DateTime.now(),
                ),
              ),
            ),
          ),
        );

        expect(
          tester.takeException(),
          isNull,
          reason: 'la tuile déborde à une largeur de colonne de $width px',
        );
      }
    });
  });

  group('panneau de sources', () {
    testWidgets('MULTI : choix direct de la VF et retrait de la VO invalidée', (
      tester,
    ) async {
      const source = EpisodeSource(
        id: 'both',
        infoHash: 'a',
        magnetUri: '',
        resolution: '720p',
        videoCodec: '',
        audioCodec: '',
        languageKind: 'multi',
        sourcePlatform: 'web',
        sizeBytes: 0,
        seeders: 1,
        leechers: 0,
        audioLangs: ['ja', 'fr'],
        isDefault: true,
      );
      final choices = <String>[];
      Future<void> show(Map<String, List<String>> verified) => _pumpAt(
        tester,
        SourcePanel(
          sources: const EpisodeSources(
            episodeId: 'ep',
            defaultSource: source,
            ranked: [source],
          ),
          currentSourceId: null,
          verified: verified,
          onClose: () {},
          onSelectSource: (s, {String? language}) =>
              choices.add('${s.id}/$language'),
        ),
      );
      await show({});
      expect(find.text('VOSTFR · 720p'), findsOneWidget);
      expect(find.text('RECOMMANDÉ'), findsOneWidget);
      await tester.tap(find.text('VF · 720p'));
      await show({
        'both': ['fr'],
      });
      expect(find.text('VOSTFR · 720p'), findsNothing);
      await tester.tap(find.text('VF · 720p'));
      expect(choices, ['both/fr', 'both/fr']);
    });
    testWidgets('sépare la bascule instantanée du changement de release', (
      tester,
    ) async {
      final sources = (await DemoCatalogRepository().getEpisodeSources('e'))
          .valueOrNull!;

      await _pumpAt(
        tester,
        Align(
          alignment: Alignment.centerRight,
          child: SourcePanel(
            sources: sources,
            currentSourceId: sources.defaultSource?.id,
            onClose: () {},
            onSelectSource: (_, {language}) {},
            onInlineAudioSwitch: (_) {},
            onLanguageRequiringSwitch: (_) {},
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      // Les deux gestes portent des intertitres distincts : c'est la règle
      // que l'interface ne doit jamais enfreindre.
      expect(find.text('Pistes de ce fichier'), findsOneWidget);
      expect(
        find.text('bascule immédiate, aucun téléchargement'),
        findsOneWidget,
      );
      expect(find.text('Autres langues'), findsOneWidget);
      expect(
        find.text('change de version : nouveau téléchargement'),
        findsOneWidget,
      );
      // Le titre de la ligne donne la version et la qualité avant le groupe.
      expect(
        tester.getTopLeft(find.text('VOSTFR · 1080p').first).dy,
        lessThan(tester.getTopLeft(find.text('VOSTFR · 720p')).dy),
      );
    });
  });
}
