import AppKit

let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let shape = NSBezierPath(
  roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848), xRadius: 192, yRadius: 192)
NSGradient(colors: [
  NSColor(srgbRed: 0.23, green: 0.83, blue: 1, alpha: 1),
  NSColor(srgbRed: 0.03, green: 0.4, blue: 0.99, alpha: 1),
  NSColor(srgbRed: 0.15, green: 0.12, blue: 0.68, alpha: 1),
])!.draw(in: shape, angle: -75)
NSColor.white.withAlphaComponent(0.35).setStroke()
shape.lineWidth = 7
shape.stroke()
let ring = NSBezierPath()
ring.appendArc(
  withCenter: NSPoint(x: 512, y: 512), radius: 301, startAngle: 212, endAngle: -32, clockwise: true)
ring.lineCapStyle = .round
ring.lineWidth = 58
NSColor.white.withAlphaComponent(0.75).setStroke()
ring.stroke()
let trace = NSBezierPath()
trace.move(to: NSPoint(x: 212, y: 477))
for (x, y) in [(372, 477), (457, 670), (560, 329), (639, 477), (812, 477)] {
  trace.line(to: NSPoint(x: x, y: y))
}
trace.lineWidth = 66
trace.lineJoinStyle = .round
trace.lineCapStyle = .round
NSColor.white.setStroke()
trace.stroke()
image.unlockFocus()
for scale in [1, 2] {
  for size in [16, 32, 128, 256, 512] {
    let n = size * scale
    let dest = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: dest)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
    NSGraphicsContext.restoreGraphicsState()
    let file = ".build/MacCenter.iconset/icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try dest.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
  }
}
