import SwiftUI

struct MM: View {
  var label: String
  var value: CGFloat
  var set: (CGFloat) -> Void
  @State private var text = ""
  @FocusState var focus: Bool
  init(_ label: String, _ value: CGFloat, _ set: @escaping (CGFloat) -> Void) {
    self.label = label
    self.value = value
    self.set = set
  }
  func commit() {
    if let n = Double(text), n.isFinite, abs(n) < 10000, abs(CGFloat(n) - value) > 0.0001 {
      set(CGFloat(n))
    }
  }
  var number: String {
    String(format: "%.2f", value).replacingOccurrences(
      of: "\\.?0+$", with: "", options: .regularExpression)
  }
  var body: some View {
    HStack(spacing: 4) {
      Text(label).foregroundStyle(Ink.sub).fixedSize()
      TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing)
        .monospacedDigit().focused($focus)
        #if os(iOS)
          .keyboardType(.numbersAndPunctuation)
          .submitLabel(.done)
        #endif
        .onSubmit { focus = false }
        .onChange(of: focus) { _, on in
          if !on {
            commit()
            text = number
          }
        }
        .onChange(of: number, initial: true) { _, v in if !focus { text = v } }
        .accessibilityLabel(label)
    }.padding(.horizontal, 8).frame(height: isTablet ? 40 : 29).background(
      Ink.light, in: RoundedRectangle(cornerRadius: 6))
  }
}
struct Inspector: View {
  @ObservedObject var s: Studio
  var wide = false
  var twoColumns = false

  @ViewBuilder
  func columns<A: View, B: View>(@ViewBuilder _ first: () -> A, @ViewBuilder second: () -> B)
    -> some View
  {
    if twoColumns {
      HStack(alignment: .top, spacing: 16) {
        VStack(alignment: .leading, spacing: 10) { first() }.frame(maxWidth: .infinity)
        Divider()
        VStack(alignment: .leading, spacing: 10) { second() }.frame(maxWidth: .infinity)
      }
    } else {
      first()
      Divider()
      second()
    }
  }
  func cap(_ name: String, _ unit: String = "") -> some View {
    HStack {
      Text(name).font(.system(size: 13, weight: .semibold))
      Spacer()
      Text(unit).font(.system(size: 11)).foregroundStyle(Ink.sub)
    }
  }
  func row(_ label: String, _ k: WritableKeyPath<Paper, Bool>) -> some View {
    HStack {
      Text(label)
      Spacer()
      Toggle(label, isOn: s.guideSwitch(k))
        .labelsHidden().toggleStyle(.switch).controlSize(.small)
    }.contentShape(Rectangle())
  }
  func mm(_ label: String, _ k: WritableKeyPath<Paper, CGFloat>) -> some View {
    MM(label, s.paper[keyPath: k]) { n in s.setPaper(k, n) }
  }
  func gridChoices(_ current: GridPreset?, apply: @escaping (GridPreset) -> Void) -> some View {
    HStack(spacing: 6) {
      ForEach(GridPreset.allCases, id: \.self) { preset in
        let active = current == preset
        Button {
          apply(preset)
        } label: {
          HStack(spacing: 5) {
            Image(systemName: preset.symbol)
            Text(preset.title)
          }
          .font(.system(size: isTablet ? 14 : 12, weight: active ? .semibold : .regular))
          .foregroundStyle(active ? Ink.red : Ink.fg)
          .frame(maxWidth: .infinity).frame(height: isTablet ? 40 : 29)
          .background(active ? Ink.tint : Ink.light, in: RoundedRectangle(cornerRadius: 7))
          .contentShape(Rectangle())
        }.buttonStyle(.plain)
          .accessibilityLabel(preset.title)
          .accessibilityAddTraits(active ? .isSelected : [])
      }
    }
  }
  func step(_ title: String, _ k: WritableKeyPath<Paper, Int>) -> some View {
    HStack {
      Text(title).foregroundStyle(Ink.sub)
      Spacer()
      Text(String(s.paper[keyPath: k])).monospacedDigit()
      Stepper(
        "",
        value: Binding(
          get: { s.paper[keyPath: k] },
          set: { v in
            var p = s.paper
            p[keyPath: k] = v
            s.commit { $0.changePaper(p) }
          }), in: 1...24
      ).labelsHidden()
    }.padding(.horizontal, 6).frame(height: 29).background(
      Ink.light, in: RoundedRectangle(cornerRadius: 6))
  }
  func preset(_ title: String, _ w: CGFloat, _ h: CGFloat) -> some View {
    Button(title) {
      var p = s.paper
      p.width = w
      p.height = h
      s.commit { $0.changePaper(p) }
    }
  }
  var paper: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Text("版面设置").font(.system(size: 15, weight: .semibold))
        Spacer()
        Menu {
          preset("A5   148 × 210", 148, 210)
          preset("B5   182 × 257", 182, 257)
          preset("A4   210 × 297", 210, 297)
          preset("方形   200 × 200", 200, 200)
          Button("宽高互换") {
            var p = s.paper
            let w = p.width
            p.width = p.height
            p.height = w
            s.commit { $0.changePaper(p) }
          }
        } label: {
          Text("开本").foregroundStyle(Ink.red)
        }.inlineChoice()
        Tool("xmark", "收起检查器") { s.showInspector = false }
      }.frame(height: PanelHeader.height)
      Divider()
      columns {
        cap("单页尺寸", "mm")
        HStack {
          mm("宽", \.width)
          mm("高", \.height)
        }
        HStack {
          mm("出血", \.bleed)
          mm("安全", \.margin)
        }
        mm("中缝每侧遮挡", \.binding)
        cap("辅助线", "G")
        row("裁切和出血线", \.trim)
        row("安全边距", \.safe)
        row("中缝和遮挡区", \.seam)
      } second: {
        cap("网格", "每页")
        row("显示网格", \.grid)
        gridChoices(s.paper.gridPreset, apply: s.setPageGrid)
        if isTablet {
          step("列", \.cols)
          step("行", \.rows)
        } else {
          HStack {
            step("列", \.cols)
            step("行", \.rows)
          }
        }
        mm("网格间距  mm", \.gap)
        row("智能吸附", \.snap)
        if !s.paper.guides { Button("显示全部已启用的辅助线") { s.toggle(\.guides) } }
      }
      Divider().padding(.vertical, 3)
      Text("按住素材预览，松开收起。双击或拖入画布添加。拖动手柄缩放，双击画布上的照片调整取景。")
        .foregroundStyle(Ink.sub).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
    }
  }
  func control(_ text: String, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      Text(text).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(
        height: isTablet ? 40 : 29
      )
      .background(Ink.light, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
  var cropControls: some View {
    VStack(alignment: .leading, spacing: 12) {
      cap("裁切范围", s.cropAspect == .free ? "自由" : "已锁定")
      CropRatioTools(s: s).frame(maxWidth: .infinity).background(
        Ink.light, in: RoundedRectangle(cornerRadius: 9))
      if let f = s.selectedFrame {
        Text(String(format: "%.2f × %.2f mm", f.box.width, f.box.height))
          .foregroundStyle(Ink.sub).monospacedDigit().font(.caption)
      }
      HStack(spacing: 12) {
        row("版面网格", \.grid)
        Divider().frame(height: 20)
        row("智能吸附", \.snap)
      }
      cap("构图线", "裁切框内")
      gridChoices(s.paper.compositionGrid, apply: s.setCompositionGrid)
      Text(isTablet ? "拖四边或四角裁切，拖框内移动照片。双指捏合调整取景。" : "拖四边或四角裁切，拖框内移动照片。滚轮或捏合调整取景。").foregroundStyle(
        Ink.sub
      ).fixedSize(
        horizontal: false, vertical: true)
      HStack {
        Slider(
          value: Binding(
            get: { s.selectedFrame?.zoom ?? 1 }, set: { n in s.changeSelected { $0.zoom = n } }),
          in: 1...12)
        Text(String(format: "%.0f%%", (s.selectedFrame?.zoom ?? 1) * 100)).monospacedDigit().frame(
          width: 48)
      }
      imageMode
      Button("重置本次裁切") { s.resetCrop() }.buttonStyle(.plain).foregroundStyle(Ink.red)
      if let rev = s.review {
        Divider()
        cap("新版裁切预览", "\(rev.index+1) / \(rev.refs.count)")
        HStack {
          control("上一处") { s.reviewAt(rev.index - 1) }.disabled(rev.index == 0)
          control("下一处") { s.reviewAt(rev.index + 1) }.disabled(rev.index + 1 >= rev.refs.count)
        }
        Button("整本应用新版") { s.endReview(true) }.buttonStyle(.borderedProminent).tint(Ink.action)
        Button("取消并保留当前版") { s.endReview(false) }
      } else {
        HStack {
          control(isTablet ? "取消" : "取消  Esc") { s.finishCrop(false) }
          Button(isTablet ? "完成" : "完成  ↩") { s.finishCrop(true) }.buttonStyle(.borderedProminent)
            .tint(Ink.action)
        }
      }
    }
  }
  var imageMode: some View {
    HStack(spacing: 5) {
      control("填满") { s.changeSelected { $0.reset() } }
      control("完整显示") { s.changeSelected { $0.reset(true) } }
      control("图内居中") { s.changeSelected { $0.focus = CGPoint(x: 0.5, y: 0.5) } }
    }
  }
  func frameMM(
    _ name: String, _ value: CGFloat, _ path: WritableKeyPath<CGRect, CGFloat>, _ id: UUID,
    _ size: Bool = false
  ) -> some View {
    MM(name, value) { v in
      if s.selectedFrame?.id == id {
        s.changeSelected { f in
          if size {
            f.setDimension(v, width: path == \CGRect.size.width)
          } else {
            f.box[keyPath: path] = v
          }
        }
      }
    }
  }
  func selection(_ f: Placement) -> some View {
    let one = s.selected.count == 1
    let h = s.choices[f.key]?.health ?? .normal
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(one ? s.fileName(f.key) : "\(s.selected.count) 个图框").font(
          .system(size: 14, weight: .semibold)
        ).lineLimit(1)
        Spacer(minLength: 2)
        if one && s.review == nil {
          Menu {
            PhotoActions(s: s, key: f.key)
          } label: {
            Text(h.rawValue).foregroundStyle(h.warning ? Ink.red : Ink.sub)
          }.inlineChoice()
        }
        if s.review == nil { Tool("xmark", "收起检查器") { s.showInspector = false } }
      }.frame(height: PanelHeader.height)
      if one, let item = s.selectedDPI {
        if s.review == nil {
          Button {
            s.openDPI()
          } label: {
            DPIInspector(s: s, item: item)
          }
          .buttonStyle(.plain).accessibilityHint("查看全书 DPI 检查")
        } else {
          DPIInspector(s: s, item: item)
        }
      }
      if h == .review && s.review == nil { Button("检查精修图的裁切…") { s.beginReview(f.key) } }
      if h == .conflict {
        Text("同名文件有多份，请在上方菜单指定版本。").foregroundStyle(Ink.red).fixedSize(
          horizontal: false, vertical: true)
      }
      Divider()
      if s.crop != nil {
        cropControls
      } else {
        columns {
          if one {
            cap("图框", "mm")
            Button {
              s.changeSelected { $0.ratioLocked.toggle() }
            } label: {
              HStack {
                Image(systemName: f.ratioLocked ? "lock.fill" : "lock.open")
                Text("锁定纵横比").fontWeight(.medium)
                Spacer()
                Text(f.ratioLocked ? "已锁定" : "自由拉伸").font(.caption)
              }.padding(.horizontal, 10).frame(minHeight: 36)
                .foregroundStyle(f.ratioLocked ? Ink.red : Ink.fg)
                .background(
                  f.ratioLocked ? Ink.tint : Ink.light, in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain)
            if abs((f.stretch ?? 1) - 1) > 0.00001 {
              Button("还原照片比例") { s.changeSelected { $0.naturalAspect() } }
            }
            HStack {
              frameMM("X", f.box.minX, \CGRect.origin.x, f.id)
              frameMM("Y", f.box.minY, \CGRect.origin.y, f.id)
            }
            HStack {
              frameMM("宽", f.box.width, \CGRect.size.width, f.id, true)
              frameMM("高", f.box.height, \CGRect.size.height, f.id, true)
            }
            HStack {
              if s.single {
                control("单页满版") { s.fillPage(nil) }
              } else {
                control("左满版") { s.fillPage(0) }
                control("右满版") { s.fillPage(1) }
                control("跨页满版") { s.fillPage(nil) }
              }
            }
            if !twoColumns { Divider() }
            cap("照片")
            imageMode
            Button {
              s.startCrop()
            } label: {
              Label("调整裁切", systemImage: "crop").frame(maxWidth: .infinity)
            }.controlSize(.large)
          }
          if !one || !twoColumns { alignmentControls(one) }
        } second: {
          if one && twoColumns { alignmentControls(one) }
          HStack {
            control("置于顶层") { s.layer(true) }
            control("置于底层") { s.layer(false) }
          }
          HStack {
            control("复制图框") {
              s.copySelection()
              s.pasteSelection()
            }
            control("删除") { s.removeSelected() }
          }
          Button("返回版面设置") { s.selected = [] }.buttonStyle(.plain).foregroundStyle(Ink.red).padding(
            .top, 4)
        }
      }
    }
  }
  @ViewBuilder func alignmentControls(_ one: Bool) -> some View {
    if one && !twoColumns { Divider() }
    cap("对齐参考")
    Picker("", selection: $s.alignTarget) {
      if !s.single {
        Text("左页").tag(AlignTarget.left)
        Text("右页").tag(AlignTarget.right)
      }
      Text(s.single ? "本页" : "跨页").tag(AlignTarget.spread)
      if !one { Text("所选").tag(AlignTarget.selection) }
    }.labelsHidden().pickerStyle(.segmented)
    HStack(spacing: 4) {
      ForEach(AlignOp.allCases.prefix(6), id: \.self) { op in
        Tool(op.symbol, op.name) { s.align(op) }
      }
    }
    if !one {
      HStack {
        control("水平等距") { s.align(.spaceX) }
        control("垂直等距") { s.align(.spaceY) }
      }.disabled(s.selected.count < 3)
    }
  }
  var body: some View {
    ScrollView {
      Group { if let f = s.selectedFrame { selection(f).id(f.id) } else { paper } }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(
          .top, PanelHeader.inset
        ).padding(.bottom, 14)
    }.frame(width: wide ? nil : (isTablet ? 278 : 242)).frame(maxWidth: wide ? .infinity : nil)
      .paletteSurface().font(
        .system(size: isTablet ? 14 : 12))
  }
}
