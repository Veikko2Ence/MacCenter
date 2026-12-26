import SwiftUI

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
        Color(nsColor: .controlBackgroundColor).opacity(0.82),
        in: RoundedRectangle(cornerRadius: 14)
      )
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
  }
}

struct Root: View {
  @ObservedObject var model: Center
  var body: some View {
    NavigationSplitView {
      List(selection: $model.page) {
        Section {
          ForEach([Page.home, .pulse, .jobs, .audio]) { item in side(item) }
        }
        Section("Инструменты") {
          ForEach([Page.clips, .files, .profiles]) { item in side(item) }
        }
        Section { side(.settings) }
      }.listStyle(.sidebar).navigationSplitViewColumnWidth(min: 184, ideal: 206, max: 255)
        .safeAreaInset(edge: .bottom) {
          HStack {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
            Text("MacCenter").font(.headline)
            Spacer()
          }.padding(14)
        }
    } detail: {
      let page = model.page ?? .home
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          HStack {
            Text(page.rawValue).font(.system(size: 26, weight: .bold))
            Spacer()
            if page == .jobs || page == .home {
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
          switch page {
          case .home:
            Metrics(model: model, detail: false)
            HStack {
              Text("Локальные серверы").font(.title3.bold())
              Spacer()
              Button("Все процессы") {
                model.serverOnly = false
                model.page = .jobs
              }.buttonStyle(.link)
            }
            JobList(model: model, rows: Array(model.servers.prefix(5)), servers: true)
            if model.servers.count > 5 {
              Button("Показать все (\(model.servers.count))") { model.show(.jobs) }
            }
          case .pulse: Metrics(model: model, detail: true)
          case .jobs: JobPage(model: model)
          case .audio: AudioPage(sound: model.sound)
          case .files: FilesPage()
          case .clips: ClipboardPage(clips: model.clips)
          case .profiles: ProfilesPage()
          case .settings: SettingsPage(model: model)
          }
        }.frame(maxWidth: 920, alignment: .leading).padding(.horizontal, 26).padding(.vertical, 20)
          .frame(maxWidth: .infinity)
      }.id(page).background(Color(nsColor: .windowBackgroundColor))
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
  @ObservedObject var model: Center
  let detail: Bool
  var body: some View {
    if let now = model.history.last {
      Block {
        HStack(spacing: 20) {
          graph("Процессор", "cpu", .blue, model.history.map(\.cpu))
          Divider()
          graph("Память", "memorychip", .teal, model.history.map(\.ram))
        }.padding(18)
        Divider()
        HStack {
          Image(systemName: "internaldrive")
          Text("Диск")
          Spacer()
          Text("Свободно " + bytes(now.freeDisk) + " из " + bytes(now.totalDisk)).foregroundStyle(
            .secondary)
        }.padding(16)
      }
      if detail {
        Text("До 2 минут истории · обновление каждые 2 секунды").foregroundStyle(.secondary)
        Text("Состояние Mac").font(.title3.bold())
        Block {
          row(
            "memorychip", "Занято памяти", bytes(Int64(now.used)) + " из " + bytes(Int64(now.total))
          )
          Divider()
          row("battery.75percent", "Питание", now.battery)
          Divider()
          row("thermometer.medium", "Тепловое состояние", now.thermal)
          Divider()
          row(
            "clock", "Время работы",
            Duration.seconds(Int(ProcessInfo.processInfo.systemUptime)).formatted(
              .units(allowed: [.days, .hours, .minutes], width: .abbreviated)))
        }
      } else {
        HStack(spacing: 8) {
          Image(systemName: "battery.75percent")
          Text(now.battery)
          Spacer()
          Image(systemName: "thermometer.medium")
          Text(now.thermal)
          Spacer()
          Button("Подробнее") { model.page = .pulse }.buttonStyle(.link)
        }.foregroundStyle(.secondary).padding(.horizontal, 4)
      }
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
      Trace(values: values, color: color).frame(height: detail ? 130 : 64)
    }.frame(maxWidth: .infinity)
  }
}

struct JobPage: View {
  @ObservedObject var model: Center
  @LocalState private var query = ""
  @LocalState private var sortByMemory = false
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
    JobList(
      model: model, rows: sortByMemory ? filtered.sorted { $0.memory > $1.memory } : filtered,
      servers: model.serverOnly)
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
                  Text(job.ports.map { ":\($0)" }.joined(separator: "  ")).foregroundStyle(.blue)
                    .lineLimit(1)
                }
              }.font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
              if let dir = job.folder {
                Text((dir as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary)
                  .lineLimit(1).truncationMode(.middle)
              }
            }.frame(maxWidth: .infinity, alignment: .leading).help(job.executable)
            Text(String(format: "%.1f%%", job.cpu)).frame(width: 64, alignment: .trailing).help(
              "CPU")
            Text(bytes(job.memory)).frame(width: 84, alignment: .trailing).help("Память")
            Menu {
              ForEach(job.ports, id: \.self) { port in
                Button("Скопировать localhost:\(port)") {
                  let board = NSPasteboard.general
                  board.clearContents()
                  board.setString("localhost:\(port)", forType: .string)
                }
              }
              Button("Показать в Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([
                  URL(fileURLWithPath: job.folder ?? job.executable)
                ])
              }
            } label: {
              Image(systemName: "ellipsis.circle")
            }.menuStyle(.borderlessButton).fixedSize()
            Button(servers ? "Остановить" : "Завершить") { model.stopping = job }.disabled(
              !job.canStop
            ).help(job.canStop ? "Запросить завершение" : "Защищённый процесс")
          }.monospacedDigit().padding(13)
          if job.id != rows.last?.id { Divider() }
        }
      }.background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
    }
  }
}
