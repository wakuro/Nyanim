import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anima/data/remote/failures.dart';

/// Ce qu'un échec réseau raconte à l'utilisateur.
///
/// L'écran de connexion affichait ceci, sous le mot de passe :
///
///   « The request took longer than 0:00:20.000000 to receive data. It was
///     aborted. To get rid of this exception, try raising the
///     RequestOptions.receiveTimeout above… »
///
/// C'est le texte que Dio écrit pour un développeur. En anglais, à propos
/// d'un réglage interne, et sans rien que la personne puisse faire.
void main() {
  DioException erreur(DioExceptionType type) => DioException(
    requestOptions: RequestOptions(path: '/api/auth/login'),
    type: type,
    message:
        'The request took longer than 0:00:20.000000 to receive data. It was '
        'aborted. To get rid of this exception, try raising the '
        'RequestOptions.receiveTimeout…',
  );

  test('un délai dépassé se dit en français, sans jargon', () {
    final echec = failureFromDio(erreur(DioExceptionType.receiveTimeout));

    expect(echec.message, contains('trop de temps'));
    expect(echec.message, contains('réessayez'));
    // Rien du texte de Dio ne doit survivre.
    expect(echec.message, isNot(contains('receiveTimeout')));
    expect(echec.message, isNot(contains('RequestOptions')));
  });

  test('chaque type d\'échec a sa phrase, aucune n\'est vide', () {
    for (final type in DioExceptionType.values) {
      final message = failureFromDio(erreur(type)).message;
      expect(message, isNotEmpty, reason: '$type');
      expect(message, isNot(contains('RequestOptions')), reason: '$type');
    }
  });

  test('le message du serveur prime sur le nôtre', () {
    // Quand il s'explique, sa phrase est écrite pour cette situation-là.
    final echec = failureFromDio(
      DioException(
        requestOptions: RequestOptions(path: '/api/auth/login'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/api/auth/login'),
          statusCode: 401,
          data: {'code': 'bad_credentials', 'detail': 'Mot de passe erroné.'},
        ),
      ),
    );

    expect(echec.message, 'Mot de passe erroné.');
    expect(echec.code, 'bad_credentials');
    expect(echec.statusCode, 401);
  });

  test('un 422 de FastAPI garde ses explications', () {
    // `detail` y est une **liste** d'objets Pydantic, pas une chaîne : un
    // `as String?` nu plantait, et sans démêlage on perdrait la seule chose
    // qui dise à l'utilisateur ce qu'il a mal saisi.
    final echec = failureFromDio(
      DioException(
        requestOptions: RequestOptions(path: '/api/auth/register'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/api/auth/register'),
          statusCode: 422,
          data: {
            'detail': [
              {'msg': 'Adresse e-mail invalide.'},
              {'msg': 'Mot de passe trop court.'},
            ],
          },
        ),
      ),
    );

    expect(echec.message, contains('Adresse e-mail invalide.'));
    expect(echec.message, contains('Mot de passe trop court.'));
  });

  test('un code HTTP sans explication a quand même une phrase', () {
    final echec = failureFromDio(
      DioException(
        requestOptions: RequestOptions(path: '/api/home'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/api/home'),
          statusCode: 503,
        ),
      ),
    );

    expect(echec.message, contains('serveur'));
    expect(echec.statusCode, 503);
  });
}
