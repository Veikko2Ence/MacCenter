import AVFoundation
import ApplicationServices
import CoreImage.CIFilterBuiltins
import SwiftUI
import Translation

// Keep the target and range instead of sending paste keystrokes to whatever is focused later.
struct TextSelection {
  let text: String
  private let element: AXUIElement
  private let range: CFTypeRef?
  static func read() -> TextSelection? {
    guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
      app.processIdentifier != getpid()
    else { return nil }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    guard let value = attribute(root, kAXFocusedUIElementAttribute),
      CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    let field = value as! AXUIElement
    AXUIElementSetMessagingTimeout(field, 0.3)
    guard attribute(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
      let text = attribute(field, kAXSelectedTextAttribute) as? String, !text.isEmpty,
      text.utf8.count <= 65536
    else { return nil }
    return TextSelection(
      text: text, element: field, range: attribute(field, kAXSelectedTextRangeAttribute))
  }
  private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }
  var writable: Bool {
    var result = DarwinBoolean(false)
    return range != nil
      && AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &result)
        == .success
      && result.boolValue
  }
  func replace(with value: String) -> Bool {
    guard let range, let current = Self.attribute(element, kAXSelectedTextRangeAttribute),
      CFEqual(current, range),
      Self.attribute(element, kAXSelectedTextAttribute) as? String == text
    else { return false }
    return AXUIElementSetAttributeValue(
      element, kAXSelectedTextAttribute as CFString, value as CFString) == .success
  }
}

func copyText(_ value: String) {
  let board = NSPasteboard.general
  board.clearContents()
  board.setString(value, forType: .string)
}

@MainActor final class MagicSession: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
  let target: TextSelection?
  let writable: Bool
  let voice = AVSpeechSynthesizer()
  @Published var text: String
  @Published var message = ""
  @Published var qr: NSImage?
  @Published var speaking = false
  init(_ selection: TextSelection?) {
    target = selection
    writable = selection?.writable ?? false
    text = selection?.text ?? ""
    super.init()
    voice.delegate = self
  }
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    Task { @MainActor [weak self] in self?.speaking = false }
  }
  func makeQR() {
    guard text.utf8.count <= 2000 else {
      message = "Для QR-кода нужен более короткий текст."
      return
    }
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)),
      let cg = CIContext().createCGImage(output, from: output.extent)
    else {
      message = "Не удалось создать QR-код."
      return
    }
    qr = NSImage(cgImage: cg, size: .zero)
  }
  func speak() {
    if voice.isSpeaking {
      voice.stopSpeaking(at: .immediate)
      speaking = false
      return
    }
    let speech = AVSpeechUtterance(string: text)
    speech.voice = AVSpeechSynthesisVoice(
      language: text.range(of: "[А-Яа-яЁё]", options: .regularExpression) == nil ? "en-US" : "ru-RU"
    )
    voice.speak(speech)
    speaking = true
  }
  func search() {
    var link = URLComponents(string: "https://www.google.com/search")
    link?.queryItems = [URLQueryItem(name: "q", value: text)]
    if let url = link?.url { NSWorkspace.shared.open(url) }
  }
}

struct MagicPanel: View {
  @ObservedObject var session: MagicSession
  @LocalState private var translate = false
  @LocalState private var original = ""
  @LocalState private var access = AXIsProcessTrusted()
  let close: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if session.target == nil {
        Text("Вставьте текст сюда или выделите его в другом приложении и нажмите ⌥⌘C.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !access {
          Button("Разрешить чтение выделенного текста…") {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            access = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
          }
        }
      }
      TextEditor(text: $session.text).font(.body).scrollContentBackground(.hidden).padding(7).frame(
        height: 94
      ).background(Color.surface, in: RoundedRectangle(cornerRadius: 10)).overlay(
        RoundedRectangle(cornerRadius: 10).stroke(.quaternary)
      )
      .onChange(of: session.text) { session.message = "" }
      let value = session.text
      let valid = !value.isEmpty && value.utf8.count <= 65536
      if let color = MagicText.hex(value) {
        let r = (color >> 16) & 255
        let g = (color >> 8) & 255
        let b = color & 255
        HStack {
          RoundedRectangle(cornerRadius: 6).fill(
            Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
          ).frame(width: 48, height: 28).overlay(
            RoundedRectangle(cornerRadius: 6).stroke(.secondary))
          Text(String(format: "#%06X", color)).monospaced()
          Spacer()
          Button("RGB • \(r), \(g), \(b)") { session.text = "rgb(\(r), \(g), \(b))" }
        }
      }
      if let result = calculate(value), value.contains(where: { "+-*/×÷−".contains($0) }) {
        let answer = result.formatted(
          .number.locale(Locale(identifier: "ru_RU")).grouping(.never).precision(
            .significantDigits(1...14)))
        Button("Результат  =  " + answer) { session.text = answer }.buttonStyle(.borderedProminent)
      }
      VStack(spacing: 8) {
        HStack {
          action("Раскладка", "keyboard") { session.text = MagicText.layout(value) }
          action("АБВ", "textformat.size.larger") { session.text = value.uppercased() }
          action("абв", "textformat.size.smaller") { session.text = value.lowercased() }
        }
        HStack {
          action("Пробелы", "space") { session.text = MagicText.spaces(value) }
          action("Список", "list.bullet") { session.text = MagicText.list(value) }
          if #available(macOS 14.4, *) {
            action("Перевод", "translate") { translate = true }
              .translationPresentation(isPresented: $translate, text: value) { session.text = $0 }
          } else {
            action("Перевод", "globe") {}.disabled(true).help(
              "Для перевода нужна macOS 14.4 или новее")
          }
        }
        HStack {
          action("QR-код", "qrcode") { session.makeQR() }
          action(
            session.speaking ? "Стоп" : "Слушать", session.speaking ? "stop.fill" : "speaker.wave.2"
          ) { session.speak() }
          action("Google", "magnifyingglass") { session.search() }.help(
            "Отправить текст в Google в браузере"
          ).disabled(value.utf8.count > 2000)
        }
      }.disabled(!valid)
      if value.utf8.count > 65536 { Text("Сократите текст до 64 КБ.").foregroundStyle(.orange) }
      if !session.message.isEmpty {
        Text(session.message).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
      Divider()
      HStack {
        Button {
          session.text = original
        } label: {
          Image(systemName: "arrow.uturn.backward")
        }.disabled(original.isEmpty || value == original).help("Вернуть исходный текст")
        Spacer()
        if session.writable {
          Button("Заменить") {
            if session.target?.replace(with: value) == true {
              close()
            } else {
              session.message = "Выделение изменилось или недоступно. Скопируйте результат."
            }
          }.disabled(!valid)
        }
        Button("Скопировать") {
          copyText(value)
          close()
        }.buttonStyle(.borderedProminent).disabled(!valid)
      }
    }.padding(16).frame(width: 398).fixedSize(horizontal: false, vertical: true)
      .onAppear { original = session.text }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
        _ in access = AXIsProcessTrusted()
      }
      .sheet(isPresented: Binding(get: { session.qr != nil }, set: { if !$0 { session.qr = nil } }))
    {
      if let qr = session.qr {
        VStack(spacing: 16) {
          Image(nsImage: qr).interpolation(.none).resizable().frame(width: 244, height: 244)
            .padding(20).background(.white)
          HStack {
            Button("Назад") { session.qr = nil }
            Button("Скопировать QR-код") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.writeObjects([qr])
              session.qr = nil
            }.buttonStyle(.borderedProminent)
          }
        }.padding(18)
      }
    }
  }
  func action(_ label: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      Label(label, systemImage: icon).frame(maxWidth: .infinity).padding(.vertical, 4).lineLimit(1)
        .minimumScaleFactor(0.82)
    }.buttonStyle(.bordered)
  }
}
func openPrivacy(_ section: String) {
  if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + section) {
    NSWorkspace.shared.open(url)
  }
}
