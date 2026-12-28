#if DEBUG
  import CoreGraphics
  import Foundation
  import ImageIO
  import UniformTypeIdentifiers

  /// A fresh, entirely generated library for Mac and iPad verification.
  enum SampleBook {
    static let keys = ["horizon", "portrait", "column", "dusk"]

    static func make(in root: URL) throws -> Book {
      let raw = root.appendingPathComponent("Originals", isDirectory: true)
      let edited = root.appendingPathComponent("Edits", isDirectory: true)
      for folder in [raw, edited] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      }
      try artwork(raw.appendingPathComponent("Horizon.jpg"), 1280, 800, hue: 0)
      // Store the portrait sideways to exercise EXIF orientation during decode.
      try artwork(raw.appendingPathComponent("Portrait.JPG"), 960, 720, hue: 1, rotate: true)
      try artwork(raw.appendingPathComponent("Column.tiff"), 720, 960, hue: 2)
      try artwork(raw.appendingPathComponent("Dusk.png"), 960, 720, hue: 3)
      try Data().write(to: raw.appendingPathComponent("Dusk.mov"), options: .withoutOverwriting)
      var book = Book()
      book.original = raw.path
      book.edited = edited.path
      let list = Listing.scan(book)
      for key in keys {
        guard let source = list.resolve(key, Link()).current else {
          throw Problem("示例图像无法打开 \(key)")
        }
        book.links[key] = Link(current: source)
      }
      let p = book.paper
      book.sheets = [
        Spread(frames: [
          Placement(key: "dusk", box: CGRect(x: 18, y: 63, width: 112, height: 84))
        ]),
        Spread(frames: [
          Placement(
            key: "horizon", box: p.full(false), zoom: 1.255,
            focus: CGPoint(x: 0.60, y: 0.515))
        ]),
        Spread(frames: [
          Placement(key: "portrait", box: p.full(false, side: 0)),
          Placement(key: "dusk", box: CGRect(x: 178, y: 72, width: 88, height: 66)),
        ]),
        Spread(frames: [
          Placement(key: "column", box: CGRect(x: 171, y: 37, width: 102, height: 136))
        ]),
        Spread(frames: [
          Placement(key: "dusk", box: CGRect(x: 36, y: 76.5, width: 76, height: 57))
        ]),
      ]
      book.cursor = 2
      return book
    }

    private static func artwork(
      _ url: URL, _ w: Int, _ h: Int, hue: Int, rotate: Bool = false
    ) throws {
      guard let space = CGColorSpace(name: CGColorSpace.sRGB),
        let g = CGContext(
          data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
        let type = UTType(filenameExtension: url.pathExtension),
        let writer = CGImageDestinationCreateWithURL(
          url as CFURL, type.identifier as CFString, 1, nil)
      else { throw Problem("无法创建示例图像。") }
      let width = CGFloat(rotate ? h : w)
      let height = CGFloat(rotate ? w : h)
      if rotate {
        g.translateBy(x: height, y: 0)
        g.rotate(by: .pi / 2)
      }
      let t = CGFloat(hue) / 3
      let top = CGColor(
        red: 0.20 + t * 0.15, green: 0.46 - t * 0.24, blue: 0.53 - t * 0.21, alpha: 1)
      let bottom = CGColor(red: 0.96, green: 0.86 - t * 0.22, blue: 0.69 - t * 0.18, alpha: 1)
      if let gradient = CGGradient(
        colorsSpace: space, colors: [bottom, top] as CFArray,
        locations: [0, 1])
      {
        g.drawLinearGradient(
          gradient, start: CGPoint(x: 0, y: height * 0.2),
          end: CGPoint(x: 0, y: height), options: .drawsBeforeStartLocation)
      }
      g.setFillColor(CGColor(red: 1, green: 0.91 - 0.15 * t, blue: 0.69, alpha: 1))
      let side = min(width, height) * 0.20
      g.fillEllipse(
        in: CGRect(
          x: width * (0.57 - t * 0.4), y: height * (0.59 - 0.21 * t),
          width: side, height: side))
      for layer in 0...3 {
        let k = CGFloat(layer)
        g.setFillColor(
          CGColor(
            red: 0.09 + t * 0.1, green: 0.22 - 0.1 * t, blue: 0.26 - 0.1 * t,
            alpha: 0.27 + k * 0.16))
        g.move(to: .zero)
        for x in stride(from: 0, through: width, by: 1) {
          let angle = 5 * x / width + k * 1.7 + t * 5
          let y = height * (0.43 - k * 0.095 + sin(angle) * 0.071 + cos(angle * 2.6) * 0.021)
          g.addLine(to: CGPoint(x: x, y: y))
        }
        g.addLine(to: CGPoint(x: width, y: 0))
        g.closePath()
        g.fillPath()
      }
      guard let image = g.makeImage() else { throw Problem("示例图像绘制失败。") }
      CGImageDestinationAddImage(
        writer, image,
        [kCGImagePropertyOrientation: rotate ? 6 : 1] as CFDictionary)
      guard CGImageDestinationFinalize(writer) else { throw Problem("示例图像写入失败。") }
    }
  }
#endif
