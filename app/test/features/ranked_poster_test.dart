import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/features/home/widgets/ranked_poster.dart';

/// Les dix rangs du Top 10 doivent se lire comme une seule série.
///
/// Ils ne se lisaient pas ainsi : « 10 », plus large que la colonne qu'on lui
/// avait réservée, était rétréci pour y entrer — donc plus petit que les neuf
/// autres, et remonté par-dessus le marché, le rétrécissement recentrant le
/// chiffre dans sa boîte.
void main() {
  Future<(Rect item, Rect numeral)> poser(WidgetTester tester, int rang) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: SizedBox(
                key: const Key('item'),
                width: RankedPoster.itemWidthFor(context, rang),
                height: RankedPoster.itemHeight,
                child: RankedPoster(
                  rank: rang,
                  poster: const ColoredBox(color: Color(0xFF404040)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return (
      tester.getRect(find.byKey(const Key('item'))),
      tester.getRect(find.text('$rang')),
    );
  }

  testWidgets('tous les rangs ont le même corps et la même ligne de base', (
    tester,
  ) async {
    final (item1, un) = await poser(tester, 1);
    final (item10, dix) = await poser(tester, 10);

    expect(dix.height, un.height, reason: 'même corps');
    expect(
      item10.bottom - dix.bottom,
      item1.bottom - un.bottom,
      reason: 'même ligne de base',
    );
  });

  testWidgets('le chiffre passe sous l\'affiche sans sortir de la vignette', (
    tester,
  ) async {
    for (final rang in [1, 7, 10]) {
      final (item, chiffre) = await poser(tester, rang);
      final bordAffiche = item.right - RankedPoster.posterWidth;

      expect(
        chiffre.right,
        greaterThan(bordAffiche),
        reason: 'rang $rang : sans recouvrement, le chiffre flotte',
      );
      expect(
        chiffre.left,
        greaterThanOrEqualTo(item.left),
        reason: 'rang $rang : déborde sur la vignette voisine',
      );
    }
  });

  testWidgets('le recouvrement suit la largeur du chiffre qu\'il mange', (
    tester,
  ) async {
    // Un « 1 » est deux fois plus étroit qu'un « 8 » : lui prendre le même
    // nombre de pixels lui prenait sa hampe. Le recouvrement se mesure donc
    // sur le dernier chiffre, jamais en absolu.
    final (item, chiffre) = await poser(tester, 1);
    final cache = chiffre.right - (item.right - RankedPoster.posterWidth);

    expect(cache, lessThan(chiffre.width * 0.4));
    expect(cache, greaterThan(0));
  });

  testWidgets('chaque rang n\'occupe que la largeur du chiffre qu\'il porte', (
    tester,
  ) async {
    // Une rangée taillée sur « 10 » laissait aux rangs à un chiffre une
    // centaine de pixels de blanc mort, qui éloignaient les œuvres les unes
    // des autres au lieu de les ranger.
    final (item1, un) = await poser(tester, 1);
    final (item10, dix) = await poser(tester, 10);

    expect(item1.width, lessThan(item10.width));
    expect(
      un.left - item1.left,
      moreOrLessEquals(dix.left - item10.left, epsilon: 0.5),
      reason: 'le blanc qui précède le chiffre ne dépend pas du rang',
    );
  });
}
