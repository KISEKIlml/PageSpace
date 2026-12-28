import CoreGraphics
import Foundation

// Only the rectangle and framing are written to the book. The crop constraint
// belongs to this editing session, independent of the layout resize lock.
enum CropAspect: Equatable, Hashable {
  case free, original, page, spread, current
  case custom(CGFloat, CGFloat)

  static let presets: [CropAspect] = [
    .custom(1, 1), .custom(4, 5), .custom(3, 4), .custom(2, 3),
    .custom(5, 4), .custom(4, 3), .custom(3, 2), .custom(16, 9),
    .custom(9, 16), .custom(5, 7), .custom(7, 5), .custom(2, 1),
  ]
  static func format(_ n: CGFloat) -> String {
    String(format: "%.3f", n).replacingOccurrences(
      of: "\\.?0+$", with: "", options: .regularExpression)
  }
  var name: String {
    switch self {
    case .free: return "自由"
    case .original: return "原图"
    case .page: return "单页"
    case .spread: return "跨页"
    case .current: return "当前"
    case .custom(let w, let h): return "\(Self.format(w)):\(Self.format(h))"
    }
  }
  static func parse(_ width: String, _ height: String) -> CropAspect? {
    func value(_ text: String) -> CGFloat? {
      let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: ",", with: ".")
      guard let n = Double(normalized), n.isFinite, n > 0 else { return nil }
      return CGFloat(n)
    }
    guard let x = value(width), let y = value(height), (x / y).isFinite, x / y > 0 else {
      return nil
    }
    return .custom(x, y)
  }
  func ratio(for f: Placement, paper: Paper, source: CGFloat?) -> CGFloat? {
    switch self {
    case .free: return nil
    case .original: return source
    case .page: return paper.width / paper.height
    case .spread: return 2 * paper.width / paper.height
    case .current: return f.box.width / f.box.height
    case .custom(let w, let h): return w / h
    }
  }
  static func inscribe(_ ratio: CGFloat, in bounds: CGRect) -> CGRect? {
    guard ratio.isFinite, ratio > 0, !bounds.isEmpty else { return nil }
    let w = min(bounds.width, bounds.height * ratio)
    let h = min(bounds.height, bounds.width / ratio)
    guard min(w, h) >= 1 - 1e-8 else { return nil }
    return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
  }
}

extension Placement {
  // Move the mask, leaving the photograph in page coordinates whenever
  // possible. If the user expands past the image, enlarge it uniformly only
  // as far as needed to cover the new box. Never introduce a stretch.
  func cropped(to rect: CGRect, source: CGFloat) -> Self {
    guard !rect.isEmpty, source.isFinite, source > 0 else { return self }
    if abs(box.minX - rect.minX) < 1e-8 && abs(box.minY - rect.minY) < 1e-8
      && abs(box.width - rect.width) < 1e-8 && abs(box.height - rect.height) < 1e-8
    {
      return self
    }
    let old = rendered(source)
    let ratio = source * (stretch ?? 1)
    guard !old.isEmpty, old.width.isFinite, old.height.isFinite else { return self }
    var next = self
    next.box = rect
    next.fit = false
    next.zoom = (old.width / max(rect.width, rect.height * ratio)).limited(1, 12)
    next.focus = CGPoint(
      x: (rect.midX - old.minX) / old.width, y: (rect.midY - old.minY) / old.height)
    // Normalize the stored focus if the visible area touches a source edge.
    next.pan(.zero, ratio: source)
    return next
  }
  func cropped(
    handle: Int, delta: CGPoint, source: CGFloat, constrained: Bool,
    guides: ([CGFloat], [CGFloat]) = ([], []), radius: CGFloat = 0
  ) -> ScaledPlacement {
    var mask = self
    mask.ratioLocked = constrained
    let geometry = mask.scaled(handle: handle, delta: delta, guides: guides, radius: radius)
    // Reuse opposite-edge anchoring and snapping only. The layout transformation
    // returned by scaled() would rescale or distort the photo inside the box.
    return ScaledPlacement(
      frame: cropped(to: geometry.frame.box, source: source),
      snapX: geometry.snapX, snapY: geometry.snapY)
  }
}

extension Studio {
  var cropBounds: CGRect? { cropReference ?? crop?.box }

  func boxForAspect(_ choice: CropAspect) -> CGRect? {
    guard let f = selectedFrame, f.id == crop?.id, let reference = cropBounds else { return nil }
    if choice == .free || choice == .current { return f.box }
    guard let ratio = choice.ratio(for: f, paper: paper, source: source(f.key)?.ratio) else {
      return nil
    }
    return CropAspect.inscribe(ratio, in: reference)
  }
  @discardableResult func setCropAspect(_ choice: CropAspect) -> Bool {
    guard let f = selectedFrame, let target = boxForAspect(choice) else { return false }
    cropAspect = choice
    if choice == .current || choice == .free { return true }
    let native = source(f.key)?.ratio ?? f.box.width / f.box.height
    let next = f.cropped(to: target, source: native)
    if next != f { mutateFrame(f.id) { $0 = next } }
    return true
  }
  var swappedAspect: CropAspect? {
    guard let f = selectedFrame, f.id == crop?.id, abs(f.box.width - f.box.height) > 1e-7 else {
      return nil
    }
    if case .custom(let w, let h) = cropAspect { return .custom(h, w) }
    let inverse = f.box.height / f.box.width
    return CropAspect.presets.first {
      guard case .custom(let w, let h) = $0 else { return false }
      return abs(w / h - inverse) < 1e-7
    } ?? .custom(f.box.height, f.box.width)
  }
  func swapCropAspect() {
    if let swappedAspect { setCropAspect(swappedAspect) }
  }
  func resetCrop() {
    guard let original = crop, original.id == selectedFrame?.id else { return }
    mutateFrame(original.id) { $0 = original }
    cropAspect = .free
    cropReference = nil
  }
  func endCropHandleDrag(from original: Placement) {
    guard let f = selectedFrame, f.id == crop?.id, original.id == f.id, original.box != f.box else {
      return
    }
    // A deliberate handle edit establishes the next preset's outer bounds.
    cropReference = f.box
  }
}
