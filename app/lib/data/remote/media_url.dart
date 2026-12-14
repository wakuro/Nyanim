/// Rend absolue une URL d'illustration servie par notre propre serveur.
///
/// Les images choisies à la main sont rapatriées sur le NAS et servies sous
/// `/media/…`. Le serveur les annonce **relatives**, et il a raison de le
/// faire : il ne connaît pas le nom de domaine par lequel on l'atteint —
/// derrière un proxy, ce nom lui est même invisible. C'est donc au client,
/// qui sait à quelle adresse il parle, de recomposer l'URL entière.
///
/// Les URLs de TMDB, elles, arrivent déjà complètes et traversent sans
/// être touchées : le test porte sur le premier caractère, pas sur l'hôte.
String? absoluteMediaUrl(String? url, String apiBaseUrl) {
  if (url == null || url.isEmpty) return url;
  if (!url.startsWith('/')) return url;
  return '${apiBaseUrl.replaceFirst(RegExp(r'/+$'), '')}$url';
}
