import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/continue_watching.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/shared/widgets/menu/context_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Sync extends Mock implements SyncRepository {}

class _Session extends Mock implements AccountSession {}

void main() {
  testWidgets(
    'le premier menu indique le favori et le statut, même après une modification distante',
    (t) async {
      final sync = _Sync();
      final changes = StreamController<List<UserAnimeState>>.broadcast();
      addTearDown(changes.close);
      when(sync.watchAnimeStates).thenAnswer((_) => changes.stream);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            syncRepositoryProvider.overrideWithValue(sync),
            accountSessionProvider.overrideWithValue(_Session()),
            continueWatchingProvider.overrideWith(
              (_) => Stream.value([
                ContinueWatchingItem(
                  animeId: 'b',
                  episodeId: 'ep',
                  animeTitle: 'b',
                  seasonNumber: 1,
                  episodeNumber: 3,
                  progressSeconds: 30,
                  updatedAt: DateTime.utc(2026),
                ),
              ]),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Row(
                children: [
                  for (final id in ['a', 'b'])
                    AnimeContextMenu(
                      card: AnimeCard(
                        id: id,
                        canonicalTitle: id,
                        kind: 'tv',
                        status: 'finished',
                      ),
                      child: Text(id),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      final state = UserAnimeState(
        animeId: 'b',
        status: WatchStatus.completed,
        isFavorite: true,
        episodesWatched: 12,
        totalWatchTimeSeconds: 2400,
        updatedAt: DateTime.utc(2026),
      );
      changes.add([state]);
      await t.pumpAndSettle();
      ContextMenuItem entry(String label) => t
          .widget<ContextMenuRegion>(find.byType(ContextMenuRegion).last)
          .entriesBuilder()
          .whereType<ContextMenuItem>()
          .singleWhere((e) => e.label == label);
      expect(entry('Favori').checked, isTrue);
      expect(entry('Reprendre').trailing, 'S01 · É03');
      expect(entry('Statut de suivi').trailing, 'Terminé');
      changes.add([state.copyWith(isDeleted: true)]);
      await t.pumpAndSettle();
      expect(entry('Favori').checked, isFalse);
      expect(entry('Statut de suivi').trailing, isNull);
      verify(sync.watchAnimeStates).called(1);
    },
  );
}
