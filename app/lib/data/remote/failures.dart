import 'package:dio/dio.dart';

import '../../core/result.dart';

/// Traduit un échec réseau en phrase qu'on peut lire.
///
/// Ce que faisait le code avant
/// ----------------------------
/// Il affichait `e.message`, c'est-à-dire le texte que Dio écrit pour un
/// développeur. Un utilisateur voyait donc, sous son mot de passe :
///
/// > The request took longer than 0:00:20.000000 to receive data. It was
/// > aborted. To get rid of this exception, try raising the
/// > RequestOptions.receiveTimeout above the duration of…
///
/// Trois problèmes en une phrase : c'est en anglais, ça décrit un réglage
/// interne, et surtout **ça n'aide pas** — la personne ne peut rien faire de
/// cette information, et rien ne lui dit si le problème vient de sa connexion,
/// de son mot de passe ou du serveur.
///
/// Ce qui est dit à la place
/// -------------------------
/// Ce qui s'est passé, et ce qu'on peut y faire. Un délai dépassé n'est pas
/// une panne : le serveur enrichit son catalogue par vagues, et il lui arrive
/// d'être occupé. Le dire évite qu'on croie son compte cassé.
AppFailure failureFromDio(DioException e, {String? repli}) {
  // Le serveur a répondu et s'est expliqué : c'est **sa** phrase qu'il faut
  // montrer, elle est écrite pour cette situation précise.
  final data = e.response?.data;
  if (data is Map<String, dynamic>) {
    final detail = _detailMessage(data['detail']);
    if (detail != null && detail.isNotEmpty) {
      return AppFailure(
        code: data['code'] as String? ?? 'http_error',
        message: detail,
        statusCode: e.response?.statusCode,
      );
    }
  }

  final code = e.response?.statusCode;
  if (code != null) {
    return AppFailure(
      code: 'http_$code',
      message: switch (code) {
        400 || 422 => 'La demande a été refusée : vérifiez ce qui a été saisi.',
        401 => 'Identifiants incorrects.',
        403 => 'Vous n\'avez pas accès à cette ressource.',
        404 => 'Introuvable.',
        409 => 'Cette opération entre en conflit avec l\'état actuel.',
        429 => 'Trop de tentatives. Patientez un instant.',
        >= 500 =>
          'Le serveur a rencontré une erreur. Réessayez dans un '
              'instant.',
        _ => repli ?? 'La requête a échoué.',
      },
      statusCode: code,
    );
  }

  return AppFailure.network(switch (e.type) {
    DioExceptionType.connectionTimeout =>
      'Impossible de joindre le serveur. Vérifiez votre connexion.',
    DioExceptionType.sendTimeout => 'L\'envoi a pris trop de temps. Réessayez.',
    // Le cas de la capture : le serveur est joignable mais met trop
    // longtemps à répondre. C'est ce qui arrive pendant qu'il enrichit son
    // catalogue — passager, et sans rapport avec le compte.
    DioExceptionType.receiveTimeout =>
      'Le serveur met trop de temps à répondre. Il est peut-être occupé — '
          'réessayez dans un instant.',
    DioExceptionType.connectionError =>
      'Serveur injoignable. Vérifiez votre connexion.',
    DioExceptionType.badCertificate =>
      'Le certificat du serveur n\'a pas pu être vérifié.',
    DioExceptionType.cancel => 'Demande annulée.',
    // Le reste — y compris les types que Dio ajoutera plus tard : une
    // nouvelle version du paquet ne doit pas casser la compilation pour un
    // cas dont on n'a rien de particulier à dire.
    _ => repli ?? 'La connexion au serveur a échoué.',
  });
}

/// Le message que le serveur a joint, quelle que soit sa forme.
///
/// `detail` est une chaîne pour les erreurs applicatives, mais une **liste**
/// d'objets Pydantic pour les 422 de validation que FastAPI produit par
/// défaut. Un `as String?` nu plantait sur ce second cas — et sans ce
/// démêlage, une saisie invalide perdrait l'explication précise que le
/// serveur a pris la peine d'écrire.
String? _detailMessage(dynamic detail) {
  if (detail is String) return detail;
  if (detail is List) {
    final messages = detail
        .whereType<Map<String, dynamic>>()
        .map((item) => item['msg'])
        .whereType<String>()
        .toList();
    if (messages.isNotEmpty) return messages.join(' ');
  }
  return null;
}
