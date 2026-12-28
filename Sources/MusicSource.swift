import Foundation

enum MusicSource {
  static let music = "com.apple.Music", spotify = "com.spotify.client"
  static let yandex = "ru.yandex.desktop.music"
  static let safari = "com.apple.Safari", chrome = "com.google.Chrome"
  static let players = [music, spotify, yandex]
  static let browsers = [safari, chrome]
  static func owner(_ bundle: String, manual: [String]) -> String? {
    (players + browsers + manual).first {
      bundle.caseInsensitiveCompare($0) == .orderedSame
        || bundle.lowercased().hasPrefix($0.lowercased() + ".")
    }
  }

  static func spotifyCover(_ address: String) -> URL? {
    guard let url = URL(string: address), url.scheme == "https", url.host == "i.scdn.co",
      url.path.hasPrefix("/image/"), url.user == nil, url.port == nil
    else { return nil }
    return url
  }
  static func site(_ raw: String) -> String? {
    guard let url = URL(string: raw), url.scheme == "https", let host = url.host?.lowercased()
    else { return nil }
    switch host {
    case "music.youtube.com": return "YouTube Music"
    case "soundcloud.com", "www.soundcloud.com", "m.soundcloud.com": return "SoundCloud"
    case "music.yandex.ru", "music.yandex.com", "music.yandex.kz", "music.yandex.by":
      return "Яндекс Музыка"
    case "open.spotify.com": return "Spotify"
    case "music.apple.com": return "Apple Music"
    default: return nil
    }
  }
}

struct MusicTrack: Equatable {
  let app: String, service: String, title: String, artist: String
  var position: Double? = nil, duration: Double? = nil
  var cover: Data? = nil
  var coverURL: URL? = nil

  func sameSong(as other: MusicTrack) -> Bool {
    app == other.app && title == other.title && artist == other.artist
  }

  func seekTime(fraction: Double) -> Double? {
    guard MusicSource.players.contains(app),
      fraction.isFinite, let position, position.isFinite, let duration, duration.isFinite,
      duration > 0
    else { return nil }
    return min(1, max(0, fraction)) * duration
  }
}

struct Playback {
  static let pauseDelay = 5.0
  private(set) var track: MusicTrack?
  private(set) var pausedAt: Date?
  mutating func update(_ next: MusicTrack?, at now: Date) {
    if let next {
      track = next
      pausedAt = nil
    } else if track != nil {
      if pausedAt == nil { pausedAt = now }
      if let pausedAt, now.timeIntervalSince(pausedAt) >= Self.pauseDelay {
        track = nil
        self.pausedAt = nil
      }
    }
  }
}

enum YandexInfo {
  private static func label(_ value: String, prefixes: [String]) -> String? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let prefix = prefixes.first(where: { text.hasPrefix($0) }) else { return nil }
    let result = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
    return result.isEmpty ? nil : result
  }

  static func title(_ text: String) -> String? {
    label(text, prefixes: ["Трек ", "Track "])
  }
  static func artist(_ text: String) -> String? {
    label(text, prefixes: ["Артист ", "Исполнитель ", "Artist "])
  }
  static func isTimeline(_ text: String) -> Bool {
    ["управление таймкодом", "manage time code", "таймкодты басқару", "taymkod bilan boshqarish"]
      .contains(text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
  }

  static func timing(_ label: String) -> (elapsed: Double, duration: Double)? {
    let parts = label.components(separatedBy: "/")
    guard parts.count == 2, let elapsed = seconds(parts[0]), let duration = seconds(parts[1]),
      duration > 0, elapsed <= duration
    else { return nil }
    return (elapsed, duration)
  }

  // Electron may expose only the localized AXValueDescription.
  static func seconds(_ text: String) -> Double? {
    if let number = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
      number.isFinite, number >= 0
    {
      return number
    }
    let parts = text.lowercased().split { $0.isWhitespace || ",.:".contains($0) }
    guard !parts.isEmpty, parts.count <= 6 else { return nil }
    if text.contains(":") {
      guard (2...3).contains(parts.count) else { return nil }
      var total = 0.0
      for (index, part) in parts.enumerated() {
        guard let n = UInt(part), index == 0 || n < 60 else { return nil }
        total = total * 60 + Double(n)
      }
      return total
    }
    guard parts.count.isMultiple(of: 2) else { return nil }
    var total = 0.0
    for i in stride(from: 0, to: parts.count, by: 2) {
      guard let n = UInt(parts[i]) else { return nil }
      let unit = parts[i + 1]
      if unit.hasPrefix("час") || unit.hasPrefix("hour") {
        total += Double(n) * 3600
      } else if unit.hasPrefix("минут") || unit.hasPrefix("minute") {
        total += Double(n) * 60
      } else if unit.hasPrefix("секунд") || unit.hasPrefix("second") {
        total += Double(n)
      } else {
        return nil
      }
    }
    return total
  }
}
