import Cocoa
import FlutterMacOS
import Sparkle

@main
class AppDelegate: FlutterAppDelegate {
  @IBOutlet private weak var updateMenuItem: NSMenuItem?
  private var updaterController: SPUStandardUpdaterController?
  private var updateChannelMessage = "Cette version de Nyanim n’a pas de canal de mise à jour configuré."

  override func applicationDidFinishLaunching(_ notification: Notification) {
    let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL")
    let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey")
    guard feed != nil || key != nil else { return }
    guard let feed = feed as? String,
          let url = URL(string: feed), url.scheme == "https", url.host != nil,
          let key = key as? String, Data(base64Encoded: key)?.count == 32 else {
      updateChannelMessage = "La configuration du canal de mise à jour de cette version est incomplète ou invalide."
      return
    }

    let controller = SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )
    updaterController = controller
    updateMenuItem?.target = controller
    updateMenuItem?.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
  }

  @IBAction private func showUpdateChannelStatus(_ sender: Any?) {
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = "Mises à jour de Nyanim"
    alert.informativeText = updateChannelMessage
    alert.addButton(withTitle: "OK")
    alert.runModal()
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
