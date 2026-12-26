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
    func sidebar(_ v: NSView) -> NSTableView? {
      if let table = v as? NSTableView { return table }
      for child in v.subviews { if let table = sidebar(child) { return table } }
      return nil
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    let initial = sidebar(window.contentView!)?.numberOfRows
    print("Sidebar at launch", initial as Any)
    var slowest = 0.0
    let start = Date()
    for i in 0..<40 {
      let before = Date()
      model.page = [Page.audio, .pulse, .jobs, .settings, .home, .clips, .dev, .files][i % 8]
      RunLoop.main.run(until: Date().addingTimeInterval(0.09))
      window.displayIfNeeded()
      if i == 2, let initial, let current = sidebar(window.contentView!)?.numberOfRows {
        print("Sidebar with developer tools", current)
        precondition(current == initial + 2)
      }
      slowest = max(slowest, Date().timeIntervalSince(before))
      if [33, 36, 38, 39].contains(i), let view = window.contentView,
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      {
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(
          to: URL(fileURLWithPath: ".build/page-\(i).png"))
      }
    }
    let elapsed = Date().timeIntervalSince(start)
    model.quick.register()
    print("Hotkey conflicts", model.quick.unavailable)
    model.page = .quick
    let session = MagicSession(nil)
    session.text = "150 * 1.2"
    session.makeQR()
    precondition(session.qr != nil)
    session.qr = nil
    model.quick.present(session, at: CGPoint(x: 120, y: 600))
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    guard let magic = app.windows.first(where: { $0.title == "Magic Copy" }) else {
      fatalError("Missing popup")
    }
    for (name, panel) in [("quick", window), ("magic", magic)] {
      if let view = panel.contentView,
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      {
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(
          to: URL(fileURLWithPath: ".build/" + name + ".png"))
      }
    }
    magic.close()
    let image = NSImage(size: CGSize(width: 650, height: 180))
    image.lockFocus()
    NSColor.white.setFill()
    NSRect(origin: .zero, size: image.size).fill()
    ("SCREEN PIN 123" as NSString).draw(
      at: CGPoint(x: 35, y: 54),
      withAttributes: [.font: NSFont.systemFont(ofSize: 60), .foregroundColor: NSColor.black])
    image.unlockFocus()
    let frame = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    var captured: CGImage?
    let renderer = WindowFrames(
      crop: CGRect(x: 0, y: 0, width: 650, height: 160), size: image.size,
      frameReady: { captured = $0 }, ended: {})
    renderer.render(CIImage(cgImage: frame))
    precondition(captured?.width == frame.width && captured?.height == frame.height * 160 / 180)
    let result = try! Pin.recognize(captured!)
    precondition(result.contains("123"))
    let first = Pin()
    let second = Pin()
    for pin in [first, second] {
      pin.image = frame
      model.quick.present(
        pin, rect: CGRect(x: 100, y: 120, width: 420, height: 160), screen: NSScreen.main!)
    }
    first.updateOpacity(0.6)
    precondition(model.quick.count == 2 && first.window?.alphaValue == 0.6)
    first.window?.close()
    precondition(model.quick.count == 1 && first.image == nil)
    model.quick.closePins()
    precondition(model.quick.count == 0 && second.image == nil)
    print("QR, Magic Copy, Vision OCR, multiple pins OK")
    model.quick.shutdown()
    print("40 switches", elapsed, "slowest", slowest)
    precondition(slowest < 3 && model.sound.current != 0)
  }
}
