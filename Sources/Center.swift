import SwiftUI

enum Page: String, CaseIterable, Identifiable {
  case home = "Главная"
  case pulse = "Память и батарея"
  case jobs = "Процессы и порты"
  case audio = "Звук"
  case clips = "Буфер обмена"
  case quick = "Инструменты"
  case files = "Файлы"
  case settings = "Настройки"
  case dev = "Dev Manager"
  static let main: [Page] = [.home, .quick, .pulse, .files, .audio, .clips, .settings]
  static let technical: [Page] = [.jobs, .dev]
  var shortcut: String {
    switch self {
    case .quick: "7"
    case .home: "1"
    case .pulse: "2"
    case .jobs: "3"
    case .audio: "4"
    case .clips: "5"
    case .files: "6"
    case .settings: "8"
    case .dev: "9"
    }
  }
  var id: Self { self }
  var symbol: String {
    switch self {
    case .dev: "shippingbox.fill"
    case .quick: "wand.and.stars"
    case .home: "house.fill"
    case .pulse: "waveform.path.ecg"
    case .jobs: "terminal.fill"
    case .audio: "speaker.wave.2.fill"
    case .clips: "doc.on.clipboard.fill"
    case .files: "arrow.down.circle.fill"
    case .settings: "gearshape.fill"
    }
  }
  var tint: Color {
    switch self {
    case .dev: .cyan
    case .quick: .indigo
    case .home: .blue
    case .pulse: .pink
    case .jobs: .indigo
    case .audio: .orange
    case .clips: .purple
    case .files: .green
    case .settings: .gray
    }
  }
}

func percent(_ value: Double) -> String { "\(Int((value*100).rounded()))%" }
func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

@MainActor final class Center: ObservableObject {
  @Published var page: Page? = .home
  let meter = Meter()
  @Published var processes: [MacProcess] = []
  @Published var loading = false
  @Published var problem: String?
  @Published var stopping: MacProcess?
  @Published var serverOnly = true
  @Published var lastScan: Date?
  @Published var status: String?
  let widgetBackground = WidgetBackground()
  @Published var widget = UserDefaults.standard.bool(forKey: "widget") {
    didSet {
      UserDefaults.standard.set(widget, forKey: "widget")
      panels()
    }
  }
  @Published var notch = UserDefaults.standard.object(forKey: "notch") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(notch, forKey: "notch")
      panels()
    }
  }
  let music = MusicController()
  @Published var musicMode = UserDefaults.standard.object(forKey: "musicMode") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(musicMode, forKey: "musicMode")
      panels()
    }
  }
  var powerChanged: () -> Void = {}
  @Published var automaticSaving: Bool {
    didSet {
      UserDefaults.standard.set(automaticSaving, forKey: "automaticSaving")
      powerChanged()
    }
  }
  @Published var performance: Performance {
    didSet { quick.performance = performance }
  }
  let quick: QuickTools
  init() {
    let automatic = UserDefaults.standard.object(forKey: "automaticSaving") as? Bool ?? true
    let policy = Performance.current(automatic: automatic)
    automaticSaving = automatic
    performance = policy
    quick = QuickTools(performance: policy)
  }
  let developer = Developer(), fileSearch = FileSearch()
  @Published var pressure = pressureLevel()
  var warning: String? {
    switch pressure {
    case 2: return "Повышенная нагрузка на ОЗУ"
    case 4: return "Критическая нехватка ОЗУ"
    default: return nil
    }
  }
  let clips = Clips(), sound = Sound()
  var showWindow: () -> Void = {}
  var panels: () -> Void = {}

  var servers: [MacProcess] {
    processes.filter { !$0.ports.isEmpty }.sorted { $0.priority < $1.priority }
  }
  func show(_ destination: Page) {
    if destination == .jobs { serverOnly = true }
    page = destination
    showWindow()
  }
  func refresh() {
    guard !loading else { return }
    loading = true
    Task {
      defer { loading = false }
      do {
        processes = try await Task.detached(priority: .utility) { try jobs() }.value
        lastScan = Date()
      } catch { problem = error.localizedDescription }
    }
  }
  func stop(_ job: MacProcess) {
    do {
      try job.stop()
      status = "Запрос на завершение отправлен · " + job.name
      Task {
        try? await Task.sleep(for: .seconds(1))
        refresh()
        try? await Task.sleep(for: .seconds(3))
        status = nil
      }
    } catch { problem = error.localizedDescription }
  }
}
typealias LocalState<Value> = SwiftUI.State<Value>

@MainActor final class Meter: ObservableObject {
  @Published var history: [Pulse] = []
  @Published var battery: BatteryHealth?
  private var ticks = Ticks()
  private var checked = Date.distantPast
  private var sampling = false
  var refreshDetails = true
  func sample() {
    guard !sampling else { return }
    sampling = true
    let old = ticks
    let cached = refreshDetails ? nil : history.last
    refreshDetails = false
    Task {
      let value = await Task.detached(priority: .utility) { Pulse(previous: old, cached: cached) }
        .value
      ticks = value.ticks
      history = Array((history + [value]).suffix(60))
      sampling = false
    }
    if Date().timeIntervalSince(checked) > 1800 {
      checked = Date()
      Task { battery = await Task.detached(priority: .utility) { BatteryHealth.read() }.value }
    }
  }
}
