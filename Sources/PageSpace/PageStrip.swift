import SwiftUI
import UniformTypeIdentifiers

struct StripMetrics {
  let thumbHeight: CGFloat
  let singleWidth: CGFloat
  let spreadWidth: CGFloat
  let height: CGFloat
  let width: CGFloat
  let gutter: CGFloat
  let expanded: Bool
  let step: CGFloat
  let bodyWidth: CGFloat
  static func barHeight(tablet: Bool, short: Bool) -> CGFloat {
    short ? 60 : (tablet ? 82 : 88)
  }
  init(book: Book, available: CGFloat, tablet: Bool, short: Bool = false) {
    thumbHeight = short ? 34 : (tablet ? 48 : 54)
    gutter = short ? 8 : 12
    height = Self.barHeight(tablet: tablet, short: short)
    let ratio = book.paper.width / book.paper.height
    singleWidth = ceil(thumbHeight * ratio).limited(32, 90)
    spreadWidth = ceil(thumbHeight * ratio * 2).limited(58, 140)
    expanded = available >= (tablet ? 580 : 520)
    step = tablet ? 42 : 32
    let edges = step * (expanded ? 5 : 3) + 28
    let count = book.sheets.count
    let items =
      singleWidth * 2 + spreadWidth * CGFloat(count - 2) + CGFloat(count - 1) * gutter + CGFloat(
        count) * 6 + 20
    width = min(max(0, available), edges + items)
    bodyWidth = max(1, width - edges)
  }
}

struct SheetTile: View {
  @ObservedObject var s: Studio
  let id: UUID
  let size: CGSize
  var overview = false
  @State private var dropTarget = false
  var index: Int? { s.book.sheets.firstIndex { $0.id == id } }
  func go() {
    guard let i = index else { return }
    s.go(i)
    if overview { s.showOverview = false }
  }
  @ViewBuilder func tile(_ i: Int) -> some View {
    let selected = s.sheet.id == id
    VStack(spacing: 3) {
      Board(s: s, thumb: i).frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .shadow(color: .black.opacity(0.14), radius: 1.75, y: 1)
        .padding(3)
        .overlay(
          RoundedRectangle(cornerRadius: 5).strokeBorder(
            selected || dropTarget ? Ink.red : Ink.line.opacity(0.35),
            lineWidth: selected || dropTarget ? 2 : 0.5))
      Text(s.book.title(i)).monospacedDigit().lineLimit(1)
        .font(.system(size: overview ? 13 : 11, weight: selected ? .semibold : .regular))
        .foregroundStyle(selected ? Ink.red : Ink.sub)
    }
    .contentShape(Rectangle()).onTapGesture { go() }
    .accessibilityElement(children: .ignore).accessibilityLabel(s.book.title(i))
    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton]).accessibilityAction {
      go()
    }
    .contextMenu {
      if !s.book.single(i) {
        Button("复制跨页", systemImage: "plus.square.on.square") {
          s.go(i)
          s.newSpread(copy: true)
        }
        Button("前移", systemImage: "arrow.left") { s.reorder(id, to: i - 1) }.disabled(i <= 1)
        Button("后移", systemImage: "arrow.right") { s.reorder(id, to: i + 1) }.disabled(
          i >= s.book.sheets.count - 2)
        Divider()
        Button("删除跨页", systemImage: "trash", role: .destructive) {
          s.go(i)
          s.deleteSpread()
        }
      }
    }
  }
  var body: some View {
    if let i = index {
      if s.book.single(i) {
        tile(i)
      } else {
        tile(i).draggable("spread:" + id.uuidString)
          .dropDestination(for: String.self) { payload, _ in
            guard let item = payload.first, item.hasPrefix("spread:"),
              let from = UUID(uuidString: String(item.dropFirst(7))),
              let destination = index
            else { return false }
            s.reorder(from, to: destination)
            return true
          } isTargeted: {
            dropTarget = $0
          }
      }
    }
  }
}

struct PageStrip: View {
  @ObservedObject var s: Studio
  let metrics: StripMetrics
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  func cellWidth(_ id: UUID) -> CGFloat {
    id == s.book.sheets.first?.id || id == s.book.sheets.last?.id
      ? metrics.singleWidth : metrics.spreadWidth
  }
  @ViewBuilder var contents: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: metrics.gutter) {
          ForEach(s.book.sheets) { page in
            SheetTile(
              s: s, id: page.id,
              size: CGSize(width: cellWidth(page.id), height: metrics.thumbHeight)
            )
            .id(page.id)
          }
        }.padding(.horizontal, 10)
          .frame(minWidth: metrics.bodyWidth, alignment: .center)
      }.frame(width: metrics.bodyWidth)
        .onChange(of: s.sheet.id, initial: true) { _, id in
          DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
              proxy.scrollTo(id, anchor: .center)
            }
          }
        }.onChange(of: metrics.bodyWidth) { _, _ in proxy.scrollTo(s.sheet.id, anchor: .center) }
        .onChange(of: s.book.sheets.map(\.id)) { _, _ in proxy.scrollTo(s.sheet.id, anchor: .center)
        }
    }
  }
  var body: some View {
    HStack(spacing: 0) {
      Tool("square.grid.2x2", "整书总览") { s.showOverview = true }.frame(width: metrics.step)
      Divider().frame(height: metrics.thumbHeight * 0.64).frame(width: 6)
      contents
      Divider().frame(height: metrics.thumbHeight * 0.64).frame(width: 6)
      Tool("plus", "添加空白跨页") { s.newSpread() }.frame(width: metrics.step)
      if metrics.expanded {
        Tool("plus.square.on.square", "复制当前跨页") { s.newSpread(copy: true) }
          .disabled(s.single).frame(width: metrics.step)
        Tool("trash", "删除当前跨页") { s.deleteSpread() }.disabled(s.single).frame(width: metrics.step)
      }
      Tool("chevron.down", "收起底部预览") { s.toggleStrip() }.frame(width: metrics.step)
    }.frame(width: metrics.width, height: metrics.height)
      .glassSurface(
        RoundedRectangle(cornerRadius: min(22, metrics.height * 0.29), style: .continuous)
      )
      .disabled(s.review != nil)
      #if os(iOS)
        .simultaneousGesture(
          DragGesture(minimumDistance: 20).onEnded { v in
            if v.translation.height > 30 && v.translation.height > abs(v.translation.width) * 1.45 {
              s.toggleStrip()
            }
          })
      #endif
  }
}

struct Overview: View {
  @ObservedObject var s: Studio
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("整书总览").font(.title3.bold())
        Text("\(s.book.sheets.count*2-2) 页").font(.callout).foregroundStyle(Ink.sub)
        Spacer()
        Tool("plus", "添加空白跨页") { s.newSpread() }
        Button("完成") { s.showOverview = false }.buttonStyle(.borderedProminent).tint(Ink.action)
      }.padding(16)
      Divider()
      GeometryReader { g in
        let n = max(1, Int((g.size.width - 16) / 200))
        let w = (g.size.width - 40 - CGFloat(n - 1) * 18) / CGFloat(n)
        let h = min(194, w * s.paper.height / (2 * s.paper.width))
        ScrollViewReader { proxy in
          ScrollView {
            LazyVGrid(
              columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: n), spacing: 20
            ) {
              ForEach(s.book.sheets) { page in
                let one = page.id == s.book.sheets.first?.id || page.id == s.book.sheets.last?.id
                SheetTile(
                  s: s, id: page.id, size: CGSize(width: one ? w / 2 : w, height: h), overview: true
                )
                .frame(width: w + 6).id(page.id)
              }
            }.padding(18)
          }.onChange(of: s.sheet.id, initial: true) { _, id in
            DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
          }
        }
      }
      Text("轻点跳转  ·  拖动内页调整顺序").font(.caption).foregroundStyle(Ink.sub).padding(10)
    }
    #if os(macOS)
      .frame(width: 780, height: 510)
    #endif
    .background(Ink.base)
    .foregroundStyle(Ink.fg).tint(Ink.red)
  }
}
