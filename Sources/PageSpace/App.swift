import AppKit
import SwiftUI

#if DEBUG
  import ScreenCaptureKit
#endif

@main
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let s = Studio()
  var window: NSWindow!
  var monitor: Any?
  var early: URL?
  static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    #if DEBUG
      if CommandLine.arguments.contains("--verify") {
        do {
          try Verification.run()
          exit(0)
        } catch {
          print("FAIL:", error.localizedDescription)
          exit(1)
        }
      }
    #endif
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    #if DEBUG
      if CommandLine.arguments.contains("--snapshot")
        || CommandLine.arguments.contains("--inspect-zoom")
      {
        s.testing = true
        s.transient = true
      }
    #endif
    AppearanceMode.saved.apply()
    buildMenu()
    let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1360, height: 860)
    let w = min(1460, screen.width - 44)
    let h = min(904, screen.height - 65)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: w, height: h),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    window.title = version.map { "页间  " + $0 } ?? "页间"
    window.titlebarAppearsTransparent = true
    window.backgroundColor = .windowBackgroundColor
    window.contentMinSize = NSSize(width: 940, height: 560)
    window.center()
    window.setFrameAutosaveName("PageSpace.Main")
    s.window = window
    let arg = CommandLine.arguments.dropFirst().first(where: {
      ($0 as NSString).pathExtension.lowercased() == "photobook"
    }).map {
      URL(fileURLWithPath: $0)
    }
    let last = UserDefaults.standard.string(forKey: "lastBook").map { URL(fileURLWithPath: $0) }
    if let url = [early, arg, s.testing ? nil : last].compactMap({ $0 }).first(where: {
      FileManager.default.fileExists(atPath: $0.path)
    }) {
      s.read(url)
    }
    s.startWatching()
    let host = NSHostingView(rootView: Workspace(s: s))
    host.sizingOptions = []
    host.frame = NSRect(x: 0, y: 0, width: w, height: h)
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, event.window === self.window, self.window.attachedSheet == nil,
        !(self.window.firstResponder is NSTextView)
      else { return event }
      return self.key(event) ? nil : event
    }
    #if DEBUG
      if CommandLine.arguments.contains("--inspect-zoom") {
        window.title = "页间 · 悬浮测试"
        s.showLibrary = true
        s.showInspector = true
        s.stripOpen = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [self] in
          self.s.zoomViewport(by: 3.43)
        }
      }
      if let idx = CommandLine.arguments.firstIndex(of: "--snapshot"),
        idx + 1 < CommandLine.arguments.count
      {
        let target = CommandLine.arguments[idx + 1]
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
          host.layoutSubtreeIfNeeded()
          Task { @MainActor [self] in
            do {
              try await self.captureWorkspace(to: URL(fileURLWithPath: target))
              NSApp.terminate(nil)
            } catch {
              print("FAIL:", error.localizedDescription)
              exit(1)
            }
          }
        }
      }
    #endif
  }
  #if DEBUG
    /// NSHostingView.cacheDisplay misses the floating canvas and glass layers.
    /// Only the debug process's own book window is eligible.
    @MainActor private func captureWorkspace(to url: URL) async throws {
      guard #available(macOS 14.4, *) else { throw Problem("工作区截图需要 macOS 14.4 或更高版本。") }
      guard url.pathExtension.lowercased() == "png" else { throw Problem("请指定 PNG 输出位置。") }
      let content = try await SCShareableContent.currentProcess
      guard
        let own = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) })
      else { throw Problem("没有找到当前样书窗口。") }
      let filter = SCContentFilter(desktopIndependentWindow: own)
      let config = SCStreamConfiguration()
      let scale = min(window.backingScaleFactor, 1920 / own.frame.width)
      config.width = Int((own.frame.width * scale).rounded())
      config.height = Int((own.frame.height * scale).rounded())
      config.colorSpaceName = CGColorSpace.sRGB
      config.showsCursor = false
      config.ignoreShadowsSingleWindow = true
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
      guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
      else { throw Problem("无法生成工作区截图。") }
      try data.write(to: url, options: .withoutOverwriting)
    }
  #endif
  func application(_ application: NSApplication, open urls: [URL]) {
    guard let file = urls.first(where: { $0.pathExtension.lowercased() == "photobook" }) else {
      return
    }
    if window == nil {
      early = file
    } else {
      s.read(file)
      window.makeKeyAndOrderFront(nil)
    }
  }
  func applicationDidBecomeActive(_ notification: Notification) { s.scan() }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if s.exporting {
      _ = s.alert("样书正在导出", "导出结束后再关闭窗口。")
      window.makeKeyAndOrderFront(nil)
      return .terminateCancel
    }
    if s.review != nil {
      guard s.alert("正在复查精修图", "退出将保留原排版并放弃这次尚未确认的裁切。", ok: "放弃并退出", cancel: true) else {
        window.makeKeyAndOrderFront(nil)
        return .terminateCancel
      }
      s.endReview(false)
    }
    s.finishGesture()
    s.finishCrop(true)
    if !s.flush() {
      window.makeKeyAndOrderFront(nil)
      s.saveAs()
      if s.saving { return .terminateCancel }
    }
    return .terminateNow
  }
  func key(_ e: NSEvent) -> Bool {
    let flags = e.modifierFlags
    let char = e.charactersIgnoringModifiers?.lowercased() ?? ""
    if s.photoLook != nil {
      if flags.contains(.command) {
        if char == "w" {
          s.closePhotoLook()
          return true
        }
        return false
      }
      switch e.keyCode {
      case 123, 126: s.stepPhoto(-1)
      case 124, 125: s.stepPhoto(1)
      case 53, 49: if !e.isARepeat { s.closePhotoLook() }
      default: break
      }
      return true
    }
    if s.showOverview { return false }
    if flags.contains(.command) {
      switch char {
      case "c": s.copySelection()
      case "x":
        s.copySelection()
        s.removeSelected()
      case "v": s.pasteSelection()
      case "a":
        if !s.locked && s.crop == nil {
          s.selected = Set(s.sheet.frames.map(\.id))
          s.alignTarget = s.selected.count > 1 ? .selection : .spread
        }
      case "d":
        if flags.contains(.shift) || s.selected.isEmpty {
          s.newSpread(copy: true)
        } else {
          s.copySelection()
          s.pasteSelection()
        }
      case "z": s.history(flags.contains(.shift))
      case "0": s.resetView()
      case "1": s.revealSelection()
      case "[": s.go(s.i - 1)
      case "]": s.go(s.i + 1)
      case "\\": s.toggleStrip()
      default: return false
      }
      return true
    }
    if flags.contains(.control) || flags.contains(.option) { return false }
    let d: CGFloat = flags.contains(.shift) ? 1 : 0.1
    switch e.keyCode {
    case 123: s.nudge(-d, 0)
    case 124: s.nudge(d, 0)
    case 125: s.nudge(0, d)
    case 126: s.nudge(0, -d)
    case 51, 117: if !s.selected.isEmpty { s.removeSelected() }
    case 53:
      if s.preview {
        s.togglePreview()
      } else if s.review != nil {
        s.endReview(false)
      } else if s.crop != nil {
        s.finishCrop(false)
      } else if !s.selected.isEmpty {
        s.selected = []
      } else if s.focusedEditing {
        s.toggleFocus()
      } else {
        s.resetView()
      }
    case 36, 76:
      if s.review != nil {
        s.endReview(true)
      } else if s.crop != nil {
        s.finishCrop(true)
      } else {
        s.startCrop()
      }
    case 48: if !flags.contains(.shift) { s.toggleFocus() } else { return false }
    case 49:
      if !e.isARepeat {
        if let key = s.hoveredPhoto, s.filtered.contains(key) {
          s.openPhotoLook(key)
        } else {
          s.togglePreview()
        }
      }
    default:
      if char == "g" {
        s.toggle(flags.contains(.shift) ? \.grid : \.guides)
      } else if char == "s" {
        s.toggle(\.snap)
      } else {
        return false
      }
    }
    return true
  }
  func buildMenu() {
    let bar = NSMenu()
    func menu(_ title: String) -> NSMenu {
      let item = NSMenuItem()
      bar.addItem(item)
      let m = NSMenu(title: title)
      item.submenu = m
      return m
    }
    func item(_ m: NSMenu, _ label: String, _ key: String, _ tag: Int, _ shift: Bool = false) {
      let e = NSMenuItem(title: label, action: #selector(action(_:)), keyEquivalent: key)
      e.target = self
      e.tag = tag
      e.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
      m.addItem(e)
    }
    let app = menu("页间")
    app.addItem(
      withTitle: "关于页间", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: "")
    app.addItem(.separator())
    app.addItem(withTitle: "隐藏页间", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(
      withTitle: "退出页间", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let file = menu("文件")
    item(file, "新建样书…", "n", 0)
    item(file, "打开工程…", "o", 1)
    item(file, "保存", "s", 2)
    item(file, "另存为…", "s", 3, true)
    item(file, "导出无路径工程副本…", "", 23)
    file.addItem(.separator())
    item(file, "选择原片文件夹…", "", 4)
    item(file, "选择精修文件夹…", "", 5)
    item(file, "刷新图片", "r", 6)
    item(file, "全书 DPI 检查…", "i", 24, true)
    item(file, "导出样书 PDF…", "e", 7)
    file.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let edit = menu("编辑")
    item(edit, "撤销", "z", 8)
    item(edit, "重做", "z", 9, true)
    edit.addItem(.separator())
    for (name, cmd, key) in [
      ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: name, action: NSSelectorFromString(cmd), keyEquivalent: key)
    }
    edit.addItem(.separator())
    item(edit, "添加跨页", "n", 10, true)
    item(edit, "复制跨页", "d", 11, true)
    item(edit, "删除跨页", "", 12)
    let view = menu("显示")
    item(view, "进入或退出翻阅", "p", 13)
    item(view, "辅助线", "", 14)
    item(view, "智能吸附", "", 15)
    item(view, "适合窗口", "0", 16)
    item(view, "定位所选图框", "1", 17)
    item(view, "显示或收起页序栏", "\\", 18)
    item(view, "专注编辑", "", 19)
    item(view, "整书总览", "o", 20, true)
    item(view, "上一跨页", "[", 21)
    item(view, "下一跨页", "]", 22)
    view.addItem(.separator())
    let modes = NSMenu(title: "外观")
    modes.delegate = self
    for (i, style) in AppearanceMode.allCases.enumerated() {
      item(modes, style.caption, "", 30 + i)
      modes.items.last?.image = NSImage(
        systemSymbolName: style.symbol, accessibilityDescription: nil)
    }
    view.addItem(withTitle: "外观", action: nil, keyEquivalent: "").submenu = modes
    NSApp.mainMenu = bar
  }
  func menuWillOpen(_ menu: NSMenu) {
    for item in menu.items where (30...32).contains(item.tag) {
      item.state = AppearanceMode.saved == AppearanceMode.allCases[item.tag - 30] ? .on : .off
    }
  }
  @MainActor @objc func action(_ item: NSMenuItem) {
    guard s.photoLook == nil, !s.showDPI else { return }
    switch item.tag {
    case 0: s.newBook()
    case 1: s.openPanel()
    case 2: s.saveCommand()
    case 3: s.saveAs()
    case 4: s.chooseFolder(edit: false)
    case 5: s.chooseFolder(edit: true)
    case 6: s.scan(show: true)
    case 7: s.export()
    case 8, 9:
      if let view = window.firstResponder as? NSTextView, let um = view.undoManager {
        if item.tag == 8 { um.undo() } else { um.redo() }
      } else {
        s.history(item.tag == 9)
      }
    case 10: s.newSpread()
    case 11: s.newSpread(copy: true)
    case 12: s.deleteSpread()
    case 13: s.togglePreview()
    case 14: s.toggle(\.guides)
    case 15: s.toggle(\.snap)
    case 16: s.resetView()
    case 17: s.revealSelection()
    case 18: s.toggleStrip()
    case 19: s.toggleFocus()
    case 20: if !s.locked { s.showOverview = true }
    case 21: s.go(s.i - 1)
    case 22: s.go(s.i + 1)
    case 23: s.exportPortableCopy()
    case 24: s.openDPI()
    case 30...32:
      let style = AppearanceMode.allCases[item.tag - 30]
      UserDefaults.standard.set(style.rawValue, forKey: AppearanceMode.key)
      style.apply()
    default: break
    }
  }
}
