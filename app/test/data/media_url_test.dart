import 'package:flutter_test/flutter_test.dart';

import 'package:anima/data/remote/media_url.dart';

/// Les illustrations rapatriées sont annoncées en chemin relatif.
///
/// Le serveur ne peut pas faire autrement : derrière un proxy, le nom de
/// domaine par lequel on l'atteint lui est invisible. Sans recomposition
/// côté client, l'affiche choisie à la main serait la seule à ne pas
/// s'afficher — précisément celle qu'on vient de choisir.
void main() {
  const base = 'https://api.example.org';

  test('un chemin relatif est recomposé sur l\'adresse de l\'API', () {
    expect(
      absoluteMediaUrl('/media/abc.jpg', base),
      'https://api.example.org/media/abc.jpg',
    );
  });

  test('une URL TMDB traverse sans être touchée', () {
    const tmdb = 'https://image.tmdb.org/t/p/original/xyz.jpg';
    expect(absoluteMediaUrl(tmdb, base), tmdb);
  });

  test('une base à barre oblique finale ne double pas la barre', () {
    expect(
      absoluteMediaUrl('/media/abc.jpg', 'http://localhost:8000/'),
      'http://localhost:8000/media/abc.jpg',
    );
  });

  test('le vide et le nul passent tels quels', () {
    expect(absoluteMediaUrl(null, base), isNull);
    expect(absoluteMediaUrl('', base), '');
  });
}
