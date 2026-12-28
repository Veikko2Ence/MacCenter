import ImageIO
import SwiftUI

@MainActor final class WidgetBackground: ObservableObject {
  @Published private(set) var image: NSImage?
  @Published private(set) var customColor: NSColor?
  private let defaults: UserDefaults
  private let key = "widgetBackground"

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let rgb = defaults.array(forKey: key) as? [Double], rgb.count == 3 {
      customColor = NSColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
    } else if let data = defaults.data(forKey: key) {
      image = NSImage(data: data)
    }
  }

  func setColor(_ color: NSColor) {
    guard let rgb = color.usingColorSpace(.sRGB) else { return }
    defaults.set([rgb.redComponent, rgb.greenComponent, rgb.blueComponent], forKey: key)
    image = nil
    customColor = rgb
  }

  func setImage(_ url: URL) throws {
    // Keep only a widget-sized copy, independent of the original file.
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 1024,
    ]
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      let data = NSBitmapImageRep(cgImage: thumb).representation(
        using: .jpeg, properties: [.compressionFactor: 0.88]),
      let picture = NSImage(data: data)
    else { throw Issue("Не удалось открыть изображение. Выберите другой файл.") }
    defaults.set(data, forKey: key)
    customColor = nil
    image = picture
  }

  func reset() {
    defaults.removeObject(forKey: key)
    customColor = nil
    image = nil
  }
}

struct WidgetBackdrop: View {
  @ObservedObject var background: WidgetBackground
  var body: some View {
    GeometryReader { frame in
      if let image = background.image {
        Image(nsImage: image).resizable().scaledToFill()
          .frame(width: frame.size.width, height: frame.size.height)
          .overlay(.black.opacity(0.52))
      } else if let color = background.customColor {
        Color(nsColor: color).overlay(
          .black.opacity(max(0, color.brightnessComponent - 0.38) * 0.86))
      } else {
        Color(red: 0.065, green: 0.10, blue: 0.16).opacity(0.94)
      }
    }.clipShape(RoundedRectangle(cornerRadius: 20))
  }
}

struct WidgetBackgroundPicker: View {
  @ObservedObject var background: WidgetBackground
  let report: (String) -> Void
  var body: some View {
    HStack(spacing: 14) {
      Text("Фон виджета")
      Spacer()
      ColorPicker(
        "Цвет",
        selection: Binding(
          get: {
            Color(
              nsColor: background.customColor
                ?? NSColor(srgbRed: 0.065, green: 0.10, blue: 0.16, alpha: 1))
          },
          set: { background.setColor(NSColor($0)) }), supportsOpacity: false
      ).fixedSize()
      Button("Выбрать картинку…") {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.begin { response in
          guard response == .OK, let url = picker.url else { return }
          do { try background.setImage(url) } catch { report(error.localizedDescription) }
        }
      }
      Button("Сбросить") { background.reset() }
        .disabled(background.image == nil && background.customColor == nil)
    }.padding(.horizontal, 16).padding(.bottom, 16)
  }
}
