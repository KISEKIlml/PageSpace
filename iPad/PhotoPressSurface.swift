import SwiftUI
import UIKit

// One recognizer owns the entire press, including a possible drag to the page.
// A quick swipe still belongs to the surrounding vertical or horizontal scroll view.
struct PhotoPressSurface: UIViewRepresentable {
  let s: Studio
  let key: Key

  func makeUIView(context: Context) -> Surface {
    Surface(studio: s, key: key)
  }

  func updateUIView(_ view: Surface, context: Context) {}

  static func dismantleUIView(_ view: Surface, coordinator: ()) {
    view.cancelHold()
  }

  final class Surface: UIView {
    let studio: Studio
    let key: Key
    private var hold: PhotoHold?

    init(studio: Studio, key: Key) {
      self.studio = studio
      self.key = key
      super.init(frame: .zero)
      let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
      press.minimumPressDuration = PhotoHold.delay
      press.allowableMovement = 10
      let double = UITapGestureRecognizer(target: self, action: #selector(addPhoto))
      double.numberOfTapsRequired = 2
      double.require(toFail: press)
      addGestureRecognizer(press)
      addGestureRecognizer(double)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func addPhoto() {
      guard studio.crop == nil else { return }
      studio.add(key)
    }

    @objc private func pressed(_ gesture: UILongPressGestureRecognizer) {
      guard let window else {
        cancelHold()
        return
      }
      let point = gesture.location(in: window)
      switch gesture.state {
      case .began:
        hold = studio.beginPhotoHold(key, at: point)
      case .changed:
        guard let hold, studio.photoLook?.hold === hold, studio.crop == nil else { return }
        hold.move(to: point)
      case .ended:
        guard let hold else { return }
        self.hold = nil
        let drop = hold.dragPoint == nil ? nil : pagePoint(at: point, in: window)
        studio.endPhotoHold(hold, dropAt: drop)
      case .cancelled, .failed:
        cancelHold()
      default: break
      }
    }

    func cancelHold() {
      guard let hold else { return }
      self.hold = nil
      studio.endPhotoHold(hold)
    }

    // Only the exposed editing surface accepts a drop. Palettes and page
    // thumbnails sit above it, even when a zoomed spread extends beneath them.
    private func pagePoint(at point: CGPoint, in window: UIWindow) -> CGPoint? {
      guard let board = window.hitTest(point, with: nil) as? PaperView,
        board.s === studio, board.thumb == nil
      else { return nil }
      return board.space.page(board.convert(point, from: window))
    }
  }
}
