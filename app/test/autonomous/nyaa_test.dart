import 'dart:async';
import 'dart:io';

import 'package:anima/data/sources/nyaa.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const _blue = Anime(
  id: 'blue',
  canonicalTitle: 'Blue Box',
  titleRomaji: 'Ao no Hako',
  kind: 'tv',
  status: 'releasing',
  seasons: [AnimeSeasonInfo(seasonNumber: 1, episodeCount: 25)],
  episodes: [],
);
const _episode = Episode(id: 'blue:2:10', seasonNumber: 2, episodeNumber: 10);
const _prefs = Preferences();

// Libellés observés sur le RSS public, empreintes synthétiques.
const _multi =
    'Blue Box S02E10 MULTi 1080p NF WEB-DL DDP5.1 H.265-Tsundere-Raws '
    '(VF, FRENCH, SUBFRENCH, VOSTFR, Ao no Hako Season 2, Blue Box Season 2)';
const _other =
    '[Judas] Ao no Hako (Blue Box) - S02E10 [1080p][HEVC x265 10bit]'
    '[Dual-Audio][Multi-Subs] (Weekly)';

String _item(
  String title,
  String key, {
  int seeds = 18,
  String size = '1.5 GiB',
  DateTime? published,
  String? guid,
}) =>
    '''
<item><title>$title</title><n:infoHash>${key * 40}</n:infoHash>
${guid == null ? '' : '<guid>$guid</guid>'}
${published == null ? '' : '<pubDate>${HttpDate.format(published).replaceFirst('GMT', '-0000')}</pubDate>'}
<n:seeders>$seeds</n:seeders><n:leechers>4</n:leechers><n:size>$size</n:size></item>''';

NyaaClient _client(
  FutureOr<String?> Function(Uri uri) feed, {
  Future<Map<int, int>> Function(String, int)? seasonStarts,
}) {
  final dio = Dio(BaseOptions(baseUrl: 'https://account.invalid/'));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        final items = await feed(options.uri);
        if (items == null) {
          handler.reject(DioException(requestOptions: options));
          return;
        }
        handler.resolve(
          Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: options.uri.path.startsWith('/view/')
                ? items
                : options.uri.queryParameters.containsKey('p')
                ? '<table class="torrent-list"><tbody>$items</tbody></table>'
                : '<rss xmlns:n="https://nyaa.si/xmlns/nyaa"><channel>$items</channel></rss>',
          ),
        );
      },
    ),
  );
  return NyaaClient(dio, seasonStarts: seasonStarts);
}

AnimeCard _card(
  String id,
  String title, {
  String? alias,
  int? year,
  bool movie = false,
  int? count,
}) => AnimeCard(
  id: id,
  canonicalTitle: title,
  titleEnglish: alias,
  kind: movie ? 'movie' : 'tv',
  status: 'releasing',
  seasonYear: year,
  episodeCount: count,
);

HomeSection _calendar(Map<AnimeCard, int> entries, DateTime aired) =>
    HomeSection(
      key: 'latest_episodes',
      title: 'Derniers épisodes sortis',
      items: entries.keys.toList(),
      episodeNumbers: {for (final e in entries.entries) e.key.id: e.value},
      airedAt: {for (final card in entries.keys) card.id: aired},
    );

String _row(String title, DateTime date, int id) =>
    '''<tr><td>
<a href="/view/$id#comments" title="Comments">3</a>
<a href="/view/$id" title="$title">titre tronqué</a>
</td><td data-timestamp="${date.millisecondsSinceEpoch ~/ 1000}"></td></tr>''';

Future<BroadcastNumbering?> _unknown(String id) async => null;

void main() {
  final now = DateTime.fromMillisecondsSinceEpoch(
    DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
    isUtc: true,
  );
  DateTime ago(int hours) => now.subtract(Duration(hours: hours));
  final card = _card(
    'anilist:1',
    'Ao no Hako 2nd Season',
    alias: 'Blue Box Season 2',
    count: 12,
  );
  final conan = _card('anilist:2', 'Case Closed');

  const fool = Anime(
    id: 'fool',
    canonicalTitle: 'Fool Night',
    titleNative: 'フールナイト',
    kind: 'ona',
    status: 'finished',
    seasonYear: 2026,
    numberOfEpisodes: 12,
    episodes: [],
  );
  const seventh = Episode(id: 'fool:s1:e7', seasonNumber: 1, episodeNumber: 7);
  final foolCard = _card('fool', 'Fool Night', year: 2026, count: 12);
  String details(String key, String text) =>
      '<div>Info hash:</div><div><kbd>${key * 40}</kbd></div><div id="torrent-description">$text</div>';

  test('alias complets, saisons compactes et séparateurs de titres', () async {
    final client = _client(
      (_) => [
        'Blue Box / Ao no Hako 2x10',
        'Ao no Hako | Blue Box S2 EP10',
        'Another S02E10 1080p (VOSTFR, Ao no Hako 2nd Season) [AB012345]',
        'Another S02E10 1080p (VOSTFR, Ao no Hako 3rd Season)',
        'Another S02E10 1080p (VOSTFR, Blue Box Season 2 Extra)',
        'Blue Box 1x10',
        'Blue Box / Ao no Hako 2x11',
        'Blue Box Extra | Another S02E10',
      ].indexed.map((e) => _item('${e.$2} VOSTFR', '${e.$1}')).join(),
    );
    final result = await client.sources(_blue, _episode, _prefs);
    expect(
      result.candidates.map((s) => s.infoHash[0]),
      unorderedEquals(['0', '1', '2']),
    );
    expect(await client.available([card], _unknown), {card.id});
  });

  test(
    'requêtes groupées avec romanisation longue et repères sans zéro',
    () async {
      const show = Anime(
        id: 'show',
        canonicalTitle: 'Titre français',
        titleRomaji: 'Mahō Shōjo Season 2',
        kind: 'tv',
        status: 'finished',
        episodes: [],
      );
      final requests = <Uri>[];
      final client = _client((uri) {
        requests.add(uri);
        final query = uri.queryParameters['q']!;
        if (!query.contains('"Mahou Shoujo"')) return '';
        if (query.contains('S2E07') || query.contains('vostfr|subfrench')) {
          return _item('Mahou Shoujo S2E07 SUBFRENCH', 'a') +
              _item('Mahou Shoujo Extra S2E07 VOSTFR', 'b') +
              _item('Mahou Shoujo S2E17 VOSTFR', 'c');
        }
        return '';
      });
      final result = await client.sources(show, seventh, _prefs);
      expect(result.candidates.map((s) => s.infoHash[0]), ['a']);
      expect(result.defaultSource?.releaseGroup, 'Tsundere-Raws');
      expect(requests, hasLength(2));
      expect(
        await client.available([
          const AnimeCard(
            id: 'show',
            canonicalTitle: 'Titre français',
            titleRomaji: 'Mahō Shōjo Season 2',
            kind: 'tv',
            status: 'finished',
          ),
        ], _unknown),
        {'show'},
      );
    },
  );

  test(
    'une partie ou un spécial après les tags ne désigne pas la saison complète',
    () async {
      final client = _client(
        (_) =>
            _item('Blue Box S02 1080p VOSTFR [Part 1]', 'a') +
            _item('Blue Box S02 1080p VOSTFR [OVA]', 'b') +
            _item('Blue Box S02 1080p VOSTFR [E01-09]', 'c') +
            _item('Blue Box S02E10 1080p VOSTFR [Special]', 'd'),
      );
      expect(
        (await client.sources(_blue, _episode, _prefs)).candidates,
        isEmpty,
      );
      expect(await client.available([card], _unknown), isEmpty);
    },
  );

  test(
    'double numérotation seulement si les deux valeurs concordent',
    () async {
      final client = _client(
        (_) =>
            [
                  'Blue Box S02E10 (35)',
                  'Blue Box S02E10 [EP035]',
                  'Blue Box S02E10 (36)',
                  'Blue Box S02E09 (35)',
                  'Blue Box S02E35',
                  'Blue Box EP10',
                  'Blue Box EP35.5',
                  'Blue Box S02E10 + E11',
                  'Blue Box EP035',
                ].indexed
                .map(
                  (e) => _item('${e.$2} VOSTFR', '${e.$1}', published: ago(1)),
                )
                .join(),
      );
      final exact = await client.sources(_blue, _episode, _prefs);
      expect(
        exact.candidates.map((s) => s.infoHash[0]),
        unorderedEquals(['0', '1', '8']),
      );
      final calendar = _calendar({card: 10}, ago(2));
      expect((await client.published(calendar, _unknown)).items, isEmpty);
      expect(await client.available([card], _unknown), isEmpty);
      Future<BroadcastNumbering?> mapping(String id) async {
        final n = int.parse(id.split(':e').last);
        return (season: 2, episode: n, absolute: n + 25);
      }

      expect((await client.published(calendar, mapping)).episodeNumbers, {
        card.id: 10,
      });
      expect(await client.available([card], mapping), {card.id});
    },
  );

  test(
    'partie française, alias court et saison vérifiée à la lecture',
    () async {
      const show = Anime(
        id: 'part',
        canonicalTitle: 'Blue Box Saison 2 Partie 2',
        titleRomaji: 'Ao no Hako',
        kind: 'tv',
        status: 'finished',
        episodes: [],
      );
      final part = _card(show.id, show.canonicalTitle, alias: show.titleRomaji);
      final client = _client(
        (_) => [
          'Ao no Hako S01E07',
          'Ao no Hako S02E07',
          'Blue Box S02E19',
          'Blue Box S02 Part 2 E19',
          'Blue Box S02 Part 1 E19',
          'Blue Box S02 Part 2 E07',
          'Blue Box S02 Part 2',
          'Blue Box EP44',
        ].indexed.map((e) => _item('${e.$2} VOSTFR', '${e.$1}')).join(),
      );
      expect(await client.available([part], _unknown), isEmpty);
      expect((await client.sources(show, seventh, _prefs)).candidates, isEmpty);
      expect(
        (await client.sources(
          show,
          seventh,
          _prefs,
          numbering: (season: 1, episode: 7, absolute: 7),
        )).candidates,
        isEmpty,
      );
      final exact = await client.sources(
        show,
        seventh,
        _prefs,
        numbering: (season: 2, episode: 19, absolute: 44),
      );
      expect(
        exact.candidates.map((s) => s.infoHash[0]),
        unorderedEquals(['2', '3', '7']),
      );
    },
  );

  test(
    'un alias contradictoire ne peut pas imposer une autre saison',
    () async {
      const show = Anime(
        id: 'show',
        canonicalTitle: 'Blue Box Season 2',
        titleEnglish: 'Blue Box',
        titleRomaji: 'Ao no Hako 3rd Season',
        kind: 'tv',
        status: 'finished',
        numberOfSeasons: 1,
        episodes: [],
      );
      final client = _client((_) => _item('Blue Box S02E07 VOSTFR', 'a'));
      expect(
        (await client.sources(
          show,
          seventh,
          _prefs,
          numbering: (season: 2, episode: 7, absolute: 32),
        )).candidates,
        isEmpty,
      );
    },
  );

  test(
    'un sous-titre après la saison exige une correspondance de diffusion',
    () async {
      const show = Anime(
        id: 'arc',
        canonicalTitle: 'Blue Box Season 2 - New Arc',
        kind: 'tv',
        status: 'finished',
        numberOfSeasons: 1,
        episodes: [],
      );
      final client = _client((_) => _item('Blue Box S02E07 VOSTFR', 'a'));
      expect((await client.sources(show, seventh, _prefs)).candidates, isEmpty);
      expect(
        await client.available([_card(show.id, show.canonicalTitle)], _unknown),
        isEmpty,
      );
      final exact = await client.sources(
        show,
        seventh,
        _prefs,
        numbering: (season: 2, episode: 7, absolute: 32),
      );
      expect(exact.defaultSource?.infoHash, 'a' * 40);
    },
  );

  test(
    'les preuves arrivent avant le flux lent, une seule fois et sans homonyme',
    () async {
      final slow = Completer<String>();
      final first = Completer<void>();
      final partials = <Set<String>>[];
      final client = _client((uri) {
        final query = uri.queryParameters['q']!;
        if (query.contains('multi')) return '';
        if (query.contains('Case Closed')) return slow.future;
        return _item('Twin (2000) VOSTFR', 'a');
      });
      final lookup = client.availableProgressive(
        [
          _card('old', 'Twin', movie: true, year: 2000),
          _card('new', 'Twin', movie: true, year: 2020),
          conan,
        ],
        _unknown,
        onPartial: (ids) async {
          partials.add(ids);
          if (!first.isCompleted) first.complete();
        },
      );
      await first.future.timeout(const Duration(seconds: 2));
      expect(partials, [
        {'old'},
      ]);
      slow.complete(
        _item('Twin VOSTFR', 'b') + _item('Case Closed EP123 VOSTFR', 'c'),
      );
      expect(await lookup, {'old', conan.id});
      expect(partials, [
        {'old'},
        {conan.id},
      ]);
    },
  );

  test('file partagée, promotion des doublons interactifs et trois accès au maximum', () async {
    final full = Completer<void>();
    final next = Completer<void>();
    final gates = List.generate(3, (_) => Completer<void>());
    final calls = <String>[];
    var active = 0, peak = 0;
    final client = _client((uri) async {
      final q = uri.queryParameters['q']!;
      final i = calls.length;
      calls.add(q);
      active++;
      if (active > peak) peak = active;
      if (i == 2) full.complete();
      if (i == 3) next.complete();
      if (i < 3) await gates[i].future;
      active--;
      return _item('Case Closed EP123 VOSTFR', 'c');
    });
    final background = client.available([
      for (var i = 0; i < 40; i++) _card('id$i', 'Series $i'),
    ], _unknown);
    await full.future.timeout(const Duration(seconds: 2));
    final queued = client.available([conan], _unknown);
    final promoted = client.availableProgressive(
      [conan],
      _unknown,
      interactive: true,
      onPartial: (_) async {},
    );
    final episode = client.sources(_blue, _episode, _prefs);
    gates.first.complete();
    await next.future.timeout(const Duration(seconds: 2));
    gates[1].complete();
    gates[2].complete();
    await Future.wait([background, queued, promoted, episode]);
    expect(peak, 3);
    expect(calls[3], contains('Case Closed'));
    expect(calls[4], contains('Blue Box'));
    expect(calls.where((q) => q.contains('Case Closed')), hasLength(1));
  });

  test(
    'flux groupé réutilisé pour le bon épisode et les autres groupes',
    () async {
      final client = _client((uri) {
        final q = uri.queryParameters['q']!;
        if (q.contains('Fool Night') && q.contains('Case Closed')) {
          return _item('[Fans] Fool Night S01E06-08 VOSTFR', 'a');
        }
        return _item('[Team] Fool Night S01E07 VF', 'b');
      });
      expect(await client.available([foolCard, conan], _unknown), {'fool'});
      final result = await client.sources(fool, seventh, _prefs);
      expect(
        result.candidates.map((s) => s.infoHash[0]),
        unorderedEquals(['a', 'b']),
      );
      const ninth = Episode(
        id: 'fool:s1:e9',
        seasonNumber: 1,
        episodeNumber: 9,
      );
      expect((await client.sources(fool, ninth, _prefs)).candidates, isEmpty);
    },
  );

  test(
    'titres chiffrés, saisons françaises et lots avec bornes explicites',
    () async {
      const show = Anime(
        id: 'mob',
        canonicalTitle: 'Mob Psycho 100 (TV) - 2ème Saison',
        kind: 'tv',
        status: 'finished',
        numberOfSeasons: 1,
        episodes: [],
      );
      final client = _client((uri) {
        if (!uri.queryParameters['q']!.contains('"Mob Psycho 100"')) return '';
        return _item(
              '[Fans] Mob Psycho 100 Saison 2 - Épisodes 01 à 10 VOSTFR',
              'a',
            ) +
            _item('[Team] Mob Psycho 100 S02 [Batch 05-09] SUBFRENCH', 'b') +
            _item('Mob Psycho 100 S02 [Batch 08-12] VOSTFR', 'c') +
            _item('Mob Psycho 100 S01 VOSTFR', 'd') +
            _item('Mob Psycho 100 S02E01-S03E12 VOSTFR', 'e');
      });
      expect(
        await client.available([_card(show.id, show.canonicalTitle)], _unknown),
        {'mob'},
      );
      final result = await client.sources(show, seventh, _prefs);
      expect(result.seasonNumber, 2);
      expect(
        result.candidates.map((s) => s.infoHash[0]),
        unorderedEquals(['a', 'b']),
      );
      expect(
        result.candidates.every((s) => !s.flags.contains('unbounded_batch')),
        isTrue,
      );
    },
  );

  test('Fool Night : lot S01 sans numéro, VF et alternatives dans le flux français partagé', () async {
    var french = 0;
    final client = _client((uri) {
      if (uri.queryParameters.containsKey('u')) return '';
      final q = uri.queryParameters['q']!;
      if (q.contains('vostfr|subfrench')) {
        french++;
        return _item(
              'Fool Night S01 MULTi AD 1080p NF WEB-DL DDP5.1 x264-Tsundere-Raws (VF, FRENCH, SUBFRENCH, VOSTFR)',
              'a',
            ) +
            _item('[Fans] Fool Night S01 (2026) SUBFRENCH 720p', 'b') +
            _item('[Fans] Fool Night S01 (2001) VOSTFR', 'c') +
            _item('Fool Night S01 VOSTFR', 'd', published: DateTime.utc(2002)) +
            _item('Fool Night S01 Part 2 VOSTFR', 'e');
      }
      return _item('Fool Night S01E01-12 VF', 'f');
    });
    for (final n in [1, 7, 12]) {
      final result = await client.sources(
        fool,
        Episode(id: '$n', seasonNumber: 1, episodeNumber: n),
        _prefs,
      );
      expect(
        result.candidates.map((s) => s.infoHash[0]),
        unorderedEquals(['a', 'b', 'f']),
      );
      expect(result.defaultSource?.releaseGroup, 'Tsundere-Raws');
      expect(result.defaultSource?.flags, contains('unbounded_batch'));
    }
    expect(french, 1);
  });

  test('Fool Night : preuves de pistes par fiche, partagées entre disponibilité et épisodes', () async {
    final views = <String>[];
    final client = _client((uri) {
      if (uri.path.startsWith('/view/')) {
        views.add(uri.path);
        return switch (uri.path) {
          '/view/2190740' => details(
            'a',
            '- `Audio Info:`\n**Japanese** (EAC3_[NF]) | EAC3\n\n- `Subtitles Info:`\n**English** (English_[NF]) | ASS\n**French** (French_[NF]) | ASS',
          ),
          '/view/2190607' => details(
            'b',
            '**Audio:** Japanese, English, French *(Opus 2.0)*\n**Subtitles:** English, French, French (Forced), Japanese',
          ),
          '/view/2190545' => details(
            'c',
            '* `Audios (2):` **Japanese**, DDP │ **English**, DDP\n* `Subtitles (33):` **English**, SRT │ **French**, SRT',
          ),
          _ => null,
        };
      }
      if (uri.queryParameters.containsKey('u')) return '';
      final q = uri.queryParameters['q']!;
      if (!q.contains('multi') && !q.contains('batch')) return '';
      return _item(
            '[Erai-raws] Fool Night - 01 ~ 12 [1080p NF WEB-DL HEVC EAC3][MultiSub] [BATCH]',
            'a',
            guid: 'https://nyaa.si/view/2190740',
          ) +
          _item(
            '[Trix] Fool Night S01 1080p NF WEB-DL Opus2.0 AV1 (Multi-Audio / Dual-Audio, Multi-Subs) (Season S1) (Batch)',
            'b',
            guid: 'https://nyaa.si/view/2190607',
          ) +
          _item(
            'Fool Night S01 1080p NF WEB-DL DUAL DDP5.1 H.264-VARYG (Dual-Audio, Multi-Subs, Batch)',
            'c',
            guid: 'https://nyaa.si/view/2190545',
          );
    });
    expect(await client.available([foolCard], _unknown), {'fool'});
    final result = await client.sources(
      fool,
      seventh,
      const Preferences(preferredLangs: ['vf']),
    );
    expect(result.defaultSource?.releaseGroup, 'Trix');
    expect(result.defaultSource?.audioLangs, ['ja', 'fr']);
    expect(
      result.candidates
          .where((s) => s.languageKind == 'vostfr')
          .map((s) => s.releaseGroup),
      unorderedEquals(['Erai-raws', 'VARYG']),
    );
    expect(views, hasLength(3));
  });

  test('MULTI : pas de preuve hors fiche, sans VO, forcés seuls, empreinte incohérente ou autre origine', () async {
    final views = <String>[];
    final client = _client((uri) {
      if (uri.path.startsWith('/view/')) {
        views.add(uri.toString());
        return switch (uri.path) {
          '/view/1' =>
            '${details('a', 'Audio: Japanese\nSubtitles: English, French [Forced], French (Dubtitle)')}<p>Subtitles: French</p>',
          '/view/2' => details('b', 'Audio: English\nSubtitles: French'),
          '/view/3' => details('e', 'Audio: Japanese\nSubtitles: French'),
          _ => null,
        };
      }
      return [
        for (final (i, key) in ['a', 'b', 'c', 'd', 'e'].indexed)
          _item(
            'Fool Night S01 1080p Multi-Subs',
            key,
            guid: 'https://${i == 4 ? 'evil.test' : 'nyaa.si'}/view/${i + 1}',
          ),
        _item('Other Night S01 MULTI', 'f', guid: 'https://nyaa.si/view/6'),
      ].join();
    });
    expect((await client.sources(fool, seventh, _prefs)).totalSources, 0);
    expect(
      views,
      unorderedEquals([for (var i = 1; i <= 4; i++) 'https://nyaa.si/view/$i']),
    );
  });

  test('films : variantes Blu-Ray, version, alias et repli francophone après saturation', () async {
    const film = Anime(
      id: 'film',
      canonicalTitle: 'Suzume',
      titleRomaji: 'Suzume no Tojimari',
      kind: 'movie',
      status: 'finished',
      seasonYear: 2022,
      episodes: [],
    );
    final client = _client(
      (uri) => uri.queryParameters['q']!.contains('vostfr|subfrench')
          ? _item(
                  '[Trix] Suzume no Tojimari (2022) v2 [Dual Audio] (BD 2160p HDR AV1) [Multi Subs] (VF/VOSTFR)',
                  'a',
                ) +
                _item(
                  '[@Maitre_Anonyme] Suzume (2022) [Blu-Ray JPN 2160p-HEVC VOSTFR / English Sub]',
                  'b',
                ) +
                _item('[Fans] Suzume 2 (2022) VOSTFR', 'c') +
                _item('[Fans] Suzume (2021) VOSTFR', 'd')
          : _item('Suzume S01E01 VOSTFR', 'e') +
                _item(
                  'Suzume (2022) 1080p WEB x264 AAC -Tsundere-Raws (CR) (Multi-Subs, VOSTFR, Suzume no Tojimari)',
                  'f',
                ),
    );
    final result = await client.sources(film, seventh, _prefs);
    expect(
      result.candidates.map((s) => s.infoHash[0]),
      unorderedEquals(['a', 'b', 'f']),
    );
  });

  test('saison sur deux années : conserver sa date de début et distinguer les homonymes', () async {
    final show = Anime(
      id: 'series',
      canonicalTitle: 'Echo',
      kind: 'tv',
      status: 'finished',
      seasonYear: 2010,
      numberOfSeasons: 2,
      episodes: [
        Episode(
          id: 's2:e1',
          seasonNumber: 2,
          episodeNumber: 1,
          airDate: DateTime.utc(2022, 12),
        ),
      ],
    );
    final client = _client(
      (_) =>
          _item('Echo S02 (2022) VOSTFR', 'a') +
          _item('Echo S02 (2010) VOSTFR', 'b') +
          _item('Echo S02 (2023) VOSTFR', 'c') +
          _item('Echo S02 VOSTFR', 'd', published: DateTime.utc(2015)) +
          _item('Echo S02 (2022) VOSTFR', 'e', published: DateTime.utc(2025)),
    );
    final result = await client.sources(
      show,
      Episode(
        id: 's2:e7',
        seasonNumber: 2,
        episodeNumber: 7,
        airDate: DateTime.utc(2023, 2),
      ),
      _prefs,
    );
    expect(
      result.candidates.map((s) => s.infoHash[0]),
      unorderedEquals(['a', 'e']),
    );
    expect(
      await client.available([
        _card('old', 'Echo Season 2', year: 2014),
        _card('new', 'Echo Season 2', year: 2022),
      ], _unknown),
      {'old', 'new'},
    );
  });

  test(
    'une VOSTFR confirmée reste disponible en économie de données',
    () async {
      final client = _client(
        (uri) => uri.path.startsWith('/view/')
            ? details(
                'a',
                '- **Audio:** Japanese @ 640kbps, English @ 640kbps\n- **Subtitles:** English, English [Forced], French, German',
              )
            : _item(
                '[ToonsHub] Fool Night S01 1080p NF WEB-DL DUAL DDP5.1 H.264 (Dual-Audio, Multi-Subs) [BATCH]',
                'a',
                guid: 'https://nyaa.si/view/2190538',
              ),
      );
      expect(await client.available([foolCard], _unknown), {'fool'});
      final result = await client.sources(
        fool,
        seventh,
        const Preferences(dataSaver: true),
      );
      expect(result.defaultSource?.languageKind, 'vostfr');
    },
  );

  test('une saison isolée confirme la série seulement après vérification de l’épisode', () async {
    final client = _client(
      (_) => _item('Bleach S03E11 VOSTFR', 'a'),
      seasonStarts: (_, _) async => {1: 1, 2: 21, 3: 42},
    );
    final cards = [_card('anilist:269', 'Bleach', count: 366)];
    Future<Set<String>> check(int episode) => client.available(
      cards,
      (id) async => switch (id) {
        'anilist:269:s1:e1' => (season: 1, episode: 1, absolute: 1),
        'anilist:269:s1:e52' => (season: 3, episode: episode, absolute: 52),
        _ => null,
      },
    );
    expect(await check(11), {'anilist:269'});
    expect(await check(12), isEmpty);
  });

  test(
    'une partie de Bleach se retrouve par sa plage vérifiée en saison 17',
    () async {
      final part = _card(
        'part',
        'BLEACH: Sennen Kessen-hen - Ketsubetsu-tan',
        alias: 'BLEACH: Thousand-Year Blood War - The Separation',
        count: 13,
        year: 2023,
      );
      final client = _client(
        (uri) => uri.queryParameters['q'] == '"BLEACH" S17E14'
            ? _item(
                'Bleach - Thousand-Year Blood War (2023) - Partie 02 - S17E14-26 (MULTi-FRENCH/VOSTFR) BDrip 1080p',
                'a',
              )
            : _item('Bleach S17E50 VOSTFR', 'b'),
      );
      expect(
        await client.available([
          part,
        ], (id) async => (season: 17, episode: 14, absolute: 380)),
        {'part'},
      );
      final versions = await client.sources(
        Anime(
          id: part.id,
          canonicalTitle: part.canonicalTitle,
          titleEnglish: part.titleEnglish,
          numberOfSeasons: 1,
          seasonYear: 2023,
          kind: 'tv',
          status: 'finished',
          episodes: const [],
        ),
        const Episode(id: 'part:s1:e13', seasonNumber: 1, episodeNumber: 13),
        _prefs,
        numbering: (season: 17, episode: 26, absolute: 392),
      );
      expect(versions.defaultSource?.infoHash, 'a' * 40);
      expect(versions.defaultSource?.flags, contains('season_start:14'));
    },
  );

  test(
    'les intégrales anciennes sont partagées entre découverte et épisodes',
    () async {
      for (final (title, count, release) in [
        (
          'Black Clover',
          170,
          '[Erai-raws] Black Clover (TV) - 001 ~ 170 [1080p][BATCH][Multiple Subtitle] [ENG][POR-BR][SPA-LA][FRE][GER]',
        ),
        ('Bleach', 366, 'Bleach INTÉGRALE - 001 ~ 366 VOSTFR [BD 1080p] -EDC'),
      ]) {
        final show = Anime(
          id: 'original',
          canonicalTitle: title,
          kind: 'tv',
          mediaType: 'movie', // ancien classement avant correction du type
          status: 'finished',
          numberOfEpisodes: count,
          episodes: const [],
        );
        var requests = 0;
        final client = _client((uri) {
          if (uri.queryParameters['q'] != '"$title" $count') {
            return _item('$title S17E42 VOSTFR', 'f');
          }
          requests++;
          return _item(release, 'a') +
              _item('$title 001-$count MULTI [FRE]', 'b') +
              _item('$title 001-$count [Multiple Subtitle][ENG][GER]', 'c') +
              _item('$title 001-$count [Multiple Subtitle][FRE] VF', 'd');
        });
        expect(
          await client.available([
            _card('original', title, count: count),
          ], _unknown),
          {'original'},
        );
        for (final n in [for (var i = 1; i <= 20; i++) i, 52, count]) {
          final versions = await client.sources(
            show,
            Episode(id: 'e$n', seasonNumber: 1, episodeNumber: n),
            _prefs,
            numbering: title == 'Bleach' && n == 52
                ? (season: 3, episode: 11, absolute: 52)
                : null,
          );
          final source = versions.defaultSource;
          expect(source?.infoHash, 'a' * 40);
          expect(source?.languageKind, 'vostfr');
          expect(source?.flags, contains('absolute_batch'));
          expect(
            versions.candidates.where((s) => s.languageKind != 'vf'),
            hasLength(1),
          );
          expect(versions.absoluteNumber, n);
        }
        expect(requests, 1);
      }
    },
  );

  test(
    'la résolution retrouve les variantes de ponctuation des titres longs',
    () async {
      const show = Anime(
        id: 'g',
        canonicalTitle: 'Tensei Goblin Dakedo Shitsumon Aru?',
        titleEnglish: "So What's Wrong with Getting Reborn as a Goblin?",
        kind: 'tv',
        status: 'releasing',
        episodes: [],
      );
      const ep = Episode(id: 'g:s1:e11', seasonNumber: 1, episodeNumber: 11);
      final client = _client(
        (uri) =>
            uri.queryParameters['q']!.contains(
              '"So Whats Wrong with Getting Reborn as a Goblin"',
            )
            ? _item(
                'So Whats Wrong with Getting Reborn as a Goblin S01E11 SUBFRENCH 1080p',
                'a',
              )
            : '',
      );
      expect((await client.sources(show, ep, _prefs)).totalSources, 1);
    },
  );

  test('les références RSS et HTML exactes restent lisibles si la recherche ciblée est vide', () async {
    final client = _client((uri) {
      if (uri.queryParameters.containsKey('q')) return '';
      if (uri.queryParameters.containsKey('p')) {
        return _row('Blue Box S02E10 VOSTFR 720p', ago(3), 42).replaceFirst(
          '</td>',
          '<a href="magnet:?xt=urn:btih:${'b' * 40}"></a></td>',
        );
      }
      return _item(_multi, 'a', published: ago(2)) +
          _item('Blue Box S02E09 VOSTFR', 'c', published: ago(4));
    });
    await client.published(
      _calendar({_card(_blue.id, 'Blue Box Season 2'): 10}, ago(5)),
      _unknown,
    );
    const ep = Episode(id: 'blue:s1:e10', seasonNumber: 1, episodeNumber: 10);
    final sources = await client.sources(
      _blue,
      ep,
      _prefs,
      numbering: (season: 2, episode: 10, absolute: 35),
    );
    expect(
      sources.candidates.map((s) => s.infoHash[0]),
      unorderedEquals(['a', 'b']),
    );
  });

  test('sorties du compte : retard, doublons, ordre de première publication et page HTML ancienne', () async {
    final requests = <Uri>[];
    final client = _client((uri) {
      requests.add(uri);
      if (uri.queryParameters['p'] != null) {
        return _row('Ao no Hako S02E11 VOSTFR 720p', ago(5), 10) +
            _row('Blue Box S02E12 VOSTFR', ago(169), 9);
      }
      if (uri.queryParameters['u'] != 'Tsundere-Raws') {
        return _item(
          '[Tsundere-Raws] Blue Box S02E12 VOSTFR',
          'f',
          published: ago(1),
        );
      }
      return _item('Blue Box S02E12 VF', 'a', published: ago(1)) +
          _item('Blue Box S02E12 MULTi 1080p', 'b', published: ago(1)) +
          _item(_multi.replaceFirst('E10', 'E11'), 'c', published: ago(2)) +
          _item(
            'Detective Conan EP1223 SUBFRENCH 1080p (VOSTFR, Case Closed)',
            'd',
            published: ago(4),
          );
    });
    final result = await client.published(
      _calendar({card: 12, conan: 1223}, ago(6)),
      _unknown,
    );
    expect(result.episodeNumbers[card.id], 11);
    expect(result.episodeNumbers[conan.id], 1223);
    expect(result.items, [conan, card]);
    expect(result.airedAt, {card.id: ago(5), conan.id: ago(4)});
    expect(requests.map((u) => u.query), [
      'page=rss&c=1_0&u=Tsundere-Raws',
      'c=1_0&u=Tsundere-Raws&p=2',
    ]);
  });

  test('sorties : ni pack, film, homonyme, numéro ambigu, ancien envoi, date absente ou future', () async {
    final client = _client(
      (_) =>
          [
                'Blue Box S01E12',
                'Blue Box S02E01-12',
                'Blue Box S02',
                'Blue Box S02E12 [Batch]',
                'Blue Box S02E12.5',
                'Blue Box S02E13',
                'Blue Box S02E10',
                'Blue Box EP12',
                'Blue Box Extra S02E12',
                'Blue Box S02E12 + 13',
                'Suzume S01E01',
                'Echo S01E12',
              ].indexed
              .map(
                (e) => _item(
                  '${e.$2} VOSTFR',
                  e.$1.toRadixString(16),
                  published: ago(1),
                ),
              )
              .join() +
          _item('Blue Box S02E12 VOSTFR', 'c', published: ago(-1)) +
          _item('Blue Box S02E12 VOSTFR', 'd') +
          _item('Blue Box S02E12 VOSTFR', 'e', published: ago(170)),
    );
    final result = await client.published(
      _calendar({
        card: 12,
        _card('film', 'Suzume', movie: true): 1,
        _card('a', 'Echo', year: 2000): 12,
        _card('b', 'Echo', year: 2026): 12,
      }, ago(3)),
      _unknown,
    );
    expect(result.items, isEmpty);
    expect(result.episodeNumbers, isEmpty);
    expect(result.airedAt, isEmpty);
  });

  test('sorties : le numéro local vérifié prime sur une réédition plus récente, même avec décalage', () async {
    final sequel = _card(
      'anilist:3',
      'Jujutsu Kaisen: The Culling Game Part 1',
    );
    final client = _client(
      (uri) => uri.queryParameters.containsKey('p')
          ? ''
          : _item('Jujutsu Kaisen S03E13 VOSTFR', 'a', published: ago(1)) +
                _item('Jujutsu Kaisen EP61 VOSTFR', 'b', published: ago(2)) +
                _item(
                  'Jujutsu Kaisen S03E14 MULTI (VF, SUBFRENCH)',
                  'c',
                  published: ago(3),
                ),
    );
    final result = await client.published(
      _calendar({sequel: 2}, ago(4)),
      (id) async => switch (id) {
        'anilist:3:s1:e2' => (season: 3, episode: 14, absolute: 61),
        'anilist:3:s1:e1' => (season: 3, episode: 13, absolute: 60),
        _ => null,
      },
    );
    expect(result.episodeNumbers, {sequel.id: 2});
    expect(result.airedAt, {sequel.id: ago(3)});
    for (final aired in [ago(-1), ago(169)]) {
      expect(
        (await client.published(_calendar({sequel: 2}, aired), _unknown)).items,
        isEmpty,
      );
    }
  });

  test(
    'sorties : panne initiale propagée, reprise et arrêt sur page répétée',
    () async {
      var calls = 0;
      final client = _client((uri) {
        if (++calls == 1) return null;
        if (uri.queryParameters.containsKey('p')) {
          return _row('Blue Box S02E11 VOSTFR', ago(2), 1);
        }
        return _item('Blue Box S02E12 VF', 'a', published: ago(1));
      });
      final calendar = _calendar({card: 12}, ago(3));
      await expectLater(
        client.published(calendar, _unknown),
        throwsA(isA<DioException>()),
      );
      expect((await client.published(calendar, _unknown)).episodeNumbers, {
        card.id: 11,
      });
      expect(calls, 4);
    },
  );

  test('sorties : les numéros locaux explicites ne déclenchent pas une requête par série', () async {
    final shows = {
      _card('a', 'Fiancé'): 3,
      card: 12,
      _card('b', 'Magic Knight Rayearth (2026)', year: 2026): 10,
    };
    final client = _client(
      (uri) => uri.queryParameters.containsKey('p')
          ? null
          : _item('Fiance S01E03 SUBFRENCH', 'a', published: ago(1)) +
                _item('Blue Box S02E12 VOSTFR', 'b', published: ago(2)) +
                _item(
                  'Magic Knight Rayearth (2026) S01E10 VOSTFR',
                  'c',
                  published: ago(3),
                ),
    );
    final ids = <String>[];
    final result = await client.published(_calendar(shows, ago(4)), (id) async {
      ids.add(id);
      return null;
    });
    expect(result.items, shows.keys.toList());
    expect(ids, isEmpty);
  });

  test('une partie de saison exige la correspondance, sans confondre ses premiers épisodes avec la partie précédente', () async {
    final part = _card(
      'anilist:4',
      'Mission: Yozakura Family Season 2 Part 2',
      count: 12,
    );
    final client = _client(
      (uri) => uri.queryParameters.containsKey('p')
          ? ''
          : _item(
              'Mission Yozakura Family S02E10 VOSTFR',
              'a',
              published: ago(1),
            ),
    );
    final calendar = _calendar({part: 10}, ago(2));
    expect((await client.published(calendar, _unknown)).items, isEmpty);
    expect(await client.available([part], _unknown), isEmpty);
    final correct = _client(
      (uri) => uri.queryParameters.containsKey('p')
          ? ''
          : _item(
              'Mission Yozakura Family S02E22 VOSTFR',
              'a',
              published: ago(1),
            ),
    );
    Future<BroadcastNumbering?> mapping(String id) async => (
      season: 2,
      episode: 12 + int.parse(id.split(':e').last),
      absolute: null,
    );
    expect((await correct.published(calendar, mapping)).episodeNumbers, {
      part.id: 10,
    });
    expect(await correct.available([part], mapping), {part.id});
    final anime = Anime(
      id: part.id,
      canonicalTitle: part.canonicalTitle,
      kind: 'tv',
      status: 'releasing',
      numberOfSeasons: 1,
      episodes: const [],
    );
    final ep = Episode(
      id: '${part.id}:s1:e10',
      seasonNumber: 1,
      episodeNumber: 10,
    );
    final playable = await correct.sources(
      anime,
      ep,
      _prefs,
      numbering: await mapping(ep.id),
    );
    expect(playable.defaultSource?.infoHash, 'a' * 40);
  });

  test('un numéro absolu associé à deux épisodes locaux est ambigu', () async {
    final client = _client(
      (uri) => uri.queryParameters.containsKey('p')
          ? ''
          : _item('Blue Box EP36 VOSTFR', 'a', published: ago(1)),
    );
    final result = await client.published(
      _calendar({card: 12}, ago(3)),
      (id) async => (season: 2, episode: 11, absolute: 36),
    );
    expect(result.items, isEmpty);
  });

  test('disponibilité groupée tous comptes : alias et saison exacts, film daté, lot, langues et bornes', () async {
    final requests = <Uri>[];
    final client = _client((uri) {
      requests.add(uri);
      if (uri.queryParameters.containsKey('u')) return '';
      return [
        '[Fans] Ao no Hako S02E10 SUBFRENCH',
        '[Fans] Suzume (2022) 1080p MULTi (VF, VOSTFR)',
        'Echo S01E01 VOSTA',
        'Echo S01E02 VF',
        'Echo S01E03 MULTi',
        'Echo Extra S01E04 VOSTFR',
        'Echo S01E32 VOSTFR',
        'Echo S02E01 VOSTFR',
        'Echo (2026) VOSTFR',
        'Nana S01E01-12 VOSTFR',
      ].indexed.map((e) => _item(e.$2, '${e.$1}')).join();
    });
    final result = await client.available([
      card,
      _card('first', 'Ao no Hako', count: 25),
      _card('old', 'Suzume', movie: true, year: 1991),
      _card('film', 'Suzume', movie: true, year: 2022),
      _card('echo', 'Echo', count: 12),
      _card('nana', 'Nana'),
    ], _unknown);
    expect(result, {card.id, 'film', 'nana'});
    expect(requests.length, lessThan(4));
    expect(requests.every((uri) => uri.queryParameters['u'] == null), isTrue);
    expect(
      requests.map((uri) => uri.queryParameters['q']).join(),
      contains('Ao no Hako'),
    );
  });

  test('disponibilité : absolu vérifié, jamais la saison précédente, le film ou un homonyme ambigu', () async {
    final client = _client(
      (_) =>
          _item('Blue Box EP35 VOSTFR', 'a') +
          _item('Blue Box S01E10 VOSTFR', 'b') +
          _item('Suzume S01E01 VOSTFR', 'c') +
          _item('Twin VOSTFR', 'd'),
    );
    final cards = [
      card,
      _card('film', 'Suzume', movie: true),
      _card('a', 'Twin', movie: true, year: 2000),
      _card('b', 'Twin', movie: true, year: 2020),
    ];
    expect(await client.available(cards, _unknown), isEmpty);
    expect(
      await client.available(
        cards,
        (id) async => switch (id) {
          'anilist:1:s1:e1' => (season: 2, episode: 1, absolute: 26),
          'anilist:1:s1:e10' => (season: 2, episode: 10, absolute: 35),
          _ => null,
        },
      ),
      {card.id},
    );
  });

  test('disponibilité : une panne globale reste relançable et les recherches restent groupées', () async {
    var calls = 0;
    var offline = true;
    final client = _client((_) {
      calls++;
      return offline ? null : _item('Case Closed EP1223 SUBFRENCH', 'a');
    });
    final cards = [
      conan,
      for (var i = 0; i < 29; i++) _card('id$i', 'Autre série $i'),
    ];
    await expectLater(
      client.available(cards, _unknown),
      throwsA(isA<DioException>()),
    );
    offline = false;
    expect(await client.available(cards, _unknown), {conan.id});
    expect(calls, lessThanOrEqualTo(12));
  });

  test('disponibilité : un lot de 50 cartes multilingues recherche chaque œuvre avant de compléter les alias', () async {
    final cards = [
      for (var i = 0; i < 50; i++)
        AnimeCard(
          id: '$i',
          canonicalTitle: 'Romaji title $i',
          titleEnglish: 'English title $i',
          titleNative: '日本語$i',
          kind: 'tv',
          status: 'releasing',
        ),
    ];
    final queries = <String>[];
    final client = _client((uri) {
      queries.add(uri.queryParameters['q']!);
      return '';
    });
    await client.available(cards, _unknown);
    expect(queries.length, lessThanOrEqualTo(12));
    for (final card in cards) {
      expect(queries.join(), contains('title ${card.id}"'));
    }
  });

  test('JJK : requête ciblée sur les films et titre finissant par zéro distinct de la série', () async {
    final series = _card('113415', 'Jujutsu Kaisen');
    final zero = _card('131573', 'Jujutsu Kaisen 0', movie: true, year: 2021);
    final hidden = _card(
      '192809',
      'Jujutsu Kaisen: Kaigyoku・Gyokusetsu',
      movie: true,
      year: 2025,
    );
    final client = _client((uri) {
      final q = uri.queryParameters['q']!;
      if (q.contains('"Jujutsu Kaisen"')) {
        return _item('Jujutsu Kaisen S02 VOSTFR', 'a');
      }
      return _item(
            'Jujutsu Kaisen 0 - VOSTFR v2 [BD 1080p Opus] (Darki)',
            'b',
          ) +
          _item(
            'JUJUTSU KAISEN Hidden Inventory Premature Death The Movie (2025) SUBFRENCH 1080p CR WEB-DL -Tsundere-Raws (VOSTFR, Multi Subs, Jujutsu Kaisen Kaigyoku Gyokusetsu)',
            'c',
          );
    });
    expect(await client.available([series, zero, hidden], _unknown), {
      zero.id,
      hidden.id,
    });
    final dated = _client(
      (_) => _item(
        '[Community] Jujutsu Kaisen 0 (2021) - Film [Multi (VOSTFR/FRENCH) BDrip 1080p x265]',
        'b',
      ),
    );
    expect(await dated.available([series, zero, hidden], _unknown), {zero.id});
  });

  test('disponibilité : ne pas résoudre les autres saisons si la première est certaine', () async {
    final first = _card('anilist:113415', 'Jujutsu Kaisen', count: 24);
    final client = _client(
      (_) =>
          _item('Jujutsu Kaisen S02E03 VOSTFR', 'a') +
          _item('Jujutsu Kaisen S01E03 VOSTFR', 'b'),
    );
    final ids = <String>[];
    expect(
      await client.available([first], (id) async {
        ids.add(id);
        return null;
      }),
      {first.id},
    );
    expect(ids, isEmpty);
  });

  test('découverte : alias imbriqués et inversion de lettres, sans résultats parasites', () async {
    final client = _client((uri) {
      final query = uri.queryParameters['q']!.toLowerCase();
      if (query.contains('jujustu') && !query.contains('|')) return '';
      return _item(
            'JUJUTSU KAISEN S02 MULTi 1080p H.264-Tsundere-Raws (VF, VOSTFR, JJK, Jujutsu Kaisen (TV), Jujutsu Kaisen S2)',
            'a',
          ) +
          _item('Autre Kaisen S01E11 VOSTFR', 'b');
    });
    for (final query in ['jujustu kaisen', 'JJK']) {
      expect(await client.discover(query), ['JUJUTSU KAISEN']);
    }
  });
  test(
    'la fiche de suite utilise S03E01 et EP48, jamais le film ni S01',
    () async {
      const show = Anime(
        id: 'anilist:172463',
        canonicalTitle: 'Jujutsu Kaisen: Shimetsu Kaiyuu - Zenpen',
        titleEnglish: 'Jujutsu Kaisen: The Culling Game Part 1',
        kind: 'tv',
        status: 'finished',
        numberOfSeasons: 1,
        episodes: [],
      );
      const ep = Episode(
        id: 'anilist:172463:s1:e1',
        seasonNumber: 1,
        episodeNumber: 1,
      );
      final client = _client((uri) {
        if (!uri.queryParameters['q']!.contains('S03E01')) return '';
        return _item(
              'JUJUTSU KAISEN S03E01 VOSTFR 1080p WEB x264 AAC -Tsundere-Raws (CR)',
              'a',
            ) +
            _item('JUJUTSU KAISEN 0 (2022) VOSTFR', 'b') +
            _item('Jujutsu Kaisen S01E01 VOSTFR', 'c') +
            _item('Jujutsu Kaisen EP48 VOSTFR', 'd');
      });
      final result = await client.sources(
        show,
        ep,
        _prefs,
        numbering: (season: 3, episode: 1, absolute: 48),
      );
      expect(result.candidates.map((c) => c.infoHash[0]).toSet(), {'a', 'd'});
      expect(result.seasonNumber, 3);
      expect(result.episodeId, ep.id);
    },
  );
  test('deux recherches simultanées puis une reprise partagent les deux flux et reclassent selon la langue', () async {
    var calls = 0;
    final client = _client((_) {
      calls++;
      return _item('[Fans] Blue Box S02E10 VOSTFR 720p', 'a') +
          _item('[Fans] Blue Box S02E10 VF 720p', 'b');
    });
    await Future.wait([
      for (var i = 0; i < 2; i++) client.sources(_blue, _episode, _prefs),
    ]);
    final vf = await client.sources(
      _blue,
      _episode,
      const Preferences(preferredLangs: ['vf']),
    );
    expect(vf.defaultSource?.languageKind, 'vf');
    expect(calls, 2);
  });
  test('un flux en panne ou vide reste relançable immédiatement', () async {
    var calls = 0;
    final client = _client((uri) {
      calls++;
      if (calls <= 2) return uri.queryParameters.containsKey('u') ? null : '';
      return _item(_multi, 'c');
    });
    expect(
      (await client.sources(_blue, _episode, _prefs)).defaultSource,
      isNull,
    );
    expect(
      (await client.sources(_blue, _episode, _prefs)).defaultSource,
      isNotNull,
    );
    expect(calls, 4);
  });
  test(
    'jamais de français déduit du fournisseur ou du seul mot MULTI',
    () async {
      final client = _client(
        (_) =>
            _item('[Tsundere-Raws] Blue Box S02E10 MULTI 1080p', 'a') +
            _item('[Team] Blue Box S02E10 VOSTA 1080p', 'b') +
            _item('[Fans] Blue Box S02E10 RAW 720p', 'c') +
            _item(_other, 'd'),
      );
      final result = await client.sources(_blue, _episode, _prefs);
      expect(result.defaultSource, isNull);
      expect(result.sourcesByResolution, isEmpty);
    },
  );
  test('VF seule si aucune VOSTFR, et inversement ; MULTI français explicite en dernier', () async {
    for (final (wanted, fallback) in [('vf', 'vostfr'), ('vostfr', 'vf')]) {
      final client = _client(
        (_) =>
            _item('[Fans] Blue Box S02E10 $fallback 720p', 'a') +
            _item(
              '[World] Blue Box S02E10 MULTI $fallback 1080p',
              'b',
              seeds: 500,
            ),
      );
      final result = await client.sources(
        _blue,
        _episode,
        Preferences(preferredLangs: [wanted]),
      );
      expect(result.defaultSource?.releaseGroup, 'Fans');
      expect(result.totalSources, 2);
      expect(
        result.sourcesByResolution['1080p']!.single.languageKind,
        fallback,
      );
    }
  });
  test(
    'RSS public, priorité au groupe, dédoublonnage par empreinte et magnet',
    () async {
      final requests = <Uri>[];
      final client = _client((uri) {
        requests.add(uri);
        if (uri.queryParameters['u'] != null) return _item(_multi, 'A');
        return _item(_other, 'b') +
            _item('[Team] Blue Box S02E10 VOSTFR 1080p', 'c', seeds: 500) +
            _item(_multi, 'a') +
            _item(_multi, 'z');
      });
      final result = await client.sources(_blue, _episode, _prefs);
      expect(
        requests.map((u) => u.queryParameters['u']),
        unorderedEquals(['Tsundere-Raws', null]),
      );
      for (final uri in requests) {
        expect(uri.origin, 'https://nyaa.si');
        expect(uri.queryParameters, containsPair('page', 'rss'));
        expect(uri.queryParameters['q'], contains('Blue Box'));
        expect(uri.queryParameters['q'], contains('Ao no Hako'));
      }
      expect(result.episodeId, _episode.id);
      expect(result.totalSources, 2);
      final source = result.defaultSource!;
      expect(source.releaseGroup, 'Tsundere-Raws');
      expect(source.infoHash, 'a' * 40);
      expect(source.isDefault, isTrue);
      expect(
        source.magnetUri,
        startsWith('magnet:?xt=urn:btih:${source.infoHash}'),
      );
      expect(Uri.parse(source.magnetUri).queryParameters['dn'], _multi);
      expect(source.sizeBytes, 1610612736);
      expect(source.seeders, 18);
      expect(source.leechers, 4);
      expect(source.videoCodec, 'h265');
      expect(source.audioCodec, 'eac3');
      expect(source.languageKind, 'multi');
      expect(source.supportsInlineLanguageSwitch, isTrue);
      expect(result.inlineAudioTracks, ['ja', 'fr']);
      expect(result.languagesRequiringSwitch, isEmpty);
      final variants = result.sourcesByResolution['1080p']!;
      expect(variants.where((s) => s.isDefault).single, same(source));
      expect(variants.last.releaseGroup, 'Team');
      expect(variants.last.audioLangs, isNot(contains('fr')));
    },
  );

  test(
    'saison exacte, alias, numérotation absolue et spéciaux distincts',
    () async {
      final client = _client(
        (_) => [
          'Blue Box S01E10',
          'Blue Box S02E100',
          'Blue Box S02E10.5',
          'Blue Box Extra S02E10',
          'Blue Box - 10',
          'Blue Box S00E10',
          'Blue Box 1080p',
          'Blue Box EP35',
          'Ao no Hako Season 2 - 10v2 [1080p]',
          'Blue.Box.S02E10.VOSTFR.720p',
        ].indexed.map((e) => _item('${e.$2} VOSTFR', '${e.$1}')).join(),
      );
      final result = await client.sources(_blue, _episode, _prefs);
      expect(result.absoluteNumber, 35);
      expect(
        result.sourcesByResolution.values
            .expand((s) => s)
            .map((s) => s.infoHash[0]),
        unorderedEquals(['7', '8', '9']),
      );
      final special = await client.sources(
        _blue,
        const Episode(id: 'sp', seasonNumber: 0, episodeNumber: 10),
        _prefs,
      );
      expect(special.defaultSource?.infoHash, '5' * 40);
      expect(special.totalSources, 1);
    },
  );

  test(
    'lots bornés, saison complète mais jamais une partie ou un lot ambigu',
    () async {
      final client = _client(
        (_) => [
          'Blue Box S02 MULTi 1080p WEB x264 E-AC-3 -Tsundere-Raws (NF)',
          'Blue Box S02E01-13 VOSTFR 1080p',
          'Blue Box S02 (08-10) [Batch]',
          'Blue Box S01E01-13',
          'Blue Box S02E11-E12',
          'Blue Box S02 Part 1',
          'Blue Box S02E01-S03E13',
          'Blue Box Batch',
          'Blue Box S02 OVA',
          'Blue Box S02 - 01-09 [Batch]',
        ].indexed.map((e) => _item('${e.$2} VOSTFR', '${e.$1}')).join(),
      );
      final result = await client.sources(_blue, _episode, _prefs);
      expect(
        result.sourcesByResolution.values
            .expand((s) => s)
            .map((s) => s.infoHash[0]),
        unorderedEquals(['0', '1', '2']),
      );
      expect(result.defaultSource?.flags, contains('batch'));
      expect(
        result.candidates
            .where((s) => s.flags.contains('unbounded_batch'))
            .map((s) => s.infoHash[0]),
        ['0'],
      );
      expect(result.seasonNumber, 2);
      expect(result.episodeNumber, 10);
    },
  );

  test(
    'un film sans numéro, année compatible, jamais une saison ni une suite',
    () async {
      const film = Anime(
        id: 'movie',
        canonicalTitle: 'Suzume',
        kind: 'movie',
        status: 'finished',
        seasonYear: 2022,
        episodes: [],
      );
      final client = _client(
        (_) =>
            _item(
              'Suzume (2022) 1080p WEB x264 AAC -Tsundere-Raws (CR) (Multi-Subs, VOSTFR, Suzume no Tojimari)',
              'a',
            ) +
            _item('Suzume (1991) 1080p', 'b') +
            _item('Suzume S01E01', 'c') +
            _item('Suzume 2 (2022) 1080p', 'd') +
            _item('Suzume S01 [Batch]', 'e') +
            _item('[Team] Suzume [1080p] VF', 'f'),
      );
      final result = await client.sources(
        film,
        const Episode(id: 'film', seasonNumber: 1, episodeNumber: 1),
        _prefs,
      );
      expect(result.totalSources, 2);
      expect(result.defaultSource?.languageKind, 'vostfr');
      expect(result.inlineAudioTracks, ['ja']);
    },
  );

  test(
    'la langue précède le fournisseur et la qualité, alternatives conservées',
    () async {
      final client = _client(
        (_) =>
            _item('[Tsundere-Raws] Blue Box S02E10 VF 1080p', 'a') +
            _item('[Team] Blue Box S02E10 SUBFRENCH 720p', 'b', seeds: 200) +
            _item('[Team] Blue Box S02E10 VOSTFR 1080p', 'c') +
            _item('[Fans] Blue Box S02E10 VOSTFR 1080p', 'd', seeds: 300),
      );
      final result = await client.sources(_blue, _episode, _prefs);
      expect(result.defaultSource?.infoHash, 'd' * 40);
      expect(result.languagesRequiringSwitch, ['fr']);
      expect(result.totalSources, 4);
      expect(
        (await client.sources(_blue, _episode, _prefs)).defaultSource?.infoHash,
        'd' * 40,
      );
      final vf = await client.sources(
        _blue,
        _episode,
        const Preferences(preferredLangs: ['vf']),
      );
      expect(vf.defaultSource?.infoHash, 'a' * 40);
    },
  );

  test('un groupe indisponible ne masque pas les alternatives ni les erreurs globales', () async {
    final client = _client(
      (uri) => uri.queryParameters.containsKey('u')
          ? null
          : _item('$_other VOSTFR', 'd'),
    );
    expect(
      (await client.sources(
        _blue,
        _episode,
        _prefs,
      )).defaultSource?.releaseGroup,
      'Judas',
    );
    await expectLater(
      _client((_) => null).sources(_blue, _episode, _prefs),
      throwsA(isA<DioException>()),
    );
    final empty = await _client((_) => '').sources(_blue, _episode, _prefs);
    expect(empty.defaultSource, isNull);
    expect(empty.totalSources, 0);
  });

  test(
    'latest rend les titres uniques dans l’ordre du flux de l’uploader',
    () async {
      final requests = <Uri>[];
      final client = _client((uri) {
        requests.add(uri);
        return _item(_multi, 'a') +
            _item(_multi.replaceFirst('1080p', '720p'), 'b') +
            _item(
              'Detective Conan EP1223 SUBFRENCH 1080p ADN WEB-DL AAC2.0 x264-Tsundere-Raws (VOSTFR, Case Closed)',
              'c',
            ) +
            _item('[Team] Wolf &amp; Spice - 02v2 [720p] VF', 'd') +
            _item('Suzume (2022) MULTi 1080p', 'e') +
            _item('Fake S01E02', 'x');
      });
      expect(await client.latest(), [
        'Blue Box',
        'Detective Conan',
        'Wolf & Spice',
      ]);
      expect(requests.single.queryParameters['u'], 'Tsundere-Raws');
    },
  );

  test('fiche AniList d’une saison distincte : le lecteur reçoit la saison du fichier', () async {
    const anime = Anime(
      id: 'anilist:123',
      canonicalTitle: 'Blue Box Season 2',
      titleRomaji: 'Ao no Hako 2nd Season',
      numberOfSeasons: 1,
      kind: 'tv',
      status: 'releasing',
      episodes: [],
    );
    final requests = <Uri>[];
    final client = _client((uri) {
      requests.add(uri);
      return _item(_multi, 'a') +
          _item('Blue Box S01E10 VF 1080p', 'b') +
          _item('Blue Box - 10', 'c');
    });
    final result = await client.sources(
      anime,
      const Episode(
        id: 'anilist:123:s1:e10',
        seasonNumber: 1,
        episodeNumber: 10,
      ),
      _prefs,
    );
    expect(result.totalSources, 1);
    expect(result.defaultSource?.infoHash, 'a' * 40);
    expect(result.seasonNumber, 2);
    expect(result.absoluteNumber, isNull);
    expect(requests.first.queryParameters['q'], contains('S02E10'));
  });

  test(
    'numéro simple, titre chiffré, alias romaji, tags avant le titre et taille',
    () async {
      const anime = Anime(
        id: 'mob',
        canonicalTitle: 'Mob Psycho 100',
        kind: 'tv',
        status: 'finished',
        episodes: [],
      );
      final client = _client(
        (uri) => uri.queryParameters.containsKey('u')
            ? ''
            : _item(
                    '[Group][1080p] Mob Psycho 100 - 07v2 [VOSTFR]',
                    'a',
                    size: '450 MiB',
                  ) +
                  _item('Mob Psycho 100 07 [720p] VOSTFR', 'b') +
                  _item(
                    'Other EP07 SUBFRENCH 1080p -Tsundere-Raws (VOSTFR, Mob Psycho 100)',
                    'c',
                    seeds: 0,
                  ) +
                  _item('Mob Psycho 100 S01E07.5 1080p', 'd') +
                  _item('Mob Psycho 100 [01-06] 1080p', 'e') +
                  _item('Mob Psycho 100 - 01-12 [Batch] [720p] VOSTFR', 'f'),
      );
      final result = await client.sources(
        anime,
        const Episode(id: 'mob7', seasonNumber: 1, episodeNumber: 7),
        _prefs,
      );
      expect(result.totalSources, 4);
      expect(result.defaultSource?.infoHash, 'a' * 40);
      expect(result.defaultSource?.sizeBytes, 450 * 1024 * 1024);
      expect(result.defaultSource?.resolution, '1080p');
    },
  );

  test('pas de VF annoncée sur une simple mention Multi-Subs ou MULTi internationale', () async {
    final client = _client(
      (_) =>
          _item(
            '[ToonsHub] Blue Box S02E10 1080p NF WEB-DL MULTi DDP5.1 H.264 (Ao no Hako, Multi-Audio, Multi-Subs)',
            'b',
            seeds: 200,
          ) +
          _item('[Fans] Blue Box S02E10 SUBFRENCH 720p (Multi Subs)', 'a'),
    );
    final result = await client.sources(_blue, _episode, _prefs);
    expect(result.defaultSource?.infoHash, 'a' * 40);
    expect(result.languagesRequiringSwitch, isEmpty);
  });

  test(
    'départage par codec et mode économie, sans masquer les versions',
    () async {
      final client = _client(
        (_) =>
            _item(_multi, 'a') +
            _item(_multi.replaceFirst('H.265', 'x264'), 'b', seeds: 60) +
            _item(_multi.replaceFirst('1080p', '720p'), 'c', size: '333 MiB'),
      );
      final result = await client.sources(
        _blue,
        _episode,
        const Preferences(preferredCodecs: ['h265']),
      );
      expect(result.defaultSource?.infoHash, 'a' * 40);
      final light = await client.sources(
        _blue,
        _episode,
        const Preferences(dataSaver: true),
      );
      expect(light.defaultSource?.infoHash, 'c' * 40);
      expect(light.totalSources, 3);
    },
  );

  test('exclut les images disque et identifie le groupe après les codecs pointés', () async {
    const film = Anime(
      id: 's',
      canonicalTitle: 'Suzume',
      kind: 'movie',
      status: 'finished',
      seasonYear: 2022,
      episodes: [],
    );
    final client = _client(
      (_) =>
          _item('Suzume.2022.MULTI.DVDISO.576p.MPEG-MaitreAnonyme.iso', 'a') +
          _item('Suzume.2022.MULTI.BDMV.1080p.AVC-MaitreAnonyme', 'b') +
          _item(
            'Suzume.2022.VF.2160p.BluRay.DTS-HD.MA.5.1.DV.HDR.H.265-SasukeducK',
            'c',
          ),
    );
    final result = await client.sources(
      film,
      const Episode(id: 'movie', seasonNumber: 1, episodeNumber: 1),
      _prefs,
    );
    expect(result.totalSources, 1);
    expect(result.defaultSource?.releaseGroup, 'SasukeducK');
    expect(result.defaultSource?.videoCodec, 'h265');
  });

  test(
    'les lignes invalides du flux ne font pas perdre les épisodes valides',
    () async {
      final client = _client(
        (_) =>
            _item(_multi, 'a', size: '${'9' * 380} MiB') +
            _item('Unknown S01E03', 'A') +
            _item('Aoashi S02E11 VOSTFR', 'c'),
      );
      expect(await client.latest(), ['Blue Box', 'Aoashi']);
      await expectLater(
        _client((_) => '<item>').latest(),
        throwsA(isA<Exception>()),
      );
    },
  );
}
