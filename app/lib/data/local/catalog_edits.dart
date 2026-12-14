import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

String animeEditKey(String profile, String id) =>
    'edits:${Uri.encodeComponent(profile)}:anime:$id';

/// Les cartes partielles et les migrations ne passent pas par la fiche.
/// Lire uniquement les corrections du profil associé à cette base.
Future<Map<String, Map<String, dynamic>>> catalogEdits(
  String? profile,
  Iterable<String> ids,
) async {
  if (profile == null || ids.isEmpty) return const {};
  final edits = <String, Map<String, dynamic>>{};
  try {
    final prefs = await SharedPreferences.getInstance();
    for (final id in ids) {
      final raw = prefs.get(animeEditKey(profile, id));
      if (raw is! String) continue;
      try {
        final data = jsonDecode(raw);
        if (data is Map<String, dynamic>) edits[id] = data;
      } on FormatException {
        continue;
      }
    }
  } on Exception {
    // L'indisponibilité des préférences ne doit pas bloquer l'ouverture.
  }
  return edits;
}
