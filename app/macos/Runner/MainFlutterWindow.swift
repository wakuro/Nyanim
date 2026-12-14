import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // Anima est une application de visionnage : une fenêtre qui s'ouvre en
    // timbre-poste au centre de l'écran oblige à la redimensionner à la
    // main avant de pouvoir s'en servir. On la remplit dès le lancement,
    // sans passer par le vrai plein écran macOS (qui masque le Dock et
    // bascule dans un Space dédié — plus lourd que ce qui est demandé).
    if let screen = self.screen ?? NSScreen.main {
      self.setFrame(screen.visibleFrame, display: true)
    }

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerWindowChannel(flutterViewController)

    super.awakeFromNib()
  }

  /// Plein écran de la fenêtre, pilotable depuis le lecteur.
  ///
  /// macOS n'expose pas de plein écran « vidéo » séparé : c'est la fenêtre
  /// entière qui bascule. Un greffon dédié ferait le travail, mais pour deux
  /// appels — lire l'état, le changer — un canal suffit et n'ajoute rien à
  /// compiler.
  private func registerWindowChannel(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "anima/window",
      binaryMessenger: controller.engine.binaryMessenger
    )

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "no_window", message: "Fenêtre absente.", details: nil))
        return
      }

      switch call.method {
      case "setAppIcon":
        guard let bytes = call.arguments as? FlutterStandardTypedData,
              let icon = NSImage(data: bytes.data) else {
          result(FlutterError(code: "bad_icon", message: "Icône invalide.", details: nil))
          return
        }
        NSApp.applicationIconImage = icon
        result(nil)

      case "isFullScreen":
        result(self.styleMask.contains(.fullScreen))

      case "setFullScreen":
        let wanted = (call.arguments as? [String: Any])?["fullScreen"] as? Bool ?? false
        // `toggleFullScreen` bascule sans condition : sans cette
        // comparaison, demander un état déjà atteint ferait l'inverse.
        if self.styleMask.contains(.fullScreen) != wanted {
          self.toggleFullScreen(nil)
        }
        result(nil)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
