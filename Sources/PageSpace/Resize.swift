import CoreGraphics
import Foundation

// Clockwise corners starting at top left, followed by the four edge midpoints.
enum Grip {
  static let axes: [(CGFloat, CGFloat)] = [
    (-1, -1), (1, -1), (1, 1), (-1, 1), (0, -1), (1, 0), (0, 1), (-1, 0),
  ]
  static func points(_ r: CGRect) -> [CGPoint] {
    axes.map { CGPoint(x: r.midX + $0.0 * r.width / 2, y: r.midY + $0.1 * r.height / 2) }
  }
  static func hit(_ p: CGPoint, box: CGRect, radius: CGFloat) -> Int? {
    var id: Int?
    var d = radius
    for (i, g) in points(box).enumerated() {
      let gap = hypot(g.x - p.x, g.y - p.y)
      if gap < d {
        id = i
        d = gap
      }
    }
    // Tiny frames must still have a draggable centre.
    if hypot(box.midX - p.x, box.midY - p.y) < d { return nil }
    return id
  }
  // A crop mask has corner brackets and four edge bars. Interior movement
  // remains available even when the on-screen size is tiny.
  static func cropHit(_ p: CGPoint, box: CGRect, scale: CGFloat, tablet: Bool) -> Int? {
    let pixel = 1 / max(scale, 0.0001)
    if let grip = hit(p, box: box, radius: (tablet ? 22 : 11) * pixel) { return grip }
    let tolerance = min((tablet ? 12 : 6) * pixel, min(box.width, box.height) * 0.22)
    guard box.insetBy(dx: -tolerance, dy: -tolerance).contains(p) else { return nil }
    let d = [abs(p.y - box.minY), abs(p.x - box.maxX), abs(p.y - box.maxY), abs(p.x - box.minX)]
    guard let gap = d.min(), gap <= tolerance, let index = d.firstIndex(of: gap) else { return nil }
    return index + 4
  }
  static func snap(_ values: [CGFloat], to guides: [CGFloat], within radius: CGFloat) -> (
    delta: CGFloat, line: CGFloat?
  ) {
    guard radius > 0 else { return (0, nil) }
    var dist = radius
    var delta: CGFloat = 0
    var line: CGFloat?
    for a in guides {
      for p in values where abs(a - p) < dist {
        dist = abs(a - p)
        delta = a - p
        line = a
      }
    }
    return (delta, line)
  }
}
struct ScaledPlacement {
  var frame: Placement
  var snapX: CGFloat?
  var snapY: CGFloat?
}
extension Placement {
  // Resize the entire composition, including any existing crop. A side keeps
  // the opposite midpoint still. A corner keeps the diagonally opposite point still.
  func scaled(
    handle: Int, delta: CGPoint, forceLock: Bool = false,
    guides: ([CGFloat], [CGFloat]) = ([], []), radius: CGFloat = 0
  ) -> ScaledPlacement {
    let (sx, sy) = Grip.axes[handle]
    let w = box.width
    let h = box.height
    let anchor = CGPoint(x: box.midX - sx * w / 2, y: box.midY - sy * h / 2)
    var result = ScaledPlacement(frame: self)
    var width = w + sx * delta.x
    var height = h + sy * delta.y
    if ratioLocked || forceLock {
      // Project the mouse/touch vector onto the diagonal. Both axes drive a corner.
      let vx = sx * w
      let vy = sy * h
      var k = 1 + (delta.x * vx + delta.y * vy) / (vx * vx + vy * vy)
      let x = Grip.snap([anchor.x + vx * k], to: guides.0, within: sx == 0 ? 0 : radius)
      let y = Grip.snap([anchor.y + vy * k], to: guides.1, within: sy == 0 ? 0 : radius)
      let minScale = max(1 / w, 1 / h)
      let maxScale = max(minScale, min(10000 / w, 10000 / h))
      let dx = x.line == nil ? CGFloat.infinity : abs(x.delta / vx)
      let dy = y.line == nil ? CGFloat.infinity : abs(y.delta / vy)
      if dx.isFinite && dx <= dy { k += x.delta / vx } else if dy.isFinite { k += y.delta / vy }
      k = k.limited(minScale, maxScale)
      width = w * k
      height = h * k
      if let line = x.line, abs(anchor.x + vx * k - line) < 0.0001 { result.snapX = line }
      if let line = y.line, abs(anchor.y + vy * k - line) < 0.0001 { result.snapY = line }
    } else {
      let x = Grip.snap([anchor.x + sx * width], to: guides.0, within: sx == 0 ? 0 : radius)
      let y = Grip.snap([anchor.y + sy * height], to: guides.1, within: sy == 0 ? 0 : radius)
      width = (width + sx * x.delta).limited(1, 10000)
      height = (height + sy * y.delta).limited(1, 10000)
      result.snapX = x.line
      result.snapY = y.line
      result.frame.stretch = (stretch ?? 1) * (width / w) / (height / h)
    }
    result.frame.box = CGRect(
      x: anchor.x + (sx - 1) * width / 2, y: anchor.y + (sy - 1) * height / 2, width: width,
      height: height)
    return result
  }
  mutating func setDimension(_ number: CGFloat, width: Bool) {
    let val = number.limited(1, 10000)
    let origin = box.origin
    self =
      scaled(
        handle: width ? 5 : 6,
        delta: CGPoint(x: width ? val - box.width : 0, y: width ? 0 : val - box.height)
      ).frame
    box.origin = origin
  }
  mutating func naturalAspect() {
    let old = box
    box.size.height *= stretch ?? 1
    box.origin.y = old.midY - box.height / 2
    stretch = nil
    ratioLocked = true
  }
}
