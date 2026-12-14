/// Quel titre l'interface montre, et dans quel ordre.
///
/// Le romaji passait devant tout le reste. C'est le nom sous lequel circulent
/// les releases, pas celui sous lequel l'œuvre est distribuée ici : une
/// bibliothèque en français affichait des titres qu'aucune jaquette française
/// ne porte.
///
/// TMDB ne connaît pas un titre français pour tout, et c'est justement ce que
/// ces mesures fixent : le français quand il existe, l'ordre d'avant sinon —
/// jamais un anglais déguisé en traduction.
library;

import 'package:anima/domain/entities/anime.dart';
import 'package:flutter_test/flutter_test.dart';

AnimeCard _card({String? titleFr, String? titleRomaji}) => AnimeCard(
  id: 'a1',
  canonicalTitle: 'Frieren: Beyond Journey\'s End',
  kind: 'tv',
  status: 'releasing',
  titleFr: titleFr,
  titleRomaji: titleRomaji,
);

void main() {
  test('le titre français passe devant le romaji', () {
    final card = _card(
      titleFr: 'Frieren et la Fête des Funérailles',
      titleRomaji: 'Sousou no Frieren',
    );
    expect(card.displayTitle, 'Frieren et la Fête des Funérailles');
  });

  test('sans titre français, le romaji reprend la main', () {
    final card = _card(titleRomaji: 'Sousou no Frieren');
    expect(card.displayTitle, 'Sousou no Frieren');
  });

  test('un titre français vide ne compte pas pour un titre', () {
    // TMDB rend parfois une traduction déclarée mais sans contenu ; la
    // retenir afficherait une vignette sans nom.
    final card = _card(titleFr: '', titleRomaji: 'Sousou no Frieren');
    expect(card.displayTitle, 'Sousou no Frieren');
  });

  test('un romaji en kana cède au titre canonique', () {
    // TMDB laisse parfois l'original japonais dans le champ romaji : le
    // montrer reviendrait à afficher une ligne illisible.
    final card = _card(titleRomaji: '葬送のフリーレン');
    expect(card.displayTitle, 'Frieren: Beyond Journey\'s End');
  });

  test('le français l\'emporte même sur un romaji en kana', () {
    final card = _card(
      titleFr: 'Frieren et la Fête des Funérailles',
      titleRomaji: '葬送のフリーレン',
    );
    expect(card.displayTitle, 'Frieren et la Fête des Funérailles');
  });
}
