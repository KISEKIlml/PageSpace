import SwiftUI

#if os(iOS)
  import UIKit
#endif

// Track only the finger while moving. The editor and the photo grid do not
// need to re-render for every point of a drag.
@MainActor final class PhotoHold: ObservableObject {
  static let delay: TimeInterval = 0.2
  let spread: UUID
  private let origin: CGPoint
  @Published private(set) var dragPoint: CGPoint?

  init(spread: UUID, origin: CGPoint) {
    self.spread = spread
    self.origin = origin
  }

  func move(to point: CGPoint) {
    guard dragPoint != nil || hypot(point.x - origin.x, point.y - origin.y) >= 20 else { return }
    dragPoint = point
  }
}

// The collection stays in the order the user opened, even when a directory
// scan completes between swipes. Only asset keys are retained, never pages.
struct PhotoLook: Identifiable {
  let id = UUID()
  let keys: [Key]
  let hold: PhotoHold?
  var index: Int
  var awaitingCatalog = false
  var key: Key { keys[index] }
  init?(_ key: Key, in keys: [Key], hold: PhotoHold? = nil) {
    guard let index = keys.firstIndex(of: key) else { return nil }
    self.keys = keys
    self.index = index
    self.hold = hold
  }
}

extension Studio {
  func beginPhotoHold(_ key: Key, at origin: CGPoint) -> PhotoHold? {
    guard !locked, !showOverview, keys.contains(key) else { return nil }
    let hold = PhotoHold(spread: sheet.id, origin: origin)
    // Keep search focus, scroll position and the original touch intact.
    photoLook = PhotoLook(key, in: [key], hold: hold)
    return hold
  }

  func endPhotoHold(_ hold: PhotoHold, dropAt point: CGPoint? = nil) {
    // A late cancellation from a recycled tile must not close a newer preview.
    guard let look = photoLook, look.hold === hold else { return }
    closePhotoLook()
    guard let point, hold.dragPoint != nil, sheet.id == hold.spread, crop == nil,
      paper.full(single).contains(point), keys.contains(look.key)
    else { return }
    add(look.key, at: point)
  }

  func openPhotoLook(_ key: Key) {
    guard !locked, !showOverview, keys.contains(key) else { return }
    let sequence = filtered
    #if os(macOS)
      window?.makeFirstResponder(nil)
    #else
      UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    #endif
    hoveredPhoto = nil
    // A frame in the inspector can be outside the library filter.
    var session = PhotoLook(key, in: sequence.contains(key) ? sequence : [key])
    session?.awaitingCatalog = scanning && listing.files.isEmpty
    photoLook = session
  }
  func finishPhotoCatalog() {
    guard let look = photoLook, look.awaitingCatalog else { return }
    let items = filtered
    photoLook = PhotoLook(look.key, in: items.contains(look.key) ? items : [look.key])
  }
  func pickPhoto(_ index: Int) {
    guard var look = photoLook, look.keys.indices.contains(index), index != look.index else {
      return
    }
    look.index = index
    photoLook = look
  }
  func stepPhoto(_ delta: Int) {
    guard let look = photoLook else { return }
    pickPhoto(look.index + delta)
  }
  func closePhotoLook() {
    photoLook = nil
    hoveredPhoto = nil
  }
  var canPlacePreview: Bool {
    guard let key = photoLook?.key, photoLook?.hold == nil, crop == nil, review == nil, !preview,
      source(key) != nil, choices[key]?.usable == true
    else { return false }
    return true
  }
  func placePreview() {
    guard let key = photoLook?.key, canPlacePreview else { return }
    closePhotoLook()
    add(key)
  }
}

// Keep previews out of the book's disk proxy queue. A fast scroll should
// neither encode a full album of PNGs nor keep originals in memory.
actor LookCache {
  private let images = NSCache<NSString, CGImage>()
  init() {
    images.totalCostLimit = 88 * 1024 * 1024
    images.countLimit = 5
  }
  func image(_ source: Source, book: Book, detail: Bool = false) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    let limit = min(max(source.width, source.height), detail ? 5120 : 2688)
    let key = (source.cacheKey(book) + "#\(limit)") as NSString
    if let value = images.object(forKey: key) { return value }
    guard let result = autoreleasepool(invoking: { source.raster(book, maxSide: limit) }),
      !Task.isCancelled
    else { return nil }
    images.setObject(result, forKey: key, cost: result.bytesPerRow * result.height)
    return result
  }
}

struct PhotoLookLayer: ViewModifier {
  @ObservedObject var s: Studio
  @State private var holdCache = LookCache()
  func body(content: Content) -> some View {
    let modal = s.photoLook != nil && s.photoLook?.hold == nil
    content
      .allowsHitTesting(!modal)
      .accessibilityHidden(modal)
      .overlay {
        if let look = s.photoLook {
          if let hold = look.hold {
            // The tile must receive the release, even after the finger leaves it.
            HeldPhoto(s: s, look: look, hold: hold, cache: holdCache)
              .id(look.id).environment(\.colorScheme, .dark)
              .allowsHitTesting(false).accessibilityHidden(true)
              .transition(.identity)
          } else {
            PhotoViewer(s: s, look: look).id(look.id)
              .environment(\.colorScheme, .dark)
              .accessibilityAddTraits(.isModal)
          }
        }
      }
  }
}

private struct HeldPhoto: View {
  @ObservedObject var s: Studio
  let look: PhotoLook
  @ObservedObject var hold: PhotoHold
  let cache: LookCache

  var body: some View {
    if let point = hold.dragPoint {
      GeometryReader { geo in
        let rect = geo.frame(in: .global)
        Group {
          if let thumb = s.image(look.key, large: false) {
            Image(decorative: thumb, scale: 1).resizable().scaledToFit()
          } else {
            Image(systemName: "photo")
          }
        }
        .frame(width: 72, height: 72).padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.24), radius: 8, y: 4)
        .position(x: point.x - rect.minX, y: max(42, point.y - rect.minY - 55))
      }
    } else {
      VStack(spacing: 10) {
        LookImage(s: s, look: look, cache: cache, detail: false)
        Text(s.fileName(look.key)).font(.callout.weight(.medium))
          .lineLimit(1).truncationMode(.middle).foregroundStyle(.white.opacity(0.85))
      }
      .padding(16)
      .background(Color(white: 0.045).opacity(0.96).ignoresSafeArea())
    }
  }
}

struct LookTransform: Equatable {
  var scale: CGFloat = 1
  var offset: CGSize = .zero
  func bounded(_ size: CGSize, ratio: CGFloat) -> Self {
    guard size.width > 0, size.height > 0, ratio > 0 else { return Self() }
    let w = min(size.width, size.height * ratio)
    let x = max(0, (w * scale - size.width) / 2)
    let y = max(0, (w * scale / ratio - size.height) / 2)
    return Self(
      scale: scale,
      offset: CGSize(width: offset.width.limited(-x, x), height: offset.height.limited(-y, y)))
  }
  func zoomed(_ factor: CGFloat, about anchor: CGPoint, in size: CGSize, ratio: CGFloat) -> Self {
    let newScale = (scale * factor).limited(1, 6)
    let k = newScale / scale
    let p = CGSize(
      width: offset.width * k + (anchor.x - size.width / 2) * (1 - k),
      height: offset.height * k + (anchor.y - size.height / 2) * (1 - k))
    return Self(scale: newScale, offset: p).bounded(size, ratio: ratio)
  }
  func moved(_ distance: CGSize, in size: CGSize, ratio: CGFloat) -> Self {
    Self(
      scale: scale,
      offset: CGSize(width: offset.width + distance.width, height: offset.height + distance.height)
    ).bounded(size, ratio: ratio)
  }
}

private struct LookImage: View {
  @ObservedObject var s: Studio
  let look: PhotoLook
  let cache: LookCache
  let detail: Bool
  @State private var image: CGImage?
  @State private var failed = false
  @State private var retry = 0
  var body: some View {
    let key = look.key
    let state = s.choices[key]?.health ?? .missing
    let src = s.source(key)
    let fallback = s.image(key, large: false)
    ZStack {
      if let photo = image ?? fallback {
        Image(decorative: photo, scale: 1).resizable().interpolation(.high).scaledToFit()
          .accessibilityLabel(s.fileName(key))
      } else if look.awaitingCatalog {
        ProgressView("正在读取照片…").tint(.white)
      } else if src == nil || failed {
        VStack(spacing: 12) {
          Image(systemName: state == .download ? "icloud.and.arrow.down" : "photo")
            .font(.system(size: 32)).foregroundStyle(.secondary)
          Text(
            state == .download
              ? "正在从 iCloud 下载"
              : state == .conflict
                ? "同名文件有多份，请在照片菜单指定版本" : state == .pending ? "等待照片写入完成" : "暂时无法读取这张照片"
          )
          .font(.callout).multilineTextAlignment(.center)
          if look.hold == nil {
            Button("重新载入") {
              if state == .download { s.download(key) }
              s.scan(show: true)
              retry += 1
            }.buttonStyle(.bordered)
          }
        }.padding()
      } else {
        ProgressView().tint(.white)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .task(id: "\(detail)-\(state.rawValue)-\(retry)") {
        if state == .download { s.fetchVisible(key) }
        guard let src else { return }
        failed = false
        let book = s.book
        let value = await cache.image(src, book: book, detail: detail)
        guard !Task.isCancelled else { return }
        if let value { image = value } else if image == nil { failed = true }
        // Wait for the user to pause before decoding either neighbor.
        guard !detail, value != nil, look.keys.count > 1 else { return }
        do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
        for i in [look.index + 1, look.index - 1] where look.keys.indices.contains(i) {
          guard !Task.isCancelled else { return }
          if let next = s.source(look.keys[i]), s.choices[look.keys[i]]?.usable == true {
            _ = await cache.image(next, book: book)
          }
        }
      }
  }
}

private struct LookThumbnail: View {
  @ObservedObject var s: Studio
  let key: Key
  let selected: Bool
  let size: CGFloat
  let choose: () -> Void
  var body: some View {
    Button(action: choose) {
      PhotoThumbnail(s: s, key: key, mode: .fill)
        .background(.white.opacity(0.075))
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .opacity(selected ? 1 : 0.72)
        .padding(3)
        .overlay(
          RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? .white : .clear, lineWidth: 2))
    }.buttonStyle(.plain)
      .accessibilityLabel(s.fileName(key)).accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct LookStrip: View {
  @ObservedObject var s: Studio
  let look: PhotoLook
  var compact: Bool
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  var body: some View {
    let side: CGFloat = compact ? 34 : 48
    HStack(spacing: 10) {
      LookButton("chevron.left", "上一张") { s.stepPhoto(-1) }
        .disabled(look.index == 0).keyboardShortcut(.leftArrow, modifiers: [])
      GeometryReader { geo in
        ScrollViewReader { proxy in
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 5) {
              ForEach(look.keys.indices, id: \.self) { i in
                LookThumbnail(s: s, key: look.keys[i], selected: i == look.index, size: side) {
                  s.pickPhoto(i)
                }
                .id(i)
              }
            }.frame(minWidth: geo.size.width)
          }
          .onChange(of: look.index, initial: true) { _, idx in
            DispatchQueue.main.async {
              withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                proxy.scrollTo(idx, anchor: .center)
              }
            }
          }
          .onChange(of: geo.size.width) { _, _ in proxy.scrollTo(look.index, anchor: .center) }
        }
      }.frame(height: side + 8)
      LookButton("chevron.right", "下一张") { s.stepPhoto(1) }
        .disabled(look.index + 1 == look.keys.count).keyboardShortcut(.rightArrow, modifiers: [])
    }.frame(maxWidth: 840)
  }
}

private struct LookButton: View {
  let icon: String
  let name: String
  let action: () -> Void
  init(_ icon: String, _ name: String, action: @escaping () -> Void) {
    self.icon = icon
    self.name = name
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: isTablet ? 17 : 14, weight: .medium))
        .frame(width: isTablet ? 44 : 34, height: isTablet ? 44 : 34)
        .contentShape(Circle())
    }.buttonStyle(.plain)
      .glassSurface(Circle(), interactive: true)
      .accessibilityLabel(name).help(name)
  }
}

private struct PhotoViewer: View {
  @ObservedObject var s: Studio
  let look: PhotoLook
  @State private var cache = LookCache()
  @State private var transform = LookTransform()
  @State private var dragOrigin: LookTransform?
  @State private var pinchOrigin: LookTransform?
  @State private var ignoreSwipe = false

  private var ratio: CGFloat { s.source(look.key)?.ratio ?? 1 }
  private func reset() {
    transform = LookTransform()
    dragOrigin = nil
    pinchOrigin = nil
    ignoreSwipe = false
  }
  private func zoom(_ size: CGSize, point: CGPoint? = nil) {
    if transform.scale > 1.01 {
      reset()
    } else {
      let anchor = point ?? CGPoint(x: size.width / 2, y: size.height / 2)
      transform = transform.zoomed(2.5, about: anchor, in: size, ratio: ratio)
    }
  }

  private func pan(_ size: CGSize) -> some Gesture {
    DragGesture(minimumDistance: 10)
      .onChanged { value in
        if dragOrigin == nil {
          dragOrigin = transform
          ignoreSwipe = pinchOrigin != nil
        }
        guard pinchOrigin == nil, !ignoreSwipe, let start = dragOrigin, start.scale > 1 else {
          return
        }
        transform = start.moved(value.translation, in: size, ratio: ratio)
      }
      .onEnded { value in
        defer {
          dragOrigin = nil
          ignoreSwipe = false
        }
        guard pinchOrigin == nil, !ignoreSwipe, transform.scale <= 1.01 else { return }
        let d = value.translation
        if abs(d.width) > 40, abs(d.width) > abs(d.height) * 1.25 {
          s.stepPhoto(d.width < 0 ? 1 : -1)
        } else if d.height > 76, d.height > abs(d.width) * 1.35 {
          s.closePhotoLook()
        }
      }
  }
  private func pinch(_ size: CGSize) -> some Gesture {
    MagnifyGesture()
      .onChanged { value in
        if pinchOrigin == nil { pinchOrigin = transform }
        ignoreSwipe = true
        let anchor = CGPoint(
          x: value.startAnchor.x * size.width, y: value.startAnchor.y * size.height)
        transform = (pinchOrigin ?? transform).zoomed(
          value.magnification, about: anchor, in: size, ratio: ratio)
      }
      .onEnded { _ in
        pinchOrigin = nil
        if transform.scale < 1.03 { transform = LookTransform() }
      }
  }

  private func header(width: CGFloat, imageSize: CGSize) -> some View {
    let key = look.key
    let source = s.source(key)
    let health = s.choices[key]?.health ?? .missing
    return HStack(spacing: width < 520 ? 8 : 14) {
      LookButton("xmark", "关闭照片预览") { s.closePhotoLook() }
        .keyboardShortcut(.cancelAction)
      VStack(alignment: .leading, spacing: 3) {
        Text(source?.stamp.file.components(separatedBy: "/").last ?? s.fileName(key))
          .font(.system(size: isTablet ? 16 : 14, weight: .semibold)).lineLimit(1).truncationMode(
            .middle)
        HStack(spacing: 7) {
          Text(look.awaitingCatalog ? "正在读取" : health.rawValue).foregroundStyle(
            !look.awaitingCatalog && health.warning ? Color.orange : .white.opacity(0.70))
          if width > 530, let source {
            Text("\(String(source.width)) × \(String(source.height))").monospacedDigit()
          }
          if width > 690, !s.book.usage(key).isEmpty {
            Text("已用 \(s.book.pages(key))").lineLimit(1)
          }
        }.font(.system(size: 12)).foregroundStyle(.white.opacity(0.66))
      }
      Spacer(minLength: 0)
      Text("\(look.index+1) / \(look.keys.count)")
        .font(.system(size: isTablet ? 14 : 12, weight: .medium)).monospacedDigit()
        .foregroundStyle(.white.opacity(0.8)).fixedSize()
      if width > 404 {
        LookButton(
          transform.scale > 1 ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass",
          transform.scale > 1 ? "适合窗口" : "放大查看"
        ) { zoom(imageSize) }
        .disabled(source == nil)
      }
      if s.crop == nil {
        Button {
          s.placePreview()
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "plus")
            if width > 535 { Text("加入版面") }
          }
          .font(.system(size: isTablet ? 15 : 13, weight: .semibold))
          .frame(minWidth: width > 535 ? nil : (isTablet ? 44 : 34))
          .padding(.horizontal, width > 535 ? 15 : 0)
          .frame(height: isTablet ? 44 : 34).contentShape(Capsule())
        }.buttonStyle(.plain).fixedSize()
          .glassSurface(Capsule(), interactive: true, prominent: true)
          .accessibilityLabel("加入当前版面").help("加入当前版面")
          .disabled(!s.canPlacePreview)
      }
    }.foregroundStyle(.white)
  }

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      let inset: CGFloat = w < 540 ? 10 : 20
      let head: CGFloat = isTablet ? 44 : 36
      let compact = h < 540
      let strip: CGFloat = look.keys.count > 1 ? (compact ? 44 : 56) : 0
      let gap: CGFloat = compact ? 8 : 14
      let size = CGSize(
        width: w, height: max(1, h - head - strip - 3 * gap - (strip > 0 ? gap : 0)))
      let identity = s.source(look.key)?.cacheKey(s.book) ?? look.key
      VStack(spacing: gap) {
        header(width: w, imageSize: size)
          .frame(height: head).padding(.horizontal, inset)
        ZStack {
          LookImage(s: s, look: look, cache: cache, detail: transform.scale > 1.15)
            .id(identity)
            .scaleEffect(transform.scale)
            .offset(transform.offset)
        }
        .frame(width: size.width, height: size.height)
        .clipped().contentShape(Rectangle())
        .onTapGesture(count: 2, coordinateSpace: .local) { point in zoom(size, point: point) }
        .simultaneousGesture(pan(size))
        .simultaneousGesture(pinch(size))
        .onChange(of: size) { _, next in transform = transform.bounded(next, ratio: ratio) }
        if strip > 0 {
          LookStrip(s: s, look: look, compact: compact).frame(height: strip).padding(
            .horizontal, inset)
        }
      }.padding(.vertical, gap)
        .frame(width: w, height: h)
        .background(Color(white: 0.055).ignoresSafeArea())
        .onChange(of: identity) { _, _ in reset() }
    }
    .accessibilityAction(.escape) { s.closePhotoLook() }
  }
}
