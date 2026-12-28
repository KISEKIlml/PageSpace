import CoreGraphics
import Foundation

typealias Key = String
extension Comparable {
  func limited(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), max(lo, hi)) }
}

enum GridPreset: Int, Codable, CaseIterable {
  case four = 2
  case nine = 3
  var title: String { self == .four ? "四宫格" : "九宫格" }
  var symbol: String { self == .four ? "square.grid.2x2" : "square.grid.3x3" }
  var divisions: [CGFloat] { self == .four ? [0.5] : [1 / 3, 2 / 3] }
}

struct Paper: Codable, Equatable {
  var width: CGFloat = 148, height: CGFloat = 210, bleed: CGFloat = 3
  var margin: CGFloat = 10, binding: CGFloat = 5, gap: CGFloat = 4
  var cols = 3, rows = 3
  var guides = true, grid = false, safe = true, seam = true, trim = true, snap = true
  // Earlier books have no crop setting and use the rule of thirds.
  var cropGrid: GridPreset?

  var showsGrid: Bool { guides && grid }
  var gridPreset: GridPreset? { cols == rows ? GridPreset(rawValue: cols) : nil }
  var compositionGrid: GridPreset { cropGrid ?? .nine }

  mutating func normalize() {
    width = width.limited(30, 1000)
    height = height.limited(30, 1000)
    bleed = bleed.limited(0, 30)
    margin = margin.limited(0, min(width, height) * 0.45)
    binding = binding.limited(0, width * 0.45)
    cols = cols.limited(1, 24)
    rows = rows.limited(1, 24)
    let minWidth = width - margin - max(binding, margin)
    gap = gap.limited(
      0,
      min(
        cols == 1 ? 100 : minWidth / CGFloat(cols),
        rows == 1 ? 100 : (height - 2 * margin) / CGFloat(rows)))
  }
  func bounds(_ single: Bool) -> CGRect {
    CGRect(x: 0, y: 0, width: single ? width : width * 2, height: height)
  }
  func full(_ single: Bool, side: Int? = nil) -> CGRect {
    var rect = bounds(single).insetBy(dx: -bleed, dy: -bleed)
    if !single, let side {
      rect.size.width = width + bleed
      if side == 1 { rect.origin.x = width }
    }
    return rect
  }
  func pages(_ single: Bool) -> [CGRect] {
    let p = bounds(true)
    return single ? [p] : [p, p.offsetBy(dx: width, dy: 0)]
  }
  func safeRects(_ single: Bool) -> [CGRect] {
    if single { return [bounds(true).insetBy(dx: margin, dy: margin)] }
    let p = CGRect(
      x: margin, y: margin, width: width - margin - binding, height: height - 2 * margin)
    return [p, p.offsetBy(dx: width + binding - margin, dy: 0)]
  }
  func gridRects(_ single: Bool) -> [CGRect] {
    var cells = [CGRect]()
    for p in safeRects(single) {
      let w = (p.width + gap) / CGFloat(cols) - gap
      let h = (p.height + gap) / CGFloat(rows) - gap
      for j in 0..<rows {
        for i in 0..<cols {
          cells.append(
            CGRect(
              x: p.minX + CGFloat(i) * (w + gap), y: p.minY + CGFloat(j) * (h + gap), width: w,
              height: h))
        }
      }
    }
    return cells
  }
  func anchors(_ single: Bool, others: [CGRect]) -> ([CGFloat], [CGFloat]) {
    var x = [CGFloat]()
    var y = [CGFloat]()
    for b in pages(single) + others + [full(single)] {
      x += [b.minX, b.midX, b.maxX]
      y += [b.minY, b.midY, b.maxY]
    }
    for b in safeRects(single) + gridRects(single) {
      x += [b.minX, b.maxX]
      y += [b.minY, b.maxY]
    }
    return (Array(Set(x)).sorted(), Array(Set(y)).sorted())
  }
}
struct Placement: Codable, Equatable, Identifiable {
  var id = UUID()
  var key: Key
  var box: CGRect
  var fit = false
  var zoom: CGFloat = 1
  var focus = CGPoint(x: 0.5, y: 0.5)

  // Nil in a 1.0 book means locked, with no stretching applied.
  var keepRatio: Bool?
  var stretch: CGFloat?
  var ratioLocked: Bool {
    get { keepRatio ?? true }
    set { keepRatio = newValue }
  }
  func rendered(_ nativeRatio: CGFloat) -> CGRect {
    let ratio = nativeRatio * (stretch ?? 1)
    let w = (fit ? min(box.width, box.height * ratio) : max(box.width, box.height * ratio)) * zoom
    let h = w / ratio
    let x = (box.midX - focus.x * w).limited(
      min(box.minX, box.maxX - w), max(box.minX, box.maxX - w))
    let y = (box.midY - focus.y * h).limited(
      min(box.minY, box.maxY - h), max(box.minY, box.maxY - h))
    return CGRect(x: x, y: y, width: w, height: h)
  }
  mutating func pan(_ delta: CGPoint, ratio: CGFloat) {
    let r = rendered(ratio)
    focus = CGPoint(
      x: (box.midX - r.minX - delta.x) / r.width, y: (box.midY - r.minY - delta.y) / r.height)
    let clamped = rendered(ratio)
    focus = CGPoint(x: (box.midX - clamped.minX) / r.width, y: (box.midY - clamped.minY) / r.height)
  }
  mutating func reset(_ contain: Bool = false) {
    zoom = 1
    fit = contain
    stretch = nil
    focus = CGPoint(x: 0.5, y: 0.5)
  }
}
struct Spread: Codable, Equatable, Identifiable {
  var id = UUID()
  var frames = [Placement]()
}
struct Link: Codable, Equatable {
  var fixedOriginal = false
  var originalChoice: String?
  var editChoice: String?
  var current: Source?
}
struct Book: Codable, Equatable {
  var version = 1
  var paper = Paper()
  var sheets = [Spread(), Spread(), Spread()]
  var original = "", edited = ""
  var links = [Key: Link]()
  var cursor = 1
  func single(_ i: Int) -> Bool { i == 0 || i == sheets.count - 1 }
  func title(_ i: Int) -> String {
    if i == 0 { return "封面" }
    if single(i) { return "封底" }
    return String(format: "%02d – %02d", i * 2, i * 2 + 1)
  }
  var keys: Set<Key> { Set(sheets.flatMap { $0.frames.map(\.key) }) }
  func usage(_ key: Key) -> [Int] {
    sheets.indices.filter { i in sheets[i].frames.contains { $0.key == key } }
  }
  func pages(_ key: Key) -> String {
    usage(key).map { i in
      guard !single(i) else { return title(i) }
      let refs = sheets[i].frames.filter { $0.key == key }
      let l = refs.contains { $0.box.minX < paper.width }
      let r = refs.contains { $0.box.maxX > paper.width }
      return l && r ? title(i) : String(l ? i * 2 : i * 2 + 1)
    }.joined(separator: "、")
  }
  mutating func changePaper(_ value: Paper) {
    var p = value
    p.normalize()
    if p.width != paper.width || p.height != paper.height || p.bleed != paper.bleed {
      for i in sheets.indices {
        for j in sheets[i].frames.indices {
          let prior = sheets[i].frames[j].box
          var next = CGRect(
            x: prior.minX * p.width / paper.width, y: prior.minY * p.height / paper.height,
            width: prior.width * p.width / paper.width,
            height: prior.height * p.height / paper.height)
          for side: Int? in [nil, 0, 1] where prior == paper.full(single(i), side: side) {
            next = p.full(single(i), side: side)
          }
          sheets[i].frames[j].box = next
        }
      }
    }
    paper = p
  }
  mutating func move(from: Int, to: Int) {
    guard sheets.indices.contains(from), sheets.indices.contains(to), !single(from), !single(to),
      from != to
    else { return }
    sheets.insert(sheets.remove(at: from), at: to)
    cursor = to
  }
  /// Preserve layout, image proportions and names needed to reconnect.
  /// Omit the rest of the catalog, device paths and filesystem identifiers.
  func portableCopy() -> Book {
    var copy = self
    copy.original = ""
    copy.edited = ""
    let used = keys
    copy.links = links.filter { used.contains($0.key) }.mapValues { value in
      var link = value
      if var source = link.current {
        source.stamp.bytes = 0
        source.stamp.node = 0
        source.stamp.modified = 0
        source.stamp.online = false
        link.current = source
      }
      return link
    }
    return copy
  }

  @discardableResult func save(_ url: URL) throws -> Data {
    guard url.pathExtension.lowercased() == "photobook" else {
      throw Problem("请选择 .photobook 工程文件。")
    }
    try validate()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(self)
    try data.write(to: url, options: .atomic)
    return data
  }
  static func load(_ url: URL) throws -> Book { try read(url).book }

  // Keep the bytes that were decoded. Re-reading them later can hide a
  // concurrent edit from the next autosave conflict check.
  static func read(_ url: URL) throws -> (book: Book, data: Data) {
    let data = try Data(contentsOf: url)
    var b = try JSONDecoder().decode(Book.self, from: data)
    try b.validate()
    b.paper.normalize()
    return (b, data)
  }

  private func validate() throws {
    guard version == 1, sheets.count >= 2, sheets.indices.contains(cursor),
      Set(sheets.map(\.id)).count == sheets.count
    else { throw Problem("无法读取这本样书的页序或工程版本。") }
    for path in [original, edited] where !path.isEmpty {
      guard path.hasPrefix("/"), !path.contains("\0") else { throw Problem("照片目录路径无效。") }
    }
    for (key, link) in links {
      guard !key.isEmpty, !key.contains("/"), !key.contains("\0"),
        link.originalChoice.map({ Stamp.validName($0, edit: false) }) ?? true,
        link.editChoice.map({ Stamp.validName($0, edit: true) }) ?? true
      else { throw Problem("工程中的照片文件名无效。") }
      if let source = link.current {
        let stamp = source.stamp
        guard key == stamp.key, Stamp.validName(stamp.file, edit: stamp.edit),
          stamp.bytes >= 0, stamp.modified.isFinite, source.width > 0, source.height > 0,
          max(source.width, source.height) <= Int(Int32.max)
        else { throw Problem("工程中的照片链接或像素尺寸无效。") }
      }
    }
    for sheet in sheets {
      guard Set(sheet.frames.map(\.id)).count == sheet.frames.count else {
        throw Problem("图框编号冲突。")
      }
      for f in sheet.frames {
        // Leave ample headroom beyond the editor's normal 1...10000 mm range
        // for legacy books resized to a different paper size.
        guard !f.key.isEmpty, !f.key.contains("/"), !f.key.contains("\0"),
          (1e-6...1e7).contains(f.box.size.width), (1e-6...1e7).contains(f.box.size.height),
          abs(f.box.origin.x) <= 1e8, abs(f.box.origin.y) <= 1e8,
          abs(f.focus.x) <= 1e7, abs(f.focus.y) <= 1e7,
          (1...12).contains(f.zoom), (1e-10...1e10).contains(f.stretch ?? 1)
        else { throw Problem("图框尺寸或取景参数异常。") }
      }
    }
  }
}
struct Problem: LocalizedError {
  var errorDescription: String?
  init(_ message: String) { errorDescription = message }
}
enum AlignTarget: String, CaseIterable {
  case left = "左页"
  case right = "右页"
  case spread = "跨页"
  case selection = "所选"
}
enum AlignOp: String, CaseIterable {
  case left, cx, right, top, cy, bottom, spaceX, spaceY
  var name: String {
    ["左对齐", "水平居中", "右对齐", "顶对齐", "垂直居中", "底对齐", "水平等距", "垂直等距"][
      Self.allCases.firstIndex(of: self)!]
  }
  var symbol: String {
    [
      "align.horizontal.left", "align.horizontal.center", "align.horizontal.right",
      "align.vertical.top", "align.vertical.center", "align.vertical.bottom",
      "distribute.horizontal.center", "distribute.vertical.center",
    ][Self.allCases.firstIndex(of: self)!]
  }
}
extension Spread {
  func boundsOf(_ ids: Set<UUID>) -> CGRect {
    frames.filter { ids.contains($0.id) }.reduce(CGRect.null) { $0.union($1.box) }
  }
  mutating func align(
    _ op: AlignOp, ids: Set<UUID>, target: AlignTarget, paper: Paper, single: Bool
  ) {
    let group = boundsOf(ids)
    guard !group.isNull else { return }
    var indices = frames.indices.filter { ids.contains(frames[$0].id) }
    if op == .spaceX || op == .spaceY {
      guard indices.count >= 3 else { return }
      let x = op == .spaceX
      let origin: KeyPath<CGRect, CGFloat> = x ? \.minX : \.minY
      let extent: KeyPath<CGRect, CGFloat> = x ? \.width : \.height
      indices.sort { frames[$0].box[keyPath: origin] < frames[$1].box[keyPath: origin] }
      let total = indices.reduce(CGFloat.zero) { $0 + frames[$1].box[keyPath: extent] }
      let gap = (group[keyPath: extent] - total) / CGFloat(indices.count - 1)
      var pos = group[keyPath: origin]
      for j in indices {
        if x { frames[j].box.origin.x = pos } else { frames[j].box.origin.y = pos }
        pos += frames[j].box[keyPath: extent] + gap
      }
      return
    }
    var t = paper.bounds(single)
    if target == .selection {
      t = group
    } else if !single && (target == .left || target == .right) {
      t = paper.pages(false)[target == .right ? 1 : 0]
    }
    for j in indices {
      let b = target == .selection ? frames[j].box : group
      var dx: CGFloat = 0
      var dy: CGFloat = 0
      switch op {
      case .left: dx = t.minX - b.minX
      case .right: dx = t.maxX - b.maxX
      case .cx: dx = t.midX - b.midX
      case .top: dy = t.minY - b.minY
      case .bottom: dy = t.maxY - b.maxY
      case .cy: dy = t.midY - b.midY
      default: break
      }
      frames[j].box = frames[j].box.offsetBy(dx: dx, dy: dy)
    }
  }
}
