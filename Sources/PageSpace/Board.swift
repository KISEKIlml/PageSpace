import Combine
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
  import AppKit
  typealias PaperBase = NSView
  typealias GuideColor = NSColor
#else
  import UIKit
  typealias PaperBase = UIView
  typealias GuideColor = UIColor
#endif

#if os(macOS)
  struct Board: NSViewRepresentable {
    @ObservedObject var s: Studio
    var thumb: Int?
    func makeNSView(context: Context) -> PaperView { PaperView(s, thumb) }
    func updateNSView(_ view: PaperView, context: Context) {
      view.thumb = thumb
      view.needsDisplay = true
    }
  }
#endif
// Coordinates are always relative to the whole drawing surface. The opening
// tells us where an entire spread can be seen, never where to clip its pixels.
struct CanvasViewport: Equatable {
  let size: CGSize
  let opening: CGRect
  var center: CGPoint { CGPoint(x: opening.midX, y: opening.midY) }
  init(size: CGSize, opening: CGRect? = nil) {
    self.size = size
    let bounds = CGRect(origin: .zero, size: size)
    let visible = opening?.intersection(bounds) ?? bounds
    self.opening = visible.isEmpty ? bounds : visible
  }
  func resolved(for size: CGSize) -> Self {
    // SwiftUI and the native backing view can round differently on Retina.
    abs(self.size.width - size.width) < 1 && abs(self.size.height - size.height) < 1
      ? self : Self(size: size)
  }

  func anchoredPan(from start: CGPoint, to end: CGPoint, offset: CGPoint, ratio: CGFloat) -> CGPoint
  {
    CGPoint(
      x: end.x - center.x - (start.x - center.x - offset.x) * ratio,
      y: end.y - center.y - (start.y - center.y - offset.y) * ratio)
  }
}

struct CanvasSpace {
  static let editingMargin: CGFloat = isTablet ? 23 : 19
  var scale: CGFloat
  var origin: CGPoint
  static func fit(_ extent: CGSize, in area: CGSize, margin: CGFloat) -> CGFloat {
    max(
      0.01,
      min((area.width - 2 * margin) / extent.width, (area.height - 2 * margin) / extent.height))
  }
  @MainActor init(_ size: CGSize, _ s: Studio, _ mini: Bool, _ index: Int) {
    let single = s.book.single(index)
    let trim = mini || s.preview
    let rect = trim ? s.paper.bounds(single) : s.paper.full(single)
    let viewport = trim ? CanvasViewport(size: size) : s.viewport.resolved(for: size)
    let margin: CGFloat = mini ? 0 : (s.preview ? (isTablet ? 10 : 18) : Self.editingMargin)
    let basis = trim ? size : s.zoomBasis ?? viewport.opening.size
    scale = Self.fit(rect.size, in: basis, margin: margin) * (trim ? 1 : s.scale)
    // Panning is bounded when the gesture changes. Re-clamping while rendering
    // would shift a zoomed photograph when a palette closes near a page edge.
    let shift: CGPoint = trim || s.scale <= 1 ? .zero : s.pan
    origin = CGPoint(
      x: viewport.center.x - rect.midX * scale + shift.x,
      y: viewport.center.y - rect.midY * scale + shift.y)
  }
  static func bounded(_ pan: CGPoint, size: CGSize, extent: CGSize, scale: CGFloat, margin: CGFloat)
    -> CGPoint
  {
    let mx = max(0, (extent.width * scale - size.width) / 2 + margin)
    let my = max(0, (extent.height * scale - size.height) / 2 + margin)
    return CGPoint(x: pan.x.limited(-mx, mx), y: pan.y.limited(-my, my))
  }
  func page(_ p: CGPoint) -> CGPoint {
    CGPoint(x: (p.x - origin.x) / scale, y: (p.y - origin.y) / scale)
  }
}
enum DragPart {
  case body
  case corner(Int)
  case crop
  case cropHandle(Int)
  case pan
}
final class PaperView: PaperBase {
  var s: Studio
  var thumb: Int?
  private var displayed = [Key: PreviewBitmap]()
  private var awaitingImages = Set<AnyCancellable>()
  var drag: DragPart?
  var start = CGPoint.zero
  var originals = [UUID: Placement]()
  var snapX: CGFloat?, snapY: CGFloat?
  var highlights = false
  #if os(iOS)
    var pinchOrigin: Placement?
    var pinchStart: CGFloat = 1
    var pinchOffset: CGPoint = .zero
    var swipeOrigin: CGPoint = .zero
  #else
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { thumb == nil }
    override func hitTest(_ point: NSPoint) -> NSView? { thumb == nil ? super.hitTest(point) : nil }
  #endif
  init(_ s: Studio, _ t: Int?) {
    self.s = s
    thumb = t
    super.init(frame: .zero)
    #if os(macOS)
      if t == nil { registerForDraggedTypes([.fileURL]) }
    #else
      backgroundColor = .clear
      isOpaque = false
      contentMode = .redraw
      if t == nil { setupTouch() } else { isUserInteractionEnabled = false }
    #endif
  }
  required init?(coder: NSCoder) { fatalError() }
  var current: Int { thumb ?? s.i }
  // Retain exactly the resources drawn by this page. An arriving photo
  // repaints its page, not every thumbnail, toolbar and inspector.
  private func prepareImages(_ frames: [Placement], large: Bool) {
    var next = [Key: PreviewBitmap]()
    awaitingImages.removeAll(keepingCapacity: true)
    for frame in frames where next[frame.key] == nil {
      guard let source = s.source(frame.key) else { continue }
      let bitmap = s.pool.bitmap(source, book: s.book, large: large)
      next[frame.key] = bitmap
      if bitmap.image == nil {
        bitmap.$image.dropFirst().first().sink { [weak self] _ in
          #if os(macOS)
            self?.needsDisplay = true
          #else
            self?.setNeedsDisplay()
          #endif
        }.store(in: &awaitingImages)
      }
    }
    displayed = next
  }
  var space: CanvasSpace { CanvasSpace(bounds.size, s, thumb != nil, current) }
  let accent = GuideColor(red: 0.82, green: 0.31, blue: 0.18, alpha: 1)
  let cool = GuideColor(red: 0.12, green: 0.53, blue: 0.61, alpha: 1)
  func handles(_ b: CGRect) -> [CGPoint] { Grip.points(b) }
  override func draw(_ dirtyRect: CGRect) {
    #if os(macOS)
      guard let g = NSGraphicsContext.current?.cgContext else { return }
    #else
      guard let g = UIGraphicsGetCurrentContext() else { return }
    #endif
    guard s.book.sheets.indices.contains(current), bounds.width > 2, bounds.height > 2 else {
      return
    }
    let mini = thumb != nil
    let editing = !mini && !s.preview
    let p = s.paper
    let one = s.book.single(current)
    let frames = s.book.sheets[current].frames
    prepareImages(frames, large: !mini)
    func displayImage(_ key: Key) -> CGImage? {
      if let image = displayed[key]?.image { return image }
      guard let source = s.source(key) else { return nil }
      return s.pool.cached(source, book: s.book, large: mini)
    }
    let show = editing && p.guides
    let r = p.bounds(one)
    let outside = show ? p.full(one) : r
    let sp = space
    let k = sp.scale
    let px = 1 / k
    g.saveGState()
    defer { g.restoreGState() }
    g.translateBy(x: sp.origin.x, y: sp.origin.y)
    g.scaleBy(x: k, y: k)
    g.setFillColor(CGColor(gray: 1, alpha: 1))
    g.saveGState()
    if !mini {
      g.setShadow(
        offset: CGSize(width: 0, height: -3), blur: 12, color: CGColor(gray: 0, alpha: 0.17))
    }
    g.fill(r)
    g.restoreGState()
    func fill(_ r: CGRect, _ color: GuideColor, _ alpha: CGFloat) {
      g.setFillColor(color.withAlphaComponent(alpha).cgColor)
      g.fill(r)
    }
    func stroke(_ r: CGRect, _ color: GuideColor, _ alpha: CGFloat, _ w: CGFloat = 1) {
      g.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
      g.setLineWidth(px * w)
      g.stroke(r)
    }
    func line(
      _ x: CGFloat, _ a: CGFloat, _ y: CGFloat, _ b: CGFloat, _ color: GuideColor, _ alpha: CGFloat
    ) {
      g.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
      g.setLineWidth(px)
      g.move(to: CGPoint(x: x, y: a))
      g.addLine(to: CGPoint(x: y, y: b))
      g.strokePath()
    }
    if show && p.trim { fill(outside, .white, 0.45) }
    g.saveGState()
    g.clip(to: outside)
    g.interpolationQuality = mini ? .medium : .high
    for f in frames {
      let image = displayImage(f.key)
      Drawing.paintFrame(g, f, image, ratio: s.source(f.key)?.ratio ?? 1)
    }
    g.restoreGState()
    if !editing { return }
    // Paint the dimmed area first. The page guides stay in paper coordinates
    // across both the exposed image and the masked area, below the handles.
    let cropping = s.crop == nil ? nil : s.selectedFrame
    if let f = cropping {
      let d = f.rendered(s.source(f.key)?.ratio ?? 1)
      g.saveGState()
      g.addRect(g.boundingBoxOfClipPath)
      g.addRect(f.box)
      g.clip(using: .evenOdd)
      if let img = displayImage(f.key) {
        Drawing.paint(g, image: img, rect: d)
      }
      fill(outside.union(d), .black, 0.53)
      g.restoreGState()
    }
    if show {
      if p.seam && !one {
        fill(
          CGRect(x: p.width - p.binding, y: 0, width: 2 * p.binding, height: r.height),
          .systemOrange, 0.16)
        line(p.width, 0, p.width, r.height, .black, 0.55)
      }
      if p.grid {
        for cell in p.gridRects(one) {
          if cropping != nil {
            // A fine light rim keeps the cyan grid legible over a dark photo.
            stroke(cell, .white, 0.37, 1.85)
            stroke(cell, cool, 0.92, 0.95)
          } else {
            stroke(cell, cool, 0.58, 0.8)
          }
        }
      }
      if p.safe {
        g.setLineDash(phase: 0, lengths: [4 * px, 3 * px])
        for safe in p.safeRects(one) { stroke(safe, cool, cropping == nil ? 0.72 : 0.96, 0.9) }
        g.setLineDash(phase: 0, lengths: [])
      }
      if p.trim {
        if p.bleed > 0 { stroke(outside, accent, 0.75, 0.9) }
        stroke(r, .black, 0.42, 0.8)
        let marks: GuideColor = {
          #if os(macOS)
            return .labelColor
          #else
            return .label
          #endif
        }()
        for (i, a) in handles(r).prefix(4).enumerated() {
          let dx: CGFloat = (i == 0 || i == 3) ? -1 : 1
          let dy: CGFloat = i < 2 ? -1 : 1
          let d = p.bleed + 3 * px
          line(a.x + dx * d, a.y, a.x + dx * (d + 9 * px), a.y, marks, 0.66)
          line(a.x, a.y + dy * d, a.x, a.y + dy * (d + 9 * px), marks, 0.66)
        }
      }
    }
    if let f = cropping {
      let guideOpacity: CGFloat = p.showsGrid ? 0.39 : 0.65
      for n in p.compositionGrid.divisions {
        let x = f.box.minX + f.box.width * n
        let y = f.box.minY + f.box.height * n
        line(x, f.box.minY, x, f.box.maxY, .white, guideOpacity)
        line(f.box.minX, y, f.box.maxX, y, .white, guideOpacity)
      }
      drawCropMarks(g, box: f.box, px: px)
    }
    for f in frames where s.crop == nil && s.selected.contains(f.id) {
      stroke(f.box, accent, 1, 1.7)
      if s.selected.count == 1 {
        for a in handles(f.box) {
          let size: CGFloat = (isTablet ? 14 : 8) * px
          let b = CGRect(x: a.x - size / 2, y: a.y - size / 2, width: size, height: size)
          g.setFillColor(GuideColor.white.cgColor)
          g.fillEllipse(in: b)
          g.setStrokeColor(accent.cgColor)
          g.setLineWidth(px * (isTablet ? 2 : 1.4))
          g.strokeEllipse(in: b)
        }
      }
    }
    if p.snap, let x = snapX { line(x, -10 * px, x, r.height + 10 * px, .systemPink, 0.94) }
    if p.snap, let y = snapY { line(-10 * px, y, r.width + 10 * px, y, .systemPink, 0.94) }
    if highlights { stroke(r, accent, 0.9, 3) }
  }
  func drawCropMarks(_ g: CGContext, box: CGRect, px: CGFloat) {
    g.saveGState()
    defer { g.restoreGState() }
    let thickness = (isTablet ? 4.0 : 3.0) * px
    let leg = min((isTablet ? 20.0 : 14.0) * px, min(box.width, box.height) * 0.19)
    let bar = min((isTablet ? 15.0 : 11.0) * px, min(box.width, box.height) * 0.15)
    g.setLineCap(.round)
    g.setLineJoin(.round)
    g.setShadow(
      offset: CGSize(width: 0, height: 1), blur: 3,
      color: GuideColor.black.withAlphaComponent(0.75).cgColor)
    g.setStrokeColor(GuideColor.white.cgColor)
    g.setLineWidth(px * 1.4)
    g.stroke(box)
    let path = CGMutablePath()
    for (index, pt) in Grip.points(box).enumerated() {
      let (x, y) = Grip.axes[index]
      if index < 4 {
        path.move(to: CGPoint(x: pt.x - x * leg, y: pt.y))
        path.addLine(to: pt)
        path.addLine(to: CGPoint(x: pt.x, y: pt.y - y * leg))
      } else {
        path.move(to: CGPoint(x: pt.x - y * bar, y: pt.y - x * bar))
        path.addLine(to: CGPoint(x: pt.x + y * bar, y: pt.y + x * bar))
      }
    }
    g.addPath(path)
    g.setLineWidth(thickness + px * 1.6)
    g.setStrokeColor(GuideColor.black.withAlphaComponent(0.42).cgColor)
    g.strokePath()
    g.addPath(path)
    g.setLineWidth(thickness)
    g.setStrokeColor(GuideColor.white.cgColor)
    g.strokePath()
  }
  @discardableResult func beginCropDrag(at p: CGPoint) -> Bool {
    guard let f = s.selectedFrame, f.id == s.crop?.id else { return false }
    if let handle = Grip.cropHit(p, box: f.box, scale: space.scale, tablet: isTablet) {
      drag = .cropHandle(handle)
    } else if f.box.contains(p) {
      drag = .crop
    } else {
      return false
    }
    start = p
    originals = [f.id: f]
    return true
  }
  func commitCropHandle() {
    if case .cropHandle = drag, let f = originals.values.first { s.endCropHandleDrag(from: f) }
  }
  #if os(macOS)
    func point(_ e: NSEvent) -> CGPoint { space.page(convert(e.locationInWindow, from: nil)) }
    override func mouseDown(with e: NSEvent) {
      window?.makeFirstResponder(self)
      let p = point(e)
      start = p
      if e.modifierFlags.contains(.control) {
        drag = .pan
        return
      }
      guard !s.preview else {
        if e.clickCount == 2 {
          s.togglePreview()
        } else {
          s.go(s.i + (p.x < s.paper.bounds(s.single).midX ? -1 : 1))
        }
        return
      }
      if s.crop != nil {
        if !beginCropDrag(at: p), s.review == nil { s.finishCrop(true) }
        return
      }
      if let f = s.selectedFrame, s.selected.count == 1,
        let handle = Grip.hit(p, box: f.box, radius: 10 / space.scale)
      {
        originals = [f.id: f]
        drag = .corner(handle)
        s.beginGesture()
        return
      }
      guard let hit = s.sheet.frames.last(where: { $0.box.contains(p) }) else {
        if e.clickCount == 2 {
          s.resetView()
          return
        }
        if s.scale > 1 {
          drag = .pan
          return
        }
        s.selected = []
        return
      }
      if e.modifierFlags.intersection([.command, .shift]).isEmpty {
        if !s.selected.contains(hit.id) { s.selected = [hit.id] }
      } else if s.selected.contains(hit.id) {
        s.selected.remove(hit.id)
        return
      } else {
        s.selected.insert(hit.id)
      }
      if s.selected.count == 1 {
        s.alignTarget = s.single ? .spread : (hit.box.midX < s.paper.width ? .left : .right)
      } else {
        s.alignTarget = .selection
      }
      if e.clickCount >= 2 {
        s.startCrop()
        return
      }
      originals = Dictionary(
        uniqueKeysWithValues: s.sheet.frames.filter { s.selected.contains($0.id) }.map {
          ($0.id, $0)
        }
      )
      drag = .body
      s.beginGesture()
    }
    override func mouseDragged(with e: NSEvent) {
      updateDrag(
        point(e), forceLock: e.modifierFlags.contains(.shift),
        bypass: e.modifierFlags.contains(.option))
      needsDisplay = true
    }
  #endif
  func updateDrag(_ p: CGPoint, forceLock: Bool = false, bypass: Bool = false) {
    guard let drag else { return }
    var dx = p.x - start.x
    var dy = p.y - start.y
    snapX = nil
    snapY = nil
    let radius: CGFloat = s.paper.snap && !bypass ? 5 / space.scale : 0
    let targets: ([CGFloat], [CGFloat]) =
      radius == 0
      ? ([], [])
      : s.paper.anchors(
        s.single, others: s.sheet.frames.filter { !s.selected.contains($0.id) }.map(\.box))
    func correction(_ points: [CGFloat], _ anchors: [CGFloat], _ indicator: inout CGFloat?)
      -> CGFloat
    {
      var best: CGFloat = 0
      var dist = radius
      for a in anchors {
        for v in points where abs(a - v) < dist {
          best = a - v
          dist = abs(best)
          indicator = a
        }
      }
      return best
    }
    switch drag {
    case .pan:
      s.moveViewport(dx * space.scale, dy * space.scale, size: bounds.size)
    case .cropHandle(let h):
      guard let f = originals.values.first, f.id == s.crop?.id else { return }
      let result = f.cropped(
        handle: h, delta: CGPoint(x: dx, y: dy),
        source: s.source(f.key)?.ratio ?? f.box.width / f.box.height,
        constrained: s.cropAspect != .free || forceLock, guides: targets, radius: radius)
      snapX = result.snapX
      snapY = result.snapY
      s.mutateFrame(f.id) { $0 = result.frame }
    case .crop:
      guard var f = originals.values.first, f.id == s.crop?.id else { return }
      f.pan(CGPoint(x: dx, y: dy), ratio: s.source(f.key)?.ratio ?? 1)
      s.mutateFrame(f.id) { $0 = f }
    case .body:
      guard s.transaction != nil, !originals.isEmpty else { return }
      let b = originals.values.reduce(CGRect.null) { $0.union($1.box) }.offsetBy(dx: dx, dy: dy)
      dx += correction([b.minX, b.midX, b.maxX], targets.0, &snapX)
      dy += correction([b.minY, b.midY, b.maxY], targets.1, &snapY)
      for (id, f) in originals { s.mutateFrame(id) { $0.box = f.box.offsetBy(dx: dx, dy: dy) } }
    case .corner(let h):
      guard s.transaction != nil, let f = originals.values.first else { return }
      let resized = f.scaled(
        handle: h, delta: CGPoint(x: dx, y: dy), forceLock: forceLock, guides: targets,
        radius: radius)
      snapX = resized.snapX
      snapY = resized.snapY
      s.mutateFrame(f.id) { $0 = resized.frame }
    }
  }
  #if os(macOS)
    override func mouseUp(with e: NSEvent) {
      commitCropHandle()
      drag = nil
      originals = [:]
      snapX = nil
      snapY = nil
      s.finishGesture()
      needsDisplay = true
    }
    override func scrollWheel(with e: NSEvent) {
      let mult: CGFloat = e.hasPreciseScrollingDeltas ? 0.004 : 0.09
      if s.crop != nil {
        s.zoomCrop(exp(e.scrollingDeltaY * mult))
      } else if e.modifierFlags.contains(.command) {
        s.zoomViewport(
          by: exp(e.scrollingDeltaY * mult), at: convert(e.locationInWindow, from: nil),
          size: bounds.size)
      } else if s.scale > 1 {
        s.moveViewport(e.scrollingDeltaX, e.scrollingDeltaY, size: bounds.size)
      }
    }
    override func magnify(with e: NSEvent) {
      if s.crop != nil {
        s.zoomCrop(1 + e.magnification)
      } else {
        s.zoomViewport(
          by: 1 + e.magnification, at: convert(e.locationInWindow, from: nil), size: bounds.size)
      }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
      guard !s.locked, s.crop == nil else { return [] }
      highlights = true
      needsDisplay = true
      return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
      highlights = false
      needsDisplay = true
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
      highlights = false
      needsDisplay = true
      let p = space.page(convert(sender.draggingLocation, from: nil))
      guard s.acceptsDrop(at: p) else { return false }
      let pb = sender.draggingPasteboard
      if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL], let url = urls.first,
        url.isFileURL, Stamp.types.contains(url.pathExtension.lowercased())
      {
        let key = url.deletingPathExtension().lastPathComponent
          .precomposedStringWithCanonicalMapping.lowercased()
        if s.listing.files[key]?.contains(where: {
          !$0.edit && $0.url(s.book).standardizedFileURL == url.standardizedFileURL
        }) == true, s.choices[key]?.usable == true {
          s.add(key, at: p)
          return true
        }
      }
      s.notify("请从左侧素材栏拖入，或先导入图片所在的原片目录")
      return false
    }
  #endif
}

enum PhotoDrop {
  static func payload(_ key: Key) -> NSString { ("pagespace-asset:" + key) as NSString }
  static func provider(_ key: Key) -> NSItemProvider {
    NSItemProvider(object: payload(key))
  }
  @MainActor @discardableResult static func accept(
    _ provider: NSItemProvider, at point: CGPoint, in s: Studio
  )
    -> Bool
  {
    guard s.acceptsDrop(at: point), provider.canLoadObject(ofClass: NSString.self) else {
      return false
    }
    let spread = s.sheet.id
    let session = s.scanID
    _ = provider.loadObject(ofClass: NSString.self) { [weak s] object, _ in
      guard let value = object as? String, value.hasPrefix("pagespace-asset:") else { return }
      let key = String(value.dropFirst("pagespace-asset:".count))
      DispatchQueue.main.async { [weak s] in
        guard let s, s.scanID == session, s.sheet.id == spread, s.acceptsDrop(at: point),
          s.keys.contains(key)
        else { return }
        s.add(key, at: point)
      }
    }
    return true
  }
}
