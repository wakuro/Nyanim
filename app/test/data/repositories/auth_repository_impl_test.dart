import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/repositories/auth_repository_impl.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDio extends Mock implements Dio {}

class MockTokenStorage extends Mock implements TokenStorage {}

void main() {
  late MockDio dio;
  late MockTokenStorage tokenStorage;
  late AuthRepositoryImpl repository;

  setUp(() {
    dio = MockDio();
    tokenStorage = MockTokenStorage();
    repository = AuthRepositoryImpl(dio: dio, tokenStorage: tokenStorage);
  });

  group('AuthRepositoryImpl.register — mapping des erreurs', () {
    test(
      'une origine HTTPS sans API compatible ne bloque pas le formulaire',
      () async {
        when(
          () => dio.post<Map<String, dynamic>>(any(), data: any(named: 'data')),
        ).thenAnswer(
          (_) async => Response(
            requestOptions: RequestOptions(),
            data: {'ok': true},
            statusCode: 200,
          ),
        );
        expect((await repository.login('a@a.fr', 'motdepasse')).isErr, isTrue);
        expect(
          (await repository.register('a@a.fr', 'motdepasse', null)).isErr,
          isTrue,
        );
      },
    );
    test('un detail en liste (422 de validation Pydantic sans handler dédié) '
        'ne plante pas et produit un message lisible', () async {
      final requestOptions = RequestOptions(path: '/api/auth/register');
      final dioException = DioException(
        requestOptions: requestOptions,
        response: Response<Map<String, dynamic>>(
          requestOptions: requestOptions,
          statusCode: 422,
          data: {
            'detail': [
              {
                'loc': ['body', 'password'],
                'msg': 'Ce mot de passe est trop courant.',
                'type': 'value_error',
              },
            ],
          },
        ),
      );
      when(
        () => dio.post<Map<String, dynamic>>(any(), data: any(named: 'data')),
      ).thenThrow(dioException);

      final result = await repository.register('new@a.fr', 'motdepasse', null);

      expect(result.isErr, isTrue);
      expect(
        result.errorOrNull!.message,
        contains('Ce mot de passe est trop courant.'),
      );
      expect(result.errorOrNull!.statusCode, 422);
    });

    test('un detail en chaîne (AppError applicatif) reste géré comme avant '
        '(non-régression)', () async {
      final requestOptions = RequestOptions(path: '/api/auth/register');
      final dioException = DioException(
        requestOptions: requestOptions,
        response: Response<Map<String, dynamic>>(
          requestOptions: requestOptions,
          statusCode: 409,
          data: {'code': 'email_taken', 'detail': 'Adresse déjà utilisée'},
        ),
      );
      when(
        () => dio.post<Map<String, dynamic>>(any(), data: any(named: 'data')),
      ).thenThrow(dioException);

      final result = await repository.register('dup@a.fr', 'motdepasse', null);

      expect(result.isErr, isTrue);
      expect(result.errorOrNull!.code, 'email_taken');
      expect(result.errorOrNull!.message, 'Adresse déjà utilisée');
    });
  });
}
