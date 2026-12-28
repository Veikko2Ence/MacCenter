import CoreImage
import ScreenCaptureKit
import SwiftUI
import Vision

final class CapturePanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor final class SelectionView: NSView {
  var finish: ((CGRect?) -> Void)?
  var toggle: (() -> Void)?
  var live = false { didSet { needsDisplay = true } }
  private var start: CGPoint?
  private var area = CGRect.zero
  private var controls: CGRect {
    CGRect(x: bounds.midX - 206, y: bounds.maxY - 96, width: 412, height: 44)
  }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .crosshair)
    addCursorRect(controls, cursor: .pointingHand)
  }
  override func draw(_ dirtyRect: NSRect) {
    let shade = NSBezierPath(rect: bounds)
    shade.windingRule = .evenOdd
    if !area.isEmpty { shade.appendRect(area) }
    NSColor.black.withAlphaComponent(0.35).setFill()
    shade.fill()
    if !area.isEmpty {
      NSColor.systemMint.setStroke()
      NSBezierPath(rect: area).stroke()
      return
    }
    let bar = controls
    NSColor(white: 0.09, alpha: 0.97).setFill()
    NSBezierPath(roundedRect: bar, xRadius: 15, yRadius: 15).fill()
    for (i, title) in ["Снимок", "Вживую", "Tab · режим    Esc · отмена"].enumerated() {
      let box = CGRect(
        x: bar.minX + 6 + CGFloat(i) * 104, y: bar.minY + 6, width: i == 2 ? 194 : 100, height: 32)
      let chosen = i == (live ? 1 : 0)
      if chosen {
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10).fill()
      }
      let label = NSAttributedString(
        string: title,
        attributes: [
          .font: NSFont.systemFont(ofSize: i == 2 ? 12 : 14, weight: .medium),
          .foregroundColor: NSColor.white,
        ])
      label.draw(
        at: CGPoint(x: box.midX - label.size().width / 2, y: box.midY - label.size().height / 2))
    }
  }
  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    if controls.contains(p) {
      let x = p.x - controls.minX
      if x > 312 { finish?(nil) } else if x > 208 || (x >= 108) != live { toggle?() }
      return
    }
    start = p
  }
  override func mouseDragged(with event: NSEvent) {
    guard let start else { return }
    let p = convert(event.locationInWindow, from: nil)
    area = CGRect(x: start.x, y: start.y, width: p.x - start.x, height: p.y - start.y).standardized
      .intersection(bounds)
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    guard start != nil else { return }
    mouseDragged(with: event)
    start = nil
    if area.width >= 12 && area.height >= 12 {
      finish?(area)
    } else {
      area = .zero
      needsDisplay = true
    }
  }
  override func rightMouseDown(with event: NSEvent) { finish?(nil) }
  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 53: finish?(nil)
    case 48: toggle?()
    default: break
    }
  }
  override func cancelOperation(_ sender: Any?) { finish?(nil) }
}

// Only the requested crop crosses the boundary to the UI.
final class WindowFrames: NSObject, SCStreamOutput, SCStreamDelegate {
  let crop: CGRect, size: CGSize
  let frameReady: (CGImage) -> Void
  let ended: () -> Void
  private let context = CIContext(options: [.cacheIntermediates: false])
  init(
    crop: CGRect, size: CGSize, frameReady: @escaping (CGImage) -> Void, ended: @escaping () -> Void
  ) {
    self.crop = crop
    self.size = size
    self.frameReady = frameReady
    self.ended = ended
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) { ended() }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard type == .screen, sample.isValid, let buffer = sample.imageBuffer else { return }
    if let items = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
      as? [[SCStreamFrameInfo: Any]],
      let status = items.first?[.status] as? Int, status != SCFrameStatus.complete.rawValue
    {
      return
    }
    render(CIImage(cvPixelBuffer: buffer))
  }
  func render(_ input: CIImage) {
    let area = pixelArea(crop, in: size, pixels: input.extent.size)
    let rect = CGRect(
      x: area.minX, y: input.extent.height - area.maxY, width: area.width, height: area.height)
    if let image = context.createCGImage(input, from: rect) { frameReady(image) }
  }
}

// Vision requests run one at a time even with multiple pinned windows.
private actor TextReader {
  static let shared = TextReader()
  func read(_ image: CGImage, limit: Int) throws -> String {
    try Task.checkCancellation()
    return try Pin.recognize(image, limit: limit)
  }
}

@MainActor final class Pin: ObservableObject {
  @Published var image: CGImage?
  @Published var opacity = 1.0
  @Published var note = ""
  @Published var reading = false
  @Published var live = false
  weak var window: NSWindow?
  private var stream: SCStream?
  private var output: WindowFrames?
  private var closed = false
  private var configuration: SCStreamConfiguration?
  private var fps: Int32 = 10
  private var ocrLimit = 3072
  private var recognition: Task<Void, Never>?
  private var updating = false
  func apply(_ policy: Performance) {
    fps = policy.fps
    ocrLimit = policy.ocrLimit
    guard !updating, let stream, let configuration,
      configuration.minimumFrameInterval.timescale != fps
    else { return }
    updating = true
    Task {
      defer { updating = false }
      while live, configuration.minimumFrameInterval.timescale != fps {
        let previous = configuration.minimumFrameInterval
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        do {
          try await stream.updateConfiguration(configuration)
        } catch {
          configuration.minimumFrameInterval = previous
          if live { note = "Не удалось изменить частоту кадров" }
          break
        }
      }
    }
  }
  func updateOpacity(_ value: Double) {
    opacity = value
    window?.alphaValue = value
  }
  func follow(_ source: SCWindow, area: CGRect) async throws {
    guard !closed else { return }
    let filter = SCContentFilter(desktopIndependentWindow: source)
    let config = SCStreamConfiguration()
    let scale = min(
      CGFloat(filter.pointPixelScale), 4096 / max(source.frame.width, source.frame.height))
    config.width = max(2, Int(source.frame.width * scale))
    config.height = max(2, Int(source.frame.height * scale))
    config.showsCursor = false
    config.capturesAudio = false
    config.ignoreShadowsSingleWindow = true
    config.scalesToFit = true
    config.preservesAspectRatio = false
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
    config.queueDepth = 3
    let output = WindowFrames(
      crop: area, size: source.frame.size,
      frameReady: { [weak self] image in
        DispatchQueue.main.async { if self?.live == true { self?.image = image } }
      },
      ended: { [weak self] in
        DispatchQueue.main.async {
          guard let self, self.live else { return }
          self.freeze()
          self.note = "Источник недоступен. Остался последний кадр."
        }
      })
    self.output = output
    let capture = SCStream(filter: filter, configuration: config, delegate: output)
    try capture.addStreamOutput(
      output, type: .screen,
      sampleHandlerQueue: DispatchQueue(label: "MacCenter.pin", qos: .userInitiated))
    configuration = config
    stream = capture
    live = true
    do { try await capture.startCapture() } catch {
      freeze()
      throw error
    }
    if closed || !live {
      try? await capture.stopCapture()
      return
    }
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(5))
      guard let self, self.live, self.image == nil else { return }
      self.freeze()
      self.note = "Нет кадров. Разверните исходное окно и повторите захват."
    }
  }
  func freeze() {
    live = false
    if let stream { stream.stopCapture(completionHandler: nil) }
    configuration = nil
    stream = nil
    output = nil
  }
  func close() {
    closed = true
    recognition?.cancel()
    freeze()
    image = nil
  }
  func copy() {
    guard let image else { return }
    let board = NSPasteboard.general
    board.clearContents()
    board.writeObjects([NSImage(cgImage: image, size: .zero)])
    note = "Снимок скопирован"
  }
  static nonisolated func ocrImage(_ image: CGImage, limit: Int) -> CGImage {
    let edge = max(image.width, image.height)
    guard edge > limit else { return image }
    let width = max(1, image.width * limit / edge)
    let height = max(1, image.height * limit / edge)
    guard
      let context = CGContext(
        data: nil, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return image }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage() ?? image
  }
  static nonisolated func recognize(_ image: CGImage, limit: Int) throws -> String {
    let request = VNRecognizeTextRequest()
    request.preferBackgroundProcessing = true
    request.recognitionLevel = .accurate
    let supported = try request.supportedRecognitionLanguages()
    request.recognitionLanguages = ["ru-RU", "en-US"].filter { supported.contains($0) }
    try VNImageRequestHandler(cgImage: ocrImage(image, limit: limit)).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
      separator: "\n")
  }
  func ocr() {
    guard !reading, let image else { return }
    reading = true
    note = "Распознаём текст…"
    recognition = Task(priority: .utility) {
      defer { reading = false }
      do {
        let text = try await TextReader.shared.read(image, limit: ocrLimit)
        guard !closed else { return }
        if text.isEmpty {
          note = "Текст не найден"
        } else {
          copyText(text)
          note = "Текст скопирован"
        }
      } catch { note = "Не удалось распознать текст" }
    }
  }
}

struct PinView: View {
  @ObservedObject var pin: Pin
  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Color.black
        if let image = pin.image {
          Image(decorative: image, scale: 1).resizable().scaledToFit()
        } else if pin.live {
          ProgressView()
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
      if !pin.note.isEmpty {
        Text(pin.note).font(.caption).lineLimit(2).padding(.top, 5).onTapGesture { pin.note = "" }
      }
      HStack(spacing: 10) {
        if pin.live {
          Button {
            pin.freeze()
          } label: {
            Image(systemName: "pause.circle.fill").foregroundStyle(.mint)
          }.help("Остановить обновление и оставить этот кадр").disabled(pin.image == nil)
        }
        Button {
          pin.copy()
        } label: {
          Image(systemName: "doc.on.doc")
        }.disabled(pin.image == nil).help("Скопировать изображение")
        Button {
          pin.ocr()
        } label: {
          Image(systemName: "text.viewfinder")
        }.disabled(pin.image == nil || pin.reading).help("Распознать и скопировать текст")
        Divider().frame(height: 18)
        Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary)
        Slider(value: Binding(get: { pin.opacity }, set: pin.updateOpacity), in: 0.2...1)
          .accessibilityLabel("Прозрачность")
      }.buttonStyle(.borderless).font(.system(size: 16)).padding(10)
    }.frame(minWidth: 250, minHeight: 140)
  }
}
