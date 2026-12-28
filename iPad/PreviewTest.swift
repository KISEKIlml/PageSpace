#if DEBUG
  import SwiftUI
  import UIKit
  @MainActor enum PreviewTest {
    static func run(_ studio: Studio) {
      guard !studio.ready else { return }
      studio.ready = true
      studio.testing = true
      studio.transient = true
      let fixture = Studio()
      fixture.testing = true
      fixture.transient = true
      fixture.ready = true
      let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("LayoutTests-" + UUID().uuidString, isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fixture.book = try SampleBook.make(in: dir)
        fixture.reconcile(Listing.scan(fixture.book))
        studio.book = fixture.book
        studio.reconcile(fixture.listing)
        print("Layout tests", dir.path)
      } catch {
        studio.padError = error.localizedDescription
        return
      }
      let host = UIHostingController(
        rootView: PadWorkspace(s: fixture).tint(Ink.red))
      host.overrideUserInterfaceStyle = .light
      let canvas = host.view!
      func render(_ file: String, _ size: CGSize) {
        canvas.frame = CGRect(origin: .zero, size: size)
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        let options = UIGraphicsImageRendererFormat()
        options.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: options).pngData { ctx in
          canvas.layer.render(in: ctx.cgContext)
        }
        try? data.write(to: dir.appendingPathComponent(file))
      }
      let landscape = CGSize(width: 1210, height: 790)
      let portrait = CGSize(width: 834, height: 1150)
      fixture.showInspector = false
      render("wide.png", landscape)
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        render("wide.png", landscape)
        host.overrideUserInterfaceStyle = .dark
        fixture.selected = [fixture.sheet.frames.last!.id]
        fixture.showInspector = true
        render("lock.png", landscape)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
          render("lock.png", landscape)
          render("portrait.png", portrait)
          let board = PaperView(fixture, nil)
          board.frame = CGRect(origin: .zero, size: landscape)
          let f = fixture.selectedFrame!
          board.start = Grip.points(f.box)[5]
          board.drag = .corner(5)
          board.originals = [f.id: f]
          fixture.beginGesture()
          board.updateDrag(CGPoint(x: board.start.x + 44, y: board.start.y), bypass: true)
          board.finishTouch(cancel: false)
          let resized = fixture.selectedFrame!
          let report =
            "\(fixture.keys.count) files, \(fixture.choices.count) links, \(f.box) -> \(resized.box), vertical center \(f.box.midY) -> \(resized.box.midY)"
          try? report.write(
            to: dir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
          try? Drawing.pdf(fixture.book, to: dir.appendingPathComponent("proof.pdf"))
          _ = host.view
        }
      }
    }
  }
#endif
