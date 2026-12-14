import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Le plein écran de la fenêtre, vu du lecteur.
///
/// macOS n'a pas de plein écran « vidéo » distinct : c'est la fenêtre entière
/// qui bascule, et l'illusion d'une vidéo plein écran s'obtient en basculant
/// l'application. D'où cette abstraction plutôt qu'un appel direct au canal —
/// elle rend la logique de restauration testable sans fenêtre.
abstract interface class WindowMode {
  Future<bool> isFullScreen();
  Future<void> setFullScreen(bool value);
}

class MethodChannelWindowMode implements WindowMode {
  const MethodChannelWindowMode();

  static const _channel = MethodChannel('anima/window');

  /// Le plein écran natif n'existe que sous macOS. Ailleurs — les tests, une
  /// future version mobile — les appels sont sans objet, et lever une
  /// exception pour ça priverait le lecteur de sa sortie propre.
  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  @override
  Future<bool> isFullScreen() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('isFullScreen') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> setFullScreen(bool value) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setFullScreen', {'fullScreen': value});
    } on PlatformException {
      // Sans effet : mieux vaut un lecteur qui reste en fenêtre qu'un
      // lecteur qui se ferme sur une exception.
    } on MissingPluginException {
      // Idem — le binaire ne porte pas le canal.
    }
  }
}

/// Retient si la fenêtre était **déjà** en plein écran avant la lecture.
///
/// C'est tout l'objet de cette classe : en sortant du lecteur, on ne remet
/// la fenêtre en mode fenêtré que si c'est nous qui l'avions agrandie. Sinon
/// on déferait un choix de l'utilisateur, ce qui est plus déroutant que de
/// ne rien faire.
class PlayerFullScreen {
  PlayerFullScreen(this._mode);

  final WindowMode _mode;

  bool? _wasFullScreenBefore;
  bool _current = false;

  bool get isFullScreen => _current;

  /// À l'ouverture du lecteur : on note l'état trouvé, sans rien changer.
  Future<void> remember() async {
    _current = await _mode.isFullScreen();
    _wasFullScreenBefore ??= _current;
  }

  Future<void> toggle() => set(!_current);

  Future<void> set(bool value) async {
    if (value == _current) return;
    _current = value;
    await _mode.setFullScreen(value);
  }

  /// À la fermeture du lecteur, ou à la fin de l'épisode.
  ///
  /// Ne touche à rien si l'utilisateur était déjà en plein écran en
  /// arrivant : la sortie du lecteur n'est pas une raison de réduire sa
  /// fenêtre.
  Future<void> restore() async {
    final before = _wasFullScreenBefore;
    _wasFullScreenBefore = null;
    if (before == null) return;

    // L'état est relu plutôt que déduit : le bouton vert de la fenêtre et
    // le raccourci système basculent le plein écran sans passer par nous,
    // et se fier à notre propre suivi ferait alors l'inverse du souhaité.
    final now = await _mode.isFullScreen();
    if (now == before) return;
    _current = before;
    await _mode.setFullScreen(before);
  }
}
