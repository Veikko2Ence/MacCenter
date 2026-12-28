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
  @ObservedObject var music: MusicController
  @ObservedObject var sound: Sound
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Block {
        if sound.outputs.isEmpty { Text("Нет доступных устройств").padding() }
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
      MusicSettings(music: music, spectrum: music.spectrum)
      if #available(macOS 14.2, *) {
        HStack {
          Text("Громкость приложений").font(.title3.bold())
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
      } else {
        Text("Для регулировки громкости отдельных приложений нужна macOS 14.2 или новее.")
          .foregroundStyle(.secondary)
      }
    }.onAppear { sound.refresh() }
  }
}
struct FilesPage: View {
  @ObservedObject var search: FileSearch
  @LocalState private var trash: AgedFile?
  @LocalState private var limit = 50
  @LocalState private var query = ""
  @LocalState private var largest = false
  var body: some View {
    Block {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Button("Весь диск") { search.root = URL(fileURLWithPath: "/") }
          Button("Загрузки") { search.root = URL.downloadsDirectory }
          Button("Выбрать папку…") {
            let picker = NSOpenPanel()
            picker.canChooseFiles = false
            picker.canChooseDirectories = true
            picker.begin { response in
              if response == .OK, let url = picker.url { search.root = url }
            }
          }
          Spacer()
          Picker("Срок", selection: $search.days) {
            ForEach([7, 14, 30, 60, 90, 180, 365], id: \.self) { Text("\($0) дн.").tag($0) }
          }.fixedSize()
        }.disabled(search.active)
        HStack {
          Label(
            search.root.path == "/" ? "Внутренний диск" : search.root.path,
            systemImage: search.root.path == "/" ? "internaldrive" : "folder"
          ).lineLimit(1).truncationMode(.middle)
          Spacer()
          if search.active {
            ProgressView().controlSize(.small)
            Button("Остановить") { search.cancel() }
          } else {
            Button("Начать поиск") {
              limit = 50
              query = ""
              search.start()
            }.buttonStyle(.borderedProminent)
          }
        }
      }.padding(16)
    }
    .onChange(of: search.root) { search.clear() }.onChange(of: search.days) { search.clear() }
    Text(
      "Ищем файлы, которые давно не открывали и не меняли. Если дата открытия неизвестна, используем дату изменения. Системные и скрытые папки, пакеты приложений и зависимости пропускаются."
    ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    if search.active || search.progress.checked > 0 || search.progress.skipped > 0 {
      Text(
        "Проверено путей: \(search.progress.checked)   ·   Ошибок доступа или чтения: \(search.progress.skipped)"
      ).foregroundStyle(.secondary).monospacedDigit()
    }
    if let message = search.message { Text(message) }
    if let entries = search.entries {
      HStack {
        TextField("Поиск по имени или пути", text: $query).textFieldStyle(.roundedBorder)
        Picker("Сортировка", selection: $largest) {
          Text("По давности").tag(false)
          Text("По размеру").tag(true)
        }.labelsHidden().frame(width: 145)
      }
      let matches =
        query.isEmpty
        ? entries : entries.filter { $0.id.path.localizedCaseInsensitiveContains(query) }
      let sorted = largest ? matches.sorted { $0.size > $1.size } : matches
      Text("Найдено: \(matches.count)  ·  " + bytes(matches.reduce(0) { $0 + $1.size })).font(
        .headline)
      LazyVStack(spacing: 0) {
        ForEach(sorted.prefix(limit)) { entry in
          HStack {
            VStack(alignment: .leading, spacing: 4) {
              Text(entry.id.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(
                .middle)
              Text(entry.id.deletingLastPathComponent().path).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.secondary).help(entry.id.path)
              Text(
                (entry.opened == nil ? "Изменён " : "Открыт ")
                  + entry.last.formatted(date: .abbreviated, time: .omitted)
              ).foregroundStyle(.secondary).font(.caption)
            }
            Spacer()
            Text(bytes(entry.size)).fixedSize()
            Button {
              NSWorkspace.shared.activateFileViewerSelecting([entry.id])
            } label: {
              Image(systemName: "folder")
            }.help("Показать в Finder")
            Button {
              trash = entry
            } label: {
              Image(systemName: "trash")
            }.help("В Корзину")
          }.padding(13)
          Divider()
        }
      }.background(Color.surface, in: RoundedRectangle(cornerRadius: 14))
        .alert(
          "Переместить в Корзину?",
          isPresented: Binding(get: { trash != nil }, set: { if !$0 { trash = nil } }),
          presenting: trash
        ) { file in
          Button("Отмена", role: .cancel) {}
          Button("В Корзину", role: .destructive) {
            do {
              try file.trash()
              search.entries?.removeAll { $0.id == file.id }
            } catch { search.message = error.localizedDescription }
          }
        } message: { file in
          Text(file.id.path)
        }
      if matches.count > limit { Button("Показать ещё") { limit += 50 } }
    }
  }
}
private struct ClipPreview: View {
  let item: Clip
  @LocalState private var thumbnail: CGImage?
  var body: some View {
    Group {
      if let thumbnail {
        Image(decorative: thumbnail, scale: 2).resizable().scaledToFit()
      } else {
        Image(systemName: "photo").foregroundStyle(.secondary)
      }
    }.frame(width: 80, height: 52).task(id: item.id) {
      if thumbnail == nil { thumbnail = await item.thumbnail() }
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
      "До 100 записей и \(clips.limitMB) МБ до выхода. Текст до 1 МБ, изображения до 16 МБ. Записи с пометкой о конфиденциальности пропускаются. Обычный текст может содержать пароли."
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
          } else {
            ClipPreview(item: item)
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

struct SettingsPage: View {
  @ObservedObject var model: Center
  var body: some View {
    Block {
      setting(
        "Экономить заряд при работе от аккумулятора",
        "MacCenter реже обновляет показатели и живые фрагменты Screen Pin. При сильном нагреве или в режиме энергосбережения macOS это происходит автоматически.",
        $model.automaticSaving)
      if model.performance.hot || model.performance.saving {
        Label(
          model.performance.hot ? "Обновления замедлены из-за нагрева" : "Экономия энергии активна",
          systemImage: model.performance.hot ? "thermometer.high" : "leaf"
        )
        .foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 12)
      }
      Divider()
      setting(
        "Виджет на рабочем столе",
        "Показывает нагрузку и свободное место на диске. Перетащите за заголовок, чтобы переместить.",
        $model.widget)
      WidgetBackgroundPicker(background: model.widgetBackground) { model.problem = $0 }
      Divider()
      setting(
        "Панель у камеры",
        model.musicMode
          ? "Во время воспроизведения наведите курсор на панель, чтобы переключить трек. Источники и спектр можно настроить в разделе «Звук»."
          : "Для просмотра нагрузки и управления звуком наведите курсор на середину верхнего края экрана.",
        $model.notch)
      if model.notch {
        Picker("Режим панели", selection: $model.musicMode) {
          Text("Музыка").tag(true)
          Text("Показатели Mac").tag(false)
        }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 16)
      }
    }
    if let url = Bundle.main.url(forResource: "Музыка MacCenter", withExtension: "workflow") {
      Block {
        HStack(spacing: 16) {
          VStack(alignment: .leading, spacing: 5) {
            Label("Музыка на Touch Bar", systemImage: "music.note").font(.headline)
            Text(
              "При активном MacCenter нажмите ноту. Для вызова из других приложений установите быстрое действие и добавьте «Быстрые действия» в Control Strip."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          Button("Показать в Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([url])
          }
        }.padding(16)
      }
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

private struct YandexSettings: View {
  @ObservedObject var music: MusicController
  @LocalState private var checking = false
  @LocalState private var result = ""
  @LocalState private var accessibility = AXIsProcessTrusted()
  @LocalState private var screen = CGPreflightScreenCaptureAccess()

  private func permissions() {
    let trusted = AXIsProcessTrusted()
    let allowed = CGPreflightScreenCaptureAccess()
    if trusted != accessibility || allowed != screen { result = "" }
    accessibility = trusted
    screen = allowed
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Яндекс Музыка").fontWeight(.medium)
        Spacer()
        Button(checking ? "Проверка…" : "Проверить плеер") {
          permissions()
          guard accessibility || (music.recognizeYandex && screen) else {
            result =
              music.recognizeYandex
              ? "Разрешите универсальный доступ для перемотки и запись экрана для обложки. Затем повторите проверку."
              : "Разрешите универсальный доступ и повторите проверку."
            return
          }
          checking = true
          Task {
            defer { checking = false }
            guard let track = await music.checkYandex() else {
              result = "Запустите приложение Яндекс Музыки."
              return
            }
            guard track.title != track.service else {
              result = "Трек не найден. Откройте окно Яндекс Музыки с нижней панелью плеера."
              return
            }
            let art = track.cover == nil ? "нет обложки" : "есть обложка"
            let seek =
              track.seekTime(fraction: 0) == nil ? "перемотка недоступна" : "шкала времени найдена"
            result = [track.title, track.artist, art, seek].filter { !$0.isEmpty }.joined(
              separator: " · ")
          }
        }.disabled(checking)
      }
      if !accessibility {
        HStack {
          Text("Для чтения трека и перемотки нужен универсальный доступ.").foregroundStyle(
            .secondary)
          Spacer()
          Button("Разрешить доступ…") {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            if !AXIsProcessTrustedWithOptions(options as CFDictionary) {
              openPrivacy("Privacy_Accessibility")
            }
          }
        }
      }
      Toggle(
        "Брать обложку и название с нижней панели плеера",
        isOn: $music.recognizeYandex)
      if music.recognizeYandex {
        Text(
          "MacCenter распознаёт название, если его не передал плеер. Снимки обрабатываются на Mac без сохранения."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !screen {
          Button("Разрешить запись экрана…") {
            if !CGRequestScreenCaptureAccess() { openPrivacy("Privacy_ScreenCapture") }
            permissions()
          }
        }
      }
      if !result.isEmpty {
        Text(result).font(.callout).textSelection(.enabled).fixedSize(
          horizontal: false, vertical: true)
      }
    }
    .onChange(of: music.recognizeYandex) { result = "" }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      permissions()
    }
  }
}

private struct MusicSettings: View {
  @ObservedObject var music: MusicController
  @ObservedObject var spectrum: MusicSpectrum
  @LocalState private var notice = ""
  var body: some View {
    Block {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Label("Музыкальная панель", systemImage: "music.note").font(.headline)
          Spacer()
          if #available(macOS 14.2, *) {
            Toggle("Спектр", isOn: $music.spectrumEnabled).toggleStyle(.switch)
          } else {
            Text("Спектр с macOS 14.2").foregroundStyle(.secondary)
          }
        }
        Text(
          "Apple Music, Spotify и Яндекс Музыка распознаются автоматически. Для YouTube Music и SoundCloud оставьте вкладку активной в Safari или Chrome и разрешите автоматизацию."
        )
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let message = spectrum.failure { Text(message).foregroundStyle(.orange) }
        if let song = music.playback.track {
          HStack {
            Text(song.title).fontWeight(.medium).lineLimit(1)
            Spacer()
            Button {
              music.perform(.previous)
            } label: {
              Image(systemName: "backward.fill")
            }.help("Предыдущий трек")
            Button {
              music.perform(.toggle)
            } label: {
              Image(systemName: music.playback.pausedAt == nil ? "pause.fill" : "play.fill")
            }.help("Воспроизведение или пауза")
            Button {
              music.perform(.next)
            } label: {
              Image(systemName: "forward.fill")
            }.help("Следующий трек")
          }
        }
        Divider()
        YandexSettings(music: music)
        Divider()
        HStack {
          Text("Другие плееры").fontWeight(.medium)
          Spacer()
          Button("Добавить приложение…") {
            let picker = NSOpenPanel()
            picker.directoryURL = URL(fileURLWithPath: "/Applications")
            picker.allowedContentTypes = [.application]
            picker.allowsMultipleSelection = false
            picker.begin { response in
              guard response == .OK, let url = picker.url,
                let id = Bundle(url: url)?.bundleIdentifier
              else { return }
              notice =
                MusicSource.players.contains(id) ? "Этот плеер уже распознаётся автоматически." : ""
              music.add(id)
            }
          }
        }
        Text(
          "Для добавленного приложения панель появится при любом звуке. Если добавить браузер, это коснётся всех вкладок, включая видео и звонки."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !notice.isEmpty { Text(notice).foregroundStyle(.secondary) }
        ForEach(music.manual, id: \.self) { id in
          HStack {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
              Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
                width: 22, height: 22)
              Text(url.deletingPathExtension().lastPathComponent)
            } else {
              Text(id)
            }
            Spacer()
            Button("Убрать") { music.remove(id) }
          }
        }
      }.padding(16)
    }
  }
}
