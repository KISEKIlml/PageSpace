#if DEBUG
  import SwiftUI
  import UIKit

  @MainActor enum PreviewTest {
    static func run(_ studio: Studio) {
      guard !studio.ready else { return }
      studio.ready = true
      studio.testing = true
      studio.transient = true
      let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("LayoutTests-" + UUID().uuidString, isDirectory: true)
      Task { @MainActor in
        do {
          try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
          FileHandle.standardOutput.write(Data(("Layout tests " + dir.path + "\n").utf8))
          studio.book = try SampleBook.make(in: dir)
          studio.reconcile(Listing.scan(studio.book))
          try await verify(studio, in: dir)
        } catch {
          studio.padError = error.localizedDescription
          try? error.localizedDescription.write(
            to: dir.appendingPathComponent("failure.txt"), atomically: true, encoding: .utf8)
        }
      }
    }

    private static func verify(_ studio: Studio, in dir: URL) async throws {
      let fixture = Studio()
      fixture.testing = true
      fixture.transient = true
      fixture.ready = true
      fixture.targetDPI = 240
      fixture.book = studio.book
      fixture.reconcile(studio.listing)
      fixture.showLibrary = true
      fixture.stripOpen = true
      fixture.showInspector = false

      // A detached hosting controller can render a perfectly blank PNG.
      // Mount this test-only workspace while the scene and its layers are live.
      let host = UIHostingController(rootView: PadWorkspace(s: fixture).tint(Ink.red))
      host.overrideUserInterfaceStyle = .light
      host.safeAreaRegions = []
      let parent = try await visibleController()
      let canvas = host.view!
      canvas.isUserInteractionEnabled = false
      parent.addChild(host)
      parent.view.addSubview(canvas)
      host.didMove(toParent: parent)
      defer {
        host.willMove(toParent: nil)
        canvas.removeFromSuperview()
        host.removeFromParent()
      }

      func render(_ file: String, size: CGSize) async throws {
        canvas.transform = .identity
        canvas.frame = CGRect(origin: .zero, size: size)
        let bounds = parent.view.bounds
        let scale = min(1, bounds.width / size.width, bounds.height / size.height)
        canvas.transform = CGAffineTransform(scaleX: scale, y: scale)
        canvas.center = CGPoint(x: bounds.midX, y: bounds.midY)
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        for _ in 0..<40 {
          try await Task.sleep(for: .milliseconds(100))
          if fixture.viewport.opening.width > 1,
            fixture.sheet.frames.allSatisfy({ frame in
              guard let source = fixture.source(frame.key) else { return false }
              return fixture.pool.cached(source, book: fixture.book, large: true) != nil
            })
          {
            break
          }
        }
        try await Task.sleep(for: .milliseconds(300))
        canvas.layoutIfNeeded()
        let options = UIGraphicsImageRendererFormat()
        options.scale = 1
        var complete = false
        let image = UIGraphicsImageRenderer(size: size, format: options).image { _ in
          complete = canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true)
        }
        guard complete, let pixels = image.cgImage, hasArtwork(pixels), let data = image.pngData()
        else { throw Problem("布局截图为空或不完整 " + file) }
        try data.write(to: dir.appendingPathComponent(file))
      }

      let landscape = CGSize(width: 1210, height: 790)
      try await render("wide.png", size: landscape)
      guard let frame = fixture.sheet.frames.last else { throw Problem("示例缺少图框。") }
      host.overrideUserInterfaceStyle = .dark
      fixture.selected = [frame.id]
      guard let initial = fixture.selectedDPI?.dpi, initial.meets(240),
        fixture.dpiReport.low.count == 4
      else { throw Problem("缩放前的 DPI 检查结果不符。") }
      fixture.showInspector = true
      try await render("lock.png", size: landscape)
      try await render("portrait.png", size: CGSize(width: 834, height: 1150))
      fixture.leadingPanel = .inspector
      try await render("portrait-inspector.png", size: CGSize(width: 834, height: 1150))
      fixture.startCrop()
      fixture.zoomCrop(1.25)
      guard fixture.selectedDPI?.state == .low, fixture.dpiReport.low.count == 5 else {
        throw Problem("裁切放大未触发 DPI 提醒。")
      }
      try await render("compact-crop.png", size: CGSize(width: 375, height: 760))
      fixture.finishCrop(false)
      guard fixture.selectedDPI?.dpi == initial else { throw Problem("取消裁切后 DPI 未还原。") }
      let board = PaperView(fixture, nil)
      board.frame = CGRect(origin: .zero, size: landscape)
      board.start = Grip.points(frame.box)[5]
      board.drag = .corner(5)
      board.originals = [frame.id: frame]
      fixture.beginGesture()
      board.updateDrag(CGPoint(x: board.start.x + 44, y: board.start.y), bypass: true)
      board.finishTouch(cancel: false)
      guard let resized = fixture.selectedFrame, resized.box.width == frame.box.width + 44,
        resized.box.midY == frame.box.midY,
        resized.box.width * frame.box.height == resized.box.height * frame.box.width
      else { throw Problem("图框等比缩放检查失败。") }
      guard let final = fixture.selectedDPI?.dpi, !final.meets(240),
        abs(final.effective * resized.box.width / frame.box.width - initial.effective) < 1e-6
      else { throw Problem("等比缩放后的 DPI 检查结果不符。") }
      try Drawing.pdf(fixture.book, to: dir.appendingPathComponent("proof.pdf"))
      let report =
        "\(fixture.keys.count) files, \(fixture.choices.count) links, \(frame.box) -> \(resized.box), vertical center \(frame.box.midY) -> \(resized.box.midY), DPI \(PrintDPI.decimal(initial.effective)) -> \(PrintDPI.decimal(final.effective))"
      try report.write(
        to: dir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }

    private static func visibleController() async throws -> UIViewController {
      for _ in 0..<40 {
        if let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
          .compactMap(\.keyWindow).first?.rootViewController, root.view.window != nil
        {
          return root
        }
        try await Task.sleep(for: .milliseconds(100))
      }
      throw Problem("未找到正在显示的测试窗口。")
    }

    // The generated landscapes have broad colored areas. A white or fully
    // transparent frame (or text alone) must never qualify as a screenshot.
    private static func hasArtwork(_ image: CGImage) -> Bool {
      let side = 48
      guard
        let g = CGContext(
          data: nil, width: side, height: side, bitsPerComponent: 8,
          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
        let pixels = g.data?.assumingMemoryBound(to: UInt8.self)
      else { return false }
      g.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
      var colored = 0
      for index in stride(from: 0, to: side * side * 4, by: 4) {
        if pixels[index + 3] > 240 && abs(Int(pixels[index]) - Int(pixels[index + 2])) > 18 {
          colored += 1
        }
      }
      return colored > side * side / 20
    }
  }
#endif
