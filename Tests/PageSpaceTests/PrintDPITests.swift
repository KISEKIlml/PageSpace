import CoreGraphics
import Foundation
import XCTest

@testable import PageSpace

final class PrintDPITests: XCTestCase {
  private let trim = CGRect(x: 0, y: 0, width: 254, height: 254)
  private func source(_ width: Int, _ height: Int) -> Source {
    Source(
      stamp: Stamp(file: "Grid.jpg", edit: false, bytes: 1, modified: 0, node: 12, online: true),
      width: width, height: height)
  }
  private func frame(_ w: CGFloat, _ h: CGFloat, zoom: CGFloat = 1) -> Placement {
    Placement(key: "grid", box: CGRect(x: 0, y: 0, width: w, height: h), zoom: zoom)
  }
  private func read(_ frame: Placement, _ source: Source, page: CGRect? = nil) throws -> PrintDPI {
    try XCTUnwrap(PrintDPI(frame: frame, source: source, trim: page ?? trim))
  }
  func testTenInchesAndExactThreshold() throws {
    let f = frame(254, 254)
    let d = try read(f, source(3000, 3000))
    XCTAssertEqual(d.effective, 300, accuracy: 1e-8)
    XCTAssertTrue(d.meets(300))
    XCTAssertTrue(d.proofMeets(300))
    XCTAssertFalse(d.meets(350))
    let below = try read(f, source(2999, 2999))
    XCTAssertFalse(below.meets(300))
    XCTAssertEqual(PrintDPI.decimal(below.effective), "299.9")
    XCTAssertEqual(PrintDPI.decimal(299.999), "299.9")
    XCTAssertEqual(PrintDPI.decimal(d.effective), "300")
  }
  func testWholeFrameAndInternalZoomHalveDensity() throws {
    let f = frame(127, 63.5)
    let photo = source(2000, 1000)
    let initial = try read(f, photo)
    XCTAssertEqual(initial.effective, 400, accuracy: 1e-8)
    var scaled = f
    scaled.setDimension(254, width: true)
    XCTAssertEqual(try read(scaled, photo).effective, 200, accuracy: 1e-8)
    var cropped = f
    cropped.zoom = 2
    let enlarged = try read(cropped, photo)
    XCTAssertEqual(enlarged.effective, 200, accuracy: 1e-8)
    XCTAssertEqual(enlarged.sizeFactor(for: 300), 2.0 / 3, accuracy: 1e-8)
    XCTAssertTrue(enlarged.advice(target: 300, zoom: 2, box: f.box.size).contains("133.3%"))
    XCTAssertTrue(enlarged.advice(target: 300, zoom: 1, box: f.box.size).contains("66.6%"))
  }
  func testFillCountsPixelsOutsideTheCropAndFitExcludesWhiteBars() throws {
    var f = frame(127, 127)
    let wide = source(3000, 1500)
    let fill = try read(f, wide)
    XCTAssertEqual(fill.imageSize.width, 254, accuracy: 1e-8)
    XCTAssertEqual(fill.effective, 300, accuracy: 1e-8)
    f.fit = true
    let fit = try read(f, wide)
    XCTAssertEqual(fit.imageSize.height, 63.5, accuracy: 1e-8)
    XCTAssertEqual(fit.effective, 600, accuracy: 1e-8)
    XCTAssertEqual(fit.proof, 300, accuracy: 1e-8)
  }
  func testMovingTheCropDoesNotInventPixels() throws {
    let photo = source(3200, 2400)
    var f = frame(160, 120)
    let original = try read(f, photo)
    f = f.cropped(to: CGRect(x: 30, y: 40, width: 75, height: 60), source: photo.ratio)
    XCTAssertNotEqual(f.zoom, 1)
    XCTAssertEqual(try read(f, photo).effective, original.effective, accuracy: 1e-8)
    f.pan(CGPoint(x: 9, y: -12), ratio: photo.ratio)
    f.box.origin.x = -55
    let clipped = try read(f, photo)
    XCTAssertEqual(clipped.effective, original.effective, accuracy: 1e-8)
    XCTAssertEqual(clipped.visible.width, 20, accuracy: 1e-8)
  }
  func testAnisotropicScalingUsesTheLessDenseAxis() throws {
    let photo = source(2000, 2000)
    var f = frame(127, 127)
    f.ratioLocked = false
    f.setDimension(254, width: true)
    let x = try read(f, photo)
    XCTAssertEqual(x.horizontal, 200, accuracy: 1e-8)
    XCTAssertEqual(x.vertical, 400, accuracy: 1e-8)
    XCTAssertTrue(x.stretched)
    XCTAssertFalse(x.meets(300))
    f.setDimension(127, width: true)
    f.setDimension(254, width: false)
    let y = try read(f, photo)
    XCTAssertEqual(y.horizontal, 400, accuracy: 1e-8)
    XCTAssertEqual(y.vertical, 200, accuracy: 1e-8)
    XCTAssertEqual(y.effective, 200, accuracy: 1e-8)
  }
  func testBleedIsIncludedInThePhysicalImageSize() throws {
    let paper = Paper()
    let f = Placement(key: "grid", box: paper.full(true))
    let d = try read(f, source(1848, 2592), page: paper.bounds(true))
    XCTAssertEqual(d.effective, 304.8, accuracy: 1e-8)
    XCTAssertEqual(d.visible, paper.bounds(true))
    XCTAssertEqual(d.sizeFactor(for: 300), 1.016, accuracy: 1e-8)
    XCTAssertTrue(d.advice(target: 300, zoom: 1, box: f.box.size).contains("1.6%"))
  }
  func testImageAndPageSamplingLimitsAreDistinct() throws {
    let large = source(24000, 24000)
    let billboard = CGRect(x: 0, y: 0, width: 762, height: 762)
    let page = try read(frame(762, 762), large, page: billboard)
    XCTAssertEqual(page.effective, 800, accuracy: 1e-8)
    XCTAssertEqual(page.proof, 200, accuracy: 1e-8)
    let crop = try read(frame(254, 254, zoom: 5), large)
    XCTAssertEqual(crop.effective, 480, accuracy: 1e-8)
    XCTAssertEqual(crop.proof, 240, accuracy: 1e-8)
    XCTAssertFalse(crop.proofMeets(300))
    XCTAssertTrue(crop.proofMeets(240))
    var book = Book()
    book.sheets[1].frames = [frame(254, 254, zoom: 5)]
    let report = DPIReport(book: book, target: 300) { _ in large }
    XCTAssertTrue(report.low.isEmpty)
    XCTAssertEqual(report.limited.count, 1)
    XCTAssertTrue(report.exportWarning?.contains("240 DPI") == true)
  }
  func testRepeatedSourceHasIndependentRatingsPagesAndFrameIDs() throws {
    var b = Book()
    let photo = source(2000, 2000)
    let left = frame(127, 127)
    var right = frame(127, 127, zoom: 2)
    right.box.origin.x = b.paper.width
    var spread = frame(80, 80)
    spread.box.origin.x = b.paper.width - 40
    b.sheets[0].frames = [left]
    b.sheets[1].frames = [left, right, spread]
    b.sheets[2].frames = [left]
    let report = DPIReport(book: b, target: 300) { _ in photo }
    XCTAssertEqual(report.entries.map(\.page), ["封面", "第 2 页", "第 3 页", "02 – 03", "封底"])
    XCTAssertEqual(Set(report.entries.map(\.id)).count, 5)
    XCTAssertEqual(report.low.map(\.id.frame), [right.id])
    XCTAssertEqual(report.minimum ?? 0, 200, accuracy: 1e-8)
    XCTAssertTrue(report.exportWarning?.contains("第 3 页") == true)
    let relaxed = DPIReport(book: b, target: 200) { _ in photo }
    XCTAssertNil(relaxed.exportWarning)
  }
  func testSourceHeadroomIsSeparateFromPDFResolution() throws {
    var book = Book()
    book.sheets[1].frames = [frame(127, 127)]
    let report = DPIReport(book: book, target: 350) { _ in source(2100, 2100) }
    let item = try XCTUnwrap(report.entries.first)
    XCTAssertEqual(item.state, .proofLimited)
    XCTAssertTrue(item.advice.contains("20%"))
    XCTAssertTrue(report.exportWarning?.contains("300 DPI") == true)
    let low = DPIReport(book: book, target: 350) { _ in source(1600, 1600) }
    XCTAssertTrue(low.exportWarning?.contains("350 DPI") == true)
    XCTAssertTrue(low.exportWarning?.contains("300 DPI") == true)
    let tiny = DPIReport(book: book, target: 300) { _ in source(8, 8) }
    XCTAssertTrue(tiny.entries[0].advice.contains("像素更高"))
  }

  func testChangingPaperUpdatesTheReadingWithoutMovingTheSeamToAnotherPage() throws {
    var book = Book()
    let eps: CGFloat = 1e-11
    var left = frame(book.paper.width + eps, 100)
    left.box.origin.y = 10
    var right = frame(90, 50)
    right.box.origin.x = book.paper.width - eps
    book.sheets[1].frames = [left, right]
    let report = DPIReport(book: book, target: 300) { _ in source(3200, 2400) }
    XCTAssertEqual(report.entries.map(\.page), ["第 2 页", "第 3 页"])
    var paper = book.paper
    paper.width *= 1.5
    paper.height *= 1.5
    paper.bleed *= 1.5
    book.changePaper(paper)
    let updated = DPIReport(book: book, target: 300) { _ in source(3200, 2400) }
    XCTAssertEqual(updated.entries.map(\.page), report.entries.map(\.page))
    XCTAssertEqual(
      try XCTUnwrap(updated.minimum), try XCTUnwrap(report.minimum) / 1.5, accuracy: 1e-6)
  }

  func testUnverifiedAndOutsideFramesAreNotReportedAsSufficient() {
    var b = Book()
    var off = frame(50, 50)
    off.box.origin.y = 260
    b.sheets[1].frames = [frame(127, 127), off]
    let report = DPIReport(book: b, target: 300) { _ in nil }
    XCTAssertEqual(report.unchecked.map(\.state), [.unavailable, .outside])
    XCTAssertNil(report.minimum)
    XCTAssertEqual(report.issues.count, 2)
    XCTAssertTrue(report.low.isEmpty)
    XCTAssertNil(PrintDPI(frame: frame(0, 1), source: source(200, 300), trim: trim))
    XCTAssertNil(PrintDPI(frame: frame(1, 1), source: source(0, 300), trim: trim))
    XCTAssertNil(
      PrintDPI(frame: frame(1, 1, zoom: .infinity), source: source(200, 300), trim: trim))
    let blank = DPIReport(book: Book(), target: 300) { _ in nil }
    XCTAssertTrue(blank.entries.isEmpty)
    XCTAssertNil(blank.exportWarning)
  }
  @MainActor func testLiveEditingAndNavigationRemainNonDestructive() throws {
    let s = Studio()
    s.testing = true
    s.transient = true
    s.targetDPI = 300
    let photo = source(2000, 2000)
    s.book.links["grid"] = Link(current: photo)
    s.choices["grid"] = Choice(current: photo, candidate: nil, health: .normal, usable: true)
    let f = frame(127, 127)
    let detail = frame(127, 127, zoom: 2)
    s.book.sheets[1].frames = [f, detail]
    s.selected = [f.id]
    let saved = s.book
    s.zoomViewport(by: 4, size: CGSize(width: 640, height: 460))
    XCTAssertEqual(s.selectedDPI?.dpi?.effective ?? 0, 400, accuracy: 1e-8)
    s.startCrop()
    s.zoomCrop(2)
    XCTAssertEqual(s.selectedDPI?.state, .low)
    s.openDPI()
    let target = try XCTUnwrap(s.dpiReport.entries.last?.id)
    s.locateDPI(target)
    XCTAssertEqual(s.selectedFrame?.id, f.id)
    XCTAssertEqual(s.crop, f)
    s.showDPI = false
    s.finishCrop(false)
    s.openDPI()
    s.locateDPI(target)
    XCTAssertFalse(s.showDPI)
    XCTAssertEqual(s.selected, [detail.id])
    XCTAssertEqual(s.book, saved)
    XCTAssertTrue(s.undo.isEmpty && !s.saving)
    s.targetDPI = 200
    XCTAssertEqual(s.selectedDPI?.state, .sufficient)
    XCTAssertEqual(s.book, saved)
    s.choices["grid"]?.usable = false
    XCTAssertEqual(s.selectedDPI?.state, .unavailable)
    XCTAssertNil(s.dpiReport.minimum)
  }
}
