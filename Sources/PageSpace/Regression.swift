#if DEBUG
  import AppKit
  import Foundation
  import ImageIO
  import SwiftUI

  extension Verification {
    static func regressions(_ root: URL) throws {
      let fm = FileManager.default
      let scratch = root.appendingPathComponent("Regression", isDirectory: true)
      try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
      let book = try SampleBook.make(in: scratch)
      let catalog = Listing.scan(book)
      let s = Studio()
      s.testing = true
      s.transient = true
      s.book = book
      s.reconcile(catalog)
      let key = "portrait"
      let original = s.source(key)
      let square = URL(fileURLWithPath: book.edited).appendingPathComponent("portrait.jpg")
      try makeImage(square, width: 128, height: 128)
      s.reconcile(Listing.scan(s.book, stable: true))
      try check(s.choices[key]?.health == .review, "incompatible edit starts in review")
      let before = s.book
      s.beginReview(key)
      s.zoomCrop(2)
      s.endReview(true)
      let accepted = s.book
      try check(
        s.source(key)?.ratio == 1 && before.sheets != accepted.sheets,
        "review changes the source and the crop")
      s.history(false)
      try check(
        s.source(key) == original && s.book.sheets == before.sheets
          && s.choices[key]?.health == .review, "undo review restores both source and crop")
      s.history(true)
      try check(
        s.book == accepted && s.choices[key]?.health == .edit,
        "redo review restores both source and crop")
      s.pin(key, original: true)
      try check(s.source(key) == original, "pin original after review")
      s.history(false)
      try check(
        s.source(key)?.ratio == 1 && s.book.sheets == accepted.sheets,
        "undo manual pin keeps the accepted edits")
      s.history(true)
      try check(
        s.source(key) == original && s.choices[key]?.health == .fixed,
        "redo manual pin restores the original")

      s.selected = [s.sheet.frames[0].id]
      s.startCrop()
      s.zoomCrop(1.25)
      let draft = s.selectedFrame
      s.jump("dusk")
      try check(
        s.crop == nil && s.selectedFrame?.key == "dusk"
          && s.book.sheets[2].frames[0] == draft, "jump finishes the current crop")
      s.go(2)
      s.selected = [s.sheet.frames[1].id]
      s.startCrop()
      s.zoomCrop(1.1)
      s.jump("portrait")
      try check(
        s.crop == nil && s.selectedFrame?.key == key,
        "jump within one spread cannot redirect a pending crop")
      let frameCount = s.sheet.frames.count
      let provider = PhotoDrop.provider(key)
      try check(
        !PhotoDrop.accept(provider, at: CGPoint(x: -300, y: 100), in: s),
        "drop outside the bleed cannot create an invisible frame")
      s.startCrop()
      try check(
        !PhotoDrop.accept(provider, at: CGPoint(x: 20, y: 40), in: s),
        "dropping during a crop leaves its draft intact")
      s.finishCrop(false)
      try check(s.sheet.frames.count == frameCount, "rejected drops keep frame count")

      let file = scratch.appendingPathComponent("valid.photobook")
      let bad = scratch.appendingPathComponent("broken.photobook")
      try book.save(file)
      func refused(_ change: (inout Book) -> Void) throws -> Bool {
        var invalid = book
        change(&invalid)
        // Write raw JSON, bypassing any validation applied by the document writer.
        try JSONEncoder().encode(invalid).write(to: bad, options: .atomic)
        return (try? Book.load(bad)) == nil
      }
      try check(try refused { $0.sheets = [] }, "reject empty books")
      try check(
        try refused { $0.sheets[2].frames[1].id = $0.sheets[2].frames[0].id },
        "reject duplicate frame identifiers")
      try check(
        try refused { $0.links[key]?.current?.width = 0 },
        "reject invalid source dimensions")
      try check(
        try refused { $0.links[key]?.current?.stamp.file = "../portrait.jpg" },
        "reject parent references in source names")
      try check(
        try refused { $0.links[key]?.current?.stamp.file = "other.jpg" },
        "reject a saved source with a different stem")
      try check(try refused { $0.original = "relative" }, "reject relative library roots")
      try check(
        try refused { $0.sheets[2].frames[0].box.size.width = 1e250 },
        "reject numeric overflow in geometry")
      try check(
        try refused { $0.sheets[2].frames[0].stretch = 1e-250 },
        "reject near-zero stretch")
      try check(
        try refused { $0.sheets[2].frames[0].focus.x = 1e250 },
        "reject unusable focus coordinates")
      try check(try Book.load(file) == book, "normal project still round-trips")

      let raw = URL(fileURLWithPath: book.original)
      let external = scratch.appendingPathComponent("external.png")
      try makeImage(external, width: 32, height: 32)
      try fm.createSymbolicLink(
        at: raw.appendingPathComponent("linked.png"), withDestinationURL: external)
      try fm.createSymbolicLink(at: raw.appendingPathComponent("8部"), withDestinationURL: scratch)
      let chapter = raw.appendingPathComponent("3部")
      try fm.createDirectory(at: chapter, withIntermediateDirectories: false)
      try makeImage(chapter.appendingPathComponent("Chapter.png"), width: 32, height: 32)
      let unrelated = raw.appendingPathComponent("Other")
      try fm.createDirectory(at: unrelated, withIntermediateDirectories: false)
      try makeImage(unrelated.appendingPathComponent("Other.png"), width: 32, height: 32)
      let refreshed = Listing.scan(book)
      try check(
        refreshed.files["linked"] == nil && refreshed.files["external"] == nil,
        "linked files and folders cannot expand the library")
      try check(refreshed.files["other"] == nil, "unrelated subdirectories remain excluded")
      let grouped = refreshed.resolve("chapter", Link()).current
      try check(
        grouped?.stamp.matches(book) == true, "numbered chapter scans are not limited to two")
      var moved = book
      moved.original = ""
      try check(
        original?.stamp.matches(moved) == false, "a missing root never uses the working directory")

      let save = Studio()
      save.testing = true
      save.book = book
      save.path = file
      save.onDisk = try Data(contentsOf: file)
      let badDest = scratch.appendingPathComponent("nonexistent/failure.photobook")
      save.book.cursor = 3
      save.saving = true
      try check(
        !save.flush(badDest) && save.saving && save.saveState == "保存失败" && save.path == file,
        "failed save keeps the edits dirty and original destination intact")
      try check(
        save.flush() && save.status.isEmpty && !save.saving,
        "retry after a failed save recovers the pending edit")
      try check(try Book.load(file) == save.book, "retry writes the correct book")
      let proof = scratch.appendingPathComponent("preserved.pdf")
      let earlier = Data("previous proof".utf8)
      try earlier.write(to: proof)
      try fm.removeItem(at: raw.appendingPathComponent("Portrait.JPG"))
      do {
        try Drawing.pdf(book, to: proof)
        throw Problem("Missing source exported")
      } catch {
        try check(
          try Data(contentsOf: proof) == earlier,
          "export failure preserves the previous proof")
      }
      try check(
        try fm.contentsOfDirectory(atPath: scratch.path)
          .allSatisfy { !$0.hasPrefix(".") || !$0.hasSuffix(".pdf") },
        "failed export cleans up temporary PDF")
      try proofChanges(scratch)
      try scrollingLibrary(scratch)
    }

    private static func scrollingLibrary(_ scratch: URL) throws {
      let dir = scratch.appendingPathComponent("Library")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
      for index in 0..<165 {
        let url = dir.appendingPathComponent(String(format: "Frame-%03d.jpg", index))
        let landscape = index.isMultiple(of: 2)
        try makeImage(
          url, width: landscape ? 540 : 380, height: landscape ? 380 : 540,
          red: 0.2 + CGFloat(index % 9) / 12)
      }
      let s = Studio()
      s.transient = true
      s.testing = true
      s.book.original = dir.path
      s.reconcile(Listing.scan(s.book))
      let host = NSHostingView(rootView: Library(s: s).environment(\.colorScheme, .dark))
      let frame = CGRect(x: 0, y: 0, width: 232, height: 820)
      let window = NSWindow(
        contentRect: frame, styleMask: [.titled, .closable],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.title = "页间 · 素材栏测试"
      window.appearance = NSAppearance(named: .darkAqua)
      host.frame = frame
      window.contentView = host
      window.orderBack(nil)
      defer { window.close() }

      func refresh() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
      }
      func wait(until ready: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(6)
        repeat {
          refresh()
          if ready() { return true }
        } while Date() < deadline
        return false
      }
      func findScroll(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
          if let scroll = findScroll(child) { return scroll }
        }
        return nil
      }
      guard wait(until: { (findScroll(host)?.documentView?.frame.height ?? 0) > 9000 }),
        let scroll = findScroll(host), let document = scroll.documentView
      else { throw Problem("未能加载可滚动的素材栏。") }
      let clip = scroll.contentView
      func move(_ offset: CGFloat) {
        clip.scroll(to: CGPoint(x: 0, y: offset))
        scroll.reflectScrolledClipView(clip)
        refresh()
      }
      func loaded(_ key: Key) -> Bool {
        guard let source = s.source(key) else { return false }
        return s.pool.cached(source, book: s.book, large: false) != nil
      }
      // AppKit can insert a non-overlay scrollbar after the first layout.
      // Establish the viewport before moving to the test row.
      var last = clip.bounds
      var stable = 0
      guard
        wait(until: {
          stable = clip.bounds == last && last.width == document.frame.width ? stable + 1 : 0
          last = clip.bounds
          return stable >= 8
        })
      else { throw Problem("素材栏布局未稳定。") }
      move(2403)
      let keys = Array(s.keys.dropFirst(32).prefix(10))
      guard keys.count == 10 else { throw Problem("测试素材未完整加载。") }
      try check(
        clip.bounds.minY > 2400 && wait(until: { keys.allSatisfy(loaded) }),
        "scrolling the real library loads the ten visible thumbnails")
      let visible = clip.bounds
      let extent = document.frame.size
      let count = s.pool.decodeCount
      var missing = false
      var moved = false
      for pass in 0..<60 {
        s.pool.evictCachedImages()
        s.objectWillChange.send()
        if pass.isMultiple(of: 10) { s.reconcile(Listing.scan(s.book, last: s.listing)) }
        refresh()
        missing = missing || !keys.allSatisfy(loaded)
        moved = moved || visible != clip.bounds || extent != document.frame.size
      }
      try check(!moved, "60 refreshes preserve the visible rectangle and full grid extent")
      try check(
        !missing && count == s.pool.decodeCount && count < s.keys.count,
        "scrolling keeps visible photos decoded and distant photos lazy")
      move(extent.height - clip.bounds.height)
      try check(wait(until: { loaded("frame-164") }), "the final unpaired tile is reachable")
    }

    private static func proofChanges(_ root: URL) throws {
      let dir = root.appendingPathComponent("Export")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
      let book = try SampleBook.make(in: dir)
      let s = Studio()
      s.testing = true
      s.transient = true
      s.book = book
      s.reconcile(Listing.scan(book))
      s.targetDPI = 240
      guard let rotated = s.dpiReport.entries.first(where: { $0.frame.key == "portrait" }) else {
        throw Problem("Missing portrait DPI")
      }
      try check(
        rotated.source?.width == 720 && rotated.source?.height == 960
          && abs((rotated.dpi?.effective ?? 0) - 960 * 25.4 / 216) < 0.000001,
        "portrait DPI uses the EXIF-oriented image and full bleed")
      let original = s.dpiReport.entries.filter { $0.frame.key == "dusk" }
      try check(
        original.map(\.state) == [.low, .sufficient, .sufficient],
        "three layouts of one photo receive independent DPI readings")
      let target = URL(fileURLWithPath: book.edited).appendingPathComponent("Dusk.jpg")
      try makeImage(target, width: 600, height: 450)
      func exportPlan() throws -> ProofPlan {
        var result: ProofPlan?
        s.prepareProof { result = $0 }
        let deadline = Date().addingTimeInterval(8)
        while result == nil && s.exporting && Date() < deadline {
          RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        guard let result else { throw Problem("No proof plan delivered") }
        return result
      }
      var cached = book.links["dusk"]!
      cached.current?.width = 9600
      cached.current?.height = 7200
      let pending = Listing.scan(book).resolve("dusk", cached)
      try check(
        pending.usable && pending.health == .pending && pending.current?.width == 960,
        "a pending edit uses the measured original dimensions for live DPI")
      let first = try exportPlan()
      try check(
        first.warnings.count == 1 && first.missing.isEmpty
          && first.book.links["dusk"]?.current?.stamp.edit == false,
        "export refresh detects an unconfirmed edit and keeps the readable original")
      let firstDusk = first.resolution.entries.filter { $0.frame.key == "dusk" }
      try check(
        firstDusk.map(\.dpi) == original.map(\.dpi) && first.resolution.low.count == 4
          && first.confirmation?.contains("240 DPI") == true
          && first.confirmation?.contains(first.warnings[0]) == true,
        "DPI and pending-version warnings share a confirmation for the original pixels")
      s.targetDPI = 300
      let next = try exportPlan()
      try check(
        next.warnings.isEmpty && next.book.links["dusk"]?.current?.stamp.edit == true,
        "second export sees the stable edited file")
      try check(
        first.book.links["dusk"]?.current?.stamp.edit == false,
        "a later scan cannot change the earlier export confirmation")
      let edited = next.resolution.entries.filter { $0.frame.key == "dusk" }
      try check(
        edited.map(\.state) == [.low, .low, .low] && edited.allSatisfy { $0.source?.width == 600 }
          && next.resolution.low.count == 6 && next.confirmation?.contains("300 DPI") == true
          && next.resolution.entries.map(\.dpi) == s.dpiReport.entries.map(\.dpi),
        "a smaller same-aspect edit updates every live and exported reading")
      try check(
        first.resolution.target == 240 && first.resolution.low.count == 4
          && first.resolution.entries.filter { $0.frame.key == "dusk" }.map(\.dpi)
            == original.map(\.dpi),
        "later source or target changes leave the previous DPI snapshot intact")
      // A saved edit can still be awaiting its second scan when export starts.
      // Its stamp may be current even if cached dimensions in the project are not.
      var stale = next.book
      stale.links["dusk"]?.current?.width = 6000
      stale.links["dusk"]?.current?.height = 4500
      let early = ProofPlan(stale, catalog: Listing.scan(stale), name: "Early export")
      try check(
        early.missing.isEmpty && early.book.links["dusk"]?.current?.width == 600
          && early.resolution.entries.map(\.dpi) == next.resolution.entries.map(\.dpi),
        "early export checks real dimensions instead of trusting the project cache")
      let copy = next.book.portableCopy()
      var relinked = copy
      relinked.original = book.original
      relinked.edited = book.edited
      let resolved = ProofPlan(
        relinked, catalog: Listing.scan(relinked, stable: true), name: "Relink")
      try check(
        resolved.missing.isEmpty && resolved.warnings.isEmpty
          && resolved.book.sheets == next.book.sheets && resolved.book.links == next.book.links,
        "portable project reconnects without changing crops or versions")
      try check(
        resolved.resolution.entries.map(\.dpi) == next.resolution.entries.map(\.dpi),
        "reconnecting a portable copy recovers each effective DPI")
      let unused = URL(fileURLWithPath: book.original).appendingPathComponent("Unused.png")
      try makeImage(unused, width: 40, height: 50)
      let catalog = Listing.scan(s.book, stable: true)
      s.reconcile(catalog)
      try FileManager.default.removeItem(at: unused)
      let withUnused = try exportPlan()
      try check(
        withUnused.missing.isEmpty && withUnused.warnings.isEmpty,
        "an unused missing source cannot block the proof")
      try makeImage(target, width: 200, height: 200)
      s.reconcile(Listing.scan(s.book, stable: true))
      let prior = s.book
      s.beginReview("dusk")
      try check(
        s.review != nil, "a changed aspect starts a review even when the file is overwritten")
      try check(
        s.selectedDPI?.source?.width == 200 && s.selectedDPI?.source?.height == 200,
        "DPI follows the incoming image during aspect review")
      s.zoomCrop(1.9)
      try makeImage(target, width: 300, height: 300)
      s.endReview(true)
      try check(
        s.review == nil && s.book.sheets == prior.sheets
          && s.source("dusk") == prior.links["dusk"]?.current,
        "overwriting a file during review invalidates that confirmation")

      var staleRequestPresented = false
      s.prepareProof { _ in staleRequestPresented = true }
      s.replaceBook(Book(), nil)
      let end = Date().addingTimeInterval(8)
      while s.exporting && Date() < end {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
      }
      try check(
        !s.exporting && !staleRequestPresented && s.listing.files.isEmpty,
        "switching projects cancels obsolete export and scan results")
    }
  }
#endif
