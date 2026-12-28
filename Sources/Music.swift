import AppKit

enum MusicCommand: Int {
  case toggle = 16
  case next = 17
  case previous = 18
  var script: String {
    switch self {
    case .previous: return "previous track"
    case .next: return "next track"
    case .toggle: return "playpause"
    }
  }
  @MainActor func sendMediaKey() -> Bool {
    guard CGPreflightPostEventAccess() || CGRequestPostEventAccess() else { return false }
    for state in [0xA, 0xB] {
      guard
        let event = NSEvent.otherEvent(
          with: .systemDefined, location: .zero,
          modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
          windowNumber: 0, context: nil, subtype: 8, data1: rawValue << 16 | state << 8,
          data2: -1)?.cgEvent
      else { return false }
      event.post(tap: .cghidEventTap)
    }
    return true
  }
}

// Only fixed, known applications receive Apple events. No page content or JavaScript.
actor MusicMetadata {
  private let yandex = YandexPlayer()
  private var scripts: [String: NSAppleScript] = [:]
  private func run(_ app: String, _ body: String, cache: Bool = true) -> NSAppleEventDescriptor? {
    guard
      [MusicSource.music, MusicSource.spotify, MusicSource.chrome, MusicSource.safari].contains(
        app),
      !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty
    else { return nil }
    let source = """
      with timeout of 2 seconds
        tell application id "\(app)"
          if not running then return ""
          \(body)
        end tell
      end timeout
      """
    let script = scripts[source] ?? NSAppleScript(source: source)
    if cache { scripts[source] = script }
    var error: NSDictionary?
    let answer = script?.executeAndReturnError(&error)
    return error == nil ? answer : nil
  }
  func control(_ command: MusicCommand, app: String) -> Bool {
    guard app == MusicSource.music || app == MusicSource.spotify else { return false }
    return run(app, command.script + "\nreturn true")?.booleanValue == true
  }
  func seek(_ song: MusicTrack, seconds: Double) async -> Bool {
    guard seconds.isFinite, seconds >= 0, song.seekTime(fraction: 0) != nil else { return false }
    if song.app == MusicSource.yandex { return await yandex.seek(song, seconds: seconds) }
    guard
      let current = run(song.app, "return {name of current track, artist of current track}"),
      current.atIndex(1)?.stringValue == song.title, current.atIndex(2)?.stringValue == song.artist
    else { return false }
    return run(song.app, "set player position to \(seconds)\nreturn true", cache: false)?
      .booleanValue == true
  }
  func lookup(_ apps: [String], manual: [String], previous: MusicTrack?, recognize: Bool = false)
    async -> MusicTrack?
  {
    for app in apps {
      if Task.isCancelled { return nil }
      guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: app).first
      else { continue }
      let name = running.localizedName ?? app
      var track = MusicTrack(app: app, service: name, title: name, artist: "")
      if app == MusicSource.music || app == MusicSource.spotify {
        if let result = run(
          app,
          """
          if player state is not playing then return ""
          set songInfo to current track
          return {name of songInfo, artist of songInfo, player position, duration of songInfo}
          """)
        {
          guard result.numberOfItems == 4 else { continue }
          let title = result.atIndex(1)?.stringValue ?? name
          let artist = result.atIndex(2)?.stringValue ?? ""
          track = MusicTrack(
            app: app, service: name, title: title, artist: artist,
            position: result.atIndex(3)?.doubleValue, duration: result.atIndex(4)?.doubleValue)
          if app == MusicSource.spotify, let duration = track.duration {
            track.duration = duration / 1000
            if let previous, track.sameSong(as: previous) {
              track.coverURL = previous.coverURL
            } else if let address = run(app, "return artwork url of current track")?.stringValue {
              track.coverURL = MusicSource.spotifyCover(address)
            }
          }
          if app == MusicSource.music {
            if previous?.app == app && previous?.title == title && previous?.artist == artist {
              track.cover = previous?.cover
            } else if let data = run(app, "return raw data of artwork 1 of current track")?.data,
              data.count < 8_388_608
            {
              track.cover = data
            }
          }
        }
      } else if MusicSource.browsers.contains(app) && !manual.contains(app) {
        let tab = app == MusicSource.chrome ? "active tab" : "current tab"
        let label = app == MusicSource.chrome ? "title" : "name"
        guard
          let result = run(
            app,
            """
            if (count of windows) is 0 then return ""
            set pageTab to \(tab) of front window
            return {URL of pageTab, \(label) of pageTab}
            """), result.numberOfItems == 2,
          let url = result.atIndex(1)?.stringValue, let service = MusicSource.site(url)
        else { continue }
        track = MusicTrack(
          app: app, service: service, title: result.atIndex(2)?.stringValue ?? service, artist: "")
      } else if app == MusicSource.yandex {
        track = await yandex.read(running, previous: previous, recognize: recognize)
      }
      return track
    }
    return nil
  }
}

@MainActor final class MusicController: ObservableObject {
  @Published private(set) var playback = Playback()
  @Published private(set) var manual = UserDefaults.standard.stringArray(forKey: "musicApps") ?? []
  {
    didSet {
      UserDefaults.standard.set(manual, forKey: "musicApps")
      configure(enabled)
    }
  }
  @Published var spectrumEnabled =
    UserDefaults.standard.object(forKey: "musicSpectrum") as? Bool ?? true
  {
    didSet {
      UserDefaults.standard.set(spectrumEnabled, forKey: "musicSpectrum")
      updateSpectrum()
    }
  }
  @Published var recognizeYandex = UserDefaults.standard.bool(forKey: "yandexStrip") {
    didSet {
      UserDefaults.standard.set(recognizeYandex, forKey: "yandexStrip")
      if enabled { reload() }
    }
  }
  func checkYandex() async -> MusicTrack? {
    await metadata.lookup(
      [MusicSource.yandex], manual: [], previous: nil, recognize: recognizeYandex)
  }
  @Published var saving = false
  let spectrum = MusicSpectrum()
  private let outputs = MusicOutputs()
  private let metadata = MusicMetadata()
  private var enabled = false
  private var sources = [String: [UInt32]]()
  private var refresh: Task<Void, Never>?
  private var hide: Task<Void, Never>?
  private var seeking: Task<Void, Never>?
  var changed: () -> Void = {}
  var error: (String) -> Void = { _ in }
  func add(_ id: String) {
    guard !MusicSource.players.contains(id), !manual.contains(id) else { return }
    manual.append(id)
  }
  func remove(_ id: String) { manual.removeAll { $0 == id } }
  func configure(_ active: Bool) {
    enabled = active
    seeking?.cancel()
    refresh?.cancel()
    hide?.cancel()
    sources = [:]
    playback = Playback()
    updateSpectrum()
    changed()
    if active {
      outputs.configure(manual: manual) { [weak self] value in
        guard let self, self.enabled else { return }
        self.sources = value
        self.reload()
      }
    } else {
      outputs.configure(manual: [], callback: nil)
    }
  }
  private func reload() {
    refresh?.cancel()
    if sources.isEmpty {
      receive(nil)
      return
    }
    if let app = playback.track?.app, sources[app] == nil { receive(nil) }
    refresh = Task { [weak self] in
      while let self, !Task.isCancelled {
        let order =
          MusicSource.players + MusicSource.browsers
          + manual.filter { !MusicSource.browsers.contains($0) }
        var apps = order.filter { self.sources[$0] != nil }
        if let id = playback.track?.app, let i = apps.firstIndex(of: id) { apps.swapAt(0, i) }
        let next = await metadata.lookup(
          apps, manual: manual, previous: playback.track, recognize: recognizeYandex)
        guard !Task.isCancelled else { return }
        receive(next)
        // Manually added players need no metadata polling.
        if apps.allSatisfy({ self.manual.contains($0) }) { return }
        try? await Task.sleep(for: .seconds(saving ? 4 : 2))
      }
    }
  }
  private func receive(_ track: MusicTrack?) {
    if track == nil && (playback.track == nil || playback.pausedAt != nil) { return }
    if let track, playback.track == track, playback.pausedAt == nil {
      updateSpectrum()
      return
    }
    playback.update(track, at: Date())
    hide?.cancel()
    if track == nil {
      hide = Task { [weak self] in
        try? await Task.sleep(for: .seconds(Playback.pauseDelay))
        guard !Task.isCancelled, let self else { return }
        playback.update(nil, at: Date())
        changed()
      }
    }
    updateSpectrum()
    changed()
  }
  private func updateSpectrum() {
    let ids = playback.track.flatMap { sources[$0.app] } ?? []
    spectrum.select(spectrumEnabled && playback.pausedAt == nil ? ids : [])
  }
  func seek(_ song: MusicTrack, fraction: Double) {
    guard var current = playback.track, song.sameSong(as: current),
      let seconds = current.seekTime(fraction: fraction)
    else { return }
    let paused = playback.pausedAt != nil
    if !paused {
      current.position = seconds
      receive(current)
    }
    seeking?.cancel()
    seeking = Task {
      let success = await metadata.seek(song, seconds: seconds)
      guard !Task.isCancelled, let latest = playback.track, song.sameSong(as: latest) else {
        return
      }
      if !success {
        error(
          song.app == MusicSource.yandex
            ? "Яндекс Музыка не подтвердила перемотку. Откройте плеер и проверьте универсальный доступ."
            : "Плеер не принял перемотку. Проверьте текущий трек и доступ к автоматизации.")
      }
      if enabled { reload() }
    }
  }
  func perform(_ command: MusicCommand) {
    Task {
      if let app = playback.track?.app, await metadata.control(command, app: app) {
        if enabled { reload() }
      } else if !command.sendMediaKey() {
        error(
          "Разрешите MacCenter управлять Mac в разделе «Конфиденциальность и безопасность» → «Универсальный доступ»."
        )
      }
    }
  }
}
