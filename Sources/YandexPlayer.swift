import AppKit
import ScreenCaptureKit
import Vision

extension AXUIElement {
  fileprivate func attribute(_ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }
  fileprivate var children: [AXUIElement] {
    attribute(kAXChildrenAttribute) as? [AXUIElement] ?? []
  }
  fileprivate var frame: CGRect? {
    guard let p = attribute(kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
      let s = attribute(kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID()
    else { return nil }
    var frame = CGRect.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &frame.origin),
      AXValueGetValue(s as! AXValue, .cgSize, &frame.size)
    else { return nil }
    return frame
  }
  fileprivate var adjustable: Bool {
    var actions: CFArray?
    guard AXUIElementCopyActionNames(self, &actions) == .success, let list = actions as? [String]
    else { return false }
    return list.contains(kAXIncrementAction) && list.contains(kAXDecrementAction)
  }
  fileprivate var writable: Bool {
    var ok = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(self, kAXValueAttribute as CFString, &ok) == .success
      && ok.boolValue
  }
  fileprivate var label: String {
    for key in [kAXDescriptionAttribute, kAXTitleAttribute] {
      if let text = attribute(key) as? String, !text.isEmpty { return text }
    }
    return ""
  }
  fileprivate var role: String { attribute(kAXRoleAttribute) as? String ?? "" }
  fileprivate var isPlayer: Bool {
    role == kAXGroupRole && ["Плеер", "Player", "Плеер музыки"].contains(label)
  }
  fileprivate var position: Double? {
    let raw = attribute(kAXValueAttribute)
    if let number = raw as? NSNumber { return number.doubleValue }
    if let text = raw as? String, let seconds = YandexInfo.seconds(text) { return seconds }
    return YandexInfo.seconds(attribute(kAXValueDescriptionAttribute) as? String ?? "")
  }
}

// Only inspect the desktop player's labelled group.
actor YandexPlayer {
  private var pid: pid_t?
  private var group: AXUIElement?
  private var lastSearch = Date.distantPast
  private var lastRecognition = Date.distantPast

  private struct Panel {
    var title: String?
    var artists = [String]()
    var slider: AXUIElement?
    var elapsed: Double?
    var duration: Double?
    var frame: CGRect?
    var artist: String { artists.joined(separator: ", ") }
  }

  private func player(_ app: AXUIElement, fresh: Bool) -> AXUIElement? {
    if let group, group.isPlayer { return group }
    guard fresh || Date().timeIntervalSince(lastSearch) > 5 else { return nil }
    lastSearch = Date()
    // The persistent footer follows the page content. Never descend into collections.
    var budget = 70
    func find(_ node: AXUIElement, depth: Int) -> AXUIElement? {
      guard depth < 12, budget > 0, !Task.isCancelled else { return nil }
      budget -= 1
      if node.isPlayer { return node }
      guard
        ["AXWindow", "AXGroup", "AXWebArea", "AXScrollArea", "AXSplitGroup", "AXUnknown"].contains(
          node.role)
      else { return nil }
      for child in node.children.suffix(14).reversed() {
        if let result = find(child, depth: depth + 1) { return result }
      }
      return nil
    }
    let windows = app.attribute(kAXWindowsAttribute) as? [AXUIElement] ?? []
    for window in windows.prefix(3) {
      if let result = find(window, depth: 0) {
        group = result
        return result
      }
    }
    group = nil
    return nil
  }

  private func panel(_ pid: pid_t, fresh: Bool = false) -> Panel {
    guard AXIsProcessTrusted() else { return Panel() }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.2)
    if self.pid != pid {
      self.pid = pid
      group = nil
      lastSearch = .distantPast
      AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
    guard let root = player(app, fresh: fresh) else { return Panel() }
    var value = Panel(frame: root.frame)
    var timing: (elapsed: Double, duration: Double)?
    var budget = 60
    func read(_ node: AXUIElement, depth: Int) {
      guard depth < 8, budget > 0, !Task.isCancelled else { return }
      budget -= 1
      switch node.role {
      case "AXLink", kAXStaticTextRole:
        let label = node.label
        if let name = YandexInfo.title(label) { value.title = name }
        if let artist = YandexInfo.artist(label) { value.artists.append(artist) }
      case kAXSliderRole:
        guard YandexInfo.isTimeline(node.label),
          (node.attribute(kAXEnabledAttribute) as? Bool) != false,
          node.writable || node.adjustable,
          let maximum = (node.attribute(kAXMaxValueAttribute) as? NSNumber)?.doubleValue
            ?? timing?.duration,
          maximum.isFinite, maximum > 1, maximum <= 864000,
          let now = node.position ?? timing?.elapsed, (0...maximum).contains(now)
        else { return }
        value.slider = node
        value.duration = maximum
        value.elapsed = now
      case kAXGroupRole:
        if depth == 1, let pair = YandexInfo.timing(node.label) { timing = pair }
        for item in node.children { read(item, depth: depth + 1) }
      default: break
      }
    }
    read(root, depth: 0)
    return value
  }

  func seek(_ song: MusicTrack, seconds: Double) async -> Bool {
    guard let pid, seconds.isFinite, !Task.isCancelled else { return false }
    let current = panel(pid, fresh: true)
    guard current.title == song.title, current.artist == song.artist,
      let slider = current.slider, let duration = current.duration, duration == song.duration,
      (0...duration).contains(seconds)
    else { return false }
    let target = seconds.rounded()
    let written =
      AXUIElementSetAttributeValue(
        slider, kAXValueAttribute as CFString,
        NSNumber(value: target)) == .success
    // Some Chromium versions expose only the two AX slider actions. Bound the
    // fallback and stop at the first missed step or change of track.
    if !written {
      guard slider.adjustable, var position = current.elapsed else { return false }
      let deadline = Date().addingTimeInterval(1.5)
      for step in 0..<240 {
        if abs(position - target) < 1 { break }
        guard !Task.isCancelled, Date() < deadline else { return false }
        if step.isMultiple(of: 10) {
          let live = panel(pid, fresh: true)
          guard live.title == song.title, live.artist == song.artist,
            let control = live.slider, CFEqual(control, slider)
          else { return false }
        }
        let action = target > position ? kAXIncrementAction : kAXDecrementAction
        guard AXUIElementPerformAction(slider, action as CFString) == .success else { return false }
        try? await Task.sleep(for: .milliseconds(5))
        guard let next = slider.position, abs(next - target) < abs(position - target)
        else { return false }
        position = next
      }
    }
    try? await Task.sleep(for: .milliseconds(260))
    guard !Task.isCancelled, let actual = slider.position else { return false }
    return abs(actual - target) <= 2
  }

  func read(_ running: NSRunningApplication, previous: MusicTrack?, recognize: Bool) async
    -> MusicTrack
  {
    let name = running.localizedName ?? "Яндекс Музыка"
    let id = running.processIdentifier
    var value = panel(id)
    if value.title == nil && AXIsProcessTrusted() && previous == nil {
      try? await Task.sleep(for: .milliseconds(350))
      value = panel(id, fresh: true)
    }
    var track = MusicTrack(
      app: MusicSource.yandex, service: name, title: value.title ?? name,
      artist: value.artist, position: value.elapsed, duration: value.duration)
    if let previous, track.sameSong(as: previous), value.title != nil, recognize {
      track.cover = previous.cover
    }
    // With no AX title avoid running Vision on every progress refresh.
    if recognize && value.title == nil, let previous, previous.app == MusicSource.yandex,
      previous.cover != nil, Date().timeIntervalSince(lastRecognition) < 5,
      CGPreflightScreenCaptureAccess()
    {
      var cached = previous
      cached.position = nil
      cached.duration = nil
      return cached
    }
    if recognize && track.cover == nil && !Task.isCancelled && CGPreflightScreenCaptureAccess(),
      let bar = await YandexStrip.capture(
        pid: id, player: value.frame, needsText: value.title == nil),
      !Task.isCancelled
    {
      if value.title == nil, let lines = YandexStrip.text(bar) {
        lastRecognition = Date()
        track = MusicTrack(
          app: MusicSource.yandex, service: name, title: lines.title, artist: lines.artist)
      }
      if track.title != name { track.cover = YandexStrip.cover(bar) }
    }
    if track.title == name {
      track = MusicTrack(
        app: MusicSource.yandex, service: name, title: name,
        artist: AXIsProcessTrusted() ? "Откройте плеер" : "Проверьте доступ в «Звуке»")
    }
    return track
  }
}

// Coordinates in points relative to the window, never the display. The standard
// desktop layout has a 224 pt sidebar, 80 pt footer and 12 pt bottom margin.
enum YandexStrip {
  static func region(window: CGRect, player: CGRect?, needsText: Bool) -> CGRect? {
    guard window.width >= 760, window.height >= 400 else { return nil }
    var x: CGFloat = 224
    var y = window.height - 92
    if let player, player.width > 400, (74...104).contains(player.height),
      abs(player.maxY - window.maxY) < 28, player.minX >= window.minX,
      player.maxX <= window.maxX + 1
    {
      let left = player.minX - window.minX
      if left > 40 { x = left }
      if abs(player.height - 80) <= 2 { y = player.minY - window.minY }
    }
    let width = needsText ? min(350, (window.width - x - 12) * 0.35) : 80
    guard !needsText || width >= 180 else { return nil }
    let rect = CGRect(x: x, y: y, width: width.rounded(.down), height: 80)
    return CGRect(origin: .zero, size: window.size).contains(rect) ? rect : nil
  }

  static func capture(pid: pid_t, player: CGRect?, needsText: Bool) async -> CGImage? {
    guard
      let content = try? await SCShareableContent.excludingDesktopWindows(
        true, onScreenWindowsOnly: true),
      !Task.isCancelled,
      let window = content.windows.filter({
        $0.owningApplication?.processID == pid
          && $0.owningApplication?.bundleIdentifier == MusicSource.yandex
          && $0.windowLayer == 0 && $0.isOnScreen
      }).max(by: { $0.frame.width < $1.frame.width }),
      let rect = region(window: window.frame, player: player, needsText: needsText)
    else { return nil }
    let config = SCStreamConfiguration()
    config.sourceRect = rect
    config.width = Int(rect.width) * 2
    config.height = Int(rect.height) * 2
    config.ignoreShadowsSingleWindow = true
    config.showsCursor = false
    config.capturesAudio = false
    let filter = SCContentFilter(desktopIndependentWindow: window)
    return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
  }

  static func cover(_ image: CGImage) -> Data? {
    guard image.height == 160, image.width >= 160,
      let square = image.cropping(to: CGRect(x: 18, y: 16, width: 128, height: 128))
    else { return nil }
    return NSBitmapImageRep(cgImage: square).representation(using: .png, properties: [:])
  }

  static func text(_ image: CGImage) -> (title: String, artist: String)? {
    guard image.height == 160, image.width > 320,
      let crop = image.cropping(to: CGRect(x: 156, y: 20, width: image.width - 156, height: 120))
    else { return nil }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    let supported = (try? request.supportedRecognitionLanguages()) ?? []
    request.recognitionLanguages = ["ru-RU", "en-US"].filter { supported.contains($0) }
    request.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: crop).perform([request])
    let lines = (request.results ?? []).filter { $0.boundingBox.minX < 0.15 }
      .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
    guard let first = lines.first, first.boundingBox.midY > 0.44,
      let title = first.topCandidates(1).first, title.confidence >= 0.45,
      !title.string.isEmpty
    else { return nil }
    let artist =
      lines.dropFirst().first(where: { $0.boundingBox.midY < 0.5 })?
      .topCandidates(1).first?.string ?? ""
    return (title.string, artist)
  }
}
