import SwiftUI

struct Mini: View {
  @ObservedObject var model: Center
  @ObservedObject var meter: Meter
  let notch: Bool
  var body: some View {
    VStack(spacing: 12) {
      if !notch {
        HStack {
          Image(systemName: "waveform.path.ecg").foregroundStyle(.cyan)
          Text("MacCenter").fontWeight(.semibold)
          Spacer()
          Button {
            model.widget = false
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
          }.help("Скрыть виджет")
        }
      }
      if let now = meter.history.last {
        HStack(spacing: 22) {
          stat("Процессор", now.cpu, .cyan, meter.history.map(\.cpu))
          stat("Память", now.ram, .mint, meter.history.map(\.ram))
        }
      }
      if notch { Volume(sound: model.sound) }
      Divider()
      HStack {
        Button {
          model.show(.files)
        } label: {
          Label(
            meter.history.last.map { "Свободно " + bytes($0.freeDisk) } ?? "Файлы",
            systemImage: "internaldrive"
          ).lineLimit(1)
        }
        Spacer()
        if notch {
          Button {
            model.show(.clips)
          } label: {
            Image(systemName: "doc.on.clipboard")
          }.help("Буфер обмена")
          Button {
            model.show(.audio)
          } label: {
            Image(systemName: "speaker.wave.2")
          }.help("Звук")
        }
        Button {
          model.show(.home)
        } label: {
          Image(systemName: "arrow.up.right.square").font(.title3)
        }.help("Открыть MacCenter")
      }
    }.buttonStyle(.plain).padding(.horizontal, 18).padding(.bottom, 14).padding(
      .top, notch ? 6 : 14
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(
      notch ? Color.black : Color(red: 0.065, green: 0.10, blue: 0.16).opacity(0.94),
      in: UnevenRoundedRectangle(
        topLeadingRadius: notch ? 0 : 20, bottomLeadingRadius: 20, bottomTrailingRadius: 20,
        topTrailingRadius: notch ? 0 : 20)
    )
    .environment(\.colorScheme, .dark)
  }
  func stat(_ title: String, _ value: Double, _ color: Color, _ values: [Double]) -> some View {
    Button {
      model.show(.pulse)
    } label: {
      VStack(spacing: 6) {
        HStack {
          Text(title).foregroundStyle(.secondary)
          Spacer()
          Text(percent(value)).font(.headline).monospacedDigit()
        }
        Trace(values: values, color: color).frame(height: 30)
      }.contentShape(Rectangle())
    }
  }
}

@main @MainActor final class App: NSObject, NSApplicationDelegate {
  let model = Center()
  var mainWindow: NSWindow!
  var widget, notch: NSPanel!
  var item: NSStatusItem!
  var timer: Timer?
  var hoverTimer: Timer?
  var clipTimer: Timer?
  var lastScan = Date.distantPast
  var lastSample = Date.distantPast
  static func main() {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    model.quick.register()
    menus()
    updatePressure()
    let root = Root(model: model).environment(\.locale, Locale(identifier: "ru_RU"))
    mainWindow = NSWindow(contentViewController: NSHostingController(rootView: root))
    mainWindow.title = "MacCenter"
    mainWindow.titlebarAppearsTransparent = false
    mainWindow.titleVisibility = .hidden
    mainWindow.styleMask.insert([.resizable, .miniaturizable, .closable])
    mainWindow.isReleasedWhenClosed = false
    mainWindow.setContentSize(NSSize(width: 1010, height: 690))
    mainWindow.center()
    mainWindow.setFrameAutosaveName("MacCenter")
    widget = panel(false)
    notch = panel(true)
    model.showWindow = { [weak self] in self?.show() }
    model.panels = { [weak self] in self?.updatePanels() }
    model.meter.sample()
    model.clips.onToggle = { [weak self] in self?.clipboardTimer() }
    clipboardTimer()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
    updatePanels()
    show()
    timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    timer?.tolerance = 0.35
  }
  func panel(_ top: Bool) -> NSPanel {
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: top ? 358 : 282, height: top ? 176 : 164),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isFloatingPanel = top
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.isMovableByWindowBackground = !top
    panel.isReleasedWhenClosed = false
    panel.level =
      top ? .statusBar : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    panel.collectionBehavior =
      top
      ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      : [.canJoinAllSpaces, .stationary, .ignoresCycle]
    panel.contentView = NSHostingView(rootView: Mini(model: model, meter: model.meter, notch: top))
    if !top, let screen = NSScreen.main {
      let frame = screen.visibleFrame
      panel.setFrameTopLeftPoint(
        NSPoint(x: frame.maxX - panel.frame.width - 24, y: frame.maxY - 24))
      panel.setFrameAutosaveName("MacCenterWidget")
    }
    return panel
  }
  func updatePanels() {
    if model.widget {
      widget.orderFrontRegardless()
    } else {
      widget.orderOut(nil)
    }
    hoverTimer?.invalidate()
    if model.notch {
      hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.hover() }
      }
      hoverTimer?.tolerance = 0.05
    } else {
      notch.orderOut(nil)
    }
  }
  func clipboardTimer() {
    clipTimer?.invalidate()
    if model.clips.enabled {
      clipTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.model.clips.tick() }
      }
    }
  }
  @objc func wake() {
    lastScan = .distantPast
    lastSample = .distantPast
    tick()
  }
  func hover() {
    if model.quick.selecting {
      if notch.isVisible { notch.orderOut(nil) }
      return
    }
    if model.notch {
      let cursor = NSEvent.mouseLocation
      if let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) {
        let frame = screen.frame
        let inset = screen.safeAreaInsets.top
        let edge = NSRect(
          x: frame.midX - 85, y: frame.maxY - max(inset, 3), width: 170, height: max(inset, 3))
        if edge.contains(cursor), !notch.isVisible {
          model.sound.refresh()
          model.meter.sample()
          let top = frame.maxY - inset
          notch.setFrameTopLeftPoint(NSPoint(x: frame.midX - notch.frame.width / 2, y: top))
          notch.orderFrontRegardless()
        } else if notch.isVisible && !notch.frame.insetBy(dx: -10, dy: -10).contains(cursor)
          && !edge.contains(cursor)
        {
          notch.orderOut(nil)
        }
      } else {
        notch.orderOut(nil)
      }
    }
  }
  func updatePressure() {
    let value = pressureLevel()
    if model.pressure != value { model.pressure = value }
    let warning = model.warning
    item.button?.image = NSImage(
      systemSymbolName: warning == nil
        ? "waveform.path.ecg.rectangle" : "exclamationmark.triangle.fill",
      accessibilityDescription: warning ?? "MacCenter")
    item.button?.contentTintColor = warning == nil ? nil : (value == 4 ? .systemRed : .systemOrange)
    item.button?.toolTip = warning ?? "MacCenter"
  }
  func tick() {
    if pressureLevel() != model.pressure { updatePressure() }
    let visible = mainWindow.occlusionState.contains(.visible) && !mainWindow.isMiniaturized
    let panel = notch.isVisible || widget.occlusionState.contains(.visible)
    let low = ProcessInfo.processInfo.isLowPowerModeEnabled
    let now = Date()
    if (panel || visible && (model.page == .home || model.page == .dev || model.page == .pulse))
      && now.timeIntervalSince(lastSample) >= (low ? 5 : 1.5)
    {
      lastSample = now
      model.meter.sample()
    }
    let active = visible && (model.page == .jobs || model.page == .dev)
    if active && now.timeIntervalSince(lastScan) >= (low ? 45 : 10) {
      lastScan = now
      model.refresh()
      if visible && model.page == .dev { model.developer.refresh() }
    }
    if visible && model.page == .audio || notch.isVisible || model.sound.mixing {
      model.sound.refresh()
    }
    if let error = model.sound.error {
      model.sound.error = nil
      model.problem = error
    }
  }
  @objc func show() {
    model.meter.sample()
    mainWindow.deminiaturize(nil)
    mainWindow.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    model.quick.shutdown()
    timer?.invalidate()
    clipTimer?.invalidate()
    hoverTimer?.invalidate()
    guard model.sound.busy || model.sound.mixing else { return .terminateNow }
    model.sound.close { sender.reply(toApplicationShouldTerminate: true) }
    return .terminateLater
  }
  @objc func openPage(_ sender: NSMenuItem) {
    if let page = sender.representedObject as? Page { model.show(page) }
  }
  @objc func toggleWidget() { model.widget.toggle() }
  func menus() {
    let bar = NSMenu()
    NSApp.mainMenu = bar
    let appMenu = NSMenu()
    bar.addItem(withTitle: "MacCenter", action: nil, keyEquivalent: "").submenu = appMenu
    appMenu.addItem(withTitle: "Настройки…", action: #selector(openPage(_:)), keyEquivalent: ",")
      .representedObject = Page.settings
    appMenu.addItem(
      withTitle: "Скрыть MacCenter", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Завершить MacCenter", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    let edit = NSMenu(title: "Правка")
    bar.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
    for (title, name, key) in [
      ("Отменить", "undo:", "z"), ("Вырезать", "cut:", "x"), ("Скопировать", "copy:", "c"),
      ("Вставить", "paste:", "v"), ("Выбрать всё", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: title, action: Selector(name), keyEquivalent: key)
    }
    let windows = NSMenu(title: "Окно")
    bar.addItem(withTitle: windows.title, action: nil, keyEquivalent: "").submenu = windows
    windows.addItem(
      withTitle: "Закрыть", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windows.addItem(
      withTitle: "Свернуть", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    let sections = NSMenu(title: "Разделы")
    bar.addItem(withTitle: sections.title, action: nil, keyEquivalent: "").submenu = sections
    func populate(_ menu: NSMenu, shortcuts: Bool) {
      let advanced = NSMenu(title: "Для разработчиков")
      for page in Page.main + Page.technical {
        let parent = Page.technical.contains(page) ? advanced : menu
        let option = parent.addItem(
          withTitle: page.rawValue, action: #selector(openPage(_:)),
          keyEquivalent: shortcuts ? page.shortcut : "")
        option.representedObject = page
        option.target = self
        if !shortcuts {
          option.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
        }
      }
      menu.addItem(.separator())
      menu.addItem(withTitle: advanced.title, action: nil, keyEquivalent: "").submenu = advanced
    }
    populate(sections, shortcuts: true)
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(
      systemSymbolName: "waveform.path.ecg.rectangle", accessibilityDescription: "MacCenter")
    let menu = NSMenu()
    let magic = menu.addItem(
      withTitle: "Magic Copy    ⌥⌘C", action: #selector(QuickTools.magic), keyEquivalent: "")
    magic.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
    magic.target = model.quick
    let pin = menu.addItem(
      withTitle: "Screen Pin    ⌥⌘P", action: #selector(QuickTools.selectArea), keyEquivalent: "")
    pin.image = NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
    pin.target = model.quick
    menu.addItem(.separator())
    populate(menu, shortcuts: false)
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Показать / скрыть виджет", action: #selector(toggleWidget), keyEquivalent: ""
    ).target = self
    menu.addItem(
      withTitle: "Завершить MacCenter", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    item.menu = menu
  }
}
