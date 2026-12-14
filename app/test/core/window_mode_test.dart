/// Restauration de la fenêtre en quittant le lecteur.
///
/// La règle tient en une phrase : on ne défait que ce qu'on a fait. Si
/// l'utilisateur regardait déjà en plein écran avant d'ouvrir un épisode,
/// revenir à l'accueil ne doit pas réduire sa fenêtre — ce serait annuler un
/// choix qu'il a posé lui-même.
library;

import 'package:anima/core/platform/window_mode.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeWindowMode implements WindowMode {
  FakeWindowMode({bool fullScreen = false}) : _value = fullScreen;

  bool _value;
  final List<bool> writes = [];

  @override
  Future<bool> isFullScreen() async => _value;

  @override
  Future<void> setFullScreen(bool value) async {
    writes.add(value);
    _value = value;
  }
}

void main() {
  test(
    'le plein écran demandé pendant la lecture est défait en sortant',
    () async {
      final window = FakeWindowMode();
      final player = PlayerFullScreen(window);

      await player.remember();
      await player.toggle();
      expect(player.isFullScreen, isTrue);
      expect(window.writes, [true]);

      await player.restore();
      expect(window.writes, [true, false]);
    },
  );

  test('une fenêtre déjà en plein écran le reste après la lecture', () async {
    final window = FakeWindowMode(fullScreen: true);
    final player = PlayerFullScreen(window);

    await player.remember();
    await player.restore();

    // Aucune écriture : sortir du lecteur n'est pas une raison de réduire
    // une fenêtre que l'utilisateur avait agrandie lui-même.
    expect(window.writes, isEmpty);
  });

  test(
    'quitter le plein écran à la main pendant la lecture est respecté',
    () async {
      final window = FakeWindowMode(fullScreen: true);
      final player = PlayerFullScreen(window);

      await player.remember();
      await player.toggle(); // l'utilisateur repasse en fenêtré
      expect(window.writes, [false]);

      await player.restore();
      // Il a quitté le plein écran de son plein gré : on le lui rend, puisque
      // c'est l'état dans lequel il était arrivé.
      expect(window.writes, [false, true]);
    },
  );

  test('sans passage par le plein écran, la sortie ne touche à rien', () async {
    final window = FakeWindowMode();
    final player = PlayerFullScreen(window);

    await player.remember();
    await player.restore();

    expect(window.writes, isEmpty);
  });

  test('demander deux fois le même état n\'écrit qu\'une fois', () async {
    final window = FakeWindowMode();
    final player = PlayerFullScreen(window);

    await player.remember();
    await player.set(true);
    await player.set(true);

    expect(window.writes, [true]);
  });

  test('une seconde sortie ne rejoue pas la restauration', () async {
    final window = FakeWindowMode();
    final player = PlayerFullScreen(window);

    await player.remember();
    await player.toggle();
    await player.restore();
    await player.restore();

    // `dispose` peut suivre la fin de l'épisode : restaurer deux fois
    // relancerait une bascule et remettrait la fenêtre en plein écran.
    expect(window.writes, [true, false]);
  });

  test('un plein écran posé par le système est relu, pas déduit', () async {
    final window = FakeWindowMode();
    final player = PlayerFullScreen(window);

    await player.remember();
    // Le bouton vert de la fenêtre ne passe pas par nous : notre suivi
    // interne dit « fenêtré » alors que la fenêtre est agrandie.
    await window.setFullScreen(true);
    window.writes.clear();

    await player.restore();
    expect(window.writes, [false]);
  });
}
