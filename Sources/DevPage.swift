import SwiftUI

struct DevPage: View {
  @ObservedObject var model: Center
  @ObservedObject var dev: Developer
  @ObservedObject var meter: Meter
  @AppStorage("serverHours") var hours = 24
  @LocalState var action: DevAction?
  var body: some View {
    let data = dev.snapshot
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Docker").font(.title3.bold())
        Spacer()
        if dev.busy { ProgressView().controlSize(.small) }
        Button("Обновить") {
          dev.refresh()
          model.refresh()
        }.disabled(dev.busy).keyboardShortcut("r")
      }
      Block {
        HStack(spacing: 12) {
          Image(systemName: "cube.transparent.fill").foregroundStyle(.cyan).font(.title)
          VStack(alignment: .leading, spacing: 4) {
            Text("Colima · default").font(.headline)
            Text(
              data.running.map { $0 ? "Работает" : "Остановлена" }
                ?? (dev.busy ? "Проверка…" : "Профиль недоступен")
            ).foregroundStyle(.secondary)
          }
          Spacer()
          if let running = data.running {
            Button(running ? "Остановить Colima" : "Запустить Colima") {
              action = .colima(!running)
            }.disabled(dev.busy)
          }
        }.padding(16)
        if let info = data.notice {
          Divider()
          Text(info).foregroundStyle(.secondary).padding(14)
        }
      }
      if let failure = dev.failure { Text(failure).foregroundStyle(.orange) }
      if let endpoint = data.endpoint {
        let groups = Dictionary(grouping: data.rows, by: \.project)
        Text(
          "Контейнеры · \(data.rows.count) · "
            + (endpoint.contains("/.colima/") ? "Colima" : "Docker")
        ).font(.headline).help(endpoint)
        if data.rows.isEmpty { Text("Нет запущенных контейнеров").foregroundStyle(.secondary) }
        ForEach(groups.keys.sorted(), id: \.self) { name in
          let rows = groups[name] ?? []
          Block {
            HStack {
              Image(systemName: "shippingbox.fill").foregroundStyle(.teal)
              Text(name).font(.headline)
              Text(String(rows.count)).foregroundStyle(.secondary)
              Spacer()
              if name != "Без проекта" {
                Button("Остановить проект") { action = .stop(name, endpoint, rows) }
              }
            }.padding(14)
            ForEach(rows) { item in
              Divider()
              HStack {
                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                Spacer()
                Text(item.memory ?? "—").monospacedDigit().foregroundStyle(.secondary).help(
                  "ОЗУ контейнера")
                Button("Остановить") { action = .stop(item.name, endpoint, [item]) }
              }.padding(12)
            }
          }.disabled(dev.busy)
        }
      }
      if let pulse = meter.history.last { MemoryRow(pulse: pulse) }
      HStack {
        Text("Долго работающие серверы").font(.title3.bold())
        Spacer()
        Picker("Дольше", selection: $hours) {
          ForEach([1, 6, 12, 24, 48, 168], id: \.self) { Text("\($0) ч").tag($0) }
        }.fixedSize()
      }
      Text("Возраст процесса с открытым TCP-портом. Долгая работа не означает простой.")
        .foregroundStyle(.secondary)
      let old = model.servers.filter { $0.canStop && $0.age >= Double(hours) * 3600 }.sorted {
        $0.start < $1.start
      }
      JobList(model: model, rows: old, servers: true)
    }.onAppear {
      dev.refresh()
      model.refresh()
      meter.sample()
    }
    .alert(
      action?.question ?? "",
      isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
      presenting: action
    ) { target in
      Button("Отмена", role: .cancel) {}
      if case .colima(true) = target {
        Button("Запустить") { dev.refresh(target) }
      } else {
        Button("Остановить", role: .destructive) { dev.refresh(target) }
      }
    } message: { target in
      Text(target.info)
    }
  }
}
struct MemoryRow: View {
  let pulse: Pulse
  var body: some View {
    Block {
      HStack {
        Label("Сжато", systemImage: "memorychip")
        Spacer()
        Text(memoryText(pulse.compressed)).monospacedDigit()
        Divider().padding(.horizontal, 10)
        Text("Подкачка")
        Spacer()
        Text(pulse.swap.map(memoryText) ?? "—").monospacedDigit()
      }.padding(16)
    }
  }
}
