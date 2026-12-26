import SwiftUI
import UniformTypeIdentifiers

struct Volume: View {
  @ObservedObject var sound: Sound
  var body: some View {
    if let volume = sound.volume {
      HStack {
        Image(systemName: sound.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        Slider(value: Binding(get: { volume }, set: sound.setVolume), in: 0...1).accessibilityLabel(
          "Общая громкость")
        Text(sound.muted ? "Выкл." : percent(Double(volume))).monospacedDigit().frame(width: 48)
      }
    } else {
      Text("Громкость регулируется на устройстве").foregroundStyle(.secondary)
    }
  }
}

struct AudioPage: View {
  @ObservedObject var sound: Sound
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Block {
        if sound.outputs.isEmpty { Text("Нет доступных выходов").padding() }
        ForEach(sound.outputs) { device in
          Button {
            sound.select(device.id)
          } label: {
            HStack(spacing: 12) {
              Image(systemName: device.id == sound.current ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(device.id == sound.current ? Color.accentColor : Color.secondary)
              Text(device.name).fontWeight(.medium)
              Spacer()
              if device.id == sound.current { Text("Активен").foregroundStyle(.secondary) }
            }.padding(16).contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
        Divider()
        Volume(sound: sound).padding()
      }
      HStack {
        Text("Микшер приложений").font(.title3.bold())
        Spacer()
        Button("Сбросить") { sound.reset() }
      }
      Text(
        "Включите воспроизведение на выбранном выходе, затем уменьшите громкость. macOS может запросить доступ к системному аудио. Звук обрабатывается локально без сохранения. При смене выхода или остановке потока уровень сбрасывается."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Block {
        if sound.players.isEmpty {
          ContentUnavailableView("Сейчас нет воспроизведения", systemImage: "waveform").padding()
        }
        ForEach(sound.players) { player in
          HStack {
            Text(player.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Slider(
              value: Binding(get: { sound.gain(player) }, set: { sound.adjust(player, $0) }),
              in: 0...1
            ).frame(maxWidth: 260).accessibilityLabel(player.name)
            Text(percent(Double(sound.gain(player)))).monospacedDigit().frame(width: 45)
          }.padding()
          if player.id != sound.players.last?.id { Divider() }
        }
      }
    }.onAppear { sound.refresh() }
  }
}
struct FilesPage: View {
  @LocalState private var days = 30
  @LocalState private var entries: [Download] = []
  @LocalState private var active = false
  @LocalState private var message: String?
  @LocalState private var trash: Download?
  @LocalState private var revision = 0
  var body: some View {
    HStack {
      Picker("Не открывались", selection: $days) {
        ForEach([7, 14, 30, 60, 90, 180, 365], id: \.self) { Text("\($0) дн.").tag($0) }
      }.fixedSize()
      Spacer()
      Button("Обновить") { revision += 1 }
    }
    Text(
      "Файлы из папки «Загрузки» без подпапок. Если дата открытия неизвестна, указана дата изменения."
    ).foregroundStyle(.secondary)
    VStack(alignment: .leading, spacing: 10) {
      if active {
        ProgressView().frame(maxWidth: .infinity)
      } else if let message {
        ContentUnavailableView(
          "Не удалось обработать загрузки", systemImage: "folder.badge.questionmark",
          description: Text(message + " Проверьте доступ к папке «Загрузки» в настройках macOS."))
      } else if entries.isEmpty {
        ContentUnavailableView("Старых файлов нет", systemImage: "folder.badge.checkmark")
      } else {
        Text("Файлов: \(entries.count)  ·  " + bytes(entries.reduce(0) { $0 + $1.size })).font(
          .headline)
        LazyVStack(spacing: 0) {
          ForEach(entries) { entry in
            HStack {
              Image(nsImage: NSWorkspace.shared.icon(forFile: entry.id.path)).resizable().frame(
                width: 34, height: 34)
              VStack(alignment: .leading, spacing: 4) {
                Text(entry.id.lastPathComponent).lineLimit(1).truncationMode(.middle).help(
                  entry.id.path)
                Text(
                  (entry.opened == nil ? "Изменён " : "Открыт ")
                    + entry.last.formatted(date: .abbreviated, time: .omitted)
                ).foregroundStyle(.secondary)
              }
              Spacer()
              Text(bytes(entry.size))
              Button {
                NSWorkspace.shared.activateFileViewerSelecting([entry.id])
              } label: {
                Image(systemName: "magnifyingglass")
              }.help("Показать в Finder")
              Button {
                trash = entry
              } label: {
                Image(systemName: "trash")
              }.help("В Корзину")
            }.padding(12)
            Divider()
          }
        }.background(
          Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
      }
    }.task(id: "\(revision)-\(days)") {
      active = true
      message = nil
      let period = days
      do {
        let result = try await Task.detached(priority: .utility) {
          try scan(URL.downloadsDirectory, days: period)
        }.value
        guard !Task.isCancelled else { return }
        entries = result
      } catch {
        guard !Task.isCancelled else { return }
        message = error.localizedDescription
      }
      active = false
    }
    .alert(
      "Переместить в Корзину?",
      isPresented: Binding(get: { trash != nil }, set: { if !$0 { trash = nil } }),
      presenting: trash
    ) { file in
      Button("Отмена", role: .cancel) {}
      Button("В Корзину", role: .destructive) {
        do {
          try file.trash()
          entries.removeAll { $0.id == file.id }
        } catch { message = error.localizedDescription }
      }
    } message: { file in
      Text(file.id.lastPathComponent)
    }
  }
}

struct ClipboardPage: View {
  @ObservedObject var clips: Clips
  @LocalState private var query = ""
  @LocalState private var copied: UUID?
  var body: some View {
    HStack {
      Toggle("Сохранять историю", isOn: $clips.enabled).toggleStyle(.switch)
      Spacer()
      Button("Очистить") { clips.items = [] }.disabled(clips.items.isEmpty)
    }
    Text(
      "До 100 записей и 64 МБ до выхода. Текст до 1 МБ, изображения до 16 МБ. Записи с пометкой о конфиденциальности пропускаются. Обычный текст может содержать пароли."
    ).foregroundStyle(.secondary)
    TextField("Поиск по тексту и ссылкам", text: $query).textFieldStyle(.roundedBorder)
    let filtered = clips.items.filter {
      query.isEmpty || $0.text?.localizedCaseInsensitiveContains(query) == true
    }
    if filtered.isEmpty {
      ContentUnavailableView(
        query.isEmpty ? "История пуста" : "Ничего не найдено", systemImage: "clipboard",
        description: Text(
          clips.enabled
            ? "Скопируйте текст, ссылку или изображение." : "Включите историю, чтобы начать."))
    }
    LazyVStack(spacing: 0) {
      ForEach(filtered) { item in
        HStack(spacing: 12) {
          if let text = item.text {
            Image(
              systemName: text.utf8.count < 2048 && webLink(text) != nil ? "link" : "text.alignleft"
            ).foregroundStyle(.purple)
            Text(String(text.prefix(300))).lineLimit(3).frame(
              maxWidth: .infinity, alignment: .leading)
          } else if let data = item.data, let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFit().frame(width: 80, height: 52)
            Spacer()
          }
          Text(item.date, style: .time).foregroundStyle(.secondary)
          Button(copied == item.id ? "Скопировано" : "Копировать") {
            clips.copy(item)
            copied = item.id
          }
          Button {
            clips.items.removeAll { $0.id == item.id }
          } label: {
            Image(systemName: "xmark")
          }.help("Убрать из истории")
        }.padding(12)
        Divider()
      }
    }.background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
  }
}

struct ProfilesPage: View {
  @AppStorage("profiles") private var data = Data()
  @LocalState private var edit: Profile?
  @LocalState private var problem: String?
  private var profiles: [Profile] { (try? JSONDecoder().decode([Profile].self, from: data)) ?? [] }
  func save(_ items: [Profile]) {
    do { data = try JSONEncoder().encode(items) } catch { problem = error.localizedDescription }
  }
  var body: some View {
    HStack {
      Text("Открывайте нужные приложения, папки и ссылки вместе.").foregroundStyle(.secondary)
      Spacer()
      Button("Новый профиль") { edit = Profile() }.buttonStyle(.borderedProminent)
    }.sheet(item: $edit) { profile in editor(profile) }
    if profiles.isEmpty {
      ContentUnavailableView(
        "Создайте первый профиль", systemImage: "rectangle.3.group",
        description: Text(
          "Например, добавьте редактор, папку проекта и документацию в профиль «Разработка»."))
    }
    ForEach(profiles) { profile in
      Block {
        HStack {
          Text(profile.title).font(.headline)
          Spacer()
          Button("Изменить") { edit = profile }
          Button("Запустить") {
            do { try profile.run() } catch { problem = error.localizedDescription }
          }.buttonStyle(.borderedProminent)
        }.padding()
        Divider()
        ForEach(profile.targets, id: \.self) { url in
          Label(
            url.isFileURL ? url.lastPathComponent : url.absoluteString,
            systemImage: url.isFileURL ? "folder" : "link"
          ).lineLimit(1).padding(.horizontal).padding(.vertical, 7)
        }
      }
    }
    if let problem { Text(problem).foregroundStyle(.red) }
  }
  func editor(_ profile: Profile) -> some View {
    ProfileEditor(profile: profile, existing: profiles.contains { $0.id == profile.id }) { new in
      var items = profiles.filter { $0.id != profile.id }
      if let new { items.append(new) }
      save(items)
      edit = nil
    }
  }
}

struct ProfileEditor: View {
  @Environment(\.dismiss) var dismiss
  @LocalState var profile: Profile
  let existing: Bool
  let save: (Profile?) -> Void
  @LocalState private var link = ""
  @LocalState private var confirm = false
  func add(_ url: URL) { if !profile.targets.contains(url) { profile.targets.append(url) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Рабочий профиль").font(.title2.bold())
      TextField("Название", text: $profile.name)
      HStack {
        Button("Приложения и папки…") {
          let picker = NSOpenPanel()
          picker.allowsMultipleSelection = true
          picker.canChooseDirectories = true
          picker.allowedContentTypes = [.applicationBundle, .folder]
          if picker.runModal() == .OK { picker.urls.forEach(add) }
        }
        TextField("https://", text: $link)
        Button("Добавить") {
          if let url = webLink(link) {
            add(url)
            link = ""
          }
        }.disabled(webLink(link) == nil)
      }
      List(profile.targets, id: \.self) { url in
        HStack {
          Text(url.isFileURL ? url.path : url.absoluteString).lineLimit(1).truncationMode(.middle)
          Spacer()
          Button {
            profile.targets.removeAll { $0 == url }
          } label: {
            Image(systemName: "minus.circle")
          }.buttonStyle(.plain)
        }
      }
      Toggle("Скрывать другие приложения при запуске", isOn: $profile.hide)
      HStack {
        if existing { Button("Удалить", role: .destructive) { confirm = true } }
        Spacer()
        Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Сохранить") { save(profile) }.keyboardShortcut(.defaultAction).disabled(
          profile.title.isEmpty || profile.targets.isEmpty || !link.isEmpty)
      }
    }.padding(24).frame(width: 560, height: 420).alert("Удалить профиль?", isPresented: $confirm) {
      Button("Удалить", role: .destructive) { save(nil) }
      Button("Отмена", role: .cancel) {}
    }
  }
}

struct SettingsPage: View {
  @ObservedObject var model: Center
  var body: some View {
    Block {
      setting(
        "Виджет на рабочем столе",
        "Показывает нагрузку и число серверов. Перетащите за заголовок, чтобы переместить.",
        $model.widget)
      Divider()
      setting(
        "Панель у камеры",
        "Наведите курсор на середину верхнего края экрана. На дисплее без выреза наведите на верхние 3 пикселя.",
        $model.notch)
    }
    Text("После закрытия окна MacCenter остаётся в строке меню. Для полного выхода нажмите ⌘Q.")
      .foregroundStyle(.secondary)
  }
  func setting(_ name: String, _ info: String, _ binding: Binding<Bool>) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 5) {
        Text(name).font(.headline)
        Text(info).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      Toggle(name, isOn: binding).labelsHidden().toggleStyle(.switch)
    }.padding(16)
  }
}
