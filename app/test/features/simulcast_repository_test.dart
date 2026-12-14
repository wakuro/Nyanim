import 'dart:async';

import 'package:anima/data/local/daos/catalog_cache_dao.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/repositories/catalog_repository_impl.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Api extends Mock implements ApiClient {}

class _Cache extends Mock implements CatalogCacheDao {}

void main() {
  test(
    'le planning est livré avant la fin de l’écriture des affiches',
    () async {
      final api = _Api();
      final dio = Dio();
      addTearDown(dio.close);
      when(() => api.dio).thenReturn(dio);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            handler.resolve(
              Response(
                requestOptions: request,
                data: <String, dynamic>{
                  'schedule': [
                    {
                      'anime': {
                        'id': 'a',
                        'canonical_title': 'Série',
                        'kind': 'tv',
                        'status': 'releasing',
                      },
                      'airs_at': '2026-12-13T14:00:00Z',
                    },
                  ],
                },
              ),
            );
          },
        ),
      );
      final cache = _Cache();
      final writing = Completer<void>();
      final release = Completer<void>();
      when(() => cache.upsertCards(any())).thenAnswer((_) {
        writing.complete();
        return release.future;
      });
      final repo = CatalogRepositoryImpl(api: api, cache: cache);
      final response = repo.getSimulcast();
      await writing.future;
      final first = await Future.any([
        response.then((_) => true),
        Future.delayed(Duration.zero, () => false),
      ]);
      release.complete();
      expect(first, isTrue);
      expect((await response).valueOrNull!.single.anime.id, 'a');
    },
  );
}
