import IOKit.ps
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
    .background {
      if notch {
        Color.black.clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20))
      } else {
        WidgetBackdrop(background: model.widgetBackground)
      }
    }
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
  private lazy var musicPanel = MusicPanel(model.music)
  private lazy var musicBar = MusicTouchBar(music: model.music)
  private var musicActive = false
  private var openTransport = false
  var item: NSStatusItem!
  var timer: Timer?
  var mouseMonitors: [Any] = []
  var hoverPending = false
  var powerSource: CFRunLoopSource?
  let pressureSource = DispatchSource.makeMemoryPressureSource(
    eventMask: [.normal, .warning, .critical], queue: .main)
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
    mainWindow.touchBar = musicBar.bar
    model.music.saving = model.performance.saving || model.performance.hot
    model.music.changed = { [weak self] in self?.updateMusic() }
    model.quick.selectionChanged = { [weak self] in self?.updateMusic() }
    model.music.error = { [weak self] message in
      self?.model.problem = message
      self?.show()
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(updateMusic),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    model.showWindow = { [weak self] in self?.show() }
    model.panels = { [weak self] in self?.updatePanels() }
    model.sound.onMixingChange = { [weak self] in self?.scheduleUpdates() }
    model.powerChanged = { [weak self] in self?.applyPower() }
    for window in [mainWindow!, widget!, notch!] {
      window.acceptsMouseMovedEvents = true
      NotificationCenter.default.addObserver(
        self, selector: #selector(scheduleUpdates),
        name: NSWindow.didChangeOcclusionStateNotification, object: window)
    }
    for name in [ProcessInfo.thermalStateDidChangeNotification, .NSProcessInfoPowerStateDidChange] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(powerChanged), name: name, object: nil)
    }
    powerSource = IOPSNotificationCreateRunLoopSource(
      { context in
        guard let context else { return }
        MainActor.assumeIsolated {
          Unmanaged<App>.fromOpaque(context).takeUnretainedValue().applyPower()
        }
      }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
    if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
    pressureSource.setEventHandler { [weak self] in self?.updatePressure() }
    pressureSource.resume()
    model.clips.onToggle = { [weak self] in self?.clipboardTimer() }
    clipboardTimer()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
    updatePanels()
    show()
    if openTransport { showTransport() }
    scheduleUpdates()
  }
  @objc nonisolated func powerChanged() {
    Task { @MainActor in applyPower() }
  }
  func applyPower() {
    model.meter.refreshDetails = true
    let next = Performance.current(automatic: model.automaticSaving)
    guard model.performance != next else { return }
    model.performance = next
    model.music.saving = next.hot || next.saving
    scheduleUpdates()
    if timer != nil { tick() }
  }
  private var mainVisible: Bool {
    !mainWindow.isMiniaturized && mainWindow.occlusionState.contains(.visible)
  }
  private var notchVisible: Bool { notch.occlusionState.contains(.visible) }
  private var panelVisible: Bool { notchVisible || widget.occlusionState.contains(.visible) }
  @objc func scheduleUpdates() {
    let visible = mainVisible || panelVisible
    let interval = model.sound.mixing ? 2 : model.performance.sampleInterval
    if timer?.timeInterval == interval && (visible || model.sound.mixing) { return }
    timer?.invalidate()
    timer = nil
    guard visible || model.sound.mixing else { return }
    timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    timer?.tolerance = interval * 0.15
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
  @objc func updateMusic() {
    musicBar.update()
    if musicActive && !model.quick.selecting { musicPanel.display() } else { musicPanel.hide() }
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    guard urls.contains(where: { $0.absoluteString == "maccenter://music" }) else { return }
    if mainWindow == nil { openTransport = true } else { showTransport() }
  }
  private func showTransport() {
    openTransport = false
    model.show(.audio)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.musicBar.open() }
  }
  func updatePanels() {
    let active = model.notch && model.musicMode
    if musicActive != active {
      musicActive = active
      model.music.configure(active)
    }
    if model.widget {
      widget.orderFrontRegardless()
    } else {
      widget.orderOut(nil)
    }
    if model.notch && !model.musicMode && mouseMonitors.isEmpty {
      let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
      if let global = NSEvent.addGlobalMonitorForEvents(
        matching: mask, handler: { [weak self] _ in self?.scheduleHover() })
      {
        mouseMonitors.append(global)
      }
      if let local = NSEvent.addLocalMonitorForEvents(
        matching: mask,
        handler: { [weak self] event in
          self?.scheduleHover()
          return event
        })
      {
        mouseMonitors.append(local)
      }
    } else if !model.notch || model.musicMode {
      removeMonitors()
      notch.orderOut(nil)
    }
  }
  func removeMonitors() {
    mouseMonitors.forEach(NSEvent.removeMonitor)
    mouseMonitors.removeAll()
  }
  func scheduleHover() {
    guard !hoverPending else { return }
    hoverPending = true
    let delay = model.performance.saving || model.performance.hot ? 0.35 : 0.25
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      self?.hoverPending = false
      self?.hover()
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
    applyPower()
    if musicActive { model.music.configure(true) }
    updatePressure()
    lastScan = .distantPast
    lastSample = .distantPast
    tick()
  }
  func hover() {
    if model.quick.selecting {
      if notch.isVisible { notch.orderOut(nil) }
      return
    }
    if model.notch && !model.musicMode {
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
    let visible = mainVisible
    let policy = model.performance
    let now = Date()
    if (panelVisible
      || visible && (model.page == .home || model.page == .dev || model.page == .pulse))
      && now.timeIntervalSince(lastSample) >= policy.sampleInterval * 0.85
    {
      lastSample = now
      model.meter.sample()
    }
    let active = visible && (model.page == .jobs || model.page == .dev)
    if active && now.timeIntervalSince(lastScan) >= policy.scanInterval {
      lastScan = now
      model.refresh()
      if visible && model.page == .dev { model.developer.refresh() }
    }
    if visible && model.page == .audio || notchVisible || model.sound.mixing {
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
    musicActive = false
    model.music.configure(false)
    model.quick.shutdown()
    timer?.invalidate()
    clipTimer?.invalidate()
    removeMonitors()
    pressureSource.cancel()
    if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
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
