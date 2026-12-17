import 'package:drift/drift.dart'
    show BooleanExpressionOperators, ComparableExpr, OrderingTerm, innerJoin;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/continue_watching.dart';
import '../../shared/widgets/clay/clay_tappable.dart';
import '../../shared/widgets/media/smart_image.dart';
import '../../shared/widgets/nyanim_state.dart';
import '../home/home_controller.dart';
import '../library/library_screen.dart';
import '../library/reading.dart';

// La reprise de l’accueil exclut les épisodes terminés. Ne conserver ici que
// les lectures effectives : « tout marquer vu » enregistre une position nulle.
final finishedReadingsProvider = StreamProvider.autoDispose
    .family<List<ContinueWatchingItem>, bool>((ref, history) {
      final db = ref.watch(databaseProvider);
      final progress = db.episodeProgressTable;
      final episodes = db.cachedEpisodes;
      final anime = db.cachedAnimes;
      final query =
          db.selectOnly(progress).join([
              innerJoin(
                episodes,
                episodes.id.equalsExp(progress.episodeId),
                useColumns: false,
              ),
              innerJoin(
                anime,
                anime.id.equalsExp(progress.animeId),
                useColumns: false,
              ),
            ])
            ..addColumns([
              progress.animeId,
              progress.episodeId,
              progress.updatedAt,
              progress.progressSeconds,
              episodes.seasonNumber,
              episodes.episodeNumber,
              episodes.stillImageUrl,
              episodes.thumbnailUrl,
              anime.bannerImageUrl,
              anime.canonicalTitle,
              anime.titleFr,
              anime.titleRomaji,
              anime.kind,
            ])
            ..where(
              progress.isCompleted.equals(true) &
                  progress.isDeleted.equals(false) &
                  progress.progressSeconds.isBiggerThanValue(0),
            )
            ..orderBy([OrderingTerm.desc(progress.updatedAt)]);
      if (!history) query.limit(1);
      return query.watch().map(
        (rows) => rows.map((row) {
          final card = AnimeCard(
            id: row.read(progress.animeId)!,
            canonicalTitle: row.read(anime.canonicalTitle)!,
            titleFr: row.read(anime.titleFr),
            titleRomaji: row.read(anime.titleRomaji),
            kind: row.read(anime.kind)!,
            status: '',
          );
          return ContinueWatchingItem(
            animeId: card.id,
            episodeId: row.read(progress.episodeId)!,
            animeTitle: card.displayTitle,
            seasonNumber: row.read(episodes.seasonNumber)!,
            episodeNumber: row.read(episodes.episodeNumber)!,
            progressSeconds: row.read(progress.progressSeconds)!,
            updatedAt: row.read(progress.updatedAt)!,
            thumbnailUrl:
                row.read(episodes.stillImageUrl) ??
                row.read(episodes.thumbnailUrl),
            bannerImageUrl: row.read(anime.bannerImageUrl),
          );
        }).toList(),
      );
    });

class ProfileActivity extends ConsumerWidget {
  const ProfileActivity({super.key, this.history = false});
  final bool history;

  static void showHistory(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const FractionallySizedBox(
      heightFactor: .82,
      child: SafeArea(top: false, child: ProfileActivity(history: true)),
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(continueWatchingProvider);
    final finished = ref.watch(finishedReadingsProvider(history));
    final cards = ref.watch(libraryCardsProvider).valueOrNull;
    final ongoing = activity.valueOrNull ?? const <ContinueWatchingItem>[];
    final items = [
      for (final item in history ? ongoing : ongoing.take(1))
        (item: item, done: false),
      for (final item in finished.valueOrNull ?? const <ContinueWatchingItem>[])
        (item: item, done: true),
    ]..sort((a, b) => b.item.updatedAt.compareTo(a.item.updatedAt));
    final error = activity.hasError || finished.hasError;
    final text = Theme.of(context).textTheme;
    final header = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          history ? 'Historique' : 'Dernière lecture',
          style: text.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -.65,
          ),
        ),
        if (history)
          const CloseButton()
        else
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: context.palette.galleryAccent,
              padding: EdgeInsets.zero,
            ),
            onPressed: () => showHistory(context),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text('Historique')),
                Icon(Icons.chevron_right_rounded, size: 18),
              ],
            ),
          ),
      ],
    );
    final status = error
        ? NyanimState(
            title: 'Activité indisponible',
            message: 'Votre historique récent n’a pas pu être chargé.',
            compact: true,
            action: 'Réessayer',
            onAction: () {
              if (activity.hasError) ref.invalidate(continueWatchingProvider);
              if (finished.hasError) {
                ref.invalidate(finishedReadingsProvider(history));
              }
            },
          )
        : items.isNotEmpty
        ? null
        : activity.isLoading || finished.isLoading
        ? const LinearProgressIndicator()
        : const Text(
            'Rien de commencé pour l’instant. Votre première lecture apparaîtra ici.',
          );
    Widget row(int i) {
      final (:item, :done) = items[i];
      return _ReadingRow(
        item: item,
        done: done,
        card: cards?[item.animeId],
        history: history,
      );
    }

    if (history) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(
              child: ListView.builder(
                itemCount: items.length + (status == null ? 0 : 1),
                itemBuilder: (_, i) => i == items.length ? status : row(i),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (items.isNotEmpty) row(0),
        ?status,
        const SizedBox(height: Space.xs),
      ],
    );
  }
}

class _ReadingRow extends ConsumerWidget {
  const _ReadingRow({
    required this.item,
    required this.card,
    required this.done,
    required this.history,
  });
  final ContinueWatchingItem item;
  final AnimeCard? card;
  final bool done;
  final bool history;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final title = [
      item.animeTitle,
      if (card?.isMovie != true) item.episodeLabel(ref),
    ].join(' · ');
    final play = ClayTappable(
      semanticLabel: done ? 'Revoir' : 'Reprendre',
      hoverLift: 0,
      onTap: () {
        if (history) Navigator.pop(context);
        item.resume(context);
      },
      builder: (_, _, _) => ClipRRect(
        borderRadius: Radii.rSm,
        child: Stack(
          fit: StackFit.expand,
          children: [
            SmartImage(url: item.wideImageUrl ?? card?.bannerImageUrl),
            Center(
              child: CircleAvatar(
                radius: 17,
                backgroundColor: p.onAccent.withValues(alpha: .68),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                ),
              ),
            ),
            if (!done && item.remainingSeconds != null)
              Align(
                alignment: Alignment.bottomCenter,
                child: item.progressBar(context),
              ),
          ],
        ),
      ),
    );
    final narrow =
        MediaQuery.textScalerOf(context).scale(14) > 18 ||
        MediaQuery.sizeOf(context).width < 360;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: text.titleMedium?.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: Space.xxs),
        Text(
          done ? 'Terminé' : item.timeLabel,
          style: text.bodyMedium?.copyWith(fontSize: 13),
        ),
      ],
    );
    void open() {
      if (history) Navigator.pop(context);
      context.push('/catalog/${item.animeId}', extra: card);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
      child: Row(
        children: [
          SizedBox(
            width: narrow ? 72 : 115,
            height: narrow ? 52 : 67,
            child: play,
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: ClayTappable(
              hoverLift: 0,
              onTap: history ? open : () => item.resume(context),
              builder: (_, _, _) => details,
            ),
          ),
          IconButton(
            tooltip: 'Ouvrir la fiche',
            onPressed: open,
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    );
  }
}
