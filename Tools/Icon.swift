import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
  NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
}
func shape(_ points: [NSPoint], _ color: NSColor) {
  let path = NSBezierPath()
  path.move(to: points[0])
  for p in points.dropFirst() { path.line(to: p) }
  path.close()
  color.setFill()
  path.fill()
}
func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
let pad = CommandLine.arguments.contains("--ipad")
for size in pad ? [1024] : [16, 32, 128, 256, 512] {
  for scale in pad ? [1] : [1, 2] {
    let n = size * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let g = NSGraphicsContext.current!.cgContext
    g.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let rect =
      pad
      ? NSRect(x: 0, y: 0, width: 1024, height: 1024)
      : NSRect(x: 100, y: 100, width: 824, height: 824)
    let tile = NSBezierPath(roundedRect: rect, xRadius: pad ? 0 : 185, yRadius: pad ? 0 : 185)
    g.saveGState()
    g.setShadow(
      offset: CGSize(width: 0, height: -13), blur: 25, color: CGColor(gray: 0, alpha: 0.32))
    rgb(154, 48, 25).setFill()
    tile.fill()
    g.restoreGState()
    NSGradient(starting: rgb(235, 119, 75), ending: rgb(153, 48, 28))!.draw(in: tile, angle: -76)
    let white = rgb(255, 248, 231)
    g.saveGState()
    g.setShadow(
      offset: CGSize(width: 1, height: -12), blur: 18, color: CGColor(gray: 0, alpha: 0.29))
    shape(
      [p(210, 701), p(512, 642), p(814, 701), p(814, 307), p(512, 248), p(210, 307)],
      rgb(251, 211, 176))
    g.restoreGState()
    shape([p(238, 755), p(508, 672), p(508, 268), p(238, 351)], white)
    shape([p(516, 672), p(786, 755), p(786, 351), p(516, 268)], rgb(239, 225, 202))
    shape([p(269, 709), p(474, 646), p(474, 323), p(269, 386)], rgb(52, 66, 65))
    shape([p(269, 456), p(352, 522), p(474, 386), p(474, 323), p(269, 386)], rgb(126, 155, 144))
    rgb(248, 158, 101).setFill()
    NSBezierPath(ovalIn: NSRect(x: 346, y: 535, width: 92, height: 92)).fill()
    shape([p(557, 564), p(749, 623), p(749, 438), p(557, 379)], white)
    shape(
      [p(574, 467), p(638, 525), p(684, 482), p(730, 537), p(730, 452), p(574, 404)],
      rgb(201, 91, 53))
    NSGraphicsContext.restoreGraphicsState()
    let filename = pad ? "AppIcon.png" : "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    if pad {
      let cg = CGContext(
        data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
      cg.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: n, height: n))
      let dest = CGImageDestinationCreateWithURL(
        folder.appendingPathComponent(filename) as CFURL, "public.png" as CFString, 1, nil)!
      CGImageDestinationAddImage(dest, cg.makeImage()!, nil)
      guard CGImageDestinationFinalize(dest) else { fatalError("Icon export failed") }
      continue
    }
    try rep.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(filename))
  }
}
