import 'dart:convert';

import 'package:anima/data/remote/dto/catalog_dto.dart';
import 'package:flutter_test/flutter_test.dart';

/// Contrat de la fiche anime, tel que le serveur l'émet réellement.
///
/// Ce test existe à cause d'une panne précise : `CharacterDto` exigeait un
/// `id` hérité d'AniList, que le passage à TMDB a supprimé de la réponse.
/// Une seule clé manquante dans un bloc **décoratif** — le casting n'est
/// même pas affiché — faisait échouer `AnimeDetailDto.fromJson`, donc
/// remonter `null` jusqu'à l'écran : plus aucun épisode nulle part, et un
/// synopsis figé sur la version anglaise encore en cache.
///
/// D'où la forme de ces tests : ils vérifient qu'aucun champ accessoire ne
/// peut emporter la charge utile entière. Toute évolution du schéma serveur
/// doit se traduire ici.
void main() {
  // Extrait fidèle de `GET /api/anime/{id}`, réduit aux formes qui comptent.
  const payload = '''
{
  "id": "01a05a63-670b-73b0-9cf0-3c2786af014f",
  "canonical_title": "ONE PIECE",
  "title_romaji": "ONE PIECE",
  "title_english": null,
  "synopsis": "Une aventure en haute mer légendaire.",
  "cover_image_url": "https://image.tmdb.org/t/p/original/cover.jpg",
  "banner_image_url": "https://image.tmdb.org/t/p/original/banner.jpg",
  "logo_image_url": "https://image.tmdb.org/t/p/original/logo.png",
  "color_hex": null,
  "kind": "tv",
  "status": "releasing",
  "season_year": 2023,
  "season_name": "summer",
  "average_score": 8.109,
  "vote_count": 1912,
  "external_popularity": 29,
  "tagline": "En 2023, mettez les voiles",
  "homepage": "https://www.netflix.com/title/80217863",
  "in_production": true,
  "original_language": "en",
  "origin_country": ["US"],
  "languages": ["en"],
  "number_of_episodes": 17,
  "number_of_seasons": 3,
  "episode_run_time": [],
  "tmdb_type": "Scripted",
  "last_air_date": "2026-03-10",
  "networks": ["Netflix"],
  "created_by": ["Matt Owens", "Steven Maeda"],
  "studios": ["Tomorrow Studios"],
  "genres": [],
  "seasons": [
    {"season_number": 1, "title": "ONE PIECE", "episode_count": 17}
  ],
  "episodes": [
    {
      "id": "5c1f7b71-ec5d-43e1-976b-129b6c6492c5",
      "season_number": 1,
      "episode_number": 1,
      "absolute_number": null,
      "title": "À l'aube d'une grande aventure",
      "title_fr": null,
      "thumbnail_url": "https://image.tmdb.org/t/p/original/still.jpg",
      "still_image_url": "https://image.tmdb.org/t/p/original/still.jpg",
      "overview": "À la dérive sur un bateau qui coule.",
      "overview_fr": "À la dérive sur un bateau qui coule.",
      "synopsis": null,
      "duration_seconds": null,
      "air_date": "2023-08-31",
      "published_at": null,
      "tmdb_vote_average": 7.4,
      "tmdb_vote_count": 118,
      "source_count": 0,
      "default_source": null,
      "progress_seconds": null,
      "is_completed": false
    }
  ],
  "characters": [
    {
      "name": "Iñaki Godoy",
      "image_url": "https://image.tmdb.org/t/p/w185/actor.jpg",
      "role": "supporting",
      "voice_actors": []
    }
  ],
  "available_languages": ["ja"],
  "available_resolutions": ["1080p", "720p"]
}
''';

  Map<String, dynamic> decoded() => jsonDecode(payload) as Map<String, dynamic>;

  test('la fiche complète se désérialise', () {
    final dto = AnimeDetailDto.fromJson(decoded());

    expect(dto.episodes, hasLength(1));
    expect(dto.episodes.single.seasonNumber, 1);
    expect(dto.seasons, hasLength(1));
    expect(dto.synopsis, startsWith('Une aventure'));
    expect(dto.logoImageUrl, endsWith('logo.png'));
  });

  test('le casting sans identifiant ne fait pas échouer la fiche', () {
    final dto = AnimeDetailDto.fromJson(decoded());

    // Le serveur n'envoie aucun `id` de personnage depuis TMDB.
    expect(dto.characters, hasLength(1));
    expect(dto.characters.single.name, 'Iñaki Godoy');
    // Et l'image se lit bien depuis `image_url`, pas `imageUrl`.
    expect(dto.characters.single.imageUrl, endsWith('actor.jpg'));
  });

  test('un casting inattendu ne coûte jamais les épisodes', () {
    final json = decoded();
    // Champs manquants, nuls, ou d'un type imprévu : la fiche doit survivre,
    // parce que rien de tout cela n'est affiché.
    json['characters'] = [
      <String, dynamic>{},
      {'name': null, 'image_url': null, 'role': null},
    ];

    final dto = AnimeDetailDto.fromJson(json);

    expect(dto.episodes, hasLength(1));
    expect(dto.characters, hasLength(2));
  });
}
