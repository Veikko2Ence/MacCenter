import AppKit

let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let shape = NSBezierPath(
  roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848), xRadius: 192, yRadius: 192)
NSGradient(colors: [
  NSColor(srgbRed: 0.19, green: 0.28, blue: 0.41, alpha: 1),
  NSColor(srgbRed: 0.07, green: 0.095, blue: 0.16, alpha: 1),
  NSColor(srgbRed: 0.025, green: 0.04, blue: 0.085, alpha: 1),
])!.draw(in: shape, angle: -65)
NSColor.white.withAlphaComponent(0.26).setStroke()
shape.lineWidth = 9
shape.stroke()
let mark = NSBezierPath()
mark.move(to: NSPoint(x: 193, y: 383))
for (x, y) in [(292, 383), (371, 695), (511, 329), (652, 695), (732, 383), (831, 383)] {
  mark.line(to: NSPoint(x: x, y: y))
}
mark.lineWidth = 82
mark.lineJoinStyle = .round
mark.lineCapStyle = .round
let ctx = NSGraphicsContext.current!.cgContext
ctx.saveGState()
ctx.setShadow(
  offset: CGSize(width: 0, height: -10), blur: 44,
  color: NSColor.systemCyan.withAlphaComponent(0.5).cgColor)
NSColor.cyan.setStroke()
mark.stroke()
ctx.restoreGState()
ctx.addPath(mark.cgPath)
ctx.setLineWidth(mark.lineWidth)
ctx.setLineJoin(.round)
ctx.setLineCap(.round)
ctx.replacePathWithStrokedPath()
ctx.clip()
NSGradient(colors: [
  NSColor(srgbRed: 0.21, green: 0.55, blue: 1, alpha: 1),
  NSColor(srgbRed: 0.38, green: 0.97, blue: 1, alpha: 1),
  NSColor(srgbRed: 0.33, green: 1, blue: 0.72, alpha: 1),
])!.draw(
  from: NSPoint(x: 192, y: 360), to: NSPoint(x: 830, y: 665),
  options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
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
