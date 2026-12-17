import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';

/// Une image doit être décodée à la taille où on la montre.
///
/// Ce qui se passait sans plafond : le serveur sert les images TMDB en
/// qualité d'origine — 2000×3000 pour une affiche, 3840×2160 pour un bandeau.
/// Peintes dans une case de 46 px, elles occupaient tout de même 22,9 et
/// 31,6 Mo de mémoire chacune, et le GPU les réduisait à chaque image
/// affichée. Une page d'accueil qui en aligne quarante demandait ainsi près
/// d'un gigaoctet de bitmaps.
///
/// Le réglage tient en deux propriétés faciles à perdre au premier
/// remaniement du widget : d'où ces mesures.
void main() {
  testWidgets('aucune image vide entre l’aperçu et le fond HD', (t) async {
    const url = 'https://image.tmdb.org/t/p/original/transition.jpg';
    final hd = Completer<ImageInfo>();
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
    final image = recorder.endRecording().toImageSync(2, 2);
    addTearDown(image.dispose);
    const preview = CachedNetworkImageProvider(
      'https://image.tmdb.org/t/p/w780/transition.jpg',
    );
    final key = await const ResizeImage(
      CachedNetworkImageProvider(url, maxWidth: 3840),
      width: 960,
    ).obtainKey(ImageConfiguration.empty);
    imageCache.putIfAbsent(
      preview,
      () => OneFrameImageStreamCompleter(
        Future.value(ImageInfo(image: image.clone())),
      ),
    );
    imageCache.putIfAbsent(key, () => OneFrameImageStreamCompleter(hd.future));
    addTearDown(() {
      imageCache.evict(key);
      imageCache.evict(preview);
    });
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Center(
          child: SizedBox(
            width: 120,
            height: 100,
            child: SmartImage(url: url, backdrop: true),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final painted = find.byWidgetPredicate(
      (w) => w is RawImage && w.image != null,
    );
    expect(painted, findsOneWidget);
    hd.complete(ImageInfo(image: image.clone()));
    await t.pump();
    await t.pump();
    expect(painted, findsOneWidget);
    for (final fade in t.widgetList<FadeTransition>(
      find.ancestor(of: painted, matching: find.byType(FadeTransition)),
    )) {
      expect(
        fade.opacity.value,
        1,
        reason: 'La première trame HD doit être opaque',
      );
    }
    await t.pumpAndSettle();
    expect(find.byType(CachedNetworkImage), findsOneWidget);
  });
  testWidgets(
    'une grande affiche Retina remonte à l’original avec aperçu temporaire',
    (t) async {
      t.view.physicalSize = const Size(1800, 2700);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const Center(
            child: SizedBox(
              width: 300,
              height: 450,
              child: SmartImage(
                url: 'https://image.tmdb.org/t/p/w342/poster.jpg',
              ),
            ),
          ),
        ),
      );
      final images = t.widgetList<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(images.first.imageUrl, endsWith('/original/poster.jpg'));
      expect(images.first.memCacheWidth, 900);
      expect(images.last.imageUrl, endsWith('/w342/poster.jpg'));
    },
  );
  testWidgets(
    'le fond conserve l’original sur disque et décode selon la fenêtre',
    (t) async {
      t.view.physicalSize = const Size(2400, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final (width, height, expected) in [
        (960.0, 480.0, 1920),
        (360.0, 540.0, 1920),
        (2200.0, 1200.0, 3840),
      ]) {
        await t.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: MediaQuery(
              data: const MediaQueryData(devicePixelRatio: 2),
              child: UnconstrainedBox(
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: width,
                  height: height,
                  child: const SmartImage(
                    url: 'https://test.invalid/4k.jpg',
                    backdrop: true,
                  ),
                ),
              ),
            ),
          ),
        );
        final image = t.widget<CachedNetworkImage>(
          find.byType(CachedNetworkImage),
        );
        expect(image.memCacheWidth, expected);
        expect(image.maxWidthDiskCache, 3840);
      }
    },
  );
  testWidgets('un fond charge l’original UHD et présente un aperçu TMDB', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const SmartImage(
          url: 'https://image.tmdb.org/t/p/original/fond.jpg',
          backdrop: true,
        ),
      ),
    );
    final images = t.widgetList<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(images.first.maxWidthDiskCache, 3840);
    expect(images.first.imageUrl, endsWith('/original/fond.jpg'));
    expect(images.last.imageUrl, endsWith('/w780/fond.jpg'));
  });
  Future<CachedNetworkImage> monter(
    WidgetTester tester, {
    required double largeur,
    required double hauteur,
    double densite = 2.0,
  }) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(devicePixelRatio: densite),
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Center(
            child: SizedBox(
              width: largeur,
              height: hauteur,
              child: const SmartImage(
                url: 'https://image.tmdb.org/t/p/original/x.jpg',
              ),
            ),
          ),
        ),
      ),
    );
    // L’aperçu éventuel est un descendant de l’image principale.
    return tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage).first,
    );
  }

  testWidgets('la vignette du planning ne décode pas une affiche entière', (
    tester,
  ) async {
    // La case du planning : 40×58 points. Sans plafond, 22,9 Mo.
    final image = await monter(tester, largeur: 40, hauteur: 58);

    expect(image.memCacheWidth, 80);
    expect(image.imageUrl, endsWith('/w92/x.jpg'));
    // Une seule dimension est bornée : donner les deux déformerait le
    // rapport de l'image.
    expect(image.memCacheHeight, isNull);
  });

  testWidgets('la densité de l\'écran entre dans le calcul', (tester) async {
    // Décoder 150 pixels pour 150 points rendrait l'affiche floue sur un
    // écran Retina.
    final simple = await monter(
      tester,
      largeur: 150,
      hauteur: 220,
      densite: 1.0,
    );
    final retina = await monter(
      tester,
      largeur: 150,
      hauteur: 220,
      densite: 2.0,
    );

    expect(simple.memCacheWidth, 150);
    expect(retina.memCacheWidth, 300);
    expect(retina.imageUrl, endsWith('/w342/x.jpg'));
  });

  testWidgets('le fichier gardé sur disque est réduit lui aussi', (
    tester,
  ) async {
    // Sans quoi chaque lancement redécoderait l'original depuis le cache, et
    // le problème se reposerait entier au démarrage suivant.
    final image = await monter(tester, largeur: 150, hauteur: 220);

    expect(image.maxWidthDiskCache, 300);
  });

  testWidgets('une contrainte démesurée reste plafonnée', (tester) async {
    // Une image en pleine largeur sur un grand écran ne doit pas rouvrir la
    // porte à un décodage sans limite.
    final image = await monter(
      tester,
      largeur: 2000,
      hauteur: 1200,
      densite: 2.0,
    );

    expect(image.memCacheWidth, 1600);
  });
}
