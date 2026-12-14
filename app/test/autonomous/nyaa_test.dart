import 'package:anima/data/sources/nyaa.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user.dart';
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
}) =>
    '''
<item><title>$title</title><n:infoHash>${key * 40}</n:infoHash>
<n:seeders>$seeds</n:seeders><n:leechers>4</n:leechers><n:size>$size</n:size></item>''';

NyaaClient _client(String? Function(Uri uri) feed) {
  final dio = Dio(BaseOptions(baseUrl: 'https://account.invalid/'));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final items = feed(options.uri);
        if (items == null) {
          handler.reject(DioException(requestOptions: options));
          return;
        }
        handler.resolve(
          Response<String>(
            requestOptions: options,
            statusCode: 200,
            data:
                '<rss xmlns:n="https://nyaa.si/xmlns/nyaa"><channel>$items</channel></rss>',
          ),
        );
      },
    ),
  );
  return NyaaClient(dio);
}

void main() {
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
