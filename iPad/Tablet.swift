import SwiftUI
import UniformTypeIdentifiers

@main
struct YejianPad: App {
  @StateObject private var s = Studio()
  @Environment(\.scenePhase) var phase
  var body: some Scene {
    WindowGroup {
      PadWorkspace(s: s)
        .modifier(AppearanceRoot())
        .onAppear {
          #if DEBUG
            if CommandLine.arguments.contains("--verify-layout") {
              PreviewTest.run(s)
              return
            }
          #endif
          s.boot()
        }
        .onOpenURL { url in
          if url.pathExtension.lowercased() == "photobook" {
            s.boot()
            s.openBook(url)
          }
        }
        .onChange(of: phase) { _, p in
          if p != .active, let hold = s.photoLook?.hold { s.endPhotoHold(hold) }
          if p == .active { s.scan(show: true) }
          if p == .background {
            s.finishGesture()
            if s.review == nil { s.finishCrop(true) }
            s.flush()
          }
        }
    }
  }
}
struct PadWorkspace: View {
  @ObservedObject var s: Studio
  @State var naming = false
  @State var duplicate = false
  @State var title = ""
  @State var updates = false
  @State var menuFiles: PadPicker = .raw

  func ask(_ copy: Bool) {
    duplicate = copy
    title = copy ? s.name + " 副本" : ""
    naming = true
  }
  var projectMenu: some View {
    Menu {
      Button("新建样书…", systemImage: "plus") { ask(false) }
      Button("打开工程副本…", systemImage: "folder") { s.files = .book }
      Button("另存为…", systemImage: "square.on.square") { ask(true) }
      Menu("本机样书", systemImage: "books.vertical") {
        ForEach(s.recent, id: \.self) { url in
          Button(url.deletingPathExtension().lastPathComponent) { s.openBook(url) }
        }
      }
      Divider()
      Button("连接原片文件夹…", systemImage: "photo.on.rectangle") { s.chooseFolder(edit: false) }
      Button("连接精修文件夹…", systemImage: "wand.and.stars") { s.chooseFolder(edit: true) }
      Button("全书 DPI 检查…", systemImage: "doc.text.magnifyingglass") { s.openDPI() }
      Button("检查文件更新", systemImage: "arrow.clockwise") { s.scan(show: true) }
      Button("精修更新记录", systemImage: "clock.arrow.circlepath") { updates = true }
      Menu("外观", systemImage: "circle.lefthalf.filled") { AppearanceOptions() }
      Divider()
      Button("整书总览", systemImage: "square.grid.2x2") { s.showOverview = true }
      Button(s.stripOpen ? "收起页序栏" : "展开页序栏", systemImage: "rectangle.bottomthird.inset.filled") {
        s.toggleStrip()
      }
      Button("专注编辑", systemImage: "arrow.up.left.and.arrow.down.right") { s.toggleFocus() }
      Button("多选照片", systemImage: "checkmark.circle") { s.multiSelect.toggle() }
      Button("撤销", systemImage: "arrow.uturn.backward") { s.history(false) }.disabled(
        s.undo.isEmpty)
      Button("重做", systemImage: "arrow.uturn.forward") { s.history(true) }.disabled(s.redo.isEmpty)
      Divider()
      Button("导出完整工程副本…", systemImage: "doc.badge.arrow.up") { s.shareProject() }
      Button("导出无路径工程副本…", systemImage: "doc") { s.exportPortableCopy() }
      Button("导出样书 PDF…", systemImage: "square.and.arrow.up") { s.sharePDF() }
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "book.pages").font(.title3)
        Text(s.name).lineLimit(1).truncationMode(.middle).font(.system(size: 16, weight: .semibold))
        Image(systemName: "chevron.down").font(.caption.bold())
      }.frame(height: 44)
    }.disabled(s.review != nil)
  }
  func top(_ plan: WorkbenchPlan) -> some View {
    let width = plan.width
    return HStack(spacing: 3) {
      HStack(spacing: 6) {
        projectMenu
        if width > 1030 {
          Text(s.saveState)
            .foregroundStyle(s.status.isEmpty ? Ink.sub : Ink.red).font(.caption)
        }
      }
      .padding(.horizontal, width < 450 ? 9 : 14)
      .frame(height: 48).glassSurface(Capsule())
      Spacer(minLength: 2)
      ToolGlassGroup {
        HStack(spacing: plan.gap) {
          if width >= 565 {
            HStack(spacing: 2) {
              Tool("arrow.uturn.backward", "撤销") { s.history(false) }.disabled(
                s.undo.isEmpty || s.review != nil)
              Tool("arrow.uturn.forward", "重做") { s.history(true) }.disabled(
                s.redo.isEmpty || s.review != nil)
            }.padding(.horizontal, 4).padding(.vertical, 3).glassSurface(Capsule())
          }
          HStack(spacing: 0) {
            if width > 800 {
              Tool("rectangle.dashed", "辅助线", s.paper.guides) { s.toggle(\.guides) }
              GridSnapButtons(s: s)
            }
            if width > 800 { Divider().frame(height: 20).padding(.horizontal, 4) }
            Tool("sidebar.left", "照片", plan.library) { s.switchPanel(.library, plan) }.disabled(
              s.review != nil)
            StripButton(s: s)
            Tool("slider.horizontal.3", "版面与照片", plan.inspector) { s.switchPanel(.inspector, plan) }
              .disabled(s.review != nil)
            if width >= 390 { FocusButton(s: s) }
          }.padding(3).glassSurface(Capsule())
          if width >= 655 { AppearanceMenu() }
          if width >= 1000 { DPIButton(s: s) }
          Tool("play.fill", "翻阅") { s.togglePreview() }.frame(width: 48, height: 48).glassSurface(
            Circle(), interactive: true
          ).disabled(s.review != nil)
          if width > 655 {
            Menu {
              Button("全书 DPI 检查", systemImage: "doc.text.magnifyingglass") { s.openDPI() }
              Button("样书 PDF", systemImage: "doc.richtext") { s.sharePDF() }
              Button("完整工程副本", systemImage: "square.and.pencil") { s.shareProject() }
              Button("无路径工程副本", systemImage: "doc") { s.exportPortableCopy() }
            } label: {
              HStack {
                if s.exporting {
                  ProgressView().tint(.white)
                } else {
                  Image(systemName: "square.and.arrow.up")
                }
                if width > 970 { Text("导出").font(.system(size: 14, weight: .medium)) }
              }.foregroundStyle(.white).padding(.horizontal, 14).frame(height: 48)
                .background(Ink.action, in: Capsule())
                .glassSurface(Capsule(), interactive: true, prominent: true)
            }.disabled(s.exporting || s.review != nil)
          }
        }.fixedSize(horizontal: true, vertical: false)
      }
    }.frame(height: 48)
  }
  var body: some View {
    GeometryReader { geo in
      let insets = WorkspaceInsets(size: geo.size, safe: geo.safeAreaInsets, tablet: true)
      let plan = WorkbenchPlan(insets, s)
      if s.preview {
        ReadingView(s: s)
      } else {
        VStack(spacing: insets.gap) {
          if !plan.focus { top(plan) }
          Workbench(s: s, plan: plan)
        }
        .padding(insets.padding)
        .frame(width: geo.size.width, height: geo.size.height)
        .overCanvas(s)
        .background { Desk() }
      }
    }
    .modifier(PhotoLookLayer(s: s))
    .fileImporter(
      isPresented: Binding(get: { s.files != nil }, set: { if !$0 { s.files = nil } }),
      allowedContentTypes: s.files == .book
        ? [UTType(filenameExtension: "photobook") ?? .json] : [.folder],
      allowsMultipleSelection: false
    ) { result in
      do {
        guard let url = try result.get().first else { return }
        if menuFiles == .book {
          s.openBook(url)
        } else {
          s.useFolder(url, edit: menuFiles == .edited)
        }
      } catch { s.padError = error.localizedDescription }
    }
    .onChange(of: s.files) { _, value in if let value { menuFiles = value } }
    .sheet(isPresented: $s.showDPI) { DPIReportView(s: s) }
    .sheet(item: $s.sharing) { file in FileShare(file: file) }
    .sheet(isPresented: $updates) {
      NavigationStack {
        List {
          if s.log.isEmpty { Text("本次打开后还没有精修图更新。") }
          ForEach(s.log) { batch in
            ForEach(batch.keys, id: \.self) { key in
              Button {
                updates = false
                s.jump(key)
              } label: {
                HStack {
                  Text(s.fileName(key))
                  Spacer()
                  Text(s.book.pages(key))
                }
              }
            }
          }
        }.navigationTitle("精修更新").toolbar { Button("关闭") { updates = false } }
      }
    }
    .alert(duplicate ? "另存为" : "新建样书", isPresented: $naming) {
      TextField("样书名称", text: $title)
      Button("取消", role: .cancel) {}
      Button("保存") { s.create(title, duplicate: duplicate) }
    }
    .alert(
      "请检查文件",
      isPresented: Binding(get: { s.padError != nil }, set: { if !$0 { s.padError = nil } })
    ) {
      Button("好", role: .cancel) {}
    } message: {
      Text(s.padError ?? "")
    }
    .alert(
      "样书导出检查",
      isPresented: Binding(
        get: { s.exportWarning != nil }, set: { if !$0 { s.exportWarning = nil } }),
      presenting: s.exportWarning
    ) { plan in
      Button("取消", role: .cancel) {}
      if plan.resolution.exportWarning != nil {
        Button("查看 DPI") { s.openDPI() }
      }
      Button("继续导出") { s.shareProof(plan) }
    } message: { plan in
      Text(plan.confirmation ?? "")
    }
  }
}
