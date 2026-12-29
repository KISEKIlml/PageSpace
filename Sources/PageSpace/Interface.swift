import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
  import AppKit
#endif

#if os(iOS)
  let isTablet = true
#else
  let isTablet = false
#endif
struct Tool: View {
  var icon: String
  var label: String
  var selected: Bool
  var action: () -> Void
  @State var hover = false
  init(_ icon: String, _ label: String, _ selected: Bool = false, _ action: @escaping () -> Void) {
    self.icon = icon
    self.label = label
    self.selected = selected
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: isTablet ? 17 : 14, weight: .medium)).frame(
        width: isTablet ? 40 : 30, height: isTablet ? 42 : 30
      )
      .foregroundStyle(selected ? Ink.red : Ink.fg)
      .background(
        selected ? Ink.tint : (hover ? Ink.line : .clear), in: Circle().inset(by: isTablet ? 2 : 1)
      )
      .contentShape(Rectangle())
    }.buttonStyle(.plain).help(label).accessibilityLabel(label).accessibilityAddTraits(
      selected ? .isSelected : []
    ).onHover { hover = $0 }
  }
}
// The header, crop inspector and compact menu share the same paper settings.
extension Studio {
  func guideSwitch(_ property: WritableKeyPath<Paper, Bool>) -> Binding<Bool> {
    let value: @MainActor @Sendable () -> Bool = {
      property == \Paper.grid ? self.paper.showsGrid : self.paper[keyPath: property]
    }
    return Binding(
      get: value,
      set: { requested in
        if requested != value() { self.toggle(property) }
      })
  }
}

struct GridPresetMenu: View {
  @ObservedObject var s: Studio
  var body: some View {
    Section("每页网格") {
      ForEach(GridPreset.allCases, id: \.self) { preset in
        Button(preset.title, systemImage: preset.symbol) { s.setPageGrid(preset) }
          .disabled(s.review != nil)
      }
    }
    if s.crop != nil {
      Section("裁切构图线") {
        ForEach(GridPreset.allCases, id: \.self) { preset in
          Button(preset.title, systemImage: preset.symbol) { s.setCompositionGrid(preset) }
        }
      }
    }
  }
}

struct GridSnapButtons: View {
  @ObservedObject var s: Studio
  var body: some View {
    Tool(s.paper.gridPreset?.symbol ?? "grid", isTablet ? "版面网格" : "版面网格  ⇧G", s.paper.showsGrid) {
      s.toggle(\.grid)
    }.contextMenu { GridPresetMenu(s: s) }
    Tool("dot.squareshape.split.2x2", isTablet ? "智能吸附" : "智能吸附  S", s.paper.snap) {
      s.toggle(\.snap)
    }
  }
}
struct ActionLabel: View {
  var text: String
  var symbol: String
  var prominent = false
  var body: some View {
    Label(text, systemImage: symbol).font(.system(size: 12.5, weight: .medium)).fixedSize()
      .padding(.horizontal, 14).frame(height: 36)
      .foregroundStyle(prominent ? Color.white : Ink.fg)
      .contentShape(Capsule())
      .glassSurface(Capsule(), interactive: true, prominent: prominent)
  }
}
#if os(macOS)
  struct TopBar: View {
    @ObservedObject var s: Studio
    let plan: WorkbenchPlan
    @State private var events = false
    var projectWidth: CGFloat {
      min(
        213,
        ceil(
          (s.name as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold)
          ]).width) + 38)
    }
    var body: some View {
      HStack(spacing: plan.gap) {
        HStack(spacing: 6) {
          Image(systemName: "book.pages").font(.system(size: 19, weight: .medium)).foregroundStyle(
            Ink.red)
          Menu {
            Button("新建样书…") { s.newBook() }
            Button("打开工程…") { s.openPanel() }
            Divider()
            Button("保存") { s.saveCommand() }
            Button("另存为…") { s.saveAs() }
            Button("全书 DPI 检查…") { s.openDPI() }
            Button("导出无路径工程副本…") { s.exportPortableCopy() }
            if let path = s.path {
              Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([path]) }
            }
          } label: {
            HStack(spacing: 7) {
              Text(s.name).lineLimit(1).truncationMode(.middle).font(
                .system(size: 15, weight: .semibold))
              Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Ink.sub)
            }.frame(maxWidth: 212, alignment: .leading)
          }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(
            width: min(projectWidth, max(72, plan.width - 872)), alignment: .leading
          ).disabled(s.review != nil)
          Text(s.saveState)
            .font(.system(size: 11)).foregroundStyle(s.status.isEmpty ? Ink.sub : Ink.red)
            .lineLimit(
              1)
        }.padding(.horizontal, 12).frame(height: 36).glassSurface(Capsule())
        Spacer(minLength: 0)
        ToolGlassGroup {
          HStack(spacing: plan.gap) {
            HStack(spacing: 1) {
              Tool("arrow.uturn.backward", "撤销  ⌘Z") { s.history(false) }.disabled(s.undo.isEmpty)
              Tool("arrow.uturn.forward", "重做  ⇧⌘Z") { s.history(true) }.disabled(s.redo.isEmpty)
            }.padding(3).glassSurface(Capsule()).disabled(s.review != nil)
            HStack(spacing: 2) {
              Tool("sidebar.left", "素材栏", plan.library) { s.switchPanel(.library, plan) }
              StripButton(s: s)
              Tool("rectangle.dashed", "辅助线  G", s.paper.guides) { s.toggle(\.guides) }
              GridSnapButtons(s: s)
              Tool("sidebar.right", "检查器", plan.inspector) { s.switchPanel(.inspector, plan) }
              FocusButton(s: s)
              Tool("clock.arrow.circlepath", "换图记录") { events.toggle() }.popover(
                isPresented: $events, arrowEdge: .bottom
              ) { eventList }
            }.padding(3).glassSurface(Capsule()).disabled(s.review != nil)
            AppearanceMenu()
            DPIButton(s: s)
            Button {
              s.togglePreview()
            } label: {
              ActionLabel(text: "翻阅", symbol: "play")
            }.disabled(s.review != nil).help("无干扰翻阅  空格键")
            Button {
              s.export()
            } label: {
              ActionLabel(
                text: s.exporting ? "导出中" : "导出 PDF", symbol: "square.and.arrow.up", prominent: true
              )
            }
            .disabled(s.exporting || s.review != nil)
          }
        }
      }.buttonStyle(.plain).frame(height: 36)
    }
    var eventList: some View {
      VStack(alignment: .leading, spacing: 12) {
        Text("本次打开后的精修更新").font(.headline)
        if s.log.isEmpty {
          Text("检测到同名精修图后，相关页码会显示在这里。").foregroundStyle(Ink.sub)
        } else {
          ScrollView {
            ForEach(s.log) { entry in
              ForEach(entry.keys, id: \.self) { key in
                Button {
                  events = false
                  s.jump(key)
                } label: {
                  HStack {
                    Text(entry.date, style: .time)
                    Text(s.fileName(key))
                    Spacer()
                    Text(s.book.pages(key)).foregroundStyle(Ink.red)
                  }
                }.buttonStyle(.plain)
              }
            }
          }.frame(maxHeight: 220)
        }
      }.padding(16).frame(width: 310).foregroundStyle(Ink.fg)
    }
  }
#endif
struct PhotoActions: View {
  @ObservedObject var s: Studio
  var key: Key
  var body: some View {
    Button("快速预览", systemImage: "eye") { s.openPhotoLook(key) }
    if s.selected.count == 1, let selected = s.selectedFrame, selected.key != key,
      s.source(key) != nil, s.crop == nil, !s.locked
    {
      Button("替换所选图框的照片", systemImage: "arrow.triangle.2.circlepath") {
        s.replaceSelected(with: key)
      }
      Divider()
    }
    if s.choices[key]?.health == .review { Button("逐框检查新版…") { s.beginReview(key) } }
    if s.choices[key]?.health == .download { Button("从 iCloud 下载") { s.download(key) } }
    if !s.book.usage(key).isEmpty {
      Menu("前往使用页") {
        ForEach(s.book.usage(key), id: \.self) { j in
          Button(s.book.title(j)) {
            s.jump(key, to: j)
          }
        }
      }
    }
    #if os(macOS)
      Button("在访达中显示") { s.locate(key) }
    #endif
    Divider()
    Button("自动匹配精修图") { s.pin(key, original: false) }
    Button("固定使用原片") { s.pin(key, original: true) }
    if let files = s.listing.files[key], files.count > 1 {
      Menu("指定版本") {
        ForEach(files, id: \.self) { f in
          Button((f.edit ? "精修 / " : "原片 / ") + f.file) { s.pin(key, original: !f.edit, choice: f) }
        }
      }
    }
  }
}
// The background fixes the cell size. A decoded image changes only the
// overlay, never the grid's row heights or its scroll anchor.
struct PhotoThumbnail: View {
  @ObservedObject var s: Studio
  let key: Key
  var mode: ContentMode = .fit
  @State private var visible = false

  var body: some View {
    Color.clear.overlay {
      let icon = s.choices[key]?.health == .download ? "icloud.and.arrow.down" : "photo"
      if visible, let source = s.source(key) {
        Pixels(bitmap: s.pool.bitmap(source, book: s.book, large: false), mode: mode, icon: icon)
      } else {
        Image(systemName: icon).foregroundStyle(.secondary)
      }
    }
    .clipped()
    .transaction { $0.animation = nil }
    .onAppear { visible = true }
    .onDisappear { visible = false }
  }

  private struct Pixels: View {
    @ObservedObject var bitmap: PreviewBitmap
    let mode: ContentMode
    let icon: String
    var body: some View {
      if let image = bitmap.image {
        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: mode)
      } else {
        Image(systemName: icon).foregroundStyle(.secondary)
      }
    }
  }
}

struct PhotoTile: View {
  @ObservedObject var s: Studio
  let key: Key
  static let standardHeight: CGFloat = 112
  static func captionHeight(shelf: Bool) -> CGFloat { isTablet ? (shelf ? 28 : 32) : 24 }
  var tileHeight = PhotoTile.standardHeight
  var shelf = false
  @State var hover = false
  @ViewBuilder private var artwork: some View {
    PhotoThumbnail(s: s, key: key)
      .frame(maxWidth: .infinity).frame(height: tileHeight)
      .background(Ink.light)
      .clipShape(RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
      .overlay { PhotoPressSurface(s: s, key: key).id(key) }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(s.fileName(key) + " " + (s.choices[key]?.health.rawValue ?? ""))
      .accessibilityValue(s.book.pages(key))
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { s.openPhotoLook(key) }
      .accessibilityAction(named: "加入当前版面") { s.add(key) }
      .accessibilityAction(named: "快速预览") { s.openPhotoLook(key) }
  }
  var body: some View {
    let usage = s.book.usage(key)
    let health = s.choices[key]?.health ?? .normal
    let focused = s.selectedFrame?.key == key
    VStack(alignment: .leading, spacing: 0) {
      artwork
        .overlay(alignment: .top) {
          // Reserve the actual menu width before fitting a potentially long
          // list of page numbers. Keep the complete list in the photo menu.
          HStack(alignment: .top, spacing: 3) {
            if !usage.isEmpty {
              let pages = s.book.pages(key)
              ViewThatFits(in: .horizontal) {
                Text(pages).fixedSize()
                Text(
                  "\(usage.reduce(0) { $0 + s.book.sheets[$1].frames.filter { $0.key == key }.count }) 处"
                )
                .lineLimit(1)
              }
              .font(.system(size: 10, weight: .medium)).monospacedDigit()
              .padding(.horizontal, 5).padding(.vertical, 3)
              .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 4))
              .foregroundStyle(.white).allowsHitTesting(false)
            }
            Spacer(minLength: 0)
            if hover || (health.warning && health != .download) || isTablet {
              Menu {
                #if os(iOS)
                  Button("加入当前版面", systemImage: "plus") { s.add(key) }
                    .disabled(s.crop != nil)
                #endif
                PhotoActions(s: s, key: key)
              } label: {
                Image(
                  systemName: health.warning && health != .download
                    ? "exclamationmark.circle.fill" : "ellipsis.circle.fill"
                )
                .symbolRenderingMode(.palette).foregroundStyle(
                  .white,
                  health.warning && health != .download ? Ink.warning : Color.black.opacity(0.65)
                ).font(.system(size: 18))
              }.fixedSize().menuIndicator(.hidden).accessibilityLabel("照片操作 " + s.fileName(key))
            }
          }.padding(4)
        }.overlay(
          RoundedRectangle(cornerRadius: 6).stroke(
            focused ? Ink.red : hover ? Ink.sub.opacity(0.6) : Ink.line,
            lineWidth: focused ? 2 : 0.55
          ).allowsHitTesting(false)
        )
        .overlay(alignment: .bottomLeading) {
          if health.warning && health != .download && !shelf {
            Text(health.rawValue).font(.caption).lineLimit(1).foregroundStyle(.white)
              .padding(.horizontal, 5).padding(.vertical, 3)
              .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
              .padding(4).allowsHitTesting(false)
          }
        }
      Button {
        s.openPhotoLook(key)
      } label: {
        HStack(spacing: 3) {
          Text(s.fileName(key)).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 0)
          if health == .edit {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundStyle(
              Color.teal)
          }
          if health == .fixed {
            Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Ink.sub)
          }
          Image(systemName: "eye").font(.system(size: isTablet ? 14 : 12, weight: .medium))
            .foregroundStyle(hover || focused ? Ink.red : Ink.fg)
        }.frame(maxWidth: .infinity).frame(height: Self.captionHeight(shelf: shelf))
          .foregroundStyle(focused ? Ink.red : Ink.sub).contentShape(Rectangle())
      }.buttonStyle(.plain)
        .accessibilityLabel("快速预览 " + s.fileName(key))
        .help("快速预览 " + s.fileName(key))
        .onDrag { PhotoDrop.provider(key) }
    }.contentShape(Rectangle()).onHover { inside in
      hover = inside
      if inside && s.photoLook == nil {
        s.hoveredPhoto = key
      } else if s.hoveredPhoto == key {
        s.hoveredPhoto = nil
      }
    }.onDisappear { if s.hoveredPhoto == key { s.hoveredPhoto = nil } }
      .task(id: health) {
        guard health == .download else { return }
        do { try await Task.sleep(nanoseconds: 550_000_000) } catch { return }
        if !Task.isCancelled { s.fetchVisible(key) }
      }
      #if os(macOS)
        .contextMenu {
          Button("加入当前版面") { s.add(key) }
          PhotoActions(s: s, key: key)
        }
      #endif
      .help(
        s.fileName(key) + " · " + health.rawValue
          + (isTablet ? "  按住预览，松开收起，双击或拖入画布添加" : "  按住预览，松开收起，双击或拖动添加，空格打开完整预览"))
  }
}
struct Library: View {
  @ObservedObject var s: Studio
  func folder(_ editing: Bool) -> some View {
    let p = editing ? s.book.edited : s.book.original
    return Button {
      s.chooseFolder(edit: editing)
    } label: {
      HStack(spacing: 7) {
        Image(systemName: editing ? "wand.and.stars" : "folder").frame(width: 16).foregroundStyle(
          Ink.sub)
        Text(editing ? "精修" : "原片").foregroundStyle(Ink.sub)
        Text(p.isEmpty ? "选择文件夹" : (p as NSString).lastPathComponent).lineLimit(1).truncationMode(
          .middle)
        Spacer(minLength: 0)
        Image(
          systemName: s.listing.unreadable.contains(p)
            ? "exclamationmark.triangle.fill" : "chevron.right"
        )
        .foregroundStyle(s.listing.unreadable.contains(p) ? Ink.red : Ink.sub).font(.caption)
      }.contentShape(Rectangle()).frame(height: isTablet ? 38 : 22)
    }.buttonStyle(.plain).help(p.isEmpty ? "选择文件夹" : p)
  }
  var body: some View {
    let ids = s.filtered
    VStack(spacing: 0) {
      VStack(spacing: 10) {
        HStack(spacing: 7) {
          Text("照片").font(.system(size: 15, weight: .semibold))
          Text(String(ids.count)).font(.system(size: 12, weight: .medium)).monospacedDigit()
            .foregroundStyle(Ink.sub)
          Spacer()
          if s.scanning { ProgressView().controlSize(.small) }
          Tool("arrow.clockwise", "重新检查文件") { s.scan(show: true) }
          Tool("xmark", "收起照片") { s.showLibrary = false }
        }.frame(height: PanelHeader.height)
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass").foregroundStyle(Ink.sub)
          TextField("搜索文件名", text: $s.search).textFieldStyle(.plain)
          if !s.search.isEmpty {
            Button {
              s.search = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain)
          }
        }.padding(.horizontal, 9).frame(height: isTablet ? 39 : 29).background(
          Ink.light, in: RoundedRectangle(cornerRadius: 7))
        HStack {
          Menu {
            ForEach(LibraryFilter.allCases, id: \.self) { v in
              Button {
                s.filter = v
              } label: {
                if s.filter == v {
                  Label(v.rawValue, systemImage: "checkmark")
                } else {
                  Text(v.rawValue)
                }
              }
            }
          } label: {
            Label(s.filter.rawValue, systemImage: "line.3.horizontal.decrease.circle")
          }
          .inlineChoice()
          Spacer()
          Text("已用 \(s.book.keys.count)").foregroundStyle(Ink.sub).font(.caption)
        }
      }.padding(.horizontal, 14).padding(.top, PanelHeader.inset).padding(.bottom, 13)
      if ids.isEmpty {
        Spacer()
        Text(s.scanning ? "正在读取照片…" : s.book.original.isEmpty ? "从一个原片文件夹开始" : "没有匹配的照片")
          .foregroundStyle(Ink.sub)
        if s.book.original.isEmpty {
          Button("选择原片目录…") { s.chooseFolder(edit: false) }.padding(.top, 10)
        }
        Spacer()
      } else {
        // A lazy grid can revise its estimate by a row gap on the first
        // refresh after scrolling. The two-column tiles have fixed heights.
        let spacing: CGFloat = 14
        let rowHeight = PhotoTile.standardHeight + PhotoTile.captionHeight(shelf: false) + spacing
        let rows = (ids.count + 1) / 2
        ScrollView {
          LazyVGrid(
            columns: [
              GridItem(.flexible(minimum: 0), spacing: 10), GridItem(.flexible(minimum: 0)),
            ], spacing: spacing
          ) {
            ForEach(ids, id: \.self) { k in PhotoTile(s: s, key: k) }
          }
          .padding(.horizontal, 14)
          .frame(height: CGFloat(rows) * rowHeight, alignment: .top)
        }
      }
      Divider()
      VStack(spacing: 4) {
        folder(false)
        folder(true)
      }.padding(.vertical, 10).padding(.horizontal, 14).font(.system(size: 12))
    }.frame(width: isTablet ? 210 : 232).paletteSurface().disabled(s.review != nil)
  }
}
