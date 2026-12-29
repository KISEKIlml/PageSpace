import Combine
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Stamp: Codable, Equatable, Hashable {
  var file: String
  var edit: Bool
  var bytes: Int
  var modified: Double
  var node: UInt64
  var online: Bool
  var base: String { ((file as NSString).lastPathComponent as NSString).deletingPathExtension }
  var key: Key { base.precomposedStringWithCanonicalMapping.lowercased() }
  func url(_ book: Book) -> URL {
    URL(fileURLWithPath: edit ? book.edited : book.original).appendingPathComponent(file)
  }
  static let types: Set<String> = ["heic", "jpeg", "jpg", "png", "tiff", "tif"]
  // A library contains flat files and optional numbered chapter folders.
  // The edited library is always flat. Never follow a link out of either one.
  static func chapter(_ name: String) -> Bool {
    name.count > 1 && name.hasSuffix("部")
      && name.dropLast().utf8.allSatisfy { (48...57).contains($0) }
  }
  static func directory(_ url: URL) -> Bool {
    guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    else { return false }
    return values.isDirectory == true && values.isSymbolicLink != true
  }
  static func validName(_ file: String, edit: Bool) -> Bool {
    let parts = file.components(separatedBy: "/")
    guard parts.count == 1 || (parts.count == 2 && !edit && chapter(parts[0])),
      let leaf = parts.last, !leaf.isEmpty, !leaf.hasPrefix("."), !leaf.contains("\0"),
      types.contains((leaf as NSString).pathExtension.lowercased())
    else { return false }
    return true
  }
  static let props: Set<URLResourceKey> = [
    .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
    .ubiquitousItemDownloadingStatusKey, .isUbiquitousItemKey, .fileResourceIdentifierKey,
  ]
  static func read(_ url: URL, edit: Bool, prefix: String = "") -> Self? {
    guard types.contains(url.pathExtension.lowercased()), !url.lastPathComponent.hasPrefix("."),
      let a = try? url.resourceValues(forKeys: props), a.isRegularFile == true,
      a.isSymbolicLink != true
    else { return nil }
    let name = url.lastPathComponent
    if name.hasPrefix("~") || name.hasSuffix("~") || name.localizedCaseInsensitiveContains(".tmp.")
    {
      return nil
    }
    var st = stat()
    let id = stat(url.path, &st) == 0 ? UInt64(st.st_ino) : 0
    return Stamp(
      file: prefix + name, edit: edit, bytes: a.fileSize ?? 0,
      modified: a.contentModificationDate?.timeIntervalSince1970 ?? 0,
      node: id, online: a.ubiquitousItemDownloadingStatus != .notDownloaded)
  }
  func matches(_ b: Book) -> Bool {
    let root = edit ? b.edited : b.original
    guard root.hasPrefix("/"), Self.validName(file, edit: edit) else { return false }
    let group = (file as NSString).deletingLastPathComponent
    if !group.isEmpty, !Self.directory(url(b).deletingLastPathComponent()) { return false }
    let prefix = group.isEmpty ? "" : group + "/"
    return online && bytes > 0 && Stamp.read(url(b), edit: edit, prefix: prefix) == self
  }
}
struct Source: Codable, Hashable {
  var stamp: Stamp
  var width, height: Int
  var ratio: CGFloat { CGFloat(width) / CGFloat(max(1, height)) }
  func sameRatio(_ other: Source) -> Bool {
    let tolerance = max(
      0.0002, 0.75 / CGFloat(max(1, min(width, height, other.width, other.height))))
    return abs(ratio / other.ratio - 1) <= tolerance
  }
  func cacheKey(_ b: Book) -> String {
    let s = stamp
    return "\(s.url(b).path)|\(s.node)|\(s.modified.bitPattern)|\(s.bytes)"
  }
  static func probe(_ s: Stamp, _ b: Book) -> Self? {
    guard s.online, s.bytes > 0, Stamp.validName(s.file, edit: s.edit),
      let reader = CGImageSourceCreateWithURL(
        s.url(b) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
      let prop = CGImageSourceCopyPropertiesAtIndex(reader, 0, nil) as? [CFString: Any],
      let w = prop[kCGImagePropertyPixelWidth] as? Int,
      let h = prop[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
    else { return nil }
    let flip = ((prop[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5
    let info = Source(stamp: s, width: flip ? h : w, height: flip ? w : h)
    if s.edit && (info.raster(b, maxSide: 256) == nil || !s.matches(b)) { return nil }
    return info
  }
  func raster(_ b: Book, maxSide: Int? = nil) -> CGImage? {
    guard width > 0, height > 0, (maxSide ?? 1) > 0, stamp.matches(b),
      let reader = CGImageSourceCreateWithURL(stamp.url(b) as CFURL, nil)
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: min(maxSide ?? max(width, height), max(width, height)),
    ]
    let image = CGImageSourceCreateThumbnailAtIndex(reader, 0, options as CFDictionary)
    guard CGImageSourceGetStatusAtIndex(reader, 0) == .statusComplete else { return nil }
    return image
  }
}

struct Listing: Equatable {
  var files = [Key: [Stamp]]()
  var decoded = [Stamp: Source]()
  var unreadable = Set<String>()
  static func scan(_ book: Book, last: Listing = Listing(), stable: Bool = false) -> Self {
    var list = Listing()
    for (path, edit) in [(book.original, false), (book.edited, true)] where !path.isEmpty {
      guard path.hasPrefix("/") else {
        list.unreadable.insert(path)
        continue
      }
      let root = URL(fileURLWithPath: path)
      func contents(_ dir: URL) -> [URL]? {
        try? FileManager.default.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: Array(Stamp.props) + [.isDirectoryKey],
          options: [.skipsHiddenFiles])
      }
      guard let entries = contents(root) else {
        list.unreadable.insert(path)
        continue
      }
      let groups =
        edit
        ? []
        : entries.filter {
          Stamp.chapter($0.lastPathComponent) && Stamp.directory($0)
        }.sorted {
          $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
      for dir in [root] + groups {
        let prefix = dir == root ? "" : dir.lastPathComponent + "/"
        guard let urls = prefix.isEmpty ? entries : contents(dir) else {
          list.unreadable.insert(path)
          continue
        }
        for u in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
          guard let s = Stamp.read(u, edit: edit, prefix: prefix) else { continue }
          list.files[s.key, default: []].append(s)
          // Wait for two identical file observations before switching to a newly written edit.
          if s.online && (!edit || stable || last.files[s.key]?.contains(s) == true) {
            list.decoded[s] = last.decoded[s] ?? Source.probe(s, book)
          }
        }
      }
    }
    return list
  }
}
enum Health: String {
  case normal = "原片"
  case edit = "已精修"
  case fixed = "固定原片"
  case pending = "等待写入"
  case conflict = "重名"
  case review = "待检查"
  case missing = "缺图"
  case download = "等待下载"
  var warning: Bool { self != .normal && self != .edit && self != .fixed }
}
struct Choice: Equatable {
  var current: Source?
  var candidate: Source?
  var health: Health
  var usable: Bool
}
extension Listing {
  func resolve(_ key: Key, _ link: Link) -> Choice {
    let files = files[key] ?? []
    let originals = files.filter { !$0.edit }
    let edits = files.filter(\.edit)
    // While an edit is pending, a readable fallback can have fresher pixel
    // dimensions than the project cache even if its identity hasn't changed.
    let measured = link.current.flatMap { decoded[$0.stamp] }
    let old = measured ?? link.current
    let ready = measured != nil
    func keep(_ health: Health, _ candidate: Source? = nil) -> Choice {
      Choice(current: old, candidate: candidate, health: health, usable: ready)
    }
    func find(_ options: [Stamp], _ choice: String?) -> Stamp? {
      if let name = choice { return options.first { $0.file == name } }
      return options.count == 1 ? options.first : nil
    }
    let raw = find(originals, link.originalChoice)
    if originals.count > 1 && raw == nil { return keep(.conflict) }
    let base = raw.flatMap { decoded[$0] }
    var result = old
    if old == nil { result = base }
    func wait(_ h: Health, _ next: Source? = nil) -> Choice {
      .init(
        current: result, candidate: next, health: h,
        usable: result == nil ? false : (old == nil || ready))
    }
    let wantsEdit =
      !link.fixedOriginal && (!edits.isEmpty || old?.stamp.edit == true || link.editChoice != nil)
    if wantsEdit && edits.count > 1 && find(edits, link.editChoice) == nil {
      return wait(.conflict)
    }
    let source = wantsEdit ? find(edits, link.editChoice) : raw
    guard let source else { return wait(.missing) }
    guard source.online else { return wait(.download) }
    guard let proposed = decoded[source] else { return wait(.pending) }
    if let current = result, !proposed.sameRatio(current), proposed.stamp != current.stamp,
      !link.fixedOriginal
    {
      return wait(.review, proposed)
    }
    return Choice(
      current: proposed, candidate: nil,
      health: wantsEdit ? .edit : (link.fixedOriginal ? .fixed : .normal), usable: true)
  }
}

// A visible tile or page owns its bitmap. NSCache may discard its copy at
// any time, without taking the image off screen or starting a second decode.
@MainActor final class PreviewBitmap: ObservableObject {
  @Published fileprivate(set) var image: CGImage?
  fileprivate var loading = false
  fileprivate var retryAfter = Date.distantPast
}

@MainActor final class PreviewPool {
  private let thumbnails = NSCache<NSString, PreviewBitmap>()
  private let canvases = NSCache<NSString, PreviewBitmap>()
  private let active = NSMapTable<NSString, PreviewBitmap>.strongToWeakObjects()
  let queue = OperationQueue()
  let cacheURL: URL
  #if DEBUG
    private(set) var decodeCount = 0
    func evictCachedImages() {
      thumbnails.removeAllObjects()
      canvases.removeAllObjects()
    }
  #endif
  init() {
    thumbnails.totalCostLimit = 48 * 1024 * 1024
    canvases.totalCostLimit = 112 * 1024 * 1024
    queue.maxConcurrentOperationCount = 3
    queue.qualityOfService = .userInitiated
    cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("org.pagespace.editor/Proxies")
    try? FileManager.default.createDirectory(at: cacheURL, withIntermediateDirectories: true)
  }
  // Called on the main thread. Both the original and its edited replacement
  // have distinct keys, including the file's identity and modification time.
  func bitmap(_ src: Source, book: Book, large: Bool) -> PreviewBitmap {
    let token = src.cacheKey(book)
    let identifier = token + (large ? "L" : "S")
    let id = identifier as NSString
    let bitmap: PreviewBitmap
    if let existing = active.object(forKey: id) {
      bitmap = existing
    } else {
      bitmap = PreviewBitmap()
      active.setObject(bitmap, forKey: id)
    }
    if bitmap.image == nil && !bitmap.loading && bitmap.retryAfter <= Date() {
      bitmap.loading = true
      #if DEBUG
        decodeCount += 1
      #endif
      let dir = cacheURL
      let op = BlockOperation { [weak self] in
        let image: CGImage? = autoreleasepool {
          let name = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
          let url = dir.appendingPathComponent(name + ".png")
          if let img = src.raster(book, maxSide: large ? 2200 : 356) {
            if large && !FileManager.default.fileExists(atPath: url.path),
              let dst = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
            {
              CGImageDestinationAddImage(dst, img, nil)
              if !CGImageDestinationFinalize(dst) { try? FileManager.default.removeItem(at: url) }
            }
            return img
          }
          if let r = CGImageSourceCreateWithURL(url as CFURL, nil) {
            return CGImageSourceCreateThumbnailAtIndex(
              r, 0,
              [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: large ? 2200 : 356,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary)
          }
          return nil
        }
        DispatchQueue.main.async { [weak self] in
          bitmap.loading = false
          if let image {
            bitmap.image = image
            let cache = large ? self?.canvases : self?.thumbnails
            cache?.setObject(
              bitmap, forKey: identifier as NSString, cost: image.bytesPerRow * image.height)
          } else {
            bitmap.retryAfter = Date().addingTimeInterval(5)
          }
        }
      }
      op.queuePriority = large ? .veryHigh : .normal
      queue.addOperation(op)
    }
    return bitmap
  }
  func cached(_ src: Source, book: Book, large: Bool) -> CGImage? {
    let id = (src.cacheKey(book) + (large ? "L" : "S")) as NSString
    return active.object(forKey: id)?.image
  }
  func fetch(_ src: Source, book: Book, large: Bool) -> CGImage? {
    bitmap(src, book: book, large: large).image ?? cached(src, book: book, large: !large)
  }
}
