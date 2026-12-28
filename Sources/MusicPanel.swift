import SwiftUI

struct MusicArt {
  let image: NSImage
  let tint: Color
  init(track: MusicTrack) {
    let image =
      track.cover.flatMap(NSImage.init(data:))
      ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.app).map {
        NSWorkspace.shared.icon(forFile: $0.path)
      }
      ?? NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)!
    self.image = image
    var best = NSColor.systemTeal
    var rank: CGFloat = 0
    if let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: bitmap)
    {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      image.draw(in: CGRect(x: 0, y: 0, width: 8, height: 8))
      NSGraphicsContext.restoreGraphicsState()
      for y in 1...6 {
        for x in 1...6 {
          guard let c = bitmap.colorAt(x: x, y: y) else { continue }
          let score = c.saturationComponent * c.brightnessComponent * c.alphaComponent
          if score > rank {
            best = c
            rank = score
          }
        }
      }
    }
    tint = Color(hue: Double(best.hueComponent), saturation: 0.53, brightness: 1)
  }
}

struct MusicBars: View {
  @ObservedObject var spectrum: MusicSpectrum
  let paused: Bool, saving: Bool
  @Environment(\.accessibilityReduceMotion) var reduce
  var body: some View {
    if paused {
      Image(systemName: "pause.fill")
    } else if let meter = spectrum.meter, !reduce {
      TimelineView(.periodic(from: .now, by: saving ? 0.1 : 0.05)) { _ in
        HStack(spacing: 2) {
          let levels = meter.levels
          ForEach(levels.indices, id: \.self) { i in
            Capsule().frame(width: 2.5, height: 3 + min(16, 23 * levels[i]))
          }
        }.accessibilityLabel("Спектр звука")
      }
    } else {
      Image(systemName: "waveform")
    }
  }
}

struct TrackProgress: View {
  let tint: Color
  let paused: Bool
  let elapsed: Double, duration: Double
  let seek: (Double) -> Void
  @LocalState private var preview: Double?
  @LocalState private var measured = Date()
  @Environment(\.accessibilityReduceMotion) private var reduced
  private func time(_ seconds: Double) -> String {
    let value = Int(max(0, min(seconds, 864000)))
    return String(format: "%d:%02d", value / 60, value % 60)
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: reduced ? 1 : 0.25)) { tick in
      let seconds = min(
        duration, max(0, elapsed + (paused ? 0 : tick.date.timeIntervalSince(measured))))
      let progress = preview ?? seconds / duration
      HStack(spacing: 9) {
        Text(time(progress * duration))
        GeometryReader { proxy in
          let width = max(1, proxy.size.width)
          ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.24)).frame(height: 4)
            Capsule().fill(tint).frame(width: width * progress, height: 4)
            Circle().fill(.white).frame(width: 10, height: 10)
              .offset(x: (width - 10) * progress)
          }.frame(width: width, height: 22).contentShape(Rectangle())
            .gesture(
              DragGesture(minimumDistance: 0)
                .onChanged { preview = min(1, max(0, $0.location.x / width)) }
                .onEnded { value in
                  preview = nil
                  seek(value.location.x / width)
                })
        }.frame(height: 22)
        Text(time(duration))
      }.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Позиция в треке")
        .accessibilityValue(time(progress * duration) + " из " + time(duration))
        .accessibilityAdjustableAction { direction in
          seek((seconds + (direction == .increment ? 5 : -5)) / duration)
        }
    }.onChange(of: elapsed) { measured = Date() }
  }
}

struct MusicCard: View {
  let track: MusicTrack, art: MusicArt
  let paused: Bool, expanded: Bool, gap: CGFloat, top: CGFloat
  @ObservedObject var music: MusicController
  @Environment(\.accessibilityReduceMotion) private var reduced
  private func button(_ action: MusicCommand, _ icon: String, _ label: String) -> some View {
    Button {
      music.perform(action)
    } label: {
      Image(systemName: icon).font(.system(size: action == .toggle ? 21 : 17, weight: .semibold))
        .frame(width: 42, height: 34).contentShape(Rectangle())
    }.buttonStyle(.plain).help(label).accessibilityLabel(label)
  }
  private var bars: some View {
    MusicBars(spectrum: music.spectrum, paused: paused, saving: music.saving)
      .foregroundStyle(art.tint).frame(width: 27, height: 22)
  }
  var body: some View {
    let cover = AsyncImage(url: track.coverURL) { phase in
      (phase.image ?? Image(nsImage: art.image)).resizable().aspectRatio(contentMode: .fill)
    }
    let title = Text(track.title).font(.system(size: 12, weight: .medium))
      .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity)
      .id(track.title).transition(.opacity)
    Group {
      if expanded {
        VStack(spacing: 10) {
          HStack(spacing: 12) {
            cover.frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
              Text(track.title).font(.system(size: 15, weight: .semibold))
              Text(
                track.artist.isEmpty
                  ? (track.title == track.service
                    ? (paused ? "На паузе" : "Сейчас играет") : track.service) : track.artist
              )
              .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            bars
          }
          if let elapsed = track.position, let duration = track.duration,
            track.seekTime(fraction: 0) != nil
          {
            TrackProgress(tint: art.tint, paused: paused, elapsed: elapsed, duration: duration) {
              music.seek(track, fraction: $0)
            }.id([track.app, track.artist, track.title])
          }
          HStack(spacing: 18) {
            button(.previous, "backward.fill", "Предыдущий трек")
            button(.toggle, paused ? "play.fill" : "pause.fill", paused ? "Продолжить" : "Пауза")
            button(.next, "forward.fill", "Следующий трек")
          }
        }.padding(.horizontal, 20).padding(.bottom, 11).padding(.top, top + 12)
          .background(
            RadialGradient(
              colors: [art.tint.opacity(0.22), .clear], center: .leading, startRadius: 0,
              endRadius: 225)
          )
          .transition(
            reduced ? .identity : .opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
      } else {
        VStack(spacing: 0) {
          HStack(spacing: 0) {
            cover.frame(width: 23, height: 23).clipShape(RoundedRectangle(cornerRadius: 6))
            if top > 0 { Spacer(minLength: gap) } else { title.padding(.horizontal, 10) }
            bars
          }.padding(.horizontal, 12).frame(height: max(32, top))
          if top > 0 { title.padding(.horizontal, 15).frame(height: 18).padding(.bottom, 6) }
        }.animation(reduced ? nil : .easeInOut(duration: 0.16), value: track.title)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .foregroundStyle(.white).background(.black)
      .clipShape(
        UnevenRoundedRectangle(
          topLeadingRadius: top > 0 ? 0 : 16, bottomLeadingRadius: expanded ? 24 : 15,
          bottomTrailingRadius: expanded ? 24 : 15, topTrailingRadius: top > 0 ? 0 : 16)
      )
      .environment(\.colorScheme, .dark)
  }
}

@MainActor private final class MusicHost: NSHostingView<MusicCard> {
  var hover: (Bool) -> Void = { _ in }
  private var area: NSTrackingArea?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area { removeTrackingArea(area) }
    let area = NSTrackingArea(
      rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    self.area = area
  }
  override func mouseEntered(with event: NSEvent) { hover(true) }
  override func mouseExited(with event: NSEvent) { hover(false) }
}

@MainActor final class MusicPanel {
  private let panel = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private let music: MusicController
  private var host: MusicHost?
  private var expanded = false
  private var delay: Task<Void, Never>?
  init(_ music: MusicController) {
    self.music = music
    panel.animationBehavior = .none
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hidesOnDeactivate = false
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
    ]
    panel.isReleasedWhenClosed = false
    panel.acceptsMouseMovedEvents = true
  }
  private func hover(_ value: Bool) {
    delay?.cancel()
    delay = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(value ? 100 : 250))
      guard !Task.isCancelled, let self, panel.isVisible, expanded != value else { return }
      if !value && NSEvent.pressedMouseButtons & 1 != 0 {
        hover(false)
        return
      }
      expanded = value
      display()
    }
  }
  func hide() {
    delay?.cancel()
    panel.orderOut(nil)
    expanded = false
    panel.contentView = nil
    host = nil
  }
  func display() {
    guard let track = music.playback.track,
      let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
    else {
      hide()
      return
    }
    let inset = screen.safeAreaInsets.top
    let gap: CGFloat
    if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, inset > 0 {
      gap = right.minX - left.maxX + 16
    } else {
      gap = inset > 0 ? 204 : 18
    }
    let height =
      expanded
      ? inset + (track.seekTime(fraction: 0) == nil ? 119 : 152) : (inset > 0 ? inset + 24 : 34)
    let width: CGFloat = expanded ? 350 : (inset > 0 ? gap + 76 : 252)
    let frame = CGRect(
      x: (screen.frame.midX - width / 2).rounded(),
      y: screen.frame.maxY - height - (inset > 0 ? 0 : 3), width: width, height: height)
    let art: MusicArt
    if let old = host?.rootView, old.track.app == track.app, old.track.cover == track.cover {
      art = old.art
    } else {
      art = MusicArt(track: track)
    }
    let card = MusicCard(
      track: track, art: art, paused: music.playback.pausedAt != nil,
      expanded: expanded, gap: gap, top: inset, music: music)
    if let host {
      if host.rootView.expanded != expanded
        && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      {
        withAnimation(.easeOut(duration: 0.18)) { host.rootView = card }
      } else {
        host.rootView = card
      }
    } else {
      let view = MusicHost(rootView: card)
      view.sizingOptions = []
      view.hover = { [weak self] value in self?.hover(value) }
      panel.contentView = view
      host = view
    }
    let first = !panel.isVisible
    let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if first {
      panel.alphaValue = animate ? 0 : 1
      panel.setFrame(animate ? frame.offsetBy(dx: 0, dy: height * 0.65) : frame, display: true)
      panel.orderFrontRegardless()
    }
    if animate && (first || panel.frame != frame) {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = first ? 0.29 : 0.18
        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.82, 0.26, 1)
        panel.animator().alphaValue = 1
        panel.animator().setFrame(frame, display: true)
      }
    } else if panel.frame != frame {
      panel.setFrame(frame, display: true)
    }
  }
}
