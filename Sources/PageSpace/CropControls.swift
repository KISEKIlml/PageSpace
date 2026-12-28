import SwiftUI

struct CropRatioTools: View {
  @ObservedObject var s: Studio
  @State private var presenting = false
  var compact = false
  var showSize = false
  var showReset = false

  var body: some View {
    let locked = s.cropAspect != .free
    HStack(spacing: 2) {
      Button {
        presenting.toggle()
      } label: {
        HStack(spacing: 5) {
          if !compact { Image(systemName: "aspectratio").font(.system(size: isTablet ? 17 : 14)) }
          Text("比例")
          Text(s.cropAspect.name.count <= 9 ? s.cropAspect.name : "自定")
            .foregroundStyle(Ink.red).monospacedDigit().lineLimit(1)
          Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
        }
        .font(.system(size: isTablet ? 14 : 12.5, weight: .medium))
        .foregroundStyle(Ink.fg)
        .frame(height: isTablet ? 42 : 30)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 5)
      .accessibilityLabel("裁切比例")
      .accessibilityValue(s.cropAspect.name)
      .help("选择裁切比例")
      .popover(isPresented: $presenting) {
        CropRatioPicker(s: s) { presenting = false }
          #if os(iOS)
            .presentationCompactAdaptation(.popover)
          #endif
      }
      if !compact {
        Tool(locked ? "lock.fill" : "lock.open", locked ? "自由裁切" : "锁定当前裁切比例", locked) {
          s.setCropAspect(locked ? .free : .current)
        }
      }
      Tool("rectangle.portrait.rotate", "互换裁切宽高") { s.swapCropAspect() }
        .disabled(s.swappedAspect.flatMap { s.boxForAspect($0) } == nil)
      if showReset {
        Tool("arrow.counterclockwise", "重置本次裁切") { s.resetCrop() }
      }
      if showSize, let f = s.selectedFrame {
        Divider().frame(height: 17).padding(.horizontal, 5)
        Text(String(format: "%.1f × %.1f mm", f.box.width, f.box.height))
          .font(.caption).monospacedDigit().foregroundStyle(Ink.sub).lineLimit(1)
          .padding(.trailing, 8)
      }
    }
  }
}

private struct CropRatioPicker: View {
  @ObservedObject var s: Studio
  let close: () -> Void
  @State private var width = ""
  @State private var height = ""
  var custom: CropAspect? { CropAspect.parse(width, height) }
  var canApply: Bool { custom.flatMap { s.boxForAspect($0) } != nil }

  func apply(_ selection: CropAspect?) {
    if let selection, s.setCropAspect(selection) { close() }
  }

  func cell(_ choice: CropAspect, diagram: Bool = false) -> some View {
    let selected = choice == s.cropAspect
    let available = s.boxForAspect(choice) != nil
    return Button {
      apply(choice)
    } label: {
      VStack(spacing: 5) {
        if diagram, case .custom(let w, let h) = choice {
          let edge: CGFloat = isTablet ? 23 : 19
          let k = edge / max(w, h)
          RoundedRectangle(cornerRadius: 1.8, style: .continuous)
            .strokeBorder(lineWidth: 1.45)
            .frame(width: w * k, height: h * k)
            .frame(height: edge)
        }
        Text(choice.name).font(
          .system(size: isTablet ? 14 : 12, weight: selected ? .semibold : .medium)
        )
        .monospacedDigit().lineLimit(1)
      }
      .foregroundStyle(selected ? Ink.red : Ink.fg)
      .frame(maxWidth: .infinity)
      .frame(height: diagram ? (isTablet ? 62 : 51) : (isTablet ? 41 : 32))
      .background(selected ? Ink.tint : Ink.light, in: RoundedRectangle(cornerRadius: 9))
      .overlay(
        RoundedRectangle(cornerRadius: 9).strokeBorder(
          selected ? Ink.red : Color.clear, lineWidth: 1.3)
      )
      .opacity(available ? 1 : 0.36)
      .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(!available)
      .accessibilityLabel(choice.name).accessibilityAddTraits(selected ? .isSelected : [])
  }

  func input(_ label: String, _ field: Binding<String>) -> some View {
    TextField(label, text: field).textFieldStyle(.plain)
      .multilineTextAlignment(.center).font(.body.monospacedDigit())
      #if os(iOS)
        .keyboardType(.decimalPad)
      #endif
      .onSubmit { if canApply { apply(custom) } }
      .accessibilityLabel("比例" + label)
      .frame(minWidth: 42, maxWidth: .infinity, minHeight: isTablet ? 40 : 31)
      .background(Ink.light, in: RoundedRectangle(cornerRadius: 8))
  }
  var picker: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text("裁切比例").font(.headline)
        Spacer()
        Button("重置") {
          s.resetCrop()
          close()
        }.buttonStyle(.plain).foregroundStyle(Ink.red)
        Tool("xmark", "关闭比例面板") { close() }
      }
      HStack(spacing: 6) {
        cell(.free)
        cell(.original)
        cell(.page)
        cell(.spread)
      }
      Grid(horizontalSpacing: 6, verticalSpacing: 6) {
        ForEach(0..<3, id: \.self) { row in
          GridRow {
            ForEach(0..<4, id: \.self) { column in
              cell(CropAspect.presets[row * 4 + column], diagram: true)
            }
          }
        }
      }
      Divider()
      Text("自定义宽高比").font(.subheadline.weight(.medium))
      HStack(spacing: 9) {
        input("宽", $width)
        Text("∶").foregroundStyle(Ink.sub)
        input("高", $height)
        Button("应用") { apply(custom) }.buttonStyle(.borderedProminent).tint(Ink.action)
          .disabled(!canApply).fixedSize()
      }
      if !width.isEmpty && !height.isEmpty && !canApply {
        Text(custom == nil ? "请输入大于零的宽和高" : "裁切后短边需至少为 1 mm")
          .font(.caption).foregroundStyle(Ink.red)
      }
    }.padding(.horizontal, 16).padding(.vertical, 12).foregroundStyle(Ink.fg).tint(Ink.red)
  }
  var body: some View {
    #if os(iOS)
      ViewThatFits(in: .vertical) {
        picker.fixedSize(horizontal: false, vertical: true)
        ScrollView { picker }.scrollDismissesKeyboard(.interactively)
      }.frame(idealWidth: 318, maxWidth: 326)
    #else
      picker.frame(width: 292).fixedSize(horizontal: false, vertical: true)
    #endif
  }
}
