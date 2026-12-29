import SwiftUI

extension Studio {
  /// Live editing must not touch disk or trust stale dimensions from an old
  /// project. The watcher already knows which versions it could decode.
  func dpiSource(_ key: Key) -> Source? {
    if let review, review.key == key { return review.incoming }
    guard let choice = choices[key], choice.usable else { return nil }
    return choice.current
  }

  var selectedDPI: FrameDPI? {
    guard selected.count == 1,
      let index = sheet.frames.firstIndex(where: { selected.contains($0.id) })
    else { return nil }
    return FrameDPI(
      book: book, sheet: i, index: index,
      source: dpiSource(sheet.frames[index].key), target: targetDPI)
  }

  var dpiReport: DPIReport {
    DPIReport(book: book, target: targetDPI, source: dpiSource)
  }

  func openDPI() {
    guard review == nil, photoLook == nil, transaction == nil, !showOverview, !exporting else {
      return
    }
    showDPI = true
  }

  /// Page and frame IDs are both needed: the same file can have several
  /// crops, even on the same spread. Viewing the report never commits a crop.
  func locateDPI(_ id: FrameDPI.ID) {
    guard crop == nil, transaction == nil, review == nil, photoLook == nil,
      let index = book.sheets.firstIndex(where: { $0.id == id.spread }),
      let frame = book.sheets[index].frames.first(where: { $0.id == id.frame })
    else { return }
    showDPI = false
    if preview { togglePreview() }
    go(index)
    #if os(iOS)
      multiSelect = false
    #endif
    selected = [frame.id]
    alignTarget = single ? .spread : (frame.box.midX < paper.width ? .left : .right)
    if !focusedEditing && showInspector { leadingPanel = .inspector }
    if scale != 1 || pan != .zero { resetView() }
  }
}

extension FrameDPI.State {
  fileprivate var label: String {
    switch self {
    case .sufficient: "达标"
    case .low: "低于目标"
    case .proofLimited: "PDF 受限"
    case .unavailable: "未核实"
    case .outside: "页外"
    }
  }
  fileprivate var symbol: String {
    switch self {
    case .sufficient: "checkmark.circle.fill"
    case .low: "exclamationmark.triangle.fill"
    case .proofLimited: "doc.badge.ellipsis"
    case .unavailable: "questionmark.circle"
    case .outside: "rectangle.dashed"
    }
  }
  fileprivate var color: Color {
    switch self {
    case .sufficient: Ink.adaptive(0x176453, 0x80D8BE)
    case .low: Ink.red
    case .proofLimited: Ink.adaptive(0x80500B, 0xF5C171)
    case .unavailable, .outside: Ink.sub
    }
  }
}

private struct DPIValue: View {
  let item: FrameDPI
  var describesStatus = true
  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: item.state.symbol)
      Text(item.dpi == nil ? item.state.label : "\(item.value) DPI")
        .monospacedDigit()
    }.font(.system(size: isTablet ? 14 : 12.5, weight: .semibold))
      .foregroundStyle(item.state.color).lineLimit(1)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        item.dpi == nil
          ? item.state.label
          : (describesStatus ? "\(item.state.label)，有效 DPI \(item.value)" : "有效 DPI \(item.value)"))
  }
}

/// In narrow workspaces this same reading is a non-interactive floating
/// label. It never participates in the paper layout, hit testing or PDF.
struct DPIButton: View {
  @ObservedObject var s: Studio
  var overlay = false
  var body: some View {
    let item = s.selectedDPI
    if overlay {
      if let item {
        DPIValue(item: item).padding(.horizontal, 10).padding(.vertical, 5)
          .background(Ink.base.opacity(0.96), in: Capsule())
          .overlay(Capsule().strokeBorder(Ink.line, lineWidth: 0.5))
          .allowsHitTesting(false)
      }
    } else {
      Button {
        s.openDPI()
      } label: {
        Group {
          if let item {
            DPIValue(item: item)
          } else {
            Label("DPI 检查", systemImage: "doc.text.magnifyingglass")
              .font(.system(size: isTablet ? 14 : 12.5, weight: .medium))
          }
        }
        .fixedSize().padding(.horizontal, 12).frame(height: isTablet ? 48 : 36)
        .contentShape(Capsule()).glassSurface(Capsule(), interactive: true)
      }
      .buttonStyle(.plain).disabled(s.review != nil || s.exporting)
      .accessibilityLabel("全书 DPI 检查")
      .accessibilityValue(item.map { "\($0.value) DPI，\($0.state.label)" } ?? "")
      .help(item.map { "\($0.advice) · 查看全书 DPI" } ?? "检查所有版面的印刷清晰度")
    }
  }
}

struct DPIInspector: View {
  @ObservedObject var s: Studio
  let item: FrameDPI
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 4) {
        DPIValue(item: item, describesStatus: false)
        Spacer(minLength: 2)
        Text(item.dpi == nil ? "目标 \(item.target)" : item.state.label)
          .foregroundStyle(Ink.sub).font(.caption)
        if s.review == nil {
          Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Ink.sub)
        }
      }
      if let dpi = item.dpi, let source = item.source {
        Text("\(source.width) × \(source.height) px  ·  样书约 \(PrintDPI.decimal(dpi.proof)) DPI")
          .monospacedDigit().foregroundStyle(Ink.sub).fixedSize(horizontal: false, vertical: true)
        if dpi.stretched {
          Text("横 \(PrintDPI.decimal(dpi.horizontal)) · 纵 \(PrintDPI.decimal(dpi.vertical)) DPI")
            .monospacedDigit().foregroundStyle(Ink.sub)
        }
        Text("目标 \(item.target) · \(item.advice)")
          .fixedSize(horizontal: false, vertical: true)
      } else {
        Text(s.scanning ? "正在核对照片…" : item.advice)
      }
    }
    .font(.caption).foregroundStyle(Ink.fg)
    .padding(.horizontal, 10).padding(.vertical, 8)
    .background(item.state.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
    .contentShape(Rectangle())
  }
}

private struct DPIReportRow: View {
  @ObservedObject var s: Studio
  let item: FrameDPI
  let compact: Bool
  let navigable: Bool

  var body: some View {
    let selected = item.id.spread == s.sheet.id && s.selected.contains(item.frame.id)
    HStack(alignment: .center, spacing: compact ? 9 : 13) {
      if !compact {
        PhotoThumbnail(s: s, key: item.frame.key, mode: .fill)
          .frame(width: 48, height: 48).background(Ink.light)
          .clipShape(RoundedRectangle(cornerRadius: 6))
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 7) {
          Text(item.page).fixedSize().foregroundStyle(Ink.fg).fontWeight(.semibold)
          Text(item.name).lineLimit(1).truncationMode(.middle)
        }.font(.system(size: isTablet ? 15 : 13))
        if let dpi = item.dpi, let source = item.source {
          let detail =
            dpi.stretched
            ? "横 \(PrintDPI.decimal(dpi.horizontal)) · 纵 \(PrintDPI.decimal(dpi.vertical)) DPI"
            : String(format: "框内 %.0f%%", item.frame.zoom * 100)
          Text("\(source.width) × \(source.height) px  ·  \(detail)")
            .monospacedDigit().lineLimit(compact ? 2 : 1)
        }
        if compact {
          Text(item.advice).foregroundStyle(Ink.fg)
        } else {
          Text(
            String(
              format: "图框 %d  ·  %.1f × %.1f mm  ·  ", item.number,
              item.frame.box.width, item.frame.box.height) + item.advice
          )
          .fixedSize(horizontal: false, vertical: true)
        }
      }.font(.caption).foregroundStyle(Ink.sub)
      Spacer(minLength: 0)
      VStack(alignment: .trailing, spacing: 5) {
        DPIValue(item: item, describesStatus: false)
        if let dpi = item.dpi {
          Text(item.state.label).font(.caption).foregroundStyle(item.state.color)
          if item.state == .proofLimited {
            Text("约 \(PrintDPI.decimal(dpi.proof)) DPI").font(.caption2).foregroundStyle(Ink.sub)
          }
        } else if item.state == .unavailable {
          Text(s.scanning ? "读取中" : s.choices[item.frame.key]?.health.rawValue ?? "缺图")
            .foregroundStyle(Ink.sub).font(.caption)
        }
        if compact { Text("图框 \(item.number)").font(.caption2).foregroundStyle(Ink.sub) }
      }.fixedSize(horizontal: true, vertical: false)
      if navigable {
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Ink.sub)
      }
    }
    .padding(.horizontal, compact ? 10 : 14).padding(.vertical, 12)
    .background(selected ? Ink.tint : .clear, in: RoundedRectangle(cornerRadius: 10))
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

struct DPIReportView: View {
  @ObservedObject var s: Studio
  @State private var issuesOnly = false
  @State private var lowestFirst = true

  private var goal: some View {
    Menu {
      Picker("目标 DPI", selection: $s.targetDPI) {
        ForEach(PrintDPI.targets, id: \.self) { value in
          Text("\(value) DPI").tag(value)
        }
      }
    } label: {
      HStack(spacing: 5) {
        Text("目标 \(s.targetDPI) DPI").monospacedDigit()
        Image(systemName: "chevron.down").font(.caption2)
      }.font(.callout.weight(.medium)).foregroundStyle(Ink.red)
        .padding(.horizontal, 10).frame(minHeight: isTablet ? 40 : 28)
        .background(Ink.tint, in: Capsule())
    }.inlineChoice().menuIndicator(.hidden).accessibilityLabel("目标 DPI")
      .accessibilityValue(String(s.targetDPI))
  }

  private func summary(_ report: DPIReport, compact: Bool) -> some View {
    let minimum = report.minimum.map { PrintDPI.decimal($0) + " DPI" } ?? "—"
    let notes = [
      report.unchecked.isEmpty ? nil : "\(report.unchecked.count) 处未计入最低值",
      report.limited.isEmpty ? nil : "\(report.limited.count) 处源图达标，PDF 输出受限",
    ].compactMap { $0 }.joined(separator: "  ·  ")
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("全书 DPI 检查").font(compact ? .headline : .title2.bold())
        Spacer(minLength: 4)
        if !compact { goal }
        Button("完成") { s.showDPI = false }.buttonStyle(.borderedProminent)
          .tint(Ink.action).keyboardShortcut(.cancelAction)
      }
      if compact { goal }
      if !report.entries.isEmpty {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(report.minimum == nil ? "暂无有效读数" : "最低 \(minimum)").font(.headline).monospacedDigit()
          Spacer(minLength: 0)
          if report.issues.isEmpty {
            Label("全部达标", systemImage: "checkmark.circle.fill").foregroundStyle(
              FrameDPI.State.sufficient.color)
          } else if !report.low.isEmpty {
            Text("\(report.low.count) 处低于目标").foregroundStyle(Ink.red)
          } else if report.unchecked.isEmpty {
            Text("源图均达标").foregroundStyle(FrameDPI.State.sufficient.color)
          } else {
            Text(s.scanning ? "正在核对照片…" : "请核对图框").foregroundStyle(Ink.sub)
          }
        }
        if !notes.isEmpty {
          Text(notes).foregroundStyle(Ink.sub).font(.callout)
        }
        HStack {
          Picker("显示范围", selection: $issuesOnly) {
            Text("全部 \(report.entries.count)").tag(false)
            Text("需注意 \(report.issues.count)").tag(true)
          }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 260)
          Spacer(minLength: 4)
          Button {
            lowestFirst.toggle()
          } label: {
            Label(lowestFirst ? "最低优先" : "按页码", systemImage: "arrow.up.arrow.down")
              .font(.callout).fixedSize()
          }.buttonStyle(.plain).foregroundStyle(Ink.red)
        }
      }
    }.padding(.horizontal, compact ? 14 : 22).padding(.vertical, 16)
  }

  var body: some View {
    let report = s.dpiReport
    let items = issuesOnly ? report.issues : report.entries
    let rows =
      lowestFirst
      ? items.sorted { ($0.dpi?.effective ?? .infinity) < ($1.dpi?.effective ?? .infinity) } : items
    let navigable = s.crop == nil && s.review == nil
    GeometryReader { geo in
      let compact = geo.size.width < 500
      VStack(spacing: 0) {
        summary(report, compact: compact)
        Divider()
        if rows.isEmpty {
          VStack(spacing: 12) {
            Image(systemName: report.entries.isEmpty ? "photo.on.rectangle" : "checkmark.circle")
              .font(.system(size: 32)).foregroundStyle(Ink.sub)
            Text(report.entries.isEmpty ? "把照片放上纸面后即可检查" : "没有需要注意的图框")
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(rows) { item in
                let row = DPIReportRow(s: s, item: item, compact: compact, navigable: navigable)
                if navigable {
                  Button {
                    s.locateDPI(item.id)
                  } label: {
                    row
                  }.buttonStyle(.plain)
                    .accessibilityHint("定位到这个图框")
                } else {
                  row
                }
                Divider()
              }
            }.padding(.horizontal, compact ? 4 : 10)
          }
        }
        Divider()
        VStack(alignment: .leading, spacing: 4) {
          Text(navigable ? "点选一行可定位图框。横纵 DPI 不同时取较低值。" : "正在裁切，结果随取景变化。完成或取消裁切后可定位。")
          Text("按源图像素和纸面尺寸估算，不判断对焦。\(report.outputNote)")
        }.font(.caption).foregroundStyle(Ink.sub).fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, compact ? 14 : 22)
          .padding(.vertical, 12)
      }
      .frame(width: geo.size.width, height: geo.size.height)
    }.background(Ink.base).foregroundStyle(Ink.fg).tint(Ink.red)
      #if os(macOS)
        .frame(width: 650, height: 510)
      #endif
  }
}
