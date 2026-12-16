import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let px = size * scale
    let image = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)!
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let bg = NSBezierPath(
      roundedRect: NSRect(x: 65, y: 65, width: 894, height: 894), xRadius: 205, yRadius: 205)
    let top = NSColor(srgbRed: 0.16, green: 0.24, blue: 0.26, alpha: 1)
    let bottom = NSColor(srgbRed: 0.035, green: 0.06, blue: 0.08, alpha: 1)
    NSGradient(starting: top, ending: bottom)!.draw(in: bg, angle: -90)
    NSColor.white.withAlphaComponent(0.2).setStroke()
    bg.lineWidth = 5
    bg.stroke()
    let mint = NSColor(srgbRed: 0.48, green: 0.93, blue: 0.79, alpha: 1)
    mint.setStroke()
    for i in -4...4 {
      let x = CGFloat(512 + i * 72)
      let h: CGFloat = [115, 249, 153, 206, 102][abs(i)]
      let p = NSBezierPath()
      p.lineWidth = 43
      p.lineCapStyle = .round
      let y: CGFloat = 505 + CGFloat(abs(i)) * 16
      p.move(to: NSPoint(x: x, y: y - h * 0.68))
      p.line(to: NSPoint(x: x, y: y + h * 0.68))
      p.stroke()
    }
    let book = NSBezierPath()
    book.move(to: NSPoint(x: 219, y: 348))
    book.curve(
      to: NSPoint(x: 512, y: 248), controlPoint1: NSPoint(x: 324, y: 344),
      controlPoint2: NSPoint(x: 431, y: 311))
    book.curve(
      to: NSPoint(x: 805, y: 348), controlPoint1: NSPoint(x: 593, y: 311),
      controlPoint2: NSPoint(x: 700, y: 344))
    book.lineWidth = 43
    book.lineCapStyle = .round
    book.lineJoinStyle = .round
    book.stroke()
    NSColor(srgbRed: 1, green: 0.39, blue: 0.34, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 719, y: 712, width: 109, height: 109)).fill()
    NSGraphicsContext.restoreGraphicsState()
    try image.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent("icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png")
    )
  }
}
