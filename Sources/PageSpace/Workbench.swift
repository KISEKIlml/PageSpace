import SwiftUI
import UniformTypeIdentifiers

enum PanelSide { case library, inspector }

enum PanelHeader {
  static let height: CGFloat = isTablet ? 42 : 30
  static let inset: CGFloat = isTablet ? 10 : 8
}

// One perimeter for the whole work area. GeometryReader proposes the usable
// size, with safe areas already removed. Add only the difference on each side.
// A keyboard or a separate system title bar is not a window corner inset.
struct WorkspaceInsets {
  let padding: EdgeInsets
  let content: CGSize
  let gap: CGFloat
  let perimeter: CGFloat

  init(size: CGSize, safe: EdgeInsets = EdgeInsets(), tablet: Bool) {
    let unit: CGFloat = size.width < 500 ? 10 : 12
    gap = unit
    func edge(_ value: CGFloat) -> CGFloat {
      tablet && value > 0 && value <= 36 ? value : 0
    }
    let top = edge(safe.top)
    let bottom = edge(safe.bottom)
    let left = edge(safe.leading)
    let right = edge(safe.trailing)
    let outer = max(unit, top, bottom, left, right)
    perimeter = outer
    padding = EdgeInsets(
      top: outer - top, leading: outer - left, bottom: outer - bottom, trailing: outer - right)
    content = CGSize(
      width: max(1, size.width - padding.leading - padding.trailing),
      height: max(1, size.height - padding.top - padding.bottom))
  }
}

// Palettes float over the board. The layout only defines the clear fit area.
struct WorkbenchPlan {
  let below: Bool, library: Bool, inspector: Bool, strip: Bool, paired: Bool, focus: Bool
  let panelHeight: CGFloat
  let short: Bool
  let width: CGFloat
  let gap: CGFloat
  init(
    size: CGSize, gap: CGFloat = 12, tablet: Bool, wantsLibrary: Bool, wantsInspector: Bool,
    preferred: PanelSide,
    wantsStrip: Bool, focus: Bool, review: Bool, paper: Paper
  ) {
    width = size.width
    self.gap = gap
    short = size.height < 530
    self.focus = focus && !review
    let sideBySide = !tablet || (size.width >= 980 && size.width > size.height)
    below = tablet && (size.width < 650 || (size.height > size.width * 1.08 && size.width < 1120))
    paired = sideBySide && !below
    let left = wantsLibrary && !self.focus && !review
    let right = (wantsInspector && !self.focus) || review
    library = left && (!right || paired || preferred == .library)
    inspector = right && (!left || paired || preferred == .inspector)
    strip = wantsStrip && !self.focus && !review
    if below && (library || inspector) {
      // Keep the shelf stable across covers, spreads and strip toggles.
      // Collapsing the strip always gives the recovered height to the canvas.
      let heightLeft =
        size.height - 48 - 2 * gap - 46 - StripMetrics.barHeight(tablet: true, short: short)
      let spread = paper.full(false)
      let idealBoard = max(1, size.width - 46) * spread.height / spread.width + 46
      let minimum: CGFloat = inspector ? 224 : 164
      let limit = max(75, min(368, heightLeft * 0.5, heightLeft - 110))
      panelHeight = floor(max(minimum, heightLeft - idealBoard).limited(65, limit))
    } else {
      panelHeight = 0
    }
  }
  @MainActor init(_ insets: WorkspaceInsets, _ s: Studio) {
    self.init(
      size: insets.content, gap: insets.gap, tablet: isTablet, wantsLibrary: s.showLibrary,
      wantsInspector: s.showInspector,
      preferred: s.leadingPanel, wantsStrip: s.stripOpen, focus: s.focusedEditing,
      review: s.review != nil,
      paper: s.paper)
  }
}
extension Studio {
  func switchPanel(_ which: PanelSide, _ plan: WorkbenchPlan) {
    guard review == nil else { return }
    let visible = which == .library ? plan.library : plan.inspector
    focusedEditing = false
    if which == .library {
      showLibrary = !visible
      if !visible { leadingPanel = .library } else { leadingPanel = .inspector }
    } else {
      showInspector = !visible
      if !visible { leadingPanel = .inspector } else { leadingPanel = .library }
    }
    if !plan.paired {
      if which == .library { showInspector = false } else { showLibrary = false }
    }
  }
  func toggleStrip() {
    guard review == nil else { return }
    if focusedEditing {
      focusedEditing = false
      stripOpen = true
    } else {
      stripOpen.toggle()
    }
  }
  func toggleFocus() {
    guard review == nil, !preview else { return }
    focusedEditing.toggle()
  }
  func boundedPan(_ p: CGPoint, size: CGSize) -> CGPoint {
    guard size.width > 0, size.height > 0, scale > 1 else { return .zero }
    let opening = viewport.resolved(for: size).opening
    return CanvasSpace.bounded(
      p, size: opening.size, extent: paper.full(single).size,
      scale: CanvasSpace(size, self, false, i).scale, margin: CanvasSpace.editingMargin)
  }
  func moveViewport(_ dx: CGFloat, _ dy: CGFloat, size: CGSize) {
    // A just-dismissed panel may reveal more space than the normal pan limit.
    // Permit motion back from there without snapping the other axis.
    let proposed = CGPoint(x: pan.x + dx, y: pan.y + dy)
    let bounded = boundedPan(proposed, size: size)
    let current = boundedPan(pan, size: size)
    func edge(_ old: CGFloat, _ limit: CGFloat, _ wanted: CGFloat, _ clamped: CGFloat) -> CGFloat {
      if old > limit && wanted > limit { return min(old, wanted) }
      if old < limit && wanted < limit { return max(old, wanted) }
      return clamped
    }
    pan = CGPoint(
      x: edge(pan.x, current.x, proposed.x, bounded.x),
      y: edge(pan.y, current.y, proposed.y, bounded.y))
  }
  func zoomViewport(by ratio: CGFloat, at cursor: CGPoint? = nil, size: CGSize? = nil) {
    let view = viewport.resolved(for: size ?? viewport.size)
    let point = cursor ?? view.center
    let oldScale = scale
    let oldPan = pan
    scale = (oldScale * ratio).limited(0.4, 6)
    if abs(scale - 1) < 0.008 { scale = 1 }
    pan = boundedPan(
      view.anchoredPan(from: point, to: point, offset: oldPan, ratio: scale / oldScale),
      size: view.size)
  }
  func resizeViewport(_ next: CanvasViewport) {
    guard next.opening.width > 1, next.opening.height > 1, next != viewport, !preview else {
      return
    }
    let old = viewport
    viewport = next
    guard scale > 1, !old.opening.isEmpty else {
      pan = .zero
      return
    }
    if next.size == old.size {
      // The controls moved over the photograph. Keep the same page point
      // under the cursor even if the unobstructed centre has shifted.
      let unchanged = CGPoint(
        x: pan.x + old.center.x - next.center.x,
        y: pan.y + old.center.y - next.center.y)
      pan = unchanged
    } else {
      let extent = paper.full(single).size
      let before = CanvasSpace.fit(
        extent, in: zoomBasis ?? old.opening.size, margin: CanvasSpace.editingMargin)
      zoomBasis = next.opening.size
      let factor =
        CanvasSpace.fit(extent, in: next.opening.size, margin: CanvasSpace.editingMargin) / before
      pan = boundedPan(CGPoint(x: pan.x * factor, y: pan.y * factor), size: next.size)
    }
  }
  func revealSelection() {
    let r = sheet.boundsOf(selected)
    let box = viewport.opening
    guard !r.isNull, box.width > 64, box.height > 64 else {
      resetView()
      return
    }
    let base = CanvasSpace.fit(
      paper.full(single).size, in: box.size, margin: CanvasSpace.editingMargin)
    let factor = min((box.width - 56) / max(1, r.width), (box.height - 56) / max(1, r.height))
    zoomBasis = box.size
    scale = (factor / base).limited(1, 6)
    let center = paper.bounds(single)
    pan = boundedPan(
      CGPoint(x: (center.midX - r.midX) * scale * base, y: (center.midY - r.midY) * scale * base),
      size: viewport.size)
  }
}

// Page navigation is still available when the thumbnails are closed.
struct PageJump: View {
  @ObservedObject var s: Studio
  var compact: Bool = false
  var body: some View {
    HStack(spacing: 0) {
      if !compact {
        Tool("chevron.left", "上一跨页") { s.go(s.i - 1) }.disabled(s.i == 0)
      }
      Menu {
        Button("整书总览", systemImage: "square.grid.2x2") { s.showOverview = true }
        Button(
          s.focusedEditing ? "退出专注并展开页序栏" : s.stripOpen ? "收起页序栏" : "展开页序栏",
          systemImage: "rectangle.bottomthird.inset.filled"
        ) { s.toggleStrip() }
        if !s.sheet.frames.isEmpty && s.crop == nil {
          Menu("本页图框", systemImage: "square.3.layers.3d") {
            ForEach(Array(s.sheet.frames.reversed())) { f in
              Button {
                s.selected = [f.id]
                s.alignTarget = s.single ? .spread : (f.box.midX < s.paper.width ? .left : .right)
                s.revealSelection()
              } label: {
                if s.selected.contains(f.id) {
                  Label(s.fileName(f.key), systemImage: "checkmark")
                } else {
                  Text(s.fileName(f.key))
                }
              }
            }
          }
        }
        Divider()
        Button("添加空白跨页", systemImage: "plus") { s.newSpread() }
        Button("复制当前跨页", systemImage: "plus.square.on.square") { s.newSpread(copy: true) }.disabled(
          s.single)
        Button("删除当前跨页", systemImage: "trash", role: .destructive) { s.deleteSpread() }.disabled(
          s.single)
        Divider()
        ForEach(Array(s.book.sheets.enumerated()), id: \.element.id) { index, _ in
          Button {
            s.go(index)
          } label: {
            if s.i == index {
              Label(s.book.title(index), systemImage: "checkmark")
            } else {
              Text(s.book.title(index))
            }
          }
        }
      } label: {
        HStack(spacing: 5) {
          Text(s.book.title(s.i)).font(.system(size: isTablet ? 14 : 12.5, weight: .semibold))
            .monospacedDigit().lineLimit(1)
          Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
        }.fixedSize().foregroundStyle(Ink.fg).frame(minHeight: isTablet ? 40 : 30)
      }
      #if os(macOS)
        .menuStyle(.borderlessButton).fixedSize()
      #endif
      .menuIndicator(.hidden).accessibilityLabel("跳转页面").accessibilityValue(s.book.title(s.i))
      if !compact {
        Tool("chevron.right", "下一跨页") { s.go(s.i + 1) }.disabled(s.i == s.book.sheets.count - 1)
      }
    }.disabled(s.review != nil)
  }
}
struct ZoomControls: View {
  @ObservedObject var s: Studio
  var compact = false
  var body: some View {
    HStack(spacing: 0) {
      if !compact {
        Tool("minus.magnifyingglass", "缩小画布") { s.zoomViewport(by: 1 / 1.2) }.disabled(
          s.scale <= 0.4)
      }
      Button {
        s.resetView()
      } label: {
        if compact && s.scale == 1 {
          Image(systemName: "viewfinder").frame(width: 34, height: isTablet ? 40 : 28)
        } else {
          Text(abs(s.scale - 1) < 0.001 ? "适合窗口" : String(format: "%.0f%%", s.scale * 100))
            .font(.system(size: isTablet ? 13 : 11, weight: .medium)).monospacedDigit().frame(
              minWidth: 43, minHeight: isTablet ? 40 : 28)
        }
      }.buttonStyle(.plain).help("恢复适合窗口").accessibilityLabel("适合窗口")
      if !compact {
        Tool("plus.magnifyingglass", "放大画布") { s.zoomViewport(by: 1.2) }.disabled(s.scale >= 6)
      }
    }
  }
}
struct FocusButton: View {
  @ObservedObject var s: Studio
  var body: some View {
    Tool(
      s.focusedEditing
        ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
      s.focusedEditing ? "退出专注编辑" : "专注编辑", s.focusedEditing
    ) { s.toggleFocus() }.disabled(s.review != nil)
  }
}
struct StripButton: View {
  @ObservedObject var s: Studio
  var body: some View {
    Tool("rectangle.bottomthird.inset.filled", s.stripOpen ? "收起页序栏" : "展开页序栏", s.stripOpen) {
      s.toggleStrip()
    }.disabled(s.review != nil)
  }
}
struct CropButtons: View {
  @ObservedObject var s: Studio
  let width: CGFloat
  var body: some View {
    HStack(spacing: width < 380 ? 8 : 12) {
      if let r = s.review, width >= 560 {
        Tool("chevron.left", "上一个图框") { s.reviewAt(r.index - 1) }.disabled(r.index == 0)
        Text("\(r.index+1)/\(r.refs.count)").monospacedDigit()
        Tool("chevron.right", "下一个图框") { s.reviewAt(r.index + 1) }.disabled(
          r.index + 1 == r.refs.count)
      }
      Button("取消") { if s.review == nil { s.finishCrop(false) } else { s.endReview(false) } }
        .buttonStyle(.plain)
      Button(s.review == nil ? "完成" : "应用") {
        if s.review == nil { s.finishCrop(true) } else { s.endReview(true) }
      }
      .fontWeight(.semibold).buttonStyle(.borderedProminent).tint(Ink.action)
    }.fixedSize()
  }
}

struct CanvasHeader: View {
  @ObservedObject var s: Studio
  let width: CGFloat
  let needsCropTools: Bool
  var body: some View {
    let small = width < (isTablet ? 470 : 450)
    let combined = width < 390
    let available = width - (needsCropTools ? (combined ? 40 : 92) : 0)
    HStack(spacing: isTablet ? 6 : 8) {
      if s.crop != nil {
        CropRatioTools(
          s: s, compact: available < (isTablet ? 395 : 345),
          showSize: available > (s.review == nil ? 580 : 755),
          showReset: available > (s.review == nil ? 430 : 645)
        )
        .padding(.horizontal, 7)
        .frame(height: PanelHeader.height + (isTablet ? 4 : 6))
        .glassSurface(Capsule())
      } else if s.review == nil {
        HStack(spacing: 4) {
          PageJump(s: s, compact: width < 355 && (s.crop != nil || s.focusedEditing))
          if !s.message.isEmpty && s.crop == nil && !small {
            Text(s.message).font(.caption).foregroundStyle(Ink.red).lineLimit(1).truncationMode(
              .middle
            )
            .help(s.message)
          } else if s.crop == nil && width > 590 {
            if let f = s.selectedFrame {
              Text(String(format: "%.1f × %.1f mm", f.box.width, f.box.height)).monospacedDigit()
                .font(
                  .caption
                ).foregroundStyle(Ink.sub)
            } else {
              Text(String(format: "%.0f × %.0f mm", s.paper.bounds(s.single).width, s.paper.height))
                .font(.caption).foregroundStyle(Ink.sub)
            }
          }
        }.padding(.horizontal, !s.message.isEmpty && !small || width > 590 ? 10 : 3)
          .frame(height: PanelHeader.height + (isTablet ? 4 : 6))
          .glassSurface(Capsule())
      }
      Spacer(minLength: 0)
      HStack(spacing: 2) {
        if s.focusedEditing && s.crop == nil && width > (isTablet ? 755 : 620) {
          Tool("arrow.uturn.backward", "撤销") { s.history(false) }.disabled(s.undo.isEmpty)
          Tool("arrow.uturn.forward", "重做") { s.history(true) }.disabled(s.redo.isEmpty)
          Tool("rectangle.dashed", "辅助线", s.paper.guides) { s.toggle(\.guides) }
        }
        if s.crop != nil {
          if needsCropTools {
            if combined {
              Menu {
                Toggle("版面网格", isOn: s.guideSwitch(\.grid))
                Toggle("智能吸附", isOn: s.guideSwitch(\.snap))
                GridPresetMenu(s: s)
              } label: {
                Image(systemName: s.paper.gridPreset?.symbol ?? "grid")
                  .font(.system(size: 17, weight: .medium))
                  .foregroundStyle(s.paper.showsGrid ? Ink.red : Ink.fg)
                  .frame(width: 34, height: 40)
              }.menuIndicator(.hidden).accessibilityLabel("网格与吸附")
            } else {
              GridSnapButtons(s: s)
              Divider().frame(height: 18).padding(.horizontal, 4)
            }
          }
          CropButtons(s: s, width: available)
        } else {
          #if os(iOS)
            if width > (s.focusedEditing ? 488 : 425) {
              Tool("checkmark.circle", "多选", s.multiSelect) {
                s.multiSelect.toggle()
                if !s.multiSelect && s.selected.count > 1 { s.selected = [] }
              }
            }
          #endif
          if let f = s.selectedFrame, s.selected.count == 1 {
            if width > (s.focusedEditing ? 440 : 390) {
              Tool(f.ratioLocked ? "lock.fill" : "lock.open", "锁定纵横比", f.ratioLocked) {
                s.changeSelected { $0.ratioLocked.toggle() }
              }
              Tool("crop", "裁切照片") { s.startCrop() }
            }
            FrameActions(s: s)
          }
          if width > 370 || s.selected.isEmpty || s.scale != 1 {
            ZoomControls(s: s, compact: small || (isTablet && width < 630))
          }
        }
        if s.focusedEditing && s.crop == nil { FocusButton(s: s) }
      }.padding(.horizontal, s.crop == nil ? 4 : 10)
        .frame(height: PanelHeader.height + (isTablet ? 4 : 6))
        .glassSurface(Capsule())
    }.frame(height: PanelHeader.height + (isTablet ? 4 : 6))
  }
}

struct FrameActions: View {
  @ObservedObject var s: Studio
  var body: some View {
    Menu {
      if let f = s.selectedFrame {
        Button("定位所选图框", systemImage: "scope") { s.revealSelection() }
        Button(f.ratioLocked ? "解锁纵横比" : "锁定纵横比", systemImage: f.ratioLocked ? "lock.open" : "lock")
        { s.changeSelected { $0.ratioLocked.toggle() } }
        Button("调整裁切", systemImage: "crop") { s.startCrop() }
        Divider()
        if !s.single {
          Button("左页居中") { s.centerSelection(on: 0) }
          Button("右页居中") { s.centerSelection(on: 1) }
        }
        Button(s.single ? "本页居中" : "跨页居中") { s.centerSelection(on: nil) }
        Divider()
        if !s.single {
          Button("左页满版") { s.fillPage(0) }
          Button("右页满版") { s.fillPage(1) }
        }
        Button(s.single ? "单页满版" : "跨页满版") { s.fillPage(nil) }
        Button("原比例完整显示") { s.changeSelected { $0.reset(true) } }
        Divider()
        Button("置于顶层", systemImage: "square.3.layers.3d.top.filled") { s.layer(true) }
        Button("置于底层", systemImage: "square.3.layers.3d.bottom.filled") { s.layer(false) }
        Button("复制图框", systemImage: "plus.square.on.square") {
          s.copySelection()
          s.pasteSelection()
        }
        Button("删除图框", systemImage: "trash", role: .destructive) { s.removeSelected() }
      }
    } label: {
      Image(systemName: "ellipsis.circle").font(.system(size: isTablet ? 18 : 15)).frame(
        width: isTablet ? 38 : 26, height: isTablet ? 40 : 28)
    }.inlineChoice().menuIndicator(.hidden).accessibilityLabel("图框操作")
  }
}

// Only this invisible marker participates in the controls' layout. Resolve
// it in the full-window background so the paper can slide behind every tool.
private struct FitOpening: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = nextValue() ?? value
  }
}
extension View {
  @MainActor func overCanvas(_ studio: Studio) -> some View {
    backgroundPreferenceValue(FitOpening.self) { marker in
      GeometryReader { full in
        let view = CanvasViewport(size: full.size, opening: marker.map { full[$0] })
        BoardStage(s: studio, view: view)
      }
      .ignoresSafeArea(.container)
    }
  }
}
private struct BoardStage: View {
  @ObservedObject var s: Studio
  let view: CanvasViewport
  @State var targeted = false
  var body: some View {
    Board(s: s)
      .frame(width: view.size.width, height: view.size.height)
      .contentShape(Rectangle())
      #if os(macOS)
        .onDrop(of: [UTType.plainText], isTargeted: $targeted) { providers, location in
          guard let first = providers.first else { return false }
          return PhotoDrop.accept(
            first, at: CanvasSpace(view.size, s, false, s.i).page(location), in: s)
        }
      #endif
      .overlay {
        if s.sheet.frames.isEmpty && s.scale <= 1 {
          Group {
            if s.book.original.isEmpty {
              Button {
                s.chooseFolder(edit: false)
              } label: {
                Label("连接原片文件夹", systemImage: "folder.badge.plus").padding(13)
                  .glassSurface(Capsule(), interactive: true)
              }.buttonStyle(.plain)
            } else {
              Text("按住预览，双击或拖入添加").font(.callout)
                .foregroundStyle(Color(white: 0.32)).padding(9)
                .background(Color.white.opacity(0.88), in: Capsule()).allowsHitTesting(false)
            }
          }.position(view.center)
        }
      }
      .overlay {
        if targeted { Rectangle().strokeBorder(Ink.red, lineWidth: 2).allowsHitTesting(false) }
      }
      .onChange(of: view, initial: true) { _, area in s.resizeViewport(area) }
  }
}
struct Workbench: View {
  @ObservedObject var s: Studio
  let plan: WorkbenchPlan
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: plan.gap) {
        if plan.library && !plan.below { Library(s: s) }
        GeometryReader { col in
          VStack(spacing: 0) {
            CanvasHeader(
              s: s, width: col.size.width,
              needsCropTools: plan.focus || (isTablet ? plan.width <= 800 : s.review != nil)
            )
            .padding(
              .top,
              !plan.below && (plan.library || plan.inspector)
                ? PanelHeader.inset - (isTablet ? 2 : 3) : 0)
            if !s.message.isEmpty && col.size.width <= 470 && s.crop == nil {
              Text(s.message).foregroundStyle(Ink.red).font(.caption).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 3).glassSurface(Capsule())
                .allowsHitTesting(false)
            }
            Color.clear.allowsHitTesting(false)
              .anchorPreference(key: FitOpening.self, value: .bounds) { $0 }
              .overlay(alignment: .bottomLeading) {
                if plan.focus || (isTablet && plan.width < 1000) {
                  DPIButton(s: s, overlay: true).padding(.bottom, 4)
                    .allowsHitTesting(false)
                }
              }
            if plan.strip {
              PageStrip(
                s: s,
                metrics: StripMetrics(
                  book: s.book, available: col.size.width, tablet: isTablet, short: plan.short)
              )
              .transition(.opacity)
            }
          }.frame(width: col.size.width, height: col.size.height)
        }
        if plan.inspector && !plan.below { Inspector(s: s) }
      }
      if plan.below && (plan.library || plan.inspector) {
        Group {
          if plan.library { PhotoShelf(s: s) }
          if plan.inspector { Inspector(s: s, wide: true, twoColumns: plan.width >= 600) }
        }.frame(height: plan.panelHeight).padding(.top, plan.gap)
      }
    }
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: plan.strip)
    .sheet(isPresented: $s.showOverview) { Overview(s: s) }
  }
}

// In portrait and Split View, use the free space below the spread; never lay
// a fixed-width drawer on top of the page or capture its touch targets.
struct PhotoShelf: View {
  @ObservedObject var s: Studio
  var body: some View {
    GeometryReader { g in
      let inline = g.size.height < 138
      // Keep the same search field (and keyboard focus) across the size change.
      let layout =
        inline ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 4))
      let ids = s.filtered
      layout {
        HStack(spacing: inline ? 4 : 7) {
          Menu {
            if inline {
              Picker("筛选", selection: $s.filter) {
                ForEach(LibraryFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
              }
              Divider()
            }
            Button("选择原片文件夹…") { s.chooseFolder(edit: false) }
            Button("选择精修文件夹…") { s.chooseFolder(edit: true) }
            Button("刷新") { s.scan(show: true) }
          } label: {
            if inline {
              Image(systemName: "line.3.horizontal.decrease.circle").frame(width: 28, height: 40)
            } else {
              Label("\(ids.count)", systemImage: "photo.on.rectangle")
            }
          }.fixedSize().accessibilityLabel("照片目录与筛选")
          HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.sub)
            TextField(inline ? "搜索" : "搜索照片", text: $s.search).textFieldStyle(.plain).lineLimit(1)
            if !s.search.isEmpty {
              Button {
                s.search = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
              }
            }
          }.padding(.horizontal, 9).frame(height: 33).background(Ink.light, in: Capsule())
          if !inline {
            Menu {
              Picker("筛选", selection: $s.filter) {
                ForEach(LibraryFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
              }
            } label: {
              Image(systemName: "line.3.horizontal.decrease.circle")
              if g.size.width > 520 { Text(s.filter.rawValue) }
            }.accessibilityLabel("筛选照片")
          }
          Tool("chevron.down", "收起照片") { s.showLibrary = false }
        }.padding(.horizontal, inline ? 6 : 12).font(.callout)
          .frame(width: inline ? min(236, max(176, g.size.width * 0.57)) : nil)
        if ids.isEmpty {
          Spacer()
          Button(s.book.original.isEmpty ? (inline ? "选原片" : "选择原片目录") : "重置筛选") {
            if s.book.original.isEmpty {
              s.chooseFolder(edit: false)
            } else {
              s.filter = .all
              s.search = ""
            }
          }
          Spacer()
        } else {
          let rows = g.size.height >= 252 ? 2 : 1
          let h =
            inline
            ? max(30, g.size.height - 38) : max(38, (g.size.height - 58) / CGFloat(rows) - 32)
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: Array(repeating: GridItem(.fixed(h + 28)), count: rows), spacing: 11) {
              ForEach(ids, id: \.self) { key in
                PhotoTile(s: s, key: key, tileHeight: h, shelf: true).frame(
                  width: max(74, h * 0.98))
              }
            }.padding(.horizontal, inline ? 6 : 12)
          }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
      }.frame(width: g.size.width, height: g.size.height).clipped()
    }.paletteSurface().disabled(s.review != nil)
  }
}

/// Keep the exit button in the gutter, including on near-square windows.
struct ReadingView: View {
  @ObservedObject var s: Studio
  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let trim = s.paper.bounds(s.single)
      let gutter: CGFloat = isTablet ? 56 : 43
      let sideFit = (size.width - 2 * gutter) / trim.width
      let verticalFit = (size.height - 2 * gutter) / trim.height
      let inset: CGFloat = isTablet ? 10 : 18
      let horizontal = sideFit >= verticalFit
      let dx: CGFloat = horizontal ? max(0, gutter - inset) : 0
      let dy: CGFloat = horizontal ? 0 : max(0, gutter - inset)
      ZStack(alignment: .topTrailing) {
        Board(s: s).padding(.horizontal, dx).padding(.vertical, dy)
          .frame(width: size.width, height: size.height)
        ExitPreview { s.togglePreview() }
      }.background(Color(white: 0.08))
    }
  }
}
