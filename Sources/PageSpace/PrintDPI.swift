import CoreGraphics
import Foundation

/// The proof renderer and the inspector must agree on both raster limits.
/// The nominal rate deliberately ignores rounding to a whole page pixel.
struct ProofRaster {
  static let target: CGFloat = 300
  static let pageLimit: CGFloat = 6000
  static let imageLimit: CGFloat = 12000
  let pixelsPerMM: CGFloat
  var dpi: CGFloat { pixelsPerMM * 25.4 }

  init(trim: CGRect) {
    pixelsPerMM = min(Self.target / 25.4, Self.pageLimit / max(trim.width, trim.height))
  }

  func imagePixels(for rect: CGRect) -> Int {
    Int(ceil(min(Self.imageLimit, max(rect.width, rect.height) * pixelsPerMM)))
  }
}

/// Pixels per inch on paper. ImageIO has already applied EXIF orientation
/// to Source.width/height. Neither screen scale nor the EXIF print tag enters
/// this calculation. A crop clips the same image that Drawing.paintFrame draws.
struct PrintDPI: Equatable {
  static let targets = [150, 200, 240, 300, 350, 600]
  static let defaultTarget = 300
  private static let epsilon: CGFloat = 1e-7
  let horizontal: CGFloat
  let vertical: CGFloat
  let proof: CGFloat
  let imageSize: CGSize
  let visible: CGRect
  var effective: CGFloat { min(horizontal, vertical) }
  var stretched: Bool { abs(horizontal - vertical) > 0.001 }

  init?(frame: Placement, source: Source, trim: CGRect) {
    let stretch = frame.stretch ?? 1
    guard source.width > 0, source.height > 0, frame.box.width > 0, frame.box.height > 0,
      frame.zoom.isFinite, frame.zoom > 0,
      stretch > 0, stretch.isFinite, !trim.isEmpty
    else { return nil }
    let rect = frame.rendered(source.ratio)
    guard !rect.isEmpty, rect.width.isFinite, rect.height.isFinite,
      rect.origin.x.isFinite, rect.origin.y.isFinite
    else { return nil }
    let x = CGFloat(source.width) * 25.4 / rect.width
    let y = CGFloat(source.height) * 25.4 / rect.height
    guard x.isFinite, y.isFinite, x > 0, y > 0 else { return nil }
    horizontal = x
    vertical = y
    imageSize = rect.size
    visible = frame.box.intersection(rect).intersection(trim)
    let raster = ProofRaster(trim: trim)
    let sampled = min(
      1, CGFloat(raster.imagePixels(for: rect)) / CGFloat(max(source.width, source.height)))
    proof = min(raster.dpi, min(x, y) * sampled)
  }

  func meets(_ target: Int) -> Bool { effective + Self.epsilon >= CGFloat(target) }
  func proofMeets(_ target: Int) -> Bool { proof + Self.epsilon >= CGFloat(target) }
  func sizeFactor(for target: Int) -> CGFloat { effective / CGFloat(max(1, target)) }

  // Do not round a below-target reading or a suggested scale up to the goal.
  static func decimal(_ value: CGFloat) -> String {
    let shown = floor((value + epsilon) * 10) / 10
    if shown == 0 && value > 0 { return "<0.1" }
    return String(format: shown == floor(shown) ? "%.0f" : "%.1f", shown)
  }

  func advice(target: Int, zoom: CGFloat, box: CGSize) -> String {
    let factor = sizeFactor(for: target)
    if !meets(target) {
      let maxZoom = zoom * factor
      if zoom > 1 && maxZoom + Self.epsilon >= 1 {
        return "框内缩放可降至 \(Self.decimal(maxZoom * 100))%"
      }
      // A resize handle cannot make either edge shorter than 1 mm.
      if min(box.width, box.height) * factor < 1 {
        return "请换用像素更高的照片"
      }
      return "图框等比缩至当前的 \(Self.decimal(factor * 100))%"
    }
    if factor < 1.001 { return "已接近放大上限" }
    return "还可等比放大 \(Self.decimal((factor - 1) * 100))%"
  }
}

struct FrameDPI: Identifiable {
  struct ID: Hashable {
    let spread: UUID
    let frame: UUID
  }
  enum State: Equatable {
    case sufficient, low, proofLimited, unavailable, outside
  }
  let id: ID
  let sheetIndex: Int
  let number: Int
  let page: String
  let frame: Placement
  let source: Source?
  let dpi: PrintDPI?
  let state: State
  let target: Int

  var name: String { source?.stamp.base ?? frame.key }
  var needsAttention: Bool { state != .sufficient }
  var value: String { dpi.map { PrintDPI.decimal($0.effective) } ?? "—" }
  var advice: String {
    switch state {
    case .outside: return "照片未进入成品范围"
    case .unavailable: return "请检查素材链接或下载状态"
    case .sufficient, .low, .proofLimited:
      return dpi?.advice(target: target, zoom: frame.zoom, box: frame.box.size) ?? ""
    }
  }

  init(book: Book, sheet: Int, index: Int, source: Source?, target: Int) {
    let spread = book.sheets[sheet]
    let placement = spread.frames[index]
    let trim = book.paper.bounds(book.single(sheet))
    let reading = source.flatMap { PrintDPI(frame: placement, source: $0, trim: trim) }
    let visible = reading?.visible ?? placement.box.intersection(trim)
    id = ID(spread: spread.id, frame: placement.id)
    sheetIndex = sheet
    number = index + 1
    frame = placement
    self.source = source
    self.target = target
    // Resizing to a different paper size can move a flush edge by a few ulps.
    let seamTolerance: CGFloat = 0.000001
    if !book.single(sheet), !visible.isEmpty, visible.minX >= book.paper.width - seamTolerance {
      page = "第 \(sheet * 2 + 1) 页"
    } else if !book.single(sheet), !visible.isEmpty,
      visible.maxX <= book.paper.width + seamTolerance
    {
      page = "第 \(sheet * 2) 页"
    } else {
      page = book.title(sheet)
    }
    if visible.isEmpty {
      state = .outside
      dpi = nil
    } else if let reading {
      dpi = reading
      if !reading.meets(target) {
        state = .low
      } else if !reading.proofMeets(target) {
        state = .proofLimited
      } else {
        state = .sufficient
      }
    } else {
      dpi = nil
      state = .unavailable
    }
  }
}

struct DPIReport {
  let target: Int
  let entries: [FrameDPI]

  init(book: Book, target: Int, source: (Key) -> Source?) {
    self.target = target
    entries = book.sheets.indices.flatMap { sheet in
      book.sheets[sheet].frames.indices.map { n in
        let key = book.sheets[sheet].frames[n].key
        return FrameDPI(book: book, sheet: sheet, index: n, source: source(key), target: target)
      }
    }
  }

  var minimum: CGFloat? { entries.compactMap { $0.dpi?.effective }.min() }
  var issues: [FrameDPI] { entries.filter(\.needsAttention) }
  var low: [FrameDPI] { entries.filter { $0.state == .low } }
  var limited: [FrameDPI] { entries.filter { $0.state == .proofLimited } }
  var unchecked: [FrameDPI] { entries.filter { $0.dpi == nil } }

  /// Source resolution and the raster output ceiling are independent.
  var outputNote: String {
    let limit = PrintDPI.decimal(ProofRaster.target)
    if CGFloat(target) > ProofRaster.target {
      return "目标仅用于检查源图，样书 PDF 仍最高约 \(limit) DPI。"
    }
    return "样书 PDF 最高约 \(limit) DPI。"
  }

  /// One summary per export; a low reading is advisory, never a missing file.
  var exportWarning: String? {
    var lines = [String]()
    let weak = low.sorted { ($0.dpi?.effective ?? 0) < ($1.dpi?.effective ?? 0) }
    if !weak.isEmpty {
      lines.append("\(weak.count) 个图框低于 \(target) DPI，印刷时可能损失细节。")
      for item in weak.prefix(3) {
        lines.append("\(item.page) · \(item.name) · \(item.value) DPI")
      }
    }
    if let minPDF = limited.compactMap({ $0.dpi?.proof }).min() {
      lines.append("\(limited.count) 个图框的源图达标，但样书 PDF 受输出限制，最低约 \(PrintDPI.decimal(minPDF)) DPI。")
    }
    if CGFloat(target) > ProofRaster.target && !weak.isEmpty && limited.isEmpty {
      lines.append(outputNote)
    }
    let outside = unchecked.filter { $0.state == .outside }.count
    if outside > 0 { lines.append("\(outside) 个图框未进入成品范围。") }
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
  }
}
