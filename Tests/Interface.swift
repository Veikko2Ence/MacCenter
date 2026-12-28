import SwiftUI

@main @MainActor struct InterfaceTest {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    do {
      let bounds = CGRect(x: 12, y: 33, width: 1249, height: 800)
      let rect = YandexStrip.region(window: bounds, player: nil, needsText: true)!
      precondition(rect == CGRect(x: 224, y: 708, width: 350, height: 80))
      precondition(YandexStrip.region(window: .zero, player: nil, needsText: false) == nil)
      let player = CGRect(x: 92, y: 741, width: 1157, height: 80)
      precondition(YandexStrip.region(window: bounds, player: player, needsText: false)
        == CGRect(x: 80, y: 708, width: 80, height: 80))
      let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 700, pixelsHigh: 160,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
      NSColor.black.setFill()
      CGRect(x: 0, y: 0, width: 700, height: 160).fill()
      NSColor.red.setFill()
      CGRect(x: 18, y: 16, width: 128, height: 128).fill()
      for (title, y) in [("Тихий берег", 84), ("Ocean Drive", 42)] {
        (title as NSString).draw(at: CGPoint(x: 163, y: y),
          withAttributes: [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.white])
      }
      NSGraphicsContext.restoreGraphicsState()
      let image = bitmap.cgImage!
      let lines = YandexStrip.text(image)
      print("Yandex OCR", lines as Any)
      precondition(lines?.title == "Тихий берег" && lines?.artist == "Ocean Drive")
      let art = NSBitmapImageRep(data: YandexStrip.cover(image)!)!
      precondition(art.pixelsWide == 128 && art.pixelsHigh == 128 && art.colorAt(x: 64,y: 64)!.redComponent > 0.9)
    }
    let suite = "WidgetTest." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let background = WidgetBackground(defaults: prefs)
    background.setColor(.systemPurple)
    precondition(WidgetBackground(defaults: prefs).customColor != nil)
    let picture = URL(fileURLWithPath: "Assets/MacCenter.png")
    try! background.setImage(picture)
    let restored = WidgetBackground(defaults: prefs)
    precondition(restored.image != nil && restored.customColor == nil)
    precondition((try? restored.setImage(URL(fileURLWithPath: "Info.plist"))) == nil)
    precondition(restored.image != nil)
    restored.reset()
    precondition(WidgetBackground(defaults: prefs).image == nil && restored.customColor == nil)
    print("Widget color, picture, invalid file and reset OK")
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
      if [32, 33, 35, 36, 38, 39].contains(i), let view = window.contentView,
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      {
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(
          to: URL(fileURLWithPath: ".build/page-\(i).png"))
      }
    }
    let elapsed = Date().timeIntervalSince(start)
    let touch = MusicTouchBar(music: model.music)
    window.touchBar = touch.bar
    let popover = touch.bar.templateItems.first as? NSPopoverTouchBarItem
    precondition(popover?.collapsedRepresentationImage != nil)
    let transport = popover?.popoverTouchBar.templateItems.first as? NSCustomTouchBarItem
    let stack = transport?.view as? NSStackView
    precondition(stack?.arrangedSubviews.compactMap { ($0 as? NSButton)?.tag } == [18, 16, 17])
    let testTrack = MusicTrack(
      app: MusicSource.music, service: "Музыка", title: "Трамвай до набережной",
      artist: "Полярный круг", position: 87, duration: 233)
    for (expanded, top, gap, width, height, name) in [
      (true, 0.0, 18.0, 350.0, 152.0, "music-expanded"),
      (false, 0, 18, 252, 34, "music-pill"),
      (false, 32, 186, 262, 56, "music-notch"),
      (true, 32, 186, 350, 184, "music-open"),
    ] {
      let card = MusicCard(
        track: testTrack, art: MusicArt(track: testTrack), paused: false,
        expanded: expanded, gap: gap, top: top, music: model.music)
      let view = NSHostingView(rootView: card)
      view.sizingOptions = []
      let testPanel = NSPanel(
        contentRect: CGRect(x: 0, y: 0, width: width, height: height),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      testPanel.contentView = view
      testPanel.orderFrontRegardless()
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: bitmap)
      try! bitmap.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: ".build/" + name + ".png"))
      testPanel.orderOut(nil)
    }
    do {
      let panel = NSPanel(
        contentRect: CGRect(x: 0, y: 0, width: 350, height: 22),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      var results = [Double]()
      let view = NSHostingView(
        rootView: TrackProgress(tint: .pink, paused: false, elapsed: 0, duration: 200) {
          results.append($0)
        })
      view.sizingOptions = []
      panel.contentView = view
      panel.orderFrontRegardless()
      func send(_ type: NSEvent.EventType, _ x: CGFloat) {
        let event = NSEvent.mouseEvent(
          with: type, location: CGPoint(x: x, y: 11), modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        panel.sendEvent(event)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
      }
      RunLoop.main.run(until: Date().addingTimeInterval(0.3))
      send(.leftMouseDown, 175)
      send(.leftMouseUp, 175)
      send(.leftMouseDown, 105)
      send(.leftMouseDragged, 258)
      send(.leftMouseUp, 258)
      print("Seek fractions", results)
      guard results.count == 2, abs(results[0] - 0.5) < 0.03, results[1] > 0.75 else { exit(1) }
      panel.orderOut(nil)
    }
    print("Music cards and Touch Bar OK")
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
    let reduced = Pin.ocrImage(captured!, limit: 520)
    precondition(reduced.width == 520 && reduced.height == 128)
    precondition(Pin.ocrImage(reduced, limit: 2048) === reduced)
    let result = try! Pin.recognize(captured!, limit: 520)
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
