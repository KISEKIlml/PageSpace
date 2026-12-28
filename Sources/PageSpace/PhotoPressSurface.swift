#if os(macOS)
  import AppKit
  import SwiftUI

  struct PhotoPressSurface: NSViewRepresentable {
    let s: Studio
    let key: Key

    func makeNSView(context: Context) -> Surface { Surface(studio: s, key: key) }
    func updateNSView(_ view: Surface, context: Context) {}

    final class Surface: NSView, NSDraggingSource {
      let studio: Studio
      let key: Key
      private var origin: CGPoint?
      private var timer: Timer?
      private var hold: PhotoHold?
      private var previousClick = false

      init(studio: Studio, key: Key) {
        self.studio = studio
        self.key = key
        super.init(frame: .zero)
      }

      required init?(coder: NSCoder) { fatalError() }

      override func viewWillMove(toWindow next: NSWindow?) {
        cancelPress()
        super.viewWillMove(toWindow: next)
      }

      override func mouseDown(with event: NSEvent) {
        guard !studio.locked, let window else { return }
        let point = event.locationInWindow
        origin = point
        NotificationCenter.default.addObserver(
          self, selector: #selector(cancelPress), name: NSWindow.didResignKeyNotification,
          object: window)
        let timer = Timer(timeInterval: PhotoHold.delay, repeats: false) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self, self.origin != nil else { return }
            self.timer = nil
            self.hold = self.studio.beginPhotoHold(self.key, at: point)
          }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
      }

      override func mouseUp(with event: NSEvent) {
        guard origin != nil else { return }
        let inside = visibleRect.contains(convert(event.locationInWindow, from: nil))
        let clicked = inside && timer != nil
        let double = clicked && previousClick && event.clickCount == 2
        cancelPress()
        previousClick = clicked && !double
        if inside { studio.hoveredPhoto = key }
        if double && studio.crop == nil { studio.add(key) }
      }

      @objc private func cancelPress() {
        NotificationCenter.default.removeObserver(
          self, name: NSWindow.didResignKeyNotification, object: window)
        timer?.invalidate()
        timer = nil
        origin = nil
        previousClick = false
        if let hold { studio.endPhotoHold(hold) }
        hold = nil
      }

      override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let p = event.locationInWindow
        guard hypot(p.x - origin.x, p.y - origin.y) >= 5, studio.crop == nil else { return }
        // Hand off to AppKit immediately, including when the preview is already up.
        // A native drag takes ownership of mouseUp, so release the hold first.
        let cancelled = hold != nil && studio.photoLook?.hold !== hold
        cancelPress()
        guard !cancelled, !studio.locked else { return }
        let item = NSDraggingItem(pasteboardWriter: PhotoDrop.payload(key))
        let image =
          studio.image(key, large: false).map { NSImage(cgImage: $0, size: .zero) }
          ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        let size = image?.size ?? bounds.size
        let scale = min(bounds.width / max(1, size.width), bounds.height / max(1, size.height))
        let w = size.width * scale
        let h = size.height * scale
        item.setDraggingFrame(
          CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h),
          contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
      }

      func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
      ) -> NSDragOperation {
        context == .withinApplication ? .copy : []
      }
    }
  }
#endif
