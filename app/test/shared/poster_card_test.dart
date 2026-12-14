import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/shared/widgets/media/poster_card.dart';

/// Deux cartes voisines doivent avoir exactement la même affiche.
///
/// Elles ne l'avaient pas : l'affiche vivait dans un `Expanded` et prenait la
/// hauteur que le titre voulait bien lui laisser. Un titre sur deux lignes en
/// rognait la hauteur — et le rapport 2:3 étant imposé, l'affiche devenait
/// d'autant plus étroite. La grille montrait donc des vignettes de tailles
/// différentes selon la longueur des titres.
void main() {
  AnimeCard carte(String titre) => AnimeCard(
    id: titre,
    canonicalTitle: titre,
    kind: 'tv',
    status: 'releasing',
    seasonYear: 2025,
  );

  Future<Size> mesurer(WidgetTester tester, String titre) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 176,
              height: 336,
              child: PosterCard(card: carte(titre), onTap: () {}),
            ),
          ),
        ),
      ),
    );
    return tester.getSize(find.byType(AspectRatio).first);
  }

  testWidgets('la longueur du titre ne change pas la taille de l\'affiche', (
    tester,
  ) async {
    final court = await mesurer(tester, 'Bleach');
    // Un titre qui déborde sur une deuxième ligne : le cas qui rétrécissait
    // l'affiche.
    final long = await mesurer(
      tester,
      'The 100 Girlfriends Who Really Really Love You',
    );

    expect(long, court);
    // Et l'affiche occupe bien toute la largeur de la carte, plutôt qu'une
    // fraction dictée par la place restante.
    expect(court.width, 176);
  });
}
