import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/anime.dart';
import 'local_settings.dart';

// Repères de goût uniquement : ces cartes ne constituent jamais une preuve
// de disponibilité et ne sont pas injectées dans le catalogue de lecture.
AnimeCard _card(
  int id,
  String title,
  String alias,
  List<String> genres, {
  bool film = false,
}) => AnimeCard(
  id: 'anilist:$id',
  canonicalTitle: alias,
  titleFr: title,
  kind: film ? 'movie' : 'tv',
  status: 'finished',
  genres: genres,
  coverImageUrl: 'assets/welcome/$id.webp',
);

final starterCards = {
  for (final card in [
    _card(154587, 'Frieren', 'Sousou no Frieren', [
      'Adventure',
      'Drama',
      'Fantasy',
    ]),
    _card(151807, 'Solo Leveling', 'Ore dake Level Up na Ken', [
      'Action',
      'Adventure',
      'Fantasy',
    ]),
    _card(21519, 'Your Name.', 'Kimi no Na wa.', [
      'Drama',
      'Romance',
      'Supernatural',
    ], film: true),
    _card(16498, 'L’Attaque des Titans', 'Shingeki no Kyojin', [
      'Action',
      'Drama',
      'Fantasy',
      'Mystery',
    ]),
    _card(101922, 'Demon Slayer', 'Kimetsu no Yaiba', [
      'Action',
      'Adventure',
      'Drama',
      'Fantasy',
      'Supernatural',
    ]),
    _card(199, 'Le Voyage de Chihiro', 'Sen to Chihiro no Kamikakushi', [
      'Adventure',
      'Fantasy',
      'Supernatural',
    ], film: true),
    _card(142770, 'Suzume', 'Suzume no Tojimari', [
      'Adventure',
      'Drama',
      'Fantasy',
      'Romance',
    ], film: true),
    _card(1535, 'Death Note', 'Death Note', [
      'Mystery',
      'Psychological',
      'Supernatural',
      'Thriller',
    ]),
    _card(20954, 'Silent Voice', 'Koe no Katachi', [
      'Drama',
      'Romance',
      'Slice of Life',
    ], film: true),
    _card(20464, 'Haikyu!!', 'Haikyuu!!', ['Comedy', 'Drama', 'Sports']),
    _card(127230, 'Chainsaw Man', 'Chainsaw Man', [
      'Action',
      'Comedy',
      'Drama',
      'Horror',
      'Supernatural',
    ]),
    _card(101348, 'Vinland Saga', 'Vinland Saga', [
      'Action',
      'Adventure',
      'Drama',
    ]),
    _card(21459, 'My Hero Academia', 'Boku no Hero Academia', [
      'Action',
      'Adventure',
      'Comedy',
    ]),
    _card(19815, 'No Game No Life', 'No Game No Life', [
      'Adventure',
      'Comedy',
      'Fantasy',
    ]),
    _card(105334, 'Fruits Basket', 'Fruits Basket: 1st Season', [
      'Drama',
      'Romance',
      'Supernatural',
    ]),
    _card(21234, 'Erased', 'Boku dake ga Inai Machi', [
      'Drama',
      'Mystery',
      'Psychological',
      'Supernatural',
    ]),
    _card(170083, 'Dragon Ball Daima', 'Dragon Ball DAIMA', [
      'Action',
      'Adventure',
    ]),
    _card(527, 'Pokémon', 'Pocket Monsters', [
      'Action',
      'Adventure',
      'Comedy',
      'Fantasy',
    ]),
  ])
    card.id: card,
};

class FirstRunStore {
  static const _done = 'welcome.completed';

  static Future<void> submit(
    Dio dio,
    String language,
    Iterable<String> ids, {
    Options? options,
  }) async {
    const path = '/api/onboarding/preferences';
    final langs = [language, language == 'vf' ? 'vostfr' : 'vf'];
    try {
      await dio.post<void>(
        path,
        options: options,
        data: {'preferred_langs': langs, 'initial_likes': ids.toList()},
      );
    } on DioException catch (error) {
      // Seules les anciennes versions refusent ce champ supplémentaire.
      final data = error.response?.data;
      final details = data is Map ? data['detail'] : null;
      if (error.response?.statusCode != 422) rethrow;
      if (details case [
        {'type': 'extra_forbidden', 'loc': ['body', 'initial_likes']},
      ]) {
        await dio.post<void>(
          path,
          options: options,
          data: {'preferred_langs': langs},
        );
      } else {
        rethrow;
      }
    }
  }

  /// Ce contrôle précède l’ouverture de Drift : dès l’arrivée sur la première
  /// page, le préchargement crée lui-même un fichier de catalogue.
  static Future<bool> detect(String guest) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(_done)) return prefs.getBool(_done) == false;
    if ([
      'appearance',
      'iconPalette',
      'carouselSeconds',
      'autoRotate',
      'reduceMotion',
      'playback.$guest',
      'local.taste.$guest',
    ].any(prefs.containsKey)) {
      return requiredFor(prefs, existing: true);
    }
    final dir = await getApplicationSupportDirectory();
    return requiredFor(
      prefs,
      existing: await File('${dir.path}/$guest').exists(),
    );
  }

  static Future<bool> requiredFor(
    SharedPreferences prefs, {
    required bool existing,
  }) async {
    if (!prefs.containsKey(_done)) await prefs.setBool(_done, existing);
    return prefs.getBool(_done) == false;
  }

  static Map<String, AnimeCard> cards(SharedPreferences prefs, String profile) {
    final cards = {...starterCards};
    for (final raw
        in prefs.getStringList('welcome.cards.$profile') ?? const <String>[]) {
      try {
        final c = jsonDecode(raw) as Map<String, dynamic>;
        final id = c['id'] as String;
        cards[id] = AnimeCard(
          id: id,
          canonicalTitle: c['title'] as String,
          kind: c['kind'] as String,
          status: 'unknown',
          genres: List<String>.from(c['genres'] as List),
          coverImageUrl: c['cover'] as String?,
        );
      } catch (_) {
        /* Une vignette illisible ne masque pas les autres. */
      }
    }
    return cards;
  }

  static Future<void> save(
    String profile,
    String language,
    List<AnimeCard> selected,
  ) async {
    final ids = selected.map((card) => card.id).toSet();
    if (ids.length < 3 ||
        ids.length > 5 ||
        !{'vf', 'vostfr'}.contains(language)) {
      throw ArgumentError('Sélection incomplète');
    }
    final prefs = await SharedPreferences.getInstance();
    final settings = LocalSettingsRepository(profile);
    final original = (await settings.getPreferences()).valueOrNull;
    if (original == null) throw StateError('Préférences illisibles');
    final extra = [
      for (final card in selected)
        if (!starterCards.containsKey(card.id))
          jsonEncode({
            'id': card.id,
            'title': card.displayTitle,
            'genres': card.genres,
            'kind': card.kind,
            'cover': card.coverImageUrl,
          }),
    ];
    if (!await prefs.setStringList('welcome.cards.$profile', extra) ||
        !await prefs.setStringList('local.taste.$profile', [
          for (final id in ids) '+$id',
        ])) {
      throw StateError('Goûts non enregistrés');
    }
    final saved = await settings.completeOnboarding(
      preferredLangs: [language],
      preferredResolutions: original.preferredResolutions,
      dataSaver: original.dataSaver,
    );
    if (saved.isErr || !await prefs.setBool(_done, true)) {
      throw StateError('Préférences non enregistrées');
    }
  }
}
