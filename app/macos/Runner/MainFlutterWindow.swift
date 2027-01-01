import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // Java initial window size 1024x768, minimum 800x600, and
    // the size is remembered in preferences. There is no window
    // plugin, so read windowWidth/windowHeight (content size in
    // logical points, written by the Dart side) directly from
    // the settings file and restore it.
    self.contentMinSize = NSSize(width: 800, height: 600)
    var contentSize = NSSize(width: 1024, height: 768)
    let settingsPath = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/Ardestan/settings.json")
    if let data = try? Data(contentsOf: settingsPath),
      let object = try? JSONSerialization.jsonObject(with: data),
      let settings = object as? [String: Any]
    {
      if let width = (settings["windowWidth"] as? NSNumber)?.doubleValue,
        width > 0
      {
        contentSize.width = min(max(width, 800), 10000)
      }
      if let height = (settings["windowHeight"] as? NSNumber)?.doubleValue,
        height > 0
      {
        contentSize.height = min(max(height, 600), 10000)
      }
    }
    self.setContentSize(contentSize)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
