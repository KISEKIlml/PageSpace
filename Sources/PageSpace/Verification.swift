#if DEBUG
  import SwiftUI
  import AppKit
  import ImageIO
  import UniformTypeIdentifiers

  @MainActor enum Verification {
    static func check(_ good: Bool, _ message: String) throws {
      guard good else { throw Problem(message) }
      print("PASS", message)
    }
    static func makeImage(_ url: URL, width: Int, height: Int, red: CGFloat = 0.5) throws {
      let g = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      g.setFillColor(CGColor(red: red, green: 0.3, blue: 0.2, alpha: 1))
      g.fill(CGRect(x: 0, y: 0, width: width, height: height))
      let type = UTType(filenameExtension: url.pathExtension)!
      guard
        let file = CGImageDestinationCreateWithURL(
          url as CFURL, type.identifier as CFString, 1, nil)
      else { throw Problem("image") }
      CGImageDestinationAddImage(file, g.makeImage()!, nil)
      if !CGImageDestinationFinalize(file) { throw Problem("image write") }
    }
    static func luminance(_ color: Color, in appearance: NSAppearance) -> CGFloat {
      var result: CGFloat = 0
      appearance.performAsCurrentDrawingAppearance {
        let c = NSColor(color).usingColorSpace(.sRGB)!
        func linear(_ v: CGFloat) -> CGFloat {
          v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        result =
          0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722
          * linear(c.blueComponent)
      }
      return result
    }
    static func verifyInk() throws {
      try check(
        AppearanceMode.system.scheme == nil && AppearanceMode.light.scheme == .light
          && AppearanceMode.dark.scheme == .dark, "theme choices map to system, light and dark")
      for name in [NSAppearance.Name.aqua, NSAppearance.Name.darkAqua] {
        let a = NSAppearance(named: name)!
        for (text, panel) in [
          (Ink.fg, Ink.base), (Ink.sub, Ink.base), (Ink.fg, Ink.light), (Ink.sub, Ink.board),
          (Ink.red, Ink.tint), (Color.white, Ink.action),
        ] {
          let f = luminance(text, in: a)
          let b = luminance(panel, in: a)
          let ratio = (max(f, b) + 0.05) / (min(f, b) + 0.05)
          try check(ratio >= 4.5, "\(name.rawValue) contrast \(String(format:"%.2f",ratio))")
        }
      }
    }
    static func renderProof(_ book: Book, _ path: URL, _ appearance: NSAppearance.Name) throws
      -> [Data]
    {
      var failure: Error?
      NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
        do { try Drawing.pdf(book, to: path) } catch { failure = error }
      }
      if let failure { throw failure }
      guard let document = CGPDFDocument(path as CFURL), document.numberOfPages == book.sheets.count
      else { throw Problem("Invalid proof") }
      return try (1...document.numberOfPages).map { i in
        guard let page = document.page(at: i) else { throw Problem("Missing page") }
        let box = page.getBoxRect(.mediaBox)
        let w = Int(ceil(box.width))
        let h = Int(ceil(box.height))
        let g = CGContext(
          data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.drawPDFPage(page)
        return Data(bytes: g.data!, count: w * h * 4)
      }
    }
    static func demo(_ target: URL) throws {
      let book = try SampleBook.make(in: target)
      let list = Listing.scan(book)
      try check(
        Set(list.files.keys) == Set(SampleBook.keys) && list.decoded.count == 4,
        "all four generated originals decoded, ignoring the companion movie")
      let portrait = book.links["portrait"]?.current
      try check(
        portrait?.height == 960 && portrait?.width == 720,
        "EXIF rotates a landscape raster into portrait metadata")
      let raster = portrait?.raster(book)
      try check(
        raster?.height == 960 && raster?.width == 720,
        "EXIF rotates the rendered image as well as its metadata")
      let workspace = Studio()
      workspace.testing = true
      workspace.transient = true
      workspace.book = book
      let oldFrame = book.sheets[book.cursor].frames[1]
      workspace.selected = [oldFrame.id]
      workspace.replaceSelected(with: "horizon")
      try check(
        workspace.selectedFrame?.box == oldFrame.box && workspace.selectedFrame?.key == "horizon",
        "swap a single photo inside its frame")
      workspace.history(false)
      try check(
        workspace.selectedFrame == oldFrame, "undo photo swap restores the previous crop and image")
      try book.save(target.appendingPathComponent("Sample.photobook"))
      let day = try renderProof(book, target.appendingPathComponent("Sample.pdf"), .aqua)
      let night = try renderProof(book, target.appendingPathComponent("深色校验.pdf"), .darkAqua)
      try check(day == night, "all rendered PDF pages pixel-identical in both appearances")
      let pdf = CGPDFDocument(target.appendingPathComponent("Sample.pdf") as CFURL)!
      try check(pdf.numberOfPages == 5, "8 logical pages in five PDF views")
      try check(
        abs(pdf.page(at: 2)!.getBoxRect(.mediaBox).width * 25.4 / 72 - 296) < 0.1,
        "296 mm full spread")
      try check(
        abs(pdf.page(at: 1)!.getBoxRect(.mediaBox).width * 25.4 / 72 - 148) < 0.1, "148 mm cover")
    }
    static func grips(_ temp: URL) throws {
      func almost(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.000001 }
      var f = Placement(
        key: "test", box: CGRect(x: 33, y: 19, width: 120, height: 90), zoom: 1.7,
        focus: CGPoint(x: 0.4, y: 0.54))
      let img = f.rendered(0.75)
      try check(f.ratioLocked, "1.0 and newly inserted frames default to proportional scaling")
      let opposite = [2, 3, 0, 1, 6, 7, 4, 5]
      for handle in 0..<8 {
        let signs = Grip.axes[handle]
        let delta = CGPoint(x: signs.0 * 60, y: signs.1 * 45)
        let other = opposite[handle]
        let pivot = Grip.points(f.box)[other]
        let new = f.scaled(handle: handle, delta: delta).frame
        let bitmap = new.rendered(0.75)
        try check(
          Grip.points(new.box)[other] == pivot && almost(new.box.width, 180)
            && almost(new.box.height, 135), "handle \(handle) scales around the opposite anchor")
        try check(
          new.focus == f.focus && new.zoom == f.zoom && almost(bitmap.width / img.width, 1.5)
            && almost(bitmap.height / img.height, 1.5)
            && almost(
              (bitmap.minX - new.box.minX) / new.box.width, (img.minX - f.box.minX) / f.box.width)
            && almost(
              (bitmap.minY - new.box.minY) / new.box.height, (img.minY - f.box.minY) / f.box.height),
          "handle \(handle) keeps original crop")
        let minFrame = f.scaled(
          handle: handle, delta: CGPoint(x: -1000 * signs.0, y: -1000 * signs.1)
        ).frame
        try check(
          minFrame.box.width >= 1 && minFrame.box.height >= 1
            && almost(minFrame.box.width / minFrame.box.height, 4 / 3),
          "handle \(handle) never flips")
      }
      let snap = f.scaled(handle: 2, delta: CGPoint(x: 2, y: 1), guides: ([156], [108]), radius: 4)
      try check(
        snap.snapX == 156 && almost(snap.frame.box.width / snap.frame.box.height, 4 / 3),
        "snap keeps aspect ratio")
      f.setDimension(60, width: true)
      try check(f.box == CGRect(x: 33, y: 19, width: 60, height: 45), "locked width input")
      f.setDimension(90, width: false)
      try check(f.box == CGRect(x: 33, y: 19, width: 120, height: 90), "locked height input")
      f.ratioLocked = false
      let free = f.scaled(handle: 5, delta: CGPoint(x: 24, y: 99)).frame
      let painted = free.rendered(0.75)
      try check(
        free.box.width == 144 && free.box.height == 90 && almost(painted.width, img.width * 1.2)
          && almost(painted.height, img.height), "unlocked side scales the image, not the crop")
      var saved = Book()
      saved.sheets[1].frames = [free]
      let u = temp.appendingPathComponent("比例.photobook")
      try saved.save(u)
      let restored = try Book.load(u)
      try check(
        restored == saved && !restored.sheets[1].frames[0].ratioLocked,
        "free scale and lock persist")
      var reset = free
      reset.naturalAspect()
      try check(
        reset.ratioLocked && reset.stretch == nil
          && almost(reset.box.width / reset.box.height, 4 / 3), "restore source proportions")
    }
    static func verifyWorkspace() throws {
      for (width, height, top, bottom) in [
        (1460, 860, 0, 0), (1330, 896, 0, 0), (1210, 790, 24, 20), (834, 1150, 24, 20),
        (400, 820, 0, 0), (340, 650, 20, 20),
      ] {
        let safe = EdgeInsets(top: CGFloat(top), leading: 0, bottom: CGFloat(bottom), trailing: 0)
        let size = CGSize(width: width, height: height - top - bottom)
        let metrics = WorkspaceInsets(size: size, safe: safe, tablet: width < 1400)
        let p = metrics.padding
        let margins = [p.top + safe.top, p.bottom + safe.bottom, p.leading, p.trailing]
        try check(
          margins.allSatisfy { $0 == metrics.perimeter }
            && metrics.content.width + 2 * metrics.perimeter == CGFloat(width)
            && metrics.content.height + 2 * metrics.perimeter == CGFloat(height),
          "equal work area margins at \(width) x \(height), safe areas \(top)/\(bottom)")
      }
      let keyboard = WorkspaceInsets(
        size: CGSize(width: 834, height: 490),
        safe: EdgeInsets(top: 24, leading: 0, bottom: 395, trailing: 0), tablet: true)
      try check(
        keyboard.padding.bottom == 24 && keyboard.content.width == 786,
        "keyboard does not enlarge side margins")
      let s = Studio()
      s.testing = true
      s.transient = true
      s.showLibrary = true
      s.showInspector = true
      s.stripOpen = true
      func plan(_ w: CGFloat, _ h: CGFloat, _ pref: PanelSide = .library, _ review: Bool = false)
        -> WorkbenchPlan
      {
        WorkbenchPlan(
          size: CGSize(width: w, height: h), tablet: true, wantsLibrary: s.showLibrary,
          wantsInspector: s.showInspector, preferred: pref, wantsStrip: s.stripOpen,
          focus: s.focusedEditing, review: review, paper: s.paper)
      }
      let wide = plan(1186, 766)
      try check(
        wide.library && wide.inspector && !wide.below && wide.strip,
        "wide layout reserves both side panels")
      let compact = plan(748, 604, .inspector)
      try check(
        !compact.library && compact.inspector && !compact.below,
        "compact landscape uses one side panel")
      let portrait = plan(810, 1126)
      try check(
        portrait.library && !portrait.inspector && portrait.below && portrait.panelHeight > 200,
        "portrait uses dedicated space below the canvas")
      let narrow = plan(320, 630, .inspector)
      try check(
        narrow.inspector && !narrow.library && narrow.below && narrow.panelHeight > 0
          && narrow.panelHeight * 2 <= 630 - 48 - 2 * narrow.gap - 42
            - StripMetrics.barHeight(tablet: true, short: false),
        "narrow window keeps canvas available")
      let brief = StripMetrics(book: s.book, available: 960, tablet: true)
      var long = s.book
      long.sheets += (1...50).map { _ in Spread() }
      let many = StripMetrics(book: long, available: 340, tablet: true)
      try check(
        brief.width < 600 && brief.bodyWidth > 0 && many.width == 340 && many.bodyWidth > 140
          && !many.expanded, "short strip hugs thumbnails and long books scroll")
      s.toggleStrip()
      let folded = plan(810, 1126)
      try check(
        !folded.strip && folded.panelHeight == portrait.panelHeight,
        "all strip height goes back to the board")
      s.toggleFocus()
      let focused = plan(1186, 766)
      try check(
        focused.focus && !focused.library && !focused.inspector && !focused.strip,
        "focus hides palettes without disabling the canvas")
      let review = plan(810, 1126, .library, true)
      try check(
        !review.focus && review.inspector && !review.library && !review.strip,
        "review exposes only the necessary panel")
      s.toggleFocus()
      try check(
        plan(1186, 766).library && plan(1186, 766).inspector && !plan(1186, 766).strip,
        "focus restores prior panel combination")
      s.showInspector = false
      s.replaceBook(Book(), nil)
      try check(
        !s.stripOpen && !s.showInspector && s.showLibrary,
        "opening a project preserves panel preferences")
      let f = Placement(key: "test", box: CGRect(x: 172, y: 82, width: 60, height: 40), zoom: 1.8)
      s.book.sheets[1].frames = [f]
      s.selected = [f.id]
      s.startCrop()
      s.zoomCrop(1.3)
      s.finishCrop(false)
      try check(
        !s.showInspector && s.selectedFrame == f,
        "crop does not open the inspector or alter canceled framing")
      let size = CGSize(width: 760, height: 506)
      s.resizeViewport(CanvasViewport(size: size))
      let point = CGPoint(x: 480, y: 314)
      let prior = CanvasSpace(size, s, false, s.i).page(point)
      s.zoomViewport(by: 2, at: point)
      let after = CanvasSpace(size, s, false, s.i).page(point)
      try check(
        hypot(prior.x - after.x, prior.y - after.y) < 0.0001, "pointer stays anchored when zooming")
      let pan = s.pan
      s.togglePreview()
      s.togglePreview()
      try check(
        s.scale == 2 && s.pan == pan && s.selectedFrame == f,
        "preview on same page restores selection, pan and zoom")
      s.nudge(4, 0)
      s.history(false)
      try check(
        s.scale == 2 && s.pan == pan && s.selectedFrame == f,
        "undo on same spread preserves position and selection")
      s.moveViewport(9999, -9999, size: size)
      let space = CanvasSpace(size, s, false, s.i)
      let art = s.paper.full(s.single)
      try check(
        abs(space.origin.x + art.minX * space.scale - 19) < 0.001
          && abs(space.origin.y + art.maxY * space.scale - size.height + 19) < 0.001,
        "pan stops at bleed plus handle room")
      s.zoomViewport(by: 0.5)
      try check(s.pan == .zero && s.scale == 1, "fit removes stale pan")
      s.revealSelection()
      try check(s.scale > 1 && s.scale <= 6, "zoom to selection")
      s.centerSelection(on: 0)
      try check(
        s.selectedFrame?.box.midX == 74 && s.selectedFrame?.box.midY == 105
          && s.selectedFrame?.zoom == f.zoom, "center in one action without changing crop")
      s.history(false)
      try check(s.selectedFrame == f, "center is one undo step")
      s.togglePreview()
      s.go(0)
      s.togglePreview()
      try check(
        s.selected.isEmpty && s.scale == 1 && s.pan == .zero && s.i == 0,
        "preview page change clears old selection")
    }
    static func floatingCanvas() throws {
      let s = Studio()
      s.testing = true
      s.transient = true
      let size = CGSize(width: 1460, height: 873)
      let a = CanvasViewport(size: size, opening: CGRect(x: 256, y: 101, width: 938, height: 672))
      let b = CanvasViewport(size: size, opening: CGRect(x: 256, y: 101, width: 938, height: 760))
      let c = CanvasViewport(size: size, opening: CGRect(x: 12, y: 48, width: 1436, height: 813))
      let spread = s.paper.full(false)
      func projection() -> CanvasSpace { CanvasSpace(s.viewport.size, s, false, s.i) }
      func rect(_ space: CanvasSpace) -> CGRect {
        CGRect(
          x: space.origin.x + spread.minX * space.scale,
          y: space.origin.y + spread.minY * space.scale,
          width: spread.width * space.scale, height: spread.height * space.scale)
      }
      func anchored(_ space: CanvasSpace) -> Bool {
        let result = projection()
        return hypot(result.origin.x - space.origin.x, result.origin.y - space.origin.y) < 1e-6
          && abs(result.scale - space.scale) < 1e-6
      }
      let frame = Placement(
        key: "photo", box: spread, zoom: 1.255, focus: CGPoint(x: 0.6, y: 0.515))
      s.book.sheets[1].frames = [frame]
      let unchanged = s.book
      s.resizeViewport(a)
      let fit = rect(projection())
      try check(
        a.opening.insetBy(dx: 18.99, dy: 18.99).contains(fit),
        "fit keeps all bleed handles inside the clear opening")
      let point = CGPoint(x: 623, y: 396)
      let before = projection().page(point)
      s.zoomViewport(by: 3.43, at: point)
      let after = projection().page(point)
      try check(
        hypot(before.x - after.x, before.y - after.y) < 1e-6,
        "zoom stays under cursor with asymmetric palettes")
      let detail = projection()
      try check(
        rect(detail).contains(CGRect(origin: .zero, size: size)),
        "343 percent covers the entire drawing surface including all tool margins")
      try check(
        spread.contains(detail.page(CGPoint(x: 289, y: 819)))
          && spread.contains(detail.page(CGPoint(x: 704, y: 60))),
        "exposed gaps map to the same photograph")
      s.resizeViewport(b)
      try check(
        anchored(detail) && s.scale == 3.43,
        "closing the page strip leaves the zoomed image stationary")
      s.resizeViewport(c)
      try check(anchored(detail), "focus leaves the zoomed image stationary")
      s.togglePreview()
      s.togglePreview()
      try check(anchored(detail), "reading round-trip retains the pre-fold fit reference")
      s.resizeViewport(a)
      s.moveViewport(10000, -10000, size: size)
      let panned = projection()
      let edge = rect(panned)
      try check(
        abs(edge.minX - a.opening.minX - 19) < 1e-6 && abs(edge.maxY - a.opening.maxY + 19) < 1e-6,
        "pan can reveal bleed edges outside the tool footprints")
      s.resizeViewport(c)
      try check(anchored(panned), "hiding tools at the pan limit causes no jump")
      s.moveViewport(-4, 0, size: size)
      try check(
        abs(projection().origin.x - panned.origin.x + 4) < 1e-6
          && abs(projection().origin.y - panned.origin.y) < 1e-6,
        "first pan after fold moves only the requested distance")
      s.resetView()
      try check(
        s.zoomBasis == nil && rect(projection()).width > fit.width,
        "reset uses the newly available fit area")
      let normal = projection()
      let fingers = CGPoint(x: 610, y: 395)
      let target = CGPoint(x: 650, y: 407)
      let sample = normal.page(fingers)
      s.scale = 2
      s.pan = c.anchoredPan(from: fingers, to: target, offset: .zero, ratio: 2)
      let matched = projection().page(target)
      try check(
        hypot(sample.x - matched.x, sample.y - matched.y) < 1e-6,
        "two-finger zoom follows the translated pinch center")
      let thumb = CanvasSpace(CGSize(width: 148, height: 105), s, true, 1)
      try check(
        thumb.origin == .zero && thumb.scale == 0.5,
        "thumbnails ignore floating tool offsets and zoom")
      let portrait = CanvasViewport(
        size: CGSize(width: 834, height: 1150),
        opening: CGRect(x: 12, y: 118, width: 810, height: 593))
      s.resizeViewport(portrait)
      s.resetView()
      try check(
        portrait.opening.contains(rect(projection())) && s.book == unchanged && s.undo.isEmpty,
        "rotation and view changes leave artwork and history intact")
    }
    static func cropRatios(_ temp: URL) throws {
      func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.000001 }
      func same(_ a: CGRect, _ b: CGRect) -> Bool {
        close(a.minX, b.minX) && close(a.minY, b.minY) && close(a.width, b.width)
          && close(a.height, b.height)
      }
      let raw = temp.appendingPathComponent("裁切测图")
      try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
      let file = raw.appendingPathComponent("portrait.png")
      try makeImage(file, width: 300, height: 400)
      let s = Studio()
      s.testing = true
      s.transient = true
      s.book.original = raw.path
      s.reconcile(Listing.scan(s.book))
      let ratio: CGFloat = 0.75
      let f = Placement(key: "portrait", box: CGRect(x: 10, y: 10, width: 90, height: 120))
      let side = Placement(key: "portrait", box: CGRect(x: 184, y: 48, width: 60, height: 80))
      s.book.sheets[1].frames = [f, side]
      s.selected = [f.id]
      s.showInspector = false
      let original = s.book
      let old = f.rendered(ratio)
      let board = PaperView(s, nil)
      board.frame = CGRect(x: 0, y: 0, width: 960, height: 672)
      s.resizeViewport(.init(size: board.frame.size))
      s.startCrop()
      try check(
        s.cropAspect == .free && s.crop == f && f.ratioLocked && !s.showInspector,
        "crop starts free without touching layout lock or opening inspector")
      try check(
        Grip.cropHit(CGPoint(x: f.box.midX, y: f.box.midY), box: f.box, scale: 2, tablet: true)
          == nil && Grip.cropHit(CGPoint(x: 11, y: 39), box: f.box, scale: 2, tablet: true) == 7,
        "touch keeps center draggable and accepts off-center edges")
      for i in Grip.axes.indices {
        let (x, y) = Grip.axes[i]
        let start = Grip.points(f.box)[i]
        let accepted = board.beginCropDrag(at: start)
        board.updateDrag(CGPoint(x: start.x - 12 * x, y: start.y - 7 * y), bypass: true)
        board.commitCropHandle()
        let next = s.selectedFrame!
        let anchor = Grip.points(next.box)[[2, 3, 0, 1, 6, 7, 4, 5][i]]
        try check(
          accepted && close(next.box.width, 90 - abs(x) * 12)
            && close(next.box.height, 120 - abs(y) * 7) && close(anchor.x, f.box.midX - x * 45)
            && close(anchor.y, f.box.midY - y * 60) && same(next.rendered(ratio), old)
            && next.stretch == nil && next.ratioLocked,
          "free crop handle \(i) moves only the mask and holds the opposite anchor")
        s.resetCrop()
        board.originals = [:]
        board.drag = nil
      }
      try check(
        s.setCropAspect(.custom(4, 5))
          && s.selectedFrame!.box == CGRect(x: 10, y: 13.75, width: 90, height: 112.5),
        "4:5 is centered and inscribed in a 3:4 photo")
      let fixed = s.selectedFrame!
      for i in Grip.axes.indices {
        let (x, y) = Grip.axes[i]
        let p = Grip.points(fixed.box)[i]
        _ = board.beginCropDrag(at: p)
        board.updateDrag(CGPoint(x: p.x - x * 22, y: p.y - y * 8), bypass: true)
        let next = s.selectedFrame!
        try check(
          close(next.box.width / next.box.height, 0.8) && same(next.rendered(ratio), old),
          "constrained handle \(i) maintains crop ratio and photo position")
        s.mutateFrame(f.id) { $0 = fixed }
        board.originals = [:]
        board.drag = nil
      }
      s.swapCropAspect()
      try check(
        s.cropAspect == .custom(5, 4)
          && close(s.selectedFrame!.box.width / s.selectedFrame!.box.height, 1.25),
        "swap changes only crop orientation")
      s.swapCropAspect()
      try check(
        same(s.selectedFrame!.box, fixed.box) && same(s.selectedFrame!.rendered(ratio), old),
        "swap is reversible without shrinking")
      for choice in CropAspect.presets + [.page, .spread, .original] {
        let success = s.setCropAspect(choice)
        let wanted = choice.ratio(for: f, paper: s.paper, source: ratio)!
        let next = s.selectedFrame!
        try check(
          success && close(next.box.width / next.box.height, wanted)
            && (close(next.box.width, 90) || close(next.box.height, 120))
            && same(next.rendered(ratio), old),
          "preset \(choice.name) uses stable bounds without distortion")
      }
      try check(
        same(s.selectedFrame!.box, f.box), "source ratio round-trip recovers uncropped rectangle")
      try check(
        CropAspect.parse(" 8,5 ", "11") == .custom(8.5, 11) && CropAspect.parse("0", "2") == nil
          && CropAspect.parse("NaN", "1") == nil && CropAspect.parse("3", "inf") == nil
          && CropAspect.parse("4", "-7") == nil,
        "validate custom width and height, including decimals")
      try check(
        !s.setCropAspect(.custom(1, 1e6)) && !s.setCropAspect(.custom(2, 0)),
        "extreme ratios cannot create a zero-sized frame")
      _ = s.setCropAspect(.custom(8.5, 11))
      let previous = s.selectedFrame!
      _ = s.setCropAspect(.free)
      try check(s.selectedFrame == previous, "unlocking does not reset composition")
      s.zoomCrop(1.5)
      s.nudge(2, 3)
      s.finishCrop(false)
      try check(
        s.book == original && s.undo.isEmpty && s.crop == nil && s.cropAspect == .free,
        "cancel restores framing, size and undo stack")
      let expanded = f.cropped(
        handle: 5, delta: CGPoint(x: 80, y: 0), source: ratio, constrained: false
      ).frame
      try check(
        expanded.rendered(ratio).insetBy(dx: -0.0001, dy: -0.0001).contains(expanded.box)
          && close(expanded.rendered(ratio).width / expanded.rendered(ratio).height, ratio)
          && expanded.stretch == nil, "outward drag fills without letterboxing or distortion")
      let stretched = Placement(
        key: "portrait", box: f.box, fit: true, zoom: 1.6, focus: CGPoint(x: 0.45, y: 0.55),
        keepRatio: false, stretch: 1.2)
      let inside = stretched.cropped(to: f.box.insetBy(dx: 10, dy: 15), source: ratio)
      try check(
        inside.stretch == stretched.stretch && !inside.ratioLocked
          && same(inside.rendered(ratio), stretched.rendered(ratio)),
        "existing free-scale edit is preserved on a crop")
      s.startCrop()
      s.setCropAspect(.custom(1, 1))
      s.zoomCrop(1.8)
      s.nudge(5, -3)
      let pending = temp.appendingPathComponent("草稿.photobook")
      s.transient = false
      let flushed = s.flush(pending)
      s.transient = true
      let onDisk = try Book.load(pending)
      try check(flushed && onDisk == original, "autosave cannot publish a half-finished ratio edit")
      s.finishCrop(true)
      let changed = s.book
      let result = s.selectedFrame!
      try check(
        s.undo.count == 1 && result.box.width == result.box.height && s.sheet.frames[1] == side
          && s.paper == original.paper, "done commits one undo step on a single frame")
      s.history(false)
      try check(s.sheet.frames == original.sheets[1].frames, "undo restores the original frame")
      s.history(true)
      try check(s.book == changed, "redo restores the crop and framing together")
      let saved = temp.appendingPathComponent("比例.photobook")
      try s.book.save(saved)
      let restored = try Book.load(saved)
      try check(restored == changed, "aspect and focus survive a project round-trip")
      let proof = temp.appendingPathComponent("裁切样书.pdf")
      try Drawing.pdf(restored, to: proof)
      try check(
        CGPDFDocument(proof as CFURL)?.numberOfPages == 3,
        "cropped layout exports to a three-view PDF")
    }
    static func gridPresets(_ temp: URL) throws {
      let s = Studio()
      s.testing = true
      s.transient = true
      let file = temp.appendingPathComponent("网格.photobook")
      let frame = Placement(key: "grid", box: CGRect(x: 12, y: 15, width: 100, height: 150))
      s.book.sheets[s.i].frames = [frame]
      s.selected = [frame.id]
      s.book.paper.guides = false
      s.book.paper.snap = false
      s.book.paper.cols = 5
      s.book.paper.rows = 3
      try s.book.save(file)
      let legacy = try Book.load(file)
      try check(
        legacy.paper.gridPreset == nil && legacy.paper.compositionGrid == .nine,
        "custom grid and default thirds survive opening a book without a crop guide setting")
      s.setPageGrid(.four)
      let cells = s.paper.gridRects(false)
      try check(
        s.paper.gridPreset == .four && s.paper.showsGrid && s.paper.gridRects(true).count == 4
          && cells.count == 8 && s.book.sheets == legacy.sheets && !s.paper.snap,
        "four-cell preset shows two rows by two columns on each page without moving photos")
      let safe = s.paper.safeRects(false)
      let (x, y) = s.paper.anchors(false, others: [])
      try check(
        cells[0].union(cells[3]) == safe[0] && cells[4].union(cells[7]) == safe[1]
          && cells[1].minX - cells[0].maxX == s.paper.gap
          && cells[2].minY - cells[0].maxY == s.paper.gap
          && x.contains(cells[0].maxX) && y.contains(cells[2].minY),
        "four-cell grid honors gutter, safe edges, spacing and snapping targets")
      s.history(false)
      try check(s.paper == legacy.paper, "one undo restores custom rows and columns")
      s.setPageGrid(.nine)
      try check(
        s.paper.gridPreset == .nine && s.paper.gridRects(false).count == 18,
        "nine-cell preset restores three rows and three columns on both pages")
      s.startCrop()
      let undoCount = s.undo.count
      s.setCropAspect(.custom(4, 5))
      let draft = s.selectedFrame
      s.setPageGrid(.four)
      s.setCompositionGrid(.four)
      try check(
        s.crop == frame && s.selectedFrame == draft && s.cropAspect == .custom(4, 5)
          && s.undo.count == undoCount && s.paper.compositionGrid.divisions == [0.5]
          && s.paper.gridPreset == .four && !s.paper.snap,
        "changing either grid preserves the live crop, aspect lock and snap switch")
      s.setPageGrid(.nine)
      s.finishCrop(false)
      try s.book.save(file)
      let restored = try Book.load(file)
      try check(
        restored.paper.gridPreset == .nine && restored.paper.compositionGrid == .four
          && restored.sheets == legacy.sheets,
        "page and crop grids save independently after cancelling a crop")
    }
    static func cropGuides() throws {
      let s = Studio()
      s.testing = true
      s.transient = true
      s.book.paper.grid = true
      s.book.paper.cols = 4
      s.book.paper.rows = 5
      s.book.paper.gap = 4
      let frame = Placement(key: "mask", box: CGRect(x: 10, y: 20, width: 90, height: 120))
      s.book.sheets[s.i].frames = [frame]
      s.selected = [frame.id]
      let board = PaperView(s, nil)
      board.frame = CGRect(x: 0, y: 0, width: 960, height: 720)
      s.resizeViewport(.init(size: board.frame.size))
      let cells = s.paper.gridRects(false)
      let grid = s.guideSwitch(\.grid)
      let snap = s.guideSwitch(\.snap)
      s.startCrop()
      try check(
        grid.wrappedValue && snap.wrappedValue && cells.count == 40,
        "crop inherits custom page grid and snap state")
      // Sample the actual drawing inside the frame and on the masked facing page.
      func guideSamples(_ view: PaperView, points: [CGPoint]? = nil) -> [Data] {
        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)
        let context = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        view.draw(view.bounds)
        let map = view.space
        let gridEdges = [cells[0], cells[20]].map { CGPoint(x: $0.maxX, y: 32) }
        return (points ?? gridEdges).map { point in
          let x = Int(map.origin.x + point.x * map.scale)
          // The offscreen bitmap stores scanlines from the opposite edge.
          let y = height - 1 - Int(map.origin.y + point.y * map.scale)
          var sample = Data()
          for row in (y - 2)...(y + 2) {
            sample.append(
              Data(bytes: context.data!.advanced(by: (width * row + x - 2) * 4), count: 20))
          }
          return sample
        }
      }
      let enabled = guideSamples(board)
      grid.wrappedValue = false
      let disabled = guideSamples(board)
      let guides =
        [40, 55, 70].map { CGPoint(x: $0, y: 32) }
        + [60, 80, 100].map { CGPoint(x: 22, y: $0) }
      let thirds = guideSamples(board, points: guides)
      s.setCompositionGrid(.four)
      let halves = guideSamples(board, points: guides)
      let allChanged = thirds.indices.allSatisfy { thirds[$0] != halves[$0] }
      let vertical = halves[0] == thirds[1] && halves[2] == thirds[1]
      let horizontal = halves[3] == thirds[4] && halves[5] == thirds[4]
      try check(
        allChanged && vertical && horizontal && s.paper.gridRects(false) == cells,
        "rendered four-cell composition guide replaces thirds with a center cross")
      s.setCompositionGrid(.nine)
      try check(
        guideSamples(board, points: guides) == thirds,
        "switching to nine cells restores the original crop drawing")
      try check(
        zip(enabled, disabled).allSatisfy { $0 != $1 },
        "page grid visible inside crop and above dimmed neighboring page")
      try check(
        !s.paper.showsGrid && s.paper.snap && s.crop == frame && s.selectedFrame == frame,
        "hiding grid leaves snapping and crop intact")
      grid.wrappedValue = true
      s.toggle(\.guides)
      try check(
        !grid.wrappedValue && s.paper.grid && s.paper.snap,
        "master guides hide grid without changing its saved setting")
      grid.wrappedValue = true
      try check(
        s.paper.guides && s.paper.showsGrid && cells == s.paper.gridRects(false),
        "one tap restores the configured grid from hidden guides")
      let edge = cells[0].maxX
      let delta = 2 / board.space.scale
      func drag(_ bypass: Bool = false) -> Placement {
        let f = s.selectedFrame!
        let start = Grip.points(f.box)[5]
        _ = board.beginCropDrag(at: start)
        board.updateDrag(CGPoint(x: edge + delta, y: start.y), bypass: bypass)
        return s.selectedFrame!
      }
      func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.000001 }
      let free = drag()
      try check(
        close(free.box.maxX, edge) && board.snapX == edge && free.box.height == frame.box.height,
        "free crop snaps the moved edge to the layout grid")
      s.resetCrop()
      snap.wrappedValue = false
      let noSnap = drag()
      try check(
        close(noSnap.box.maxX, edge + delta) && board.snapX == nil && grid.wrappedValue,
        "snap off keeps exact pointer position without hiding grid")
      s.resetCrop()
      snap.wrappedValue = true
      try check(
        close(drag(true).box.maxX, edge + delta) && board.snapX == nil,
        "Option bypasses snapping for one crop drag")
      s.resetCrop()
      s.setCropAspect(.custom(4, 5))
      let fixed = drag()
      try check(
        close(fixed.box.maxX, edge) && close(fixed.box.width / fixed.box.height, 0.8)
          && board.snapX == edge, "4:5 crop snaps without changing its locked aspect")
      snap.wrappedValue = false
      try check(
        s.selectedFrame == fixed && s.cropAspect == .custom(4, 5) && s.crop == frame
          && s.undo.isEmpty, "changing snap does not commit or reset the crop")
      s.finishCrop(false)
      try check(
        s.selectedFrame == frame && grid.wrappedValue && !snap.wrappedValue,
        "cancel restores photo while keeping chosen layout switches")
      s.startCrop()
      s.setCropAspect(.custom(1, 1))
      snap.wrappedValue = true
      s.finishCrop(true)
      try check(
        s.paper.showsGrid && s.paper.snap && s.undo.count == 1
          && s.selectedFrame?.box.width == s.selectedFrame?.box.height,
        "done keeps layout switches and a single crop undo step")
    }
    @MainActor
    static func thumbnailStability(_ temp: URL) throws {
      let dir = temp.appendingPathComponent("缩略图")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      for i in 0..<12 {
        try makeImage(
          dir.appendingPathComponent("frame_\(i).jpg"),
          width: i.isMultiple(of: 2) ? 550 : 320, height: 470)
      }
      let s = Studio()
      s.testing = true
      s.transient = true
      s.book.original = dir.path
      s.reconcile(Listing.scan(s.book))
      let sources = s.keys.compactMap { s.source($0) }
      let pool = s.pool
      var updates = 0
      let observation = s.objectWillChange.sink { updates += 1 }
      defer { observation.cancel() }
      func waitFor(_ slots: [PreviewBitmap]) -> Bool {
        let deadline = Date().addingTimeInterval(6)
        while slots.contains(where: { $0.image == nil }), Date() < deadline {
          RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return slots.allSatisfy { $0.image != nil }
      }
      let visible = sources.map { pool.bitmap($0, book: s.book, large: false) }
      let repeatRequest = pool.bitmap(sources[0], book: s.book, large: false)
      try check(
        repeatRequest === visible[0] && pool.decodeCount == 12,
        "visible clients share a single in-flight decode per source")
      try check(
        waitFor(visible) && updates == 0, "thumbnail arrival never invalidates the whole editor")
      let large = pool.bitmap(sources[0], book: s.book, large: true)
      try check(
        waitFor([large]) && large !== visible[0] && large.image!.width > visible[0].image!.width,
        "canvas bitmap is distinct from its thumbnail")
      let count = pool.decodeCount
      var misses = 0
      for _ in 0..<60 {
        pool.evictCachedImages()
        for (index, src) in sources.enumerated() {
          let current = pool.bitmap(src, book: s.book, large: false)
          if current !== visible[index] || current.image == nil { misses += 1 }
        }
      }
      try check(
        misses == 0 && pool.bitmap(sources[0], book: s.book, large: true) === large
          && pool.decodeCount == count && updates == 0,
        "60 cache purges leave all 12 visible thumbnails and the canvas intact without redecoding")
      let url = sources[0].stamp.url(s.book)
      try makeImage(url, width: 650, height: 470, red: 0.1)
      let refreshed = Listing.scan(s.book)
      guard
        let src = refreshed.decoded.values.first(where: { $0.stamp.key == sources[0].stamp.key })
      else { throw Problem("刷新缩略图失败") }
      let replacement = pool.bitmap(src, book: s.book, large: false)
      try check(
        replacement !== visible[0] && waitFor([replacement]) && pool.decodeCount == count + 1,
        "same-name image replacement loads one fresh thumbnail")
    }

    @MainActor
    static func macPhotoPress(_ s: Studio) throws {
      let saved = s.book
      let frame = CGRect(x: 0, y: 0, width: 130, height: 150)
      let window = NSWindow(
        contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      let surface = PhotoPressSurface.Surface(studio: s, key: "c_2")
      window.contentView = surface
      defer { window.close() }
      func mouse(_ type: NSEvent.EventType, count: Int = 1, x: CGFloat = 50) throws {
        guard
          let event = NSEvent.mouseEvent(
            with: type, location: CGPoint(x: x, y: 70), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: count, pressure: 1)
        else { throw Problem("mouse event") }
        switch type {
        case .leftMouseDown: surface.mouseDown(with: event)
        case .leftMouseUp: surface.mouseUp(with: event)
        case .leftMouseDragged: surface.mouseDragged(with: event)
        default: throw Problem("unexpected event")
        }
      }
      func pause() { RunLoop.main.run(until: Date().addingTimeInterval(PhotoHold.delay + 0.08)) }
      try mouse(.leftMouseDown)
      try mouse(.leftMouseUp)
      pause()
      try check(
        s.photoLook == nil && s.book == saved, "Mac quick click cancels the pending preview")
      try mouse(.leftMouseDown)
      try mouse(.leftMouseDragged, x: 52)
      pause()
      try check(
        s.photoLook?.hold != nil && s.photoLook?.key == "c_2",
        "Mac held mouse opens preview despite small movements")
      try mouse(.leftMouseUp)
      try check(
        s.photoLook == nil && s.book == saved && s.undo.isEmpty && s.hoveredPhoto == "c_2",
        "Mac mouse up closes preview and retains the space bar target")
      try mouse(.leftMouseDown, count: 2)
      try mouse(.leftMouseUp, count: 2)
      try check(s.book == saved, "a click after holding does not place a photo")
      try mouse(.leftMouseDown)
      pause()
      NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
      try check(s.photoLook == nil && s.book == saved, "Mac window deactivation cancels a hold")
      try mouse(.leftMouseDown)
      try mouse(.leftMouseUp)
      try mouse(.leftMouseDown, count: 2)
      try mouse(.leftMouseUp, count: 2)
      pause()
      try check(
        s.photoLook == nil && s.selectedFrame?.key == "c_2" && s.sheet.frames.count == 2
          && s.undo.count == 1, "Mac double click places exactly once without preview")
      s.history(false)
      try check(s.book.sheets == saved.sheets, "single undo restores layout after double click")
    }

    static func previewPhotos(_ temp: URL) throws {
      let folder = temp.appendingPathComponent("预览图")
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      for name in ["c_1", "c_2", "c_10", "other"] {
        try makeImage(folder.appendingPathComponent(name + ".jpg"), width: 180, height: 240)
      }
      let s = Studio()
      s.testing = true
      s.transient = true
      s.book.original = folder.path
      s.reconcile(Listing.scan(s.book))
      let frame = Placement(key: "c_1", box: CGRect(x: 16, y: 28, width: 51, height: 68))
      s.book.sheets[1].frames = [frame]
      s.selected = [frame.id]
      s.resizeViewport(CanvasViewport(size: CGSize(width: 700, height: 505)))
      s.zoomViewport(by: 2.2, at: CGPoint(x: 420, y: 202))
      let saved = s.book
      let oldPan = s.pan
      let oldZoom = s.scale
      s.search = "c_"
      s.filter = .unused
      let finger = CGPoint(x: 48, y: 129)
      let pagePoint = CGPoint(x: 61, y: 99)
      let moved = CGPoint(x: 295, y: 216)
      func beginHold() throws -> PhotoHold {
        guard let hold = s.beginPhotoHold("c_2", at: finger) else { throw Problem("hold") }
        return hold
      }
      let held = try beginHold()
      try check(
        s.photoLook?.key == "c_2" && s.photoLook?.keys.count == 1 && !s.canPlacePreview,
        "hold shows only the pressed photograph without add controls")
      held.move(to: CGPoint(x: 53, y: 126))
      try check(held.dragPoint == nil, "a small finger movement keeps the full preview")
      s.placePreview()
      s.endPhotoHold(held, dropAt: pagePoint)
      try check(
        s.photoLook == nil && s.book == saved && s.undo.isEmpty && s.selected == [frame.id]
          && s.pan == oldPan && s.scale == oldZoom && s.search == "c_" && s.filter == .unused,
        "lift without dragging dismisses preview and preserves the editing session")
      let cancelled = try beginHold()
      s.endPhotoHold(held)
      try check(s.photoLook?.hold === cancelled, "a stale release cannot dismiss a new press")
      cancelled.move(to: moved)
      try check(cancelled.dragPoint == moved, "intentional movement changes preview to a drag")
      s.endPhotoHold(cancelled)
      let outside = try beginHold()
      outside.move(to: moved)
      s.endPhotoHold(outside, dropAt: CGPoint(x: -60, y: -100))
      try check(
        s.photoLook == nil && s.book == saved && s.undo.isEmpty,
        "interruption and release outside the page cancel without adding a frame")
      let dragged = try beginHold()
      dragged.move(to: moved)
      s.endPhotoHold(dragged, dropAt: pagePoint)
      s.endPhotoHold(dragged, dropAt: pagePoint)
      try check(
        s.photoLook == nil && s.selectedFrame?.key == "c_2"
          && s.selectedFrame?.box.midX == pagePoint.x && s.selectedFrame?.box.midY == pagePoint.y
          && s.undo.count == 1 && s.sheet.frames.count == 2,
        "drag after hold places once at the paper coordinate")
      s.history(false)
      s.selected = [frame.id]
      try check(s.book == saved, "one undo removes a photo placed from a hold")
      let waiting = Studio()
      waiting.testing = true
      waiting.transient = true
      waiting.book = s.book
      waiting.scanning = true
      waiting.openPhotoLook("c_1")
      try check(
        waiting.photoLook?.awaitingCatalog == true && waiting.photoLook?.keys.count == 1,
        "open a placed photo while the library is loading")
      waiting.scanning = false
      waiting.reconcile(s.listing)
      try check(
        waiting.photoLook?.key == "c_1" && waiting.photoLook?.awaitingCatalog == false
          && waiting.photoLook?.keys.count == 4,
        "finish loading library without losing previewed asset")
      s.openPhotoLook("missing")
      try check(s.photoLook == nil, "unavailable asset cannot start a blank viewer")
      s.openPhotoLook("c_2")
      try check(
        s.photoLook?.key == "c_2" && s.book == saved && s.undo.isEmpty && s.selected == [frame.id],
        "full preview opens without placing or changing selection")
      try check(
        s.photoLook?.keys == ["c_2", "c_10"] && s.photoLook?.index == 0,
        "photo viewer follows filename search, usage filter and natural order")
      s.stepPhoto(-1)
      try check(s.photoLook?.key == "c_2", "previous photo stops at first item")
      s.stepPhoto(1)
      s.stepPhoto(1)
      try check(s.photoLook?.key == "c_10", "next photo stops at last result")
      s.go(0)
      s.newSpread()
      s.removeSelected()
      s.togglePreview()
      s.add("other")
      try check(
        s.book == saved && !s.preview && s.selected == [frame.id] && s.undo.isEmpty,
        "preview shields the current layout from editing and paging")
      s.pickPhoto(0)
      s.closePhotoLook()
      try check(
        s.pan == oldPan && s.scale == oldZoom && s.search == "c_" && s.filter == .unused
          && s.book == saved, "closing photo preview preserves zoom, pan, filter and book")
      s.openPhotoLook(frame.key)
      try check(
        s.photoLook?.keys == [frame.key], "an inspector photo outside the filter opens by itself")
      s.closePhotoLook()
      s.startCrop()
      s.setCropAspect(.custom(1, 1))
      let cropping = s.selectedFrame
      let inCrop = try beginHold()
      inCrop.move(to: moved)
      s.endPhotoHold(inCrop, dropAt: pagePoint)
      try check(
        s.photoLook == nil && s.selectedFrame == cropping && s.crop == frame && s.undo.isEmpty,
        "a hold and release never finish or replace an in-progress crop")
      s.openPhotoLook("c_2")
      s.placePreview()
      try check(
        !s.canPlacePreview && s.photoLook != nil && s.crop == frame && s.selectedFrame == cropping,
        "previewing another image neither commits nor overwrites an active crop")
      s.closePhotoLook()
      s.finishCrop(false)
      s.openPhotoLook("c_2")
      s.stepPhoto(1)
      s.placePreview()
      try check(
        s.photoLook == nil && s.selectedFrame?.key == "c_10" && s.sheet.frames.count == 2
          && s.undo.count == 1, "explicit add uses the currently previewed item exactly once")
      s.history(false)
      try check(s.book.sheets == saved.sheets, "single undo removes the newly placed photo")
      try macPhotoPress(s)
      s.openPhotoLook("c_2")
      s.endPhotoHold(dragged)
      try check(
        s.photoLook?.key == "c_2" && s.photoLook?.hold == nil
          && s.beginPhotoHold("other", at: finger) == nil,
        "a regular preview remains independent of press and cancellation events")
      s.replaceBook(Book(), nil)
      try check(
        s.photoLook == nil && s.hoveredPhoto == nil,
        "switching projects discards the old preview session")
      let size = CGSize(width: 900, height: 600)
      let focus = CGPoint(x: 485, y: 285)
      let enlarged = LookTransform().zoomed(2.5, about: focus, in: size, ratio: 0.75)
      try check(
        enlarged.scale == 2.5 && enlarged.offset == CGSize(width: -52.5, height: 22.5),
        "detail zoom anchors on the chosen image point")
      let far = enlarged.moved(CGSize(width: -9000, height: 9000), in: size, ratio: 0.75)
      try check(far.offset == CGSize(width: -112.5, height: 450), "viewer pan stops at image edges")
      try check(
        far.zoomed(0.1, about: focus, in: size, ratio: 0.75) == LookTransform(),
        "zoom out returns to a centered photo")
    }
    static func run() throws {
      let args = CommandLine.arguments
      guard args.count == 3, args[1] == "--verify" else {
        throw Problem("请使用 ./verify.sh 运行验证。")
      }
      let work = URL(fileURLWithPath: args[2], isDirectory: true)
      guard try FileManager.default.contentsOfDirectory(atPath: work.path).isEmpty else {
        throw Problem("测试输出需要空目录。")
      }
      let temp = work.appendingPathComponent(UUID().uuidString)
      let a = temp.appendingPathComponent("原片")
      let b = temp.appendingPathComponent("精修")
      for url in [a, b] {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      }
      defer { try? FileManager.default.removeItem(at: temp) }
      try verifyInk()
      try verifyWorkspace()
      try floatingCanvas()
      try cropRatios(temp)
      try gridPresets(temp)
      try cropGuides()
      try thumbnailStability(temp)
      try previewPhotos(temp)
      try grips(temp)
      let raw = a.appendingPathComponent("Portrait.JPG")
      let jpg = b.appendingPathComponent("portrait.jpg")
      let tiff = b.appendingPathComponent("Portrait.tif")
      let key = "portrait"
      try makeImage(raw, width: 300, height: 400)
      try makeImage(b.appendingPathComponent("Portrait_edit.png"), width: 300, height: 400)
      try Data().write(to: a.appendingPathComponent("Portrait.MOV"))
      let s = Studio()
      s.transient = true
      s.book.original = a.path
      s.book.edited = b.path
      func scan() { s.reconcile(Listing.scan(s.book, last: s.listing)) }
      func status() -> Health? { s.choices[key]?.health }
      scan()
      scan()
      try check(s.keys == [key] && status() == .normal, "ignore companion MOV and suffixed edit")
      let provider = PhotoDrop.provider(key)
      try check(
        provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
        "drag provider offers plain text")
      try check(
        PhotoDrop.accept(provider, at: CGPoint(x: 74, y: 105), in: s), "accept drop on canvas")
      let start = Date()
      while s.selectedFrame == nil && Date().timeIntervalSince(start) < 2 {
        RunLoop.current.run(until: Date().addingTimeInterval(0.025))
      }
      try check(
        s.selectedFrame?.box.midX == 74 && s.selectedFrame?.key == key, "drop adds frame at cursor")
      s.fillPage(nil)
      try check(
        s.selectedFrame?.box == CGRect(x: -3, y: -3, width: 302, height: 216), "outer bleed only")
      s.add(key)
      s.startCrop()
      s.zoomCrop(2.2)
      s.finishCrop(true)
      s.alignTarget = .right
      s.align(.cx)
      try check(s.selectedFrame?.box.midX == 222, "right-page center")
      s.alignTarget = .spread
      s.align(.cx)
      try check(s.selectedFrame?.box.midX == 148, "spread center")
      var p = s.paper
      p.grid = true
      p.snap = false
      p.cols = 4
      s.commit { $0.changePaper(p) }
      try check(s.paper.gridRects(false).count == 24 && !s.paper.snap, "grid and snap independent")
      let frames = s.sheet.frames
      try makeImage(jpg, width: 600, height: 800)
      scan()
      try check(
        status() == .pending && s.source(key)?.stamp.edit == false, "wait until write settles")
      scan()
      try check(
        status() == .edit && s.sheet.frames == frames && s.source(key)?.width == 600,
        "switch all uses preserving crops")
      let stamp = s.source(key)?.stamp
      try makeImage(jpg, width: 600, height: 800, red: 0.1)
      scan()
      scan()
      try check(status() == .edit && stamp != s.source(key)?.stamp, "overwrite same file")
      try makeImage(tiff, width: 600, height: 800)
      scan()
      scan()
      try check(
        status() == .conflict
          && ProofPlan(s.book, catalog: s.listing, name: s.name).warnings.count == 1,
        "duplicate stem requires explicit choice")
      s.pin(
        key, original: false,
        choice: s.listing.files[key]!.first { $0.file == tiff.lastPathComponent })
      try check(
        status() == .edit && s.source(key)?.stamp.file == tiff.lastPathComponent, "manual choice")
      try FileManager.default.removeItem(at: tiff)
      s.pin(key, original: true)
      scan()
      try check(status() == .fixed, "fixed original")
      try makeImage(jpg, width: 320, height: 320)
      scan()
      scan()
      s.pin(key, original: false)
      try check(status() == .review && s.source(key)?.stamp.edit == false, "hold changed aspect")
      s.beginReview(key)
      s.reviewAt(1)
      s.zoomCrop(1.2)
      s.endReview(false)
      try check(s.book.sheets[1].frames == frames, "cancel staged review")
      s.beginReview(key)
      s.reviewAt(1)
      s.zoomCrop(1.2)
      s.endReview(true)
      try check(
        s.source(key)?.ratio == 1 && s.sheet.frames[1].zoom > 2.2,
        "accept individually reframed edit")
      try FileManager.default.removeItem(at: jpg)
      scan()
      try check(
        status() == .missing
          && ProofPlan(s.book, catalog: s.listing, name: s.name).missing.count == 1
          && s.sheet.frames.count == 2,
        "offline links block export without losing layout")
      let offline = ProofPlan(s.book, catalog: s.listing, name: s.name)
      try check(
        s.dpiReport.minimum == nil && offline.resolution.unchecked.count == 2
          && offline.resolution.minimum == nil && offline.resolution.low.isEmpty,
        "offline photos cannot pass a DPI check using saved dimensions")
      try makeImage(jpg, width: 900, height: 900)
      scan()
      scan()
      try check(
        status() == .edit && ProofPlan(s.book, catalog: s.listing, name: s.name).missing.isEmpty,
        "relink on return")
      try check(
        s.dpiReport.unchecked.isEmpty && s.dpiReport.entries.allSatisfy { $0.source?.width == 900 },
        "returning files replace all unknown DPI readings")
      s.newSpread(copy: true)
      let id = s.sheet.id
      s.reorder(id, to: 1)
      try check(s.book.sheets[1].id == id && s.book.sheets.count == 4, "duplicate and reorder")
      s.deleteSpread()
      s.history(false)
      try check(s.book.sheets.count == 4, "undo spread deletion")
      let u = temp.appendingPathComponent("测试.photobook")
      try s.book.save(u)
      let saved = try Book.load(u)
      try check(saved == s.book, "save and reopen")
      let autosave = Studio()
      autosave.testing = true
      autosave.path = u
      autosave.book = saved
      autosave.onDisk = try Data(contentsOf: u)
      for n in 0..<12 {
        autosave.book.cursor = n % 4
        autosave.saving = true
        try check(
          autosave.flush() && autosave.path == u, "consecutive autosave \(n+1) stays in one file")
      }
      let final = try Book.load(u)
      try check(final == autosave.book, "serialized changes survive reopening")
      try regressions(temp)
      try demo(work)
    }
  }
#endif
