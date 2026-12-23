import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var players: TvPlayers?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    contentViewController = flutterViewController
    title = "Apna TV"
    appearance = NSAppearance(named: .darkAqua)
    titlebarAppearsTransparent = true
    backgroundColor = .black
    minSize = NSSize(width: 960, height: 568)
    setContentSize(NSSize(width: 1280, height: 720))
    center()

    RegisterGeneratedPlugins(registry: flutterViewController)
    players = TvPlayers(flutterViewController.registrar(forPlugin: "TvPlayer"))

    super.awakeFromNib()
  }
}
