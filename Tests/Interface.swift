import SwiftUI

@main @MainActor struct InterfaceTest {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let model = Center()
    model.meter.sample()
    let window = NSWindow(contentViewController: NSHostingController(rootView: Root(model: model)))
    window.setContentSize(NSSize(width: 900, height: 590))
    window.appearance = NSAppearance(named: .darkAqua)
    window.orderFrontRegardless()
    var slowest = 0.0
    let start = Date()
    for i in 0..<40 {
      let before = Date()
      model.page = [Page.audio, .pulse, .jobs, .settings, .home, .profiles,.dev,.files][i % 8]
      RunLoop.main.run(until: Date().addingTimeInterval(0.09))
      window.displayIfNeeded()
      slowest = max(slowest, Date().timeIntervalSince(before))
      if [33,38,39].contains(i), let view = window.contentView,
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      {
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(
          to: URL(fileURLWithPath: ".build/page-\(i).png"))
      }
    }
    print("40 switches", Date().timeIntervalSince(start), "slowest", slowest)
    precondition(slowest < 3 && model.sound.current != 0)
  }
}
