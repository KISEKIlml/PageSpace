import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct Board: UIViewRepresentable {
  @ObservedObject var s: Studio
  var thumb: Int? = nil
  func makeUIView(context: Context) -> PaperView { PaperView(s, thumb) }
  func updateUIView(_ v: PaperView, context: Context) {
    v.thumb = thumb
    v.setNeedsDisplay()
  }
}

extension PaperView {
  func setupTouch() {
    let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
    let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
    double.numberOfTapsRequired = 2
    tap.require(toFail: double)
    let move = UIPanGestureRecognizer(target: self, action: #selector(moved))
    move.maximumNumberOfTouches = 1
    let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
    let pan = UIPanGestureRecognizer(target: self, action: #selector(scrollPage))
    pan.minimumNumberOfTouches = 2
    for g in [tap, double, move, pinch, pan] { addGestureRecognizer(g) }
    addInteraction(UIDropInteraction(delegate: self))
    isAccessibilityElement = true
    accessibilityLabel = "样书画布"
    accessibilityHint = "轻点选择，拖动边缘手柄缩放，轻点两次进入裁切"
  }
  func item(_ p: CGPoint) -> Placement? { s.sheet.frames.last { $0.box.contains(p) } }
  func selectPhoto(_ f: Placement, additive: Bool) {
    if additive {
      if s.selected.contains(f.id) { s.selected.remove(f.id) } else { s.selected.insert(f.id) }
    } else {
      s.selected = [f.id]
    }
    if let recent = s.selectedFrame {
      s.alignTarget =
        s.selected.count > 1
        ? .selection : (s.single ? .spread : recent.box.midX < s.paper.width ? .left : .right)
    }
  }
  @objc func tapped(_ g: UITapGestureRecognizer) {
    window?.endEditing(true)
    let p = space.page(g.location(in: self))
    if s.preview {
      s.go(s.i + (p.x < s.paper.bounds(s.single).midX ? -1 : 1))
      return
    }
    if s.crop != nil {
      if let f = s.selectedFrame, !f.box.contains(p),
        Grip.cropHit(p, box: f.box, scale: space.scale, tablet: true) == nil
      {
        s.finishCrop(true)
      }
      return
    }
    guard let f = item(p) else {
      s.selected = []
      s.multiSelect = false
      return
    }
    selectPhoto(f, additive: s.multiSelect)
  }
  @objc func doubleTapped(_ g: UITapGestureRecognizer) {
    if s.preview {
      s.togglePreview()
      return
    }
    guard s.review == nil else { return }
    if s.crop != nil {
      s.finishCrop(true)
      return
    }
    guard let f = item(space.page(g.location(in: self))) else {
      s.resetView()
      return
    }
    s.multiSelect = false
    selectPhoto(f, additive: false)
    s.startCrop()
  }
  func finishTouch(cancel: Bool) {
    if cancel {
      for (id, old) in originals { s.mutateFrame(id) { $0 = old } }
    } else {
      commitCropHandle()
    }
    drag = nil
    originals = [:]
    snapX = nil
    snapY = nil
    s.finishGesture()
    setNeedsDisplay()
  }
  @objc func moved(_ g: UIPanGestureRecognizer) {
    let p = g.location(in: self)
    let d = g.translation(in: self)
    if s.preview {
      if g.state == .ended, abs(d.x) > 35, abs(d.x) > abs(d.y) { s.go(s.i + (d.x < 0 ? 1 : -1)) }
      return
    }
    switch g.state {
    case .began:
      window?.endEditing(true)
      start = space.page(CGPoint(x: p.x - d.x, y: p.y - d.y))
      if s.crop != nil {
        if !beginCropDrag(at: start) {
          if s.scale > 1 { drag = .pan } else { return }
        }
      } else if let f = s.selectedFrame, s.selected.count == 1,
        let h = Grip.hit(start, box: f.box, radius: 22 / space.scale)
      {
        s.beginGesture()
        originals = [f.id: f]
        drag = .corner(h)
      } else if let f = item(start) {
        if !s.selected.contains(f.id) { selectPhoto(f, additive: false) }
        s.beginGesture()
        originals = Dictionary(
          uniqueKeysWithValues: s.sheet.frames.filter { s.selected.contains($0.id) }.map {
            ($0.id, $0)
          })
        drag = .body
      } else if s.scale > 1 {
        drag = .pan
      } else {
        return
      }
      updateDrag(space.page(p))
    case .changed: updateDrag(space.page(p))
    case .ended:
      updateDrag(space.page(p))
      finishTouch(cancel: false)
    case .cancelled, .failed: finishTouch(cancel: true)
    default: break
    }
    setNeedsDisplay()
  }
  @objc func pinched(_ g: UIPinchGestureRecognizer) {
    guard !s.preview else { return }
    let p = g.location(in: self)
    if g.state == .began {
      let q = space.page(p)
      pinchOrigin = nil
      if let f = s.selectedFrame, s.selected.count == 1, s.crop != nil || f.box.contains(q) {
        pinchOrigin = f
        start = q
        originals = [f.id: f]
        s.beginGesture()
      } else {
        pinchStart = s.scale
        pinchOffset = s.pan
        swipeOrigin = p
      }
    }
    if g.state == .began || g.state == .changed {
      if var f = pinchOrigin {
        let a = space.page(p)
        if s.crop != nil {
          let ratio = s.source(f.key)?.ratio ?? 1
          let old = f.rendered(ratio)
          f.zoom = (f.zoom * g.scale).limited(1, 12)
          let new = f.rendered(ratio)
          let rx = (start.x - old.minX) / old.width
          let ry = (start.y - old.minY) / old.height
          f.pan(
            CGPoint(x: a.x - new.minX - rx * new.width, y: a.y - new.minY - ry * new.height),
            ratio: ratio)
        } else {
          let b = f.box
          let k = g.scale.limited(
            max(1 / b.width, 1 / b.height), max(1, 10000 / max(b.width, b.height)))
          f.box = CGRect(
            x: a.x + (b.minX - start.x) * k, y: a.y + (b.minY - start.y) * k, width: b.width * k,
            height: b.height * k)
        }
        s.mutateFrame(f.id) { $0 = f }
      } else {
        s.scale = (pinchStart * g.scale).limited(1, 6)
        let k = s.scale / pinchStart
        let proposed = s.viewport.resolved(for: bounds.size).anchoredPan(
          from: swipeOrigin, to: p, offset: pinchOffset, ratio: k)
        s.pan = s.boundedPan(proposed, size: bounds.size)
      }
      setNeedsDisplay()
    } else {
      pinchOrigin = nil
      finishTouch(cancel: g.state != .ended)
    }
  }
  @objc func scrollPage(_ g: UIPanGestureRecognizer) {
    guard s.scale > 1, !s.preview else { return }
    let d = g.translation(in: self)
    s.moveViewport(d.x, d.y, size: bounds.size)
    g.setTranslation(.zero, in: self)
  }
}

extension PaperView: UIDropInteractionDelegate {
  func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
    !s.locked && s.crop == nil && session.canLoadObjects(ofClass: NSString.self)
  }
  func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession)
    -> UIDropProposal
  {
    let point = space.page(session.location(in: self))
    return UIDropProposal(operation: s.acceptsDrop(at: point) ? .copy : .cancel)
  }
  func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
    guard let provider = session.items.first?.itemProvider else { return }
    PhotoDrop.accept(provider, at: space.page(session.location(in: self)), in: s)
  }
}
