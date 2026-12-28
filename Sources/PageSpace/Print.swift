import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Freeze exactly the links that were checked, including the version selected
// when the user elects to export despite a pending replacement.
struct ProofPlan {
  let book: Book
  let name: String
  let missing: [String]
  let warnings: [String]

  init(_ snapshot: Book, catalog: Listing, name: String) {
    var checked = snapshot
    var missing = [String]()
    var warnings = [String]()
    for key in snapshot.keys.sorted() {
      let choice = catalog.resolve(key, snapshot.links[key] ?? Link())
      let file = choice.current?.stamp.base ?? catalog.files[key]?.first?.base ?? key
      let line = "\(file)   ·   \(snapshot.pages(key))"
      guard let source = choice.current, source.stamp.matches(snapshot) else {
        missing.append(line)
        continue
      }
      checked.links[key, default: Link()].current = source
      if choice.health.warning { warnings.append("\(line)   \(choice.health.rawValue)") }
    }
    self.book = checked
    self.name = name
    self.missing = missing
    self.warnings = warnings
  }
}

enum Drawing {
  static func paint(_ g: CGContext, image: CGImage, rect: CGRect) {
    g.saveGState()
    g.translateBy(x: rect.minX, y: rect.maxY)
    g.scaleBy(x: 1, y: -1)
    g.draw(image, in: CGRect(origin: .zero, size: rect.size))
    g.restoreGState()
  }
  static func paintFrame(_ g: CGContext, _ f: Placement, _ img: CGImage?, ratio: CGFloat) {
    g.saveGState()
    g.clip(to: f.box)
    if let img {
      paint(g, image: img, rect: f.rendered(ratio))
    } else {
      g.setFillColor(CGColor(gray: 0.89, alpha: 1))
      g.fill(f.box)
    }
    g.restoreGState()
  }
  // Flatten each trim box first to keep off-frame pixels and the original metadata out of the proof.
  static func proofImage(_ image: CGImage) -> CGImage {
    guard [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) else { return image }
    let data = NSMutableData()
    guard
      let dst = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
    else { return image }
    CGImageDestinationAddImage(
      dst, image, [kCGImageDestinationLossyCompressionQuality: 0.91] as CFDictionary)
    guard CGImageDestinationFinalize(dst), let provider = CGDataProvider(data: data),
      let result = CGImage(
        jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
        intent: .defaultIntent)
    else { return image }
    return result
  }
  static func pdf(_ book: Book, to dest: URL) throws {
    guard dest.pathExtension.lowercased() == "pdf" else { throw Problem("请选择 PDF 文件。") }
    if let values = try? dest.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
      values.isSymbolicLink == true || values.isRegularFile == false
    {
      throw Problem("请选择常规 PDF 文件。")
    }
    let temp = dest.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
    defer { try? FileManager.default.removeItem(at: temp) }
    let pt: CGFloat = 72 / 25.4
    var media = book.paper.bounds(true).applying(CGAffineTransform(scaleX: pt, y: pt))
    guard let g = CGContext(temp as CFURL, mediaBox: &media, nil) else {
      throw Problem("无法创建 PDF，请检查写入位置。")
    }
    do {
      for i in book.sheets.indices {
        let r = book.paper.bounds(book.single(i))
        var b = r.applying(CGAffineTransform(scaleX: pt, y: pt))
        let data = Data(bytes: &b, count: MemoryLayout<CGRect>.size)
        g.beginPDFPage([kCGPDFContextMediaBox: data] as CFDictionary)
        g.saveGState()
        g.translateBy(x: 0, y: b.height)
        g.scaleBy(x: pt, y: -pt)
        g.setFillColor(CGColor(gray: 1, alpha: 1))
        g.fill(r)
        g.clip(to: r)
        try autoreleasepool {
          let ratio = min(300 / 25.4, 6000 / max(r.width, r.height))
          let w = Int((r.width * ratio).rounded())
          let h = Int((r.height * ratio).rounded())
          guard
            let page = CGContext(
              data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
          else { throw Problem("无法创建样书画布。") }
          page.translateBy(x: 0, y: CGFloat(h))
          page.scaleBy(x: CGFloat(w) / r.width, y: -CGFloat(h) / r.height)
          page.setFillColor(CGColor(gray: 1, alpha: 1))
          page.fill(r)
          page.interpolationQuality = .high
          for f in book.sheets[i].frames {
            try autoreleasepool {
              guard let source = book.links[f.key]?.current else { throw Problem("缺少源文件。") }
              let rect = f.rendered(source.ratio)
              let maxPixels = Int(ceil(min(12000, max(rect.width, rect.height) * ratio)))
              guard let image = source.raster(book, maxSide: maxPixels),
                source.stamp.matches(book)
              else { throw Problem("\(book.title(i)) 的 \(f.key) 缺失或有变化，请重新检查。") }
              paintFrame(page, f, image, ratio: source.ratio)
            }
          }
          guard let flattened = page.makeImage() else { throw Problem("页面渲染失败。") }
          paint(g, image: proofImage(flattened), rect: r)
        }
        g.restoreGState()
        g.endPDFPage()
      }
    } catch {
      g.restoreGState()
      g.endPDFPage()
      g.closePDF()
      throw error
    }
    g.closePDF()
    guard let validate = CGPDFDocument(temp as CFURL), validate.numberOfPages == book.sheets.count
    else { throw Problem("导出不完整，请检查可用空间。") }
    // A long export may outlive an edit to one of its first pages.
    for key in book.keys where book.links[key]?.current?.stamp.matches(book) != true {
      throw Problem("\(book.pages(key)) 的 \(key) 在导出期间有变化，请重新检查。")
    }
    if FileManager.default.fileExists(atPath: dest.path) {
      _ = try FileManager.default.replaceItemAt(dest, withItemAt: temp)
    } else {
      try FileManager.default.moveItem(at: temp, to: dest)
    }
  }
}
