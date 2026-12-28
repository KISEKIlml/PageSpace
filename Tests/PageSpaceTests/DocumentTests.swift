import CoreGraphics
import Foundation
import XCTest

@testable import PageSpace

final class DocumentTests: XCTestCase {
  private var directory: URL!
  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  }
  override func tearDownWithError() throws {
    if let directory { try FileManager.default.removeItem(at: directory) }
    directory = nil
  }
  private func linkedBook() -> Book {
    var book = Book()
    book.original = directory.appendingPathComponent("Raw").path
    book.edited = directory.appendingPathComponent("Edits").path
    let stamp = Stamp(
      file: "Sky.jpg", edit: false, bytes: 4567, modified: 123, node: 456,
      online: true)
    book.links["sky"] = Link(
      fixedOriginal: true, current: Source(stamp: stamp, width: 600, height: 400))
    book.links["unused"] = Link(originalChoice: "Unused.png")
    book.sheets[1].frames = [Placement(key: "sky", box: book.paper.full(false), zoom: 1.5)]
    return book
  }

  func testPortableCopyOmitsDeviceDataAndUnusedItems() throws {
    let original = linkedBook()
    let portable = original.portableCopy()
    let file = directory.appendingPathComponent("shared.photobook")
    let data = try portable.save(file)
    let text = String(decoding: data, as: UTF8.self)
    XCTAssertFalse(text.contains(directory.path))
    XCTAssertFalse(text.lowercased().contains("unused"))
    XCTAssertTrue(portable.original.isEmpty && portable.edited.isEmpty)
    let stamp = try XCTUnwrap(portable.links["sky"]?.current?.stamp)
    XCTAssertEqual(stamp.file, "Sky.jpg")
    XCTAssertEqual(stamp.bytes, 0)
    XCTAssertEqual(stamp.node, 0)
    XCTAssertEqual(stamp.modified, 0)
    XCTAssertFalse(stamp.online)
    XCTAssertEqual(original.sheets, portable.sheets)
    XCTAssertEqual(original.paper, portable.paper)
    XCTAssertEqual(original.links["sky"]?.current?.ratio, portable.links["sky"]?.current?.ratio)
    XCTAssertEqual(original, linkedBookWithIDs(from: original))
    XCTAssertEqual(try Book.load(file), portable)
    XCTAssertEqual(portable.portableCopy(), portable)
    XCTAssertEqual(ProofPlan(portable, catalog: Listing(), name: "Sample").missing.count, 1)
  }

  private func linkedBookWithIDs(from book: Book) -> Book {
    var expected = linkedBook()
    expected.sheets = book.sheets
    return expected
  }

  @MainActor func testAutosaveConflictNeverReplacesExternalEdits() throws {
    let file = directory.appendingPathComponent("original.photobook")
    let original = linkedBook()
    let baseline = try original.save(file)
    let s = Studio()
    s.testing = true
    s.book = original
    s.path = file
    s.onDisk = baseline
    s.book.cursor = 0
    s.saving = true
    var external = original
    external.cursor = 2
    let externalData = try external.save(file)
    XCTAssertTrue(s.flush())
    XCTAssertEqual(try Data(contentsOf: file), externalData)
    let recovery = try XCTUnwrap(s.path)
    XCTAssertNotEqual(recovery, file)
    XCTAssertEqual(try Book.load(recovery), s.book)
    XCTAssertEqual(s.onDisk, try Data(contentsOf: recovery))
    XCTAssertFalse(s.saving)
  }

  @MainActor func testOpeningAnotherBookFinalizesActiveDrag() throws {
    let first = directory.appendingPathComponent("first.photobook")
    let next = directory.appendingPathComponent("next.photobook")
    let initial = linkedBook()
    let empty = Book()
    try empty.save(next)
    let s = Studio()
    s.testing = true
    s.book = initial
    s.path = first
    s.onDisk = try initial.save(first)
    s.beginGesture()
    s.book.sheets[1].frames[0].box.origin.x = 17
    let dragged = s.book
    s.read(next)
    XCTAssertEqual(try Book.load(first), dragged)
    XCTAssertEqual(s.book, empty)
    XCTAssertTrue(s.undo.isEmpty && s.redo.isEmpty)
    XCTAssertNil(s.transaction)
  }

  @MainActor func testSwitchingLibraryDoesNotReusePreviousAutomaticEdits() throws {
    let first = directory.appendingPathComponent("RawA")
    let second = directory.appendingPathComponent("RawB")
    let separate = directory.appendingPathComponent("Retouched")
    let child = first.appendingPathComponent("精修")
    let preview = directory.appendingPathComponent("09_预览")
    for url in [child, second, separate, preview] {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    let s = Studio()
    s.testing = true
    s.transient = true
    try s.connectFolder(first, edit: false)
    XCTAssertEqual(s.book.edited, child.path)
    try s.connectFolder(second, edit: false)
    XCTAssertTrue(s.book.edited.isEmpty)
    try s.connectFolder(separate, edit: true)
    try s.connectFolder(first, edit: false)
    XCTAssertEqual(s.book.edited, separate.path)
    XCTAssertThrowsError(try s.connectFolder(first, edit: true))
    XCTAssertThrowsError(try s.connectFolder(preview, edit: true))
    XCTAssertEqual(s.book.edited, separate.path)
    s.scanQueue.sync {}
  }

  func testChangingPaperPreservesBleedAndPageRoles() {
    var b = Book()
    b.sheets[0].frames = [Placement(key: "front", box: b.paper.full(true))]
    b.sheets[1].frames = [
      Placement(key: "left", box: b.paper.full(false, side: 0)),
      Placement(key: "right", box: b.paper.full(false, side: 1)),
      Placement(key: "wide", box: b.paper.full(false)),
    ]
    var paper = b.paper
    paper.width = 210
    paper.height = 297
    paper.bleed = 5
    b.changePaper(paper)
    XCTAssertEqual(b.sheets[0].frames[0].box, paper.full(true))
    let frames = b.sheets[1].frames
    XCTAssertEqual(frames[0].box.maxX, paper.width)
    XCTAssertEqual(frames[1].box.minX, paper.width)
    XCTAssertEqual(frames[0].box.union(frames[1].box), frames[2].box)
    XCTAssertEqual(frames[2].box, paper.full(false))
  }

  func testMinimumPaperAndDenseGridHavePositiveCells() {
    var p = Paper()
    p.width = 0
    p.height = 0
    p.margin = 100
    p.binding = 100
    p.cols = Int.max
    p.rows = Int.max
    p.gap = 999
    p.normalize()
    XCTAssertEqual(p.cols, 24)
    XCTAssertEqual(p.rows, 24)
    for single in [true, false] {
      let cells = p.gridRects(single)
      XCTAssertEqual(cells.count, (single ? 1 : 2) * 24 * 24)
      XCTAssertTrue(cells.allSatisfy { $0.width > 0 && $0.height > 0 })
    }
  }

  func testCoversCannotMoveOrBeDropTargets() {
    var b = Book()
    b.sheets.insert(Spread(), at: 1)
    let original = b
    for (from, to) in [(0, 1), (1, 0), (3, 1), (1, 3), (-1, 1), (1, 10)] {
      b.move(from: from, to: to)
      XCTAssertEqual(b, original)
    }
    b.move(from: 1, to: 2)
    XCTAssertEqual(b.sheets[2], original.sheets[1])
    XCTAssertEqual(b.cursor, 2)
    XCTAssertEqual(b.sheets[0], original.sheets[0])
    XCTAssertEqual(b.sheets.last, original.sheets.last)
  }
}
