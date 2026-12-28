import Carbon.HIToolbox
import ScreenCaptureKit
import SwiftUI

private let hotKeySignature: OSType = 0x4D43_5452
private func toolHotkey(
  _ call: EventHandlerCallRef?, _ event: EventRef?, _ pointer: UnsafeMutableRawPointer?
) -> OSStatus {
  var key = EventHotKeyID()
  guard let pointer,
    GetEventParameter(
      event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
      MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == hotKeySignature
  else { return OSStatus(eventNotHandledErr) }
  MainActor.assumeIsolated {
    let tools = Unmanaged<QuickTools>.fromOpaque(pointer).takeUnretainedValue()
    if key.id == 1 { tools.magic() } else { tools.selectArea() }
  }
  return noErr
}

@MainActor final class QuickTools: NSObject, ObservableObject, NSWindowDelegate {
  private var hotkeys: [EventHotKeyRef] = []
  private var handler: EventHandlerRef?
  @Published var shortcuts = UserDefaults.standard.object(forKey: "quickShortcuts") as? Bool ?? true
  {
    didSet {
      UserDefaults.standard.set(shortcuts, forKey: "quickShortcuts")
      register()
    }
  }
  @Published var unavailable: [String] = []
  private var magicWindow: NSPanel?
  private var session: MagicSession?
  var selectionChanged: () -> Void = {}
  private var selectors: [NSPanel] = [] { didSet { selectionChanged() } }
  var selecting: Bool { !selectors.isEmpty || working }
  private var mode = false
  private var working = false { didSet { selectionChanged() } }
  private var pins: [NSPanel: Pin] = [:]
  init(performance: Performance) { self.performance = performance }
  var performance: Performance {
    didSet { for pin in pins.values { pin.apply(performance) } }
  }
  @Published var count = 0
  func register() {
    for key in hotkeys { UnregisterEventHotKey(key) }
    hotkeys.removeAll()
    unavailable = []
    guard shortcuts else { return }
    if handler == nil {
      var spec = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      guard
        InstallEventHandler(
          GetApplicationEventTarget(), toolHotkey, 1, &spec,
          Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
      else {
        unavailable = ["⌥⌘C", "⌥⌘P"]
        return
      }
    }
    for (index, code) in [kVK_ANSI_C, kVK_ANSI_P].enumerated() {
      var ref: EventHotKeyRef?
      let id = EventHotKeyID(signature: hotKeySignature, id: UInt32(index + 1))
      if RegisterEventHotKey(
        UInt32(code), UInt32(optionKey | cmdKey), id, GetApplicationEventTarget(), 0, &ref)
        == noErr, let ref
      {
        hotkeys.append(ref)
      } else {
        unavailable.append(index == 0 ? "⌥⌘C" : "⌥⌘P")
      }
    }
  }
  func shutdown() {
    cancelSelection()
    for key in hotkeys { UnregisterEventHotKey(key) }
    if let handler { RemoveEventHandler(handler) }
    closePins()
    magicWindow?.close()
  }
  private func floating(_ title: String, size: CGSize, resizable: Bool) -> NSPanel {
    var style: NSWindow.StyleMask = [.titled, .closable, .nonactivatingPanel]
    if resizable { style.insert(.resizable) }
    let window = CapturePanel(
      contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.title = title
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    window.hidesOnDeactivate = false
    window.isMovableByWindowBackground = true
    return window
  }
  private func place(_ panel: NSPanel, at point: CGPoint) {
    let frame =
      (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame ?? .zero
    let x = max(frame.minX, min(point.x + 14, frame.maxX - panel.frame.width - 8))
    let y = min(frame.maxY, max(point.y + 22, frame.minY + panel.frame.height + 8))
    panel.setFrameTopLeftPoint(NSPoint(x: x, y: y))
  }
  @objc func magic() {
    guard selectors.isEmpty else { return }
    let cursor = NSEvent.mouseLocation
    let selected = TextSelection.read()
    if let magicWindow, selected == nil {
      place(magicWindow, at: cursor)
      magicWindow.makeKeyAndOrderFront(nil)
      return
    }
    present(MagicSession(selected), at: cursor)
  }
  func present(_ data: MagicSession, at cursor: CGPoint) {
    magicWindow?.close()
    let window = floating("Magic Copy", size: CGSize(width: 398, height: 390), resizable: false)
    let host = NSHostingController(
      rootView: MagicPanel(session: data, close: { [weak window] in window?.close() }))
    host.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
    window.contentViewController = host
    window.setContentSize(host.view.fittingSize)
    place(window, at: cursor)
    self.session = data
    magicWindow = window
    window.makeKeyAndOrderFront(nil)
  }
  func windowWillClose(_ notification: Notification) {
    guard let window = notification.object as? NSPanel else { return }
    if window === magicWindow {
      session?.voice.stopSpeaking(at: .immediate)
      session = nil
      magicWindow = nil
    }
    if let pin = pins.removeValue(forKey: window) {
      pin.close()
      count = pins.count
    }
  }
  @objc func closePins() { for window in Array(pins.keys) { window.close() } }
  func error(_ title: String, _ message: String, privacy: Bool = false) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    if privacy {
      alert.addButton(withTitle: "Настройки macOS")
      alert.addButton(withTitle: "Отмена")
    }
    if alert.runModal() == .alertFirstButtonReturn && privacy {
      openPrivacy("Privacy_ScreenCapture")
    }
  }
  @objc func selectArea() {
    guard !working else { return }
    if !selectors.isEmpty {
      cancelSelection()
      return
    }
    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
      error(
        "Нужен доступ к экрану",
        "Разрешите MacCenter запись экрана в настройках конфиденциальности. Если macOS предложит перезапуск, повторите захват после него.",
        privacy: true)
      return
    }
    mode = false
    var key: NSPanel?
    for screen in NSScreen.screens {
      let panel = CapturePanel(
        contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
      panel.backgroundColor = .clear
      panel.isOpaque = false
      panel.hasShadow = false
      panel.level = .screenSaver
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      panel.hidesOnDeactivate = false
      panel.isReleasedWhenClosed = false
      let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
      view.toggle = { [weak self] in
        guard let self else { return }
        self.mode.toggle()
        for selector in self.selectors {
          (selector.contentView as? SelectionView)?.live = self.mode
        }
      }
      view.finish = { [weak self] rect in
        guard let self else { return }
        self.cancelSelection()
        guard let rect else { return }
        self.working = true
        let live = self.mode
        Task {
          defer { self.working = false }
          do {
            try await Task.sleep(for: .milliseconds(110))
            try await self.capture(rect, screen: screen, live: live)
          } catch { self.error("Не удалось закрепить область", error.localizedDescription) }
        }
      }
      panel.contentView = view
      panel.setFrame(screen.frame, display: true)
      panel.makeFirstResponder(view)
      selectors.append(panel)
      panel.orderFrontRegardless()
      if screen.frame.contains(NSEvent.mouseLocation) { key = panel }
    }
    (key ?? selectors.first)?.makeKey()
  }
  func cancelSelection() {
    for panel in selectors {
      panel.orderOut(nil)
      panel.close()
    }
    selectors = []
  }
  private func capture(_ rect: CGRect, screen: NSScreen, live: Bool) async throws {
    guard
      let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
        as? CGDirectDisplayID, let primary = NSScreen.screens.first
    else { throw Issue("Дисплей недоступен.") }
    let local = captureArea(rect, in: CGRect(origin: .zero, size: screen.frame.size))
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let pin = Pin()
    pin.apply(performance)
    if live {
      let global = local.offsetBy(dx: screen.frame.minX, dy: primary.frame.maxY - screen.frame.maxY)
      let center = CGPoint(x: global.midX, y: global.midY)
      let ordered =
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
      let ids = ordered.compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
      let windows = Dictionary(
        uniqueKeysWithValues: content.windows.filter { $0.windowLayer == 0 }.map {
          ($0.windowID, $0)
        })
      guard
        let source = ids.compactMap({ windows[$0] }).first(where: { $0.frame.contains(center) }),
        source.frame.contains(global),
        !pins.keys.contains(where: { $0.windowNumber == Int(source.windowID) })
      else {
        throw Issue(
          "Выделите фрагмент внутри одного обычного окна. Для нескольких окон используйте «Снимок»."
        )
      }
      try await pin.follow(
        source, area: global.offsetBy(dx: -source.frame.minX, dy: -source.frame.minY))
    } else {
      guard let display = content.displays.first(where: { $0.displayID == id }) else {
        throw Issue("Дисплей недоступен.")
      }
      let filter = SCContentFilter(display: display, excludingWindows: [])
      let config = SCStreamConfiguration()
      config.showsCursor = false
      config.sourceRect = local
      config.width = max(1, Int(local.width * screen.backingScaleFactor))
      config.height = max(1, Int(local.height * screen.backingScaleFactor))
      pin.image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
    }
    present(pin, rect: rect, screen: screen)
  }
  func present(_ pin: Pin, rect: CGRect, screen: NSScreen) {
    let ratio = min(
      1,
      min(
        screen.visibleFrame.width * 0.68 / rect.width,
        screen.visibleFrame.height * 0.65 / rect.height))
    let size = CGSize(
      width: max(285, rect.width * ratio), height: max(165, rect.height * ratio + 44))
    let panel = floating("Screen Pin", size: size, resizable: true)
    pin.window = panel
    pin.apply(performance)
    pins[panel] = pin
    count = pins.count
    let host = NSHostingView(rootView: PinView(pin: pin))
    host.sizingOptions = [.minSize]
    panel.contentView = host
    panel.setContentSize(size)
    place(panel, at: CGPoint(x: rect.maxX + screen.frame.minX, y: rect.maxY + screen.frame.minY))
    panel.orderFrontRegardless()
  }
}

struct QuickPage: View {
  @ObservedObject var tools: QuickTools
  var body: some View {
    Block {
      section(
        "wand.and.stars", "Magic Copy", "⌥⌘C", .purple,
        "Выделите текст в приложении и нажмите ⌥⌘C. В панели можно сменить раскладку, перевести текст и скопировать результат. В редактируемых полях доступна замена.",
        "Открыть панель", tools.magic)
      Divider()
      section(
        "pin.fill", "Screen Pin", "⌥⌘P", .orange,
        "Нажмите ⌥⌘P и обведите область мышью. Tab переключает снимок и живое окно, Esc отменяет выбор. Для живого режима выделите часть одного окна.",
        "Выделить область", tools.selectArea)
      if tools.count > 0 {
        Divider()
        HStack {
          Text("Закреплено окон: \(tools.count)")
          Spacer()
          Button("Закрыть все") { tools.closePins() }
        }.padding(16)
      }
    }
    Block {
      Toggle("Глобальные сочетания клавиш", isOn: $tools.shortcuts).toggleStyle(.switch).padding(16)
      if !tools.unavailable.isEmpty {
        Text(
          "Уже занято: " + tools.unavailable.joined(separator: ", ")
            + ". Используйте команды в строке меню."
        ).foregroundStyle(.orange).padding([.horizontal, .bottom])
      }
    }
    Text(
      "Для чтения выделения включите «Универсальный доступ», для закрепления — «Запись экрана». Снимки остаются в памяти до закрытия окна. Поиск отправляет текст в Google только по нажатию."
    ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    HStack {
      Button("Универсальный доступ…") { openPrivacy("Privacy_Accessibility") }
      Button("Запись экрана…") { openPrivacy("Privacy_ScreenCapture") }
    }
  }
  func section(
    _ symbol: String, _ title: String, _ keys: String, _ tint: Color, _ description: String,
    _ label: String, _ action: @escaping () -> Void
  ) -> some View {
    HStack(alignment: .top, spacing: 15) {
      Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
        .frame(width: 42, height: 42).background(
          tint.gradient, in: RoundedRectangle(cornerRadius: 12))
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text(title).font(.title3.bold())
          Spacer()
          Text(keys).font(.system(.body, design: .rounded).weight(.medium)).padding(.horizontal, 8)
            .padding(.vertical, 4).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        }
        Text(description).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Button(label, action: action)
      }
    }.padding(18)
  }
}
