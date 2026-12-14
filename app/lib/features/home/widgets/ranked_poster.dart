import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Vignette classée : un grand chiffre creux, calé contre l'affiche, dont
/// l'affiche recouvre le bord droit.
///
/// C'est ce léger recouvrement qui vend le rang — un chiffre posé à côté de
/// l'affiche, sans contact, se lit comme une pastille.
///
/// Toute la géométrie est **mesurée** dans la police réellement chargée, au
/// lieu d'être devinée. Trois défauts venaient de là : « 10 », plus large
/// que la colonne qu'on lui avait réservée, était rétréci par un
/// `FittedBox` — donc plus petit et plus haut que les autres rangs ; ses
/// deux chiffres bâillaient, la police réservant au « 1 » une approche
/// droite deux fois et demie plus large qu'aux autres ; et ce même « 1 »,
/// aligné sur sa boîte et non sur son dessin, passait sous l'affiche
/// jusqu'à y perdre sa hampe.
class RankedPoster extends StatelessWidget {
  const RankedPoster({super.key, required this.rank, required this.poster});

  static const int count = 10;
  static const double posterWidth = 176;
  static const double _fontSize = 220;

  /// Resserrement des chiffres, en fraction du corps.
  ///
  /// Ne concerne en pratique que le rang 10, seul rang à deux chiffres. La
  /// police y laisse trente pixels entre la hampe du « 1 » et le « 0 » —
  /// une chasse pensée pour du texte courant, pas pour deux glyphes de
  /// vingt centimètres. Le resserrement rogne aussi l'approche finale, ce
  /// qui aligne du même coup tous les rangs sur le dessin de leur dernier
  /// chiffre plutôt que sur sa boîte.
  static const double _tracking = 0.085;

  /// Part du dernier chiffre qui passe sous l'affiche.
  ///
  /// Une fraction, jamais un nombre de pixels : dans la police du système
  /// un « 1 » est deux fois plus étroit qu'un « 8 ». Le même recouvrement
  /// absolu lui mangeait sa hampe — tout ce qui le rend lisible — là où il
  /// laissait les deux tiers des autres chiffres visibles.
  static const double _tuck = 0.26;

  /// Blanc à gauche du chiffre, qui sépare une œuvre de la précédente.
  static const double _leading = 48;

  /// Hauteur d'une vignette : l'affiche à son rapport propre, plus le bloc
  /// de légende.
  ///
  /// Dérivée de la largeur plutôt que fixée à la main : l'affiche se
  /// dimensionne sur la largeur de la carte, et un nombre écrit en dur
  /// finirait par ne plus correspondre — c'est ainsi que la légende
  /// débordait de quatre pixels.
  static const double posterHeight = posterWidth / MediaRatio.poster;
  static const double _legendHeight = 72;
  static const double itemHeight = posterHeight + _legendHeight;

  /// Le gabarit du chiffre, sans sa couleur ni son contour — qui ne changent
  /// rien aux mesures.
  static const TextStyle numeralStyle = TextStyle(
    fontSize: _fontSize,
    height: 1.0,
    fontWeight: FontWeight.w700,
    letterSpacing: -_fontSize * _tracking,
  );

  /// Largeur d'une vignette : celle qu'il faut à **son** rang.
  ///
  /// Chaque rang la sienne, et non celle du plus large : « 10 » s'affiche à
  /// sa taille réelle — le réduire est exactement ce qui le distinguait des
  /// neuf autres — sans imposer son encombrement aux rangs à un chiffre, qui
  /// l'auraient traîné en blanc mort.
  static double itemWidthFor(BuildContext context, int rank) {
    final n = _NumeralMetrics.of(context, rank);
    return _leading + n.width - n.lastWidth * _tuck + posterWidth;
  }

  final int rank;
  final Widget poster;

  @override
  Widget build(BuildContext context) {
    final n = _NumeralMetrics.of(context, rank);

    return LayoutBuilder(
      builder: (context, constraints) {
        final captionReserve = constraints.maxHeight - posterHeight;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              // Le bord droit du chiffre tombe sous l'affiche, d'une part de
              // sa propre largeur.
              right: posterWidth - n.lastWidth * _tuck,
              // Un chiffre n'a pas de jambage, mais sa boîte de texte en
              // réserve la place : on la retranche pour que la ligne de base
              // tombe pile sur le bas de l'affiche.
              bottom: captionReserve - n.descent,
              child: _RankNumeral(rank: rank, style: n.style),
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: posterWidth,
              child: poster,
            ),
          ],
        );
      },
    );
  }
}

/// Ce que la police répond, pour un rang donné, sur la place qu'il prend.
///
/// Mesuré et non tabulé : la fiche de métriques d'une police système change
/// d'une version de l'OS à l'autre, et un nombre écrit en dur finit toujours
/// par décrire une police que plus personne n'a.
class _NumeralMetrics {
  const _NumeralMetrics({
    required this.style,
    required this.width,
    required this.descent,
    required this.lastWidth,
  });

  /// Le style résolu — c'est celui-là qu'il faut peindre, pas le gabarit :
  /// mesurer avec l'un et dessiner avec l'autre décalerait tout.
  final TextStyle style;

  /// Avance totale du rang.
  final double width;

  /// Du bas de la boîte de texte à la ligne de base.
  final double descent;

  /// Avance du dernier chiffre seul — celui que l'affiche recouvre.
  final double lastWidth;

  static _NumeralMetrics of(BuildContext context, int rank) {
    final style = DefaultTextStyle.of(context).style
        .merge(RankedPoster.numeralStyle);
    final texte = '$rank';

    final entier = _layout(texte, style);
    final dernier = _layout(texte.substring(texte.length - 1), style);

    final base = entier.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final metrics = _NumeralMetrics(
      style: style,
      width: entier.width,
      descent: entier.height - base,
      lastWidth: dernier.width,
    );

    entier.dispose();
    dernier.dispose();
    return metrics;
  }

  static TextPainter _layout(String texte, TextStyle style) => TextPainter(
    text: TextSpan(text: texte, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
}

/// Le chiffre du rang, en contour creux.
///
/// Le contour n'est **pas** tracé : `PaintingStyle.stroke` sur du texte
/// donnait des chiffres visiblement mal dessinés — ergots et bavures aux
/// points de rebroussement du 2, du 6 et du 9, là où le contour du glyphe
/// se replie sur lui-même. Ni la graisse ni l'épaisseur du trait n'y
/// changent quoi que ce soit : c'est le tracé du contour lui-même qui
/// abîme la forme.
///
/// À la place, le chiffre est **dilaté** : une douzaine de copies pleines,
/// décalées en couronne, forment la bordure, et une dernière copie pleine
/// dans la couleur du fond vient creuser le centre. Toutes les copies sont
/// le glyphe normal, donc chacune est dessinée exactement juste.
class _RankNumeral extends StatelessWidget {
  const _RankNumeral({required this.rank, required this.style});

  /// Épaisseur du contour, en pixels.
  static const double _weight = 3.5;
  static const int _steps = 16;

  final int rank;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return RepaintBoundary(
      child: Text(
        '$rank',
        // Ce chiffre fait partie de l'illustration ; sa géométrie est celle
        // mesurée par _NumeralMetrics, indépendamment de la légende.
        textScaler: TextScaler.noScaling,
        style: style.copyWith(
          // Le centre reprend la couleur de la page : à l'œil, le chiffre
          // est creux. Il n'est jamais posé sur autre chose que le fond —
          // l'affiche, elle, passe devant.
          color: p.canvas,
          shadows: [
            for (var i = 0; i < _steps; i++)
              Shadow(
                color: p.hairline,
                offset: Offset(
                  _weight * math.cos(i * 2 * math.pi / _steps),
                  _weight * math.sin(i * 2 * math.pi / _steps),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
