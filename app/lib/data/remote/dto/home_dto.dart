import 'package:freezed_annotation/freezed_annotation.dart';

import 'catalog_dto.dart';

part 'home_dto.freezed.dart';
part 'home_dto.g.dart';

@freezed
abstract class HomeSectionDto with _$HomeSectionDto {
  const factory HomeSectionDto({
    required String key,
    required String title,
    @Default([]) List<AnimeCardDto> items,
  }) = _HomeSectionDto;

  factory HomeSectionDto.fromJson(Map<String, dynamic> json) =>
      _$HomeSectionDtoFromJson(json);
}

@freezed
abstract class HomeResponseDto with _$HomeResponseDto {
  const factory HomeResponseDto({
    @JsonKey(name: 'generated_at') required DateTime generatedAt,
    @JsonKey(name: 'season_year') required int seasonYear,
    @JsonKey(name: 'season_name') required String seasonName,
    @Default([]) List<HomeSectionDto> sections,
  }) = _HomeResponseDto;

  factory HomeResponseDto.fromJson(Map<String, dynamic> json) =>
      _$HomeResponseDtoFromJson(json);
}
