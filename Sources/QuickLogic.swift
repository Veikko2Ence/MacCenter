import Foundation

enum MagicText {
  static func layout(_ text: String) -> String {
    let en = "\u{60}qwertyuiop[]asdfghjkl;'zxcvbnm,."
    let ru = "ёйцукенгшщзхъфывапролджэячсмитьбю"
    let fromRussian = text.contains { ru.contains($0.lowercased()) }
    let keys = fromRussian ? zip(ru, en) : zip(en, ru)
    let mapping = Dictionary(uniqueKeysWithValues: keys)
    return text.map { char in
      guard let lower = char.lowercased().first, let next = mapping[lower] else {
        return String(char)
      }
      return char.isUppercase ? next.uppercased() : String(next)
    }.joined()
  }
  static func spaces(_ text: String) -> String {
    text.components(separatedBy: "\n").map {
      $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }
  static func list(_ text: String) -> String {
    spaces(text).split(separator: "\n").map { "• " + $0 }.joined(separator: "\n")
  }
  static func hex(_ text: String) -> UInt32? {
    var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.first == "#" { value.removeFirst() }
    if value.count == 3 { value = value.map { String(repeating: $0, count: 2) }.joined() }
    guard value.count == 6, value.allSatisfy(\.isHexDigit) else { return nil }
    return UInt32(value, radix: 16)
  }
}

// Accept only numeric literals, parentheses and four arithmetic operators.
func calculate(_ text: String) -> Double? {
  guard text.utf8.count <= 512 else { return nil }
  var input = text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
    .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")[...]
  func consume(_ c: Character) -> Bool {
    input = input.drop(while: { $0.isWhitespace })
    guard input.first == c else { return false }
    input.removeFirst()
    return true
  }
  func term(_ depth: Int) -> Double? {
    guard depth <= 32 else { return nil }
    let sign = consume("-") ? -1.0 : 1.0
    if consume("(") {
      guard let number = expression(depth + 1), consume(")") else { return nil }
      return sign * number
    }
    let digits = input.prefix { $0.isNumber || $0 == "." }
    guard let value = Double(digits) else { return nil }
    input = input.dropFirst(digits.count)
    return sign * value
  }
  func product(_ depth: Int) -> Double? {
    guard var value = term(depth) else { return nil }
    while true {
      if consume("*") {
        guard let rhs = term(depth) else { return nil }
        value *= rhs
      } else if consume("/") {
        guard let rhs = term(depth), rhs != 0 else { return nil }
        value /= rhs
      } else {
        return value
      }
    }
  }
  func expression(_ depth: Int) -> Double? {
    guard var value = product(depth) else { return nil }
    while true {
      if consume("+") {
        guard let rhs = product(depth) else { return nil }
        value += rhs
      } else if consume("-") {
        guard let rhs = product(depth) else { return nil }
        value -= rhs
      } else {
        return value
      }
    }
  }
  guard let result = expression(0), input.isEmpty, result.isFinite else { return nil }
  return result
}

// AppKit uses a bottom-left origin, ScreenCaptureKit and CGImage use top-left.
func captureArea(_ selection: CGRect, in display: CGRect) -> CGRect {
  let clipped = selection.intersection(display)
  return CGRect(
    x: clipped.minX - display.minX, y: display.maxY - clipped.maxY, width: clipped.width,
    height: clipped.height)
}
func pixelArea(_ area: CGRect, in points: CGSize, pixels: CGSize) -> CGRect {
  area.applying(
    CGAffineTransform(scaleX: pixels.width / points.width, y: pixels.height / points.height)
  ).integral.intersection(CGRect(origin: .zero, size: pixels))
}
