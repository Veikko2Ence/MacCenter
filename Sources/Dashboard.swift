import SwiftUI

extension Color {
  static let graphite = Color(
    nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.067, green: 0.071, blue: 0.085, alpha: 1) : .windowBackgroundColor
    })
  static let surface = Color(
    nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.101, green: 0.11, blue: 0.133, alpha: 1) : .controlBackgroundColor
    })
}

struct Tile: View {
  let page: Page
  var body: some View {
    Image(systemName: page.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(
      .white
    ).frame(width: 24, height: 24).background(
      page.tint.gradient, in: RoundedRectangle(cornerRadius: 6))
  }
}

struct Block<Content: View>: View {
  @ViewBuilder let content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 0) { content }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        Color.surface,
        in: RoundedRectangle(cornerRadius: 14)
      )
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
  }
}

struct Root: View {
  @LocalState private var expanded = false
  @ObservedObject var model: Center
  var body: some View {
    NavigationSplitView {
      List(selection: $model.page) {
        ForEach(Page.main) { item in side(item) }
        Section(isExpanded: $expanded) {
          ForEach(Page.technical) { item in side(item) }
        } header: {
          Text("Для разработчиков")
        }
      }.listStyle(.sidebar).navigationSplitViewColumnWidth(min: 206, ideal: 224, max: 270)
        .onChange(of: model.page, initial: true) {
          if let page = model.page, Page.technical.contains(page) { expanded = true }
        }
        .onChange(of: expanded) {
          if !expanded, let page = model.page, Page.technical.contains(page) { model.page = .home }
        }
        .safeAreaInset(edge: .bottom) {
          HStack {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
            Text("MacCenter").font(.headline)
            Spacer()
          }.padding(14)
        }
    } detail: {
      let page = model.page ?? .home
      VStack(spacing: 0) {
        HStack {
          Text(page.rawValue).font(.system(size: 26, weight: .bold))
          Spacer()
          if page == .jobs {
            if let time = model.lastScan {
              Text(time, style: .time).foregroundStyle(.secondary).font(.callout)
            }
            Button {
              model.refresh()
            } label: {
              Image(systemName: "arrow.clockwise")
            }.buttonStyle(.borderless).help("Обновить процессы").keyboardShortcut("r").disabled(
              model.loading)
          }
        }
        .padding(.horizontal, 26).padding(.vertical, 16)
        if page != .home, let warning = model.warning {
          HStack {
            Label(warning, systemImage: "exclamationmark.triangle.fill").fontWeight(.medium)
            Spacer()
            Button("Что делать?") { model.page = .home }.buttonStyle(.link)
          }.padding(.horizontal, 26).padding(.vertical, 9).background(Color.orange.opacity(0.16))
        }
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            switch page {
            case .home: HomePage(model: model, meter: model.meter)
            case .pulse: Metrics(meter: model.meter)
            case .jobs: JobPage(model: model).onAppear { model.refresh() }
            case .audio: AudioPage(music: model.music, sound: model.sound)
            case .dev: DevPage(model: model, dev: model.developer, meter: model.meter)
            case .files: FilesPage(search: model.fileSearch)
            case .clips: ClipboardPage(clips: model.clips)

            case .quick: QuickPage(tools: model.quick)
            case .settings: SettingsPage(model: model)
            }
          }.frame(maxWidth: 920, alignment: .leading).padding(.horizontal, 26).padding(
            .vertical, 20
          )
          .frame(maxWidth: .infinity)
        }.id(page)
      }.background(Color.graphite)
    }
    .frame(minWidth: 840, minHeight: 560)
    .alert(
      "Завершить процесс?",
      isPresented: Binding(
        get: { model.stopping != nil }, set: { if !$0 { model.stopping = nil } }),
      presenting: model.stopping
    ) { job in
      Button("Отмена", role: .cancel) {}
      Button("Завершить", role: .destructive) { model.stop(job) }
    } message: { job in
      Text(
        "\(job.name) · PID \(job.id)\n\(job.folder ?? job.executable)\nВсе соединения этого процесса закроются. Несохранённые данные могут быть потеряны."
      )
    }
    .alert(
      "MacCenter",
      isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    ) {
      Button("OK") { model.problem = nil }
    } message: {
      Text(model.problem ?? "")
    }
    .overlay(alignment: .bottom) {
      if let status = model.status {
        Text(status).padding(10).background(.regularMaterial, in: Capsule()).padding()
      }
    }
  }
  func side(_ page: Page) -> some View {
    HStack(spacing: 10) {
      Tile(page: page)
      Text(page.rawValue)
    }.padding(.vertical, 3).tag(page)
  }
}

struct Trace: View {
  let values: [Double], color: Color
  var body: some View {
    Canvas { context, size in
      for fraction in [0.25, 0.5, 0.75] {
        var rule = Path()
        rule.move(to: CGPoint(x: 0, y: size.height * fraction))
        rule.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
        context.stroke(
          rule, with: .color(.secondary.opacity(0.17)),
          style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
      }
      var line = Path()
      for (index, value) in values.enumerated() {
        let point = CGPoint(
          x: size.width * Double(index) / Double(max(1, values.count - 1)),
          y: (size.height - 6) * (1 - value) + 3)
        if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
      }
      if let end = line.currentPoint {
        var area = line
        area.addLine(to: CGPoint(x: end.x, y: size.height))
        area.addLine(to: CGPoint(x: 0, y: size.height))
        area.closeSubpath()
        context.fill(
          area,
          with: .linearGradient(
            Gradient(colors: [color.opacity(0.28), color.opacity(0.025)]), startPoint: .zero,
            endPoint: CGPoint(x: 0, y: size.height)))
        context.stroke(
          line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        context.fill(
          Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)),
          with: .color(color))
      }
    }.padding(.trailing, 3).accessibilityHidden(true)
  }
}

struct Metrics: View {

  @ObservedObject var meter: Meter
  @LocalState private var details = false
  var body: some View {
    if let now = meter.history.last {
      Block {
        row("memorychip", "Занято памяти", memoryText(now.used) + " из " + memoryText(now.total))
        ProgressView(value: now.ram).tint(.teal).padding(.horizontal, 16).padding(.bottom, 16)
        Divider()
        row(
          "internaldrive", "Свободно на диске",
          now.totalDisk > 0 ? bytes(now.freeDisk) : "Нет данных")
        Divider()
        row("battery.75percent", "Питание", now.battery)
      }
      if let battery = meter.battery {
        Text("Аккумулятор").font(.title3.bold())
        Block {
          HStack(spacing: 20) {
            if let capacity = battery.capacity {
              ZStack {
                Circle().stroke(.secondary.opacity(0.15), lineWidth: 7)
                Circle().trim(from: 0, to: Double(capacity) / 100).stroke(
                  Color.mint, style: StrokeStyle(lineWidth: 7, lineCap: .round)
                ).rotationEffect(.degrees(-90))
                Text("\(capacity)%").font(.system(size: 18, weight: .semibold, design: .rounded))
              }.frame(width: 74, height: 74)
            }
            VStack(alignment: .leading, spacing: 5) {
              Text("Максимальная ёмкость").font(.headline)
              Text(battery.estimated ? "Оценка по данным контроллера" : "По данным macOS")
                .foregroundStyle(.secondary)
              if let wear = battery.wear {
                Text("Износ · \(wear)%").fontWeight(.medium)
              } else {
                Text("Нет данных о ёмкости")
              }
            }
            Spacer()
            if let cycles = battery.cycles {
              VStack(alignment: .trailing) {
                Text(String(cycles)).font(.title.bold())
                Text("Циклы зарядки").foregroundStyle(.secondary)
              }
            }
          }.padding(20)
        }
      }
      DisclosureGroup("Подробные показатели", isExpanded: $details) {
        VStack(spacing: 14) {
          Block {
            HStack(spacing: 20) {
              graph("Процессор", "cpu", .blue, meter.history.map(\.cpu))
              Divider()
              graph("Память", "memorychip", .teal, meter.history.map(\.ram))
            }.padding(18)
          }
          MemoryRow(pulse: now)
          Block {
            row(
              "leaf", "Энергосбережение",
              ProcessInfo.processInfo.isLowPowerModeEnabled ? "Включено" : "Выключено")
            Divider()
            row("thermometer.medium", "Тепловое состояние", now.thermal)
            Divider()
            row(
              "clock", "Время работы",
              Duration.seconds(Int(ProcessInfo.processInfo.systemUptime)).formatted(
                .units(allowed: [.days, .hours, .minutes], width: .abbreviated)))
          }
        }.padding(.top, 12)
      }.font(.headline)
    }
  }
  func row(_ icon: String, _ title: String, _ value: String) -> some View {
    HStack {
      Image(systemName: icon).frame(width: 22).foregroundStyle(.secondary)
      Text(title)
      Spacer()
      Text(value).monospacedDigit()
    }.padding(15)
  }
  func graph(_ title: String, _ symbol: String, _ color: Color, _ values: [Double]) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(title, systemImage: symbol).font(.headline).foregroundStyle(color)
      Text(percent(values.last ?? 0)).font(.system(size: 32, weight: .medium, design: .rounded))
        .monospacedDigit()
      Trace(values: values, color: color).frame(height: 88)
    }.frame(maxWidth: .infinity)
  }
}

struct JobPage: View {
  @ObservedObject var model: Center
  @LocalState private var query = ""
  @LocalState private var sortByMemory = false
  @LocalState private var limit = 40
  var body: some View {
    Picker("Показать", selection: $model.serverOnly) {
      Text("Серверы (\(model.servers.count))").tag(true)
      Text("Все мои процессы (\(model.processes.count))").tag(false)
    }.pickerStyle(.segmented).labelsHidden()
    HStack {
      TextField("Имя, PID, порт или папка", text: $query).textFieldStyle(.roundedBorder)
      Picker("Сортировка", selection: $sortByMemory) {
        Text("По CPU").tag(false)
        Text("По памяти").tag(true)
      }.labelsHidden().frame(width: 134)
    }
    Text(
      model.serverOnly
        ? "Процессы текущего пользователя с открытыми TCP-портами. Среди них могут быть служебные приложения."
        : "100% CPU соответствует одному ядру. Системные службы защищены от остановки."
    ).foregroundStyle(.secondary)
    let filtered = (model.serverOnly ? model.servers.sorted { $0.cpu > $1.cpu } : model.processes)
      .filter { job in
        query.isEmpty
          || "\(job.name) \(job.id) \(job.ports) \(job.folder ?? "")"
            .localizedCaseInsensitiveContains(query)
      }
    let ordered = sortByMemory ? filtered.sorted { $0.memory > $1.memory } : filtered
    JobList(model: model, rows: Array(ordered.prefix(limit)), servers: model.serverOnly)
    if ordered.count > limit {
      Button("Показать ещё · осталось " + String(ordered.count - limit)) { limit += 40 }
    }
  }
}

struct JobList: View {
  @ObservedObject var model: Center
  let rows: [MacProcess], servers: Bool
  var body: some View {
    if rows.isEmpty {
      Block {
        if model.lastScan == nil && model.loading {
          ProgressView().frame(maxWidth: .infinity).padding()
        } else {
          ContentUnavailableView(
            servers ? "Серверы не найдены" : "Нет процессов",
            systemImage: servers ? "network" : "magnifyingglass"
          ).padding()
        }
      }
    } else {
      LazyVStack(spacing: 0) {
        ForEach(rows) { job in
          HStack(spacing: 12) {
            Image(nsImage: job.icon).resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 4) {
              Text(job.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
              HStack(spacing: 5) {
                Text("PID \(String(job.id))").fixedSize()
                if !job.ports.isEmpty {
                  Text(job.ports.map { ":\($0)" }.joined(separator: "  ")).textSelection(.enabled)
                    .foregroundStyle(.blue)
                    .lineLimit(1)
                }
              }.font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
              if model.page == .dev {
                Text(
                  "Работает "
                    + Duration.seconds(Int(job.age)).formatted(
                      .units(allowed: [.days, .hours, .minutes], width: .abbreviated))
                ).foregroundStyle(.orange)
              }
              if let dir = job.folder {
                Text((dir as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary)
                  .lineLimit(1).truncationMode(.middle)
              }
            }.frame(maxWidth: .infinity, alignment: .leading).help(job.executable)
            Text(String(format: "%.1f%%", job.cpu)).frame(width: 64, alignment: .trailing).help(
              "CPU")
            Text(memoryText(UInt64(max(0, job.memory)))).frame(width: 84, alignment: .trailing)
              .help("Память")
            Button {
              NSWorkspace.shared.activateFileViewerSelecting([
                URL(fileURLWithPath: job.folder ?? job.executable)
              ])
            } label: {
              Image(systemName: "folder")
            }.buttonStyle(.borderless).help("Показать в Finder")
              .contextMenu {
                ForEach(job.ports, id: \.self) { port in
                  Button("Скопировать localhost:\(port)") {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString("localhost:\(port)", forType: .string)
                  }
                }
              }
            Button(servers ? "Остановить" : "Завершить") { model.stopping = job }.disabled(
              !job.canStop
            ).help(job.canStop ? "Запросить завершение" : "Защищённый процесс")
          }.monospacedDigit().padding(13)
          if job.id != rows.last?.id { Divider() }
        }
      }.background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
    }
  }
}

struct HomePage: View {
  @ObservedObject var model: Center
  @ObservedObject var meter: Meter
  var body: some View {
    if let now = meter.history.last {
      let tips = advice(
        pressure: model.pressure, freeGB: now.totalDisk > 0 ? Double(now.freeDisk) / 1e9 : nil,
        hot: now.hot)
      let complete = model.pressure != 0 && now.totalDisk > 0
      Block {
        HStack(spacing: 18) {
          Image(
            systemName: tips.isEmpty
              ? (complete ? "checkmark.circle.fill" : "info.circle.fill")
              : "exclamationmark.triangle.fill"
          )
          .font(.system(size: 44)).foregroundStyle(
            tips.isEmpty ? (complete ? Color.mint : Color.blue) : Color.orange)
          VStack(alignment: .leading, spacing: 6) {
            Text(
              tips.isEmpty
                ? (complete ? "Всё в порядке" : "Состояние Mac") : "Стоит обратить внимание"
            ).font(.title2.bold())
            Text(
              tips.isEmpty
                ? (complete
                  ? "Памяти и места на диске хватает. Сильного нагрева нет."
                  : "Некоторые показатели пока недоступны.") : "Посмотрите рекомендации ниже."
            ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
        }.padding(20)
        ForEach(tips.indices, id: \.self) { i in
          let tip = tips[i]
          Divider()
          VStack(alignment: .leading, spacing: 6) {
            Text(tip.title).font(.headline)
            Text(tip.tip).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if tip.kind == .disk {
              Button("Найти старые файлы") { model.page = .files }.buttonStyle(.link)
            }
          }.padding(16)
        }
        Divider()
        HStack(spacing: 12) {
          Image(systemName: "internaldrive").foregroundStyle(.secondary)
          Text(now.totalDisk > 0 ? "Свободно " + bytes(now.freeDisk) : "Диск недоступен")
          Spacer()
          Image(systemName: "battery.75percent").foregroundStyle(.secondary)
          Text(now.battery)
        }.padding(16)
      }
      Text("Быстрые действия").font(.title3.bold())
      Block {
        shortcut(
          .quick, "Magic Copy и Screen Pin",
          "Обработать текст или закрепить часть экрана поверх окон")
        Divider()
        shortcut(.files, "Найти старые файлы", "Посмотреть, что занимает место на диске")
        Divider()
        shortcut(.audio, "Настроить звук", "Выбрать динамики или наушники и изменить громкость")
        Divider()
        shortcut(
          .clips, "Открыть буфер обмена", "Найти скопированный текст, ссылку или изображение")
        Divider()
        shortcut(
          .pulse, "Проверить память и батарею",
          "Узнать, сколько памяти занято и как изношен аккумулятор")
      }
    } else {
      ProgressView("Проверяем состояние Mac…").padding()
    }
  }
  func shortcut(_ page: Page, _ name: String, _ info: String) -> some View {
    Button {
      model.page = page
    } label: {
      HStack(spacing: 14) {
        Tile(page: page)
        VStack(alignment: .leading, spacing: 4) {
          Text(name).font(.headline)
          Text(info).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
      }.padding(15).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
}
