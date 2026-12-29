import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum PadPicker { case book, raw, edited }
struct ShareFile: Identifiable {
  let id = UUID()
  let url: URL
  var temporary = false
}
struct FileShare: UIViewControllerRepresentable {
  let file: ShareFile
  func makeUIViewController(context: Context) -> UIActivityViewController {
    let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
    if file.temporary {
      let directory = file.url.deletingLastPathComponent()
      controller.completionWithItemsHandler = { _, _, _, _ in
        try? FileManager.default.removeItem(at: directory)
      }
    }
    return controller
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
extension Studio {
  static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
  var recent: [URL] {
    let urls =
      (try? FileManager.default.contentsOfDirectory(
        at: Self.docs, includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles])) ?? []
    func date(_ u: URL) -> Date {
      (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        ?? Date.distantPast
    }
    return urls.filter { $0.pathExtension.lowercased() == "photobook" }.sorted {
      date($0) > date($1)
    }
  }
  func unique(_ name: String) -> URL {
    let base = String(
      name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        .prefix(70))
    let title = base.isEmpty ? "新样书" : base
    var u = Self.docs.appendingPathComponent(title + ".photobook")
    var n = 1
    while FileManager.default.fileExists(atPath: u.path) {
      n += 1
      u = Self.docs.appendingPathComponent("\(title) \(n).photobook")
    }
    return u
  }
  func boot() {
    guard !ready else { return }
    ready = true
    let current = UserDefaults.standard.string(forKey: "lastBook").map {
      Self.docs.appendingPathComponent(($0 as NSString).lastPathComponent)
    }
    if let u = current, FileManager.default.fileExists(atPath: u.path) {
      openBook(u)
    } else if let first = recent.first {
      openBook(first)
    }
    startWatching()
  }
  func chooseFolder(edit: Bool) {
    guard !locked, !exporting else { return }
    files = edit ? .edited : .raw
  }
  func authorize(_ u: URL) {
    if grants[u.path] == nil && u.startAccessingSecurityScopedResource() { grants[u.path] = u }
    if let data = try? u.bookmarkData(
      options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    {
      UserDefaults.standard.set(data, forKey: "folder:" + u.path)
    }
  }
  func resolveFolder(_ path: String) -> String {
    if path.isEmpty { return "" }
    // The iOS sandbox UUID may change on a development update.
    if path.hasSuffix("/Documents/示例/原片") || path.hasSuffix("/Documents/示例/精修") {
      return Self.docs.appendingPathComponent("示例").appendingPathComponent(
        (path as NSString).lastPathComponent
      ).path
    }
    if grants[path] != nil { return path }
    var stale = false
    if let data = UserDefaults.standard.data(forKey: "folder:" + path),
      let u = try? URL(
        resolvingBookmarkData: data, options: .withoutUI, relativeTo: nil,
        bookmarkDataIsStale: &stale)
    {
      authorize(u)
      return u.path
    }
    // Restore a subfolder of a previously granted photobook root.
    if path.hasSuffix("/精修") {
      let parent = (path as NSString).deletingLastPathComponent
      if let u = grants[parent] { return u.appendingPathComponent("精修").path }
    }
    return ""
  }
  func releaseUnusedGrants() {
    let roots = [book.original, book.edited].filter { !$0.isEmpty }
    let obsolete = grants.keys.filter { key in
      !roots.contains(where: { $0 == key || $0.hasPrefix(key + "/") })
    }
    for key in obsolete { grants.removeValue(forKey: key)?.stopAccessingSecurityScopedResource() }
  }
  func useFolder(_ u: URL, edit: Bool) {
    // Validate scoped access first; never retain rejected folder bookmarks.
    let scoped = u.startAccessingSecurityScopedResource()
    defer { if scoped { u.stopAccessingSecurityScopedResource() } }
    do {
      try connectFolder(u, edit: edit)
    } catch {
      padError = error.localizedDescription
      return
    }
    authorize(u)
    releaseUnusedGrants()
    if path == nil { path = unique("新样书") }
    focusedEditing = false
    showLibrary = true
    leadingPanel = .library
  }
  func openBook(_ url: URL) {
    guard !exporting, review == nil else {
      notify(exporting ? "请等待导出完成" : "请先完成新版取景复查")
      return
    }
    finishEditing()
    guard flush() else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      let document = try Book.read(url)
      var b = document.book
      let local =
        url.deletingLastPathComponent().resolvingSymlinksInPath().path
        == Self.docs.resolvingSymlinksInPath().path
      let sourceFolder = resolveFolder(b.original)
      let edit = resolveFolder(b.edited)
      let linked = !b.original.isEmpty
      b.original = sourceFolder
      b.edited = edit
      replaceBook(b, local ? url : nil, bytes: document.data)
      multiSelect = false
      if !local {
        guard flush(unique(url.deletingPathExtension().lastPathComponent)) else { return }
      }
      if linked && sourceFolder.isEmpty { notify("已保留排版。请点「原片」重新选择照片文件夹。", seconds: 6) }
    } catch { padError = error.localizedDescription }
  }
  func create(_ title: String, duplicate: Bool) {
    guard !exporting, review == nil else { return }
    finishEditing()
    let dest = unique(title)
    if duplicate {
      // A failed autosave must not block recovery to a new destination.
      if flush(dest) { notify("已另存为 " + name) }
    } else {
      guard flush() else { return }
      replaceBook(Book(), nil)
      multiSelect = false
      if flush(dest) { chooseFolder(edit: false) }
    }
  }
  func shareProject() {
    guard !exporting, review == nil else { return }
    finishEditing()
    if path == nil { path = unique("新样书") }
    saving = true
    if flush(), let url = path { sharing = ShareFile(url: url) }
  }
  func exportPortableCopy() {
    guard !exporting, review == nil, !transient else { return }
    finishEditing()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let dest = dir.appendingPathComponent(name + " 无路径副本.photobook")
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
      try book.portableCopy().save(dest)
      sharing = ShareFile(url: dest, temporary: true)
    } catch {
      try? FileManager.default.removeItem(at: dir)
      padError = error.localizedDescription
    }
  }
  func sharePDF() {
    prepareProof { [weak self] plan in
      guard let self else { return }
      if !plan.missing.isEmpty {
        self.padError = "源图尚不可用，请重新定位或等下载完成。\n" + plan.missing.joined(separator: "\n")
      } else if plan.confirmation != nil {
        self.exportWarning = plan
      } else {
        self.shareProof(plan)
      }
    }
  }
  func shareProof(_ plan: ProofPlan) {
    guard !exporting, review == nil, plan.missing.isEmpty else { return }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    } catch {
      padError = error.localizedDescription
      return
    }
    let dest = dir.appendingPathComponent(plan.name + ".pdf")
    let snapshot = plan.book
    exporting = true
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let response = Result { try Drawing.pdf(snapshot, to: dest) }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.exporting = false
        switch response {
        case .success: self.sharing = ShareFile(url: dest, temporary: true)
        case .failure(let e):
          try? FileManager.default.removeItem(at: dir)
          self.padError = e.localizedDescription
        }
      }
    }
  }
}
