import Combine
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
  import AppKit
#endif

// A layout edit keeps the latest external files. Only an explicit version
// choice or crop review should roll back a particular link.
struct HistoryStep {
  let book: Book
  let changedLink: Key?
}

struct Review {
  var key: Key
  var incoming: Source
  var previous: Book
  var refs: [(Int, UUID)]
  var index = 0
}
struct EventLog: Identifiable {
  var id = UUID()
  var date = Date()
  var keys: [Key] = []
}
enum LibraryFilter: String, CaseIterable {
  case all = "全部"
  case unused = "未使用"
  case needed = "已用未精修"
  case issues = "待处理"
}

@MainActor final class Studio: ObservableObject {
  @Published var book = Book()
  @Published var selected = Set<UUID>()
  @Published var alignTarget = AlignTarget.spread
  @Published var cropAspect: CropAspect = .free
  var cropReference: CGRect?
  @Published var crop: Placement? {
    didSet {
      cropReference = nil
      cropAspect = .free
    }
  }
  @Published var review: Review?
  @Published var preview = false
  @Published var photoLook: PhotoLook?
  var hoveredPhoto: Key?
  @Published var showInspector =
    (UserDefaults.standard.object(forKey: "inspectorOpen") as? Bool) ?? !isTablet
  {
    didSet { if !testing { UserDefaults.standard.set(showInspector, forKey: "inspectorOpen") } }
  }
  @Published var showLibrary =
    (UserDefaults.standard.object(forKey: "libraryOpen") as? Bool) ?? true
  {
    didSet { if !testing { UserDefaults.standard.set(showLibrary, forKey: "libraryOpen") } }
  }
  @Published var stripOpen = (UserDefaults.standard.object(forKey: "stripOpen") as? Bool) ?? true {
    didSet { if !testing { UserDefaults.standard.set(stripOpen, forKey: "stripOpen") } }
  }
  @Published var focusedEditing = false
  @Published var leadingPanel: PanelSide = .library
  @Published var viewport = CanvasViewport(size: .zero)
  // While inspecting a detail, folding a palette must not change the magnification.
  var zoomBasis: CGSize?
  var returnView: (id: UUID, selection: Set<UUID>, scale: CGFloat, pan: CGPoint, basis: CGSize?)?
  @Published var showOverview = false
  @Published var showDPI = false
  @Published var targetDPI: Int = {
    let saved = UserDefaults.standard.integer(forKey: "targetDPI")
    return PrintDPI.targets.contains(saved) ? saved : PrintDPI.defaultTarget
  }()
  {
    didSet {
      if !testing && !transient { UserDefaults.standard.set(targetDPI, forKey: "targetDPI") }
    }
  }
  @Published var scale: CGFloat = 1 {
    didSet {
      if scale <= 1 {
        zoomBasis = nil
      } else if oldValue <= 1 && !viewport.opening.isEmpty {
        zoomBasis = viewport.opening.size
      }
    }
  }
  @Published var pan: CGPoint = .zero
  @Published var path: URL?
  @Published var saving = false
  @Published var scanning = false
  @Published var exporting = false
  @Published var message = ""
  @Published var status = ""
  @Published var search = ""
  @Published var filter = LibraryFilter.all
  @Published var listing = Listing() {
    didSet {
      originalKeys = Set(
        listing.files.compactMap { key, versions in
          versions.contains(where: { !$0.edit }) ? key : nil
        })
      sortedKeys = nil
    }
  }
  private var originalKeys = Set<Key>()
  private var sortedKeys: (used: Set<Key>, ordered: [Key])?
  @Published var choices = [Key: Choice]()
  @Published var log = [EventLog]()
  @Published var undo = [HistoryStep]()
  @Published var redo = [HistoryStep]()
  var transaction: Book?
  var copyBuffer = [Placement]()
  var saveJob: DispatchWorkItem?, messageJob: DispatchWorkItem?
  var timer: Timer?
  var pendingScan = false, scanID = UUID()
  let scanQueue = DispatchQueue(label: "PageSpace.source", qos: .utility)
  let pool = PreviewPool()
  #if os(macOS)
    weak var window: NSWindow?
  #else
    @Published var files: PadPicker?
    @Published var sharing: ShareFile?
    @Published var multiSelect = false
    @Published var padError: String?
    @Published var exportWarning: ProofPlan?
    @Published var ready = false
    var grants = [String: URL]()
  #endif
  var onDisk: Data?
  var transient = false
  var testing = false

  var i: Int { book.cursor }
  var single: Bool { book.single(i) }
  var sheet: Spread { book.sheets[i] }
  var paper: Paper { book.paper }
  var selectedFrame: Placement? { sheet.frames.last { selected.contains($0.id) } }
  var saveState: String {
    if !status.isEmpty { return status }
    if saving { return "保存中" }
    return path == nil ? "" : "已保存"
  }
  var name: String { path?.deletingPathExtension().lastPathComponent ?? "未命名样书" }
  var locked: Bool { review != nil || preview || photoLook != nil }
  var keys: [Key] {
    let used = book.keys
    if let cache = sortedKeys, cache.used == used { return cache.ordered }
    let ordered = originalKeys.union(used).sorted {
      $0.localizedStandardCompare($1) == .orderedAscending
    }
    sortedKeys = (used, ordered)
    return ordered
  }
  var filtered: [Key] {
    if search.isEmpty, filter == .all { return keys }
    let usage = book.keys
    return keys.filter { key in
      if !search.isEmpty && !key.localizedCaseInsensitiveContains(search) { return false }
      switch filter {
      case .unused: return !usage.contains(key)
      case .needed: return usage.contains(key) && choices[key]?.current?.stamp.edit != true
      case .issues: return choices[key]?.health.warning == true
      case .all: return true
      }
    }
  }
  func fileName(_ key: Key) -> String {
    choices[key]?.current?.stamp.base ?? listing.files[key]?.first?.base ?? key
  }
  func source(_ key: Key) -> Source? { book.links[key]?.current ?? choices[key]?.current }
  func image(_ key: Key, large: Bool) -> CGImage? {
    guard let s = source(key) else { return nil }
    return pool.fetch(s, book: book, large: large)
  }
  func notify(_ text: String, seconds: Double = 3.3) {
    messageJob?.cancel()
    message = text
    let job = DispatchWorkItem { [weak self] in self?.message = "" }
    messageJob = job
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: job)
  }
  #if os(macOS)
    func alert(_ title: String, _ text: String, ok: String = "好", cancel: Bool = false) -> Bool {
      let a = NSAlert()
      a.messageText = title
      a.informativeText = text
      a.addButton(withTitle: ok)
      if cancel { a.addButton(withTitle: "取消") }
      return a.runModal() == .alertFirstButtonReturn
    }
  #endif
  func reconcile(_ list: Listing, report: Bool = true) {
    guard review == nil else { return }
    var resolved = [Key: Choice]()
    var links = book.links
    var updates = [Key]()
    let used = book.keys
    let candidates = Set(list.files.filter { $0.value.contains(where: { !$0.edit }) }.keys).union(
      used)
    for key in candidates {
      var link = links[key] ?? Link()
      let match = list.resolve(key, link)
      if let current = match.current, current != link.current, current.stamp.edit,
        used.contains(key)
      {
        updates.append(key)
      }
      link.current = match.current
      links[key] = link
      resolved[key] = match
    }
    if list != listing { listing = list }
    if resolved != choices { choices = resolved }
    if links != book.links {
      book.links = links
      scheduleSave()
    }
    finishPhotoCatalog()
    if !updates.isEmpty && report {
      updates.sort()
      log.insert(EventLog(keys: updates), at: 0)
      log = Array(log.prefix(40))
      let pages = Array(Set(updates.flatMap { book.usage($0) })).sorted().map(book.title)
      notify(
        "更新 \(updates.count) 张精修  ·  \(pages.prefix(6).joined(separator:"、"))"
          + (pages.count > 6 ? " 等" : ""))
    }
  }
  func startWatching() {
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      Task { @MainActor [weak self] in self?.scan() }
    }
    timer?.tolerance = 0.35
    scan(show: true)
  }
  func scan(show: Bool = false) {
    guard review == nil, !book.original.isEmpty || !book.edited.isEmpty else { return }
    if pendingScan {
      if show { scanning = true }
      return
    }
    if show { scanning = true }
    pendingScan = true
    let snapshot = book
    let before = listing
    let token = scanID
    scanQueue.async { [weak self] in
      let next = Listing.scan(snapshot, last: before)
      DispatchQueue.main.async { [weak self] in
        guard let self, self.scanID == token else { return }
        self.pendingScan = false
        let refresh = self.scanning
        if refresh { self.scanning = false }
        if next != self.listing || refresh { self.reconcile(next) }
      }
    }
  }
  func resetScan() {
    scanID = UUID()
    pendingScan = false
    scanning = false
    listing = Listing()
    choices = [:]
    requests.removeAll()
    if book.original.isEmpty && book.edited.isEmpty {
      if !book.keys.isEmpty { reconcile(Listing(), report: false) }
    } else {
      scan(show: true)
    }
  }
  func connectFolder(_ url: URL, edit: Bool) throws {
    let folder = url.standardizedFileURL
    let resolved = folder.resolvingSymlinksInPath()
    let other = edit ? book.original : book.edited
    guard folder.isFileURL, Stamp.directory(resolved) else {
      throw Problem("无法访问所选文件夹。请检查位置和访问权限。")
    }
    if !other.isEmpty,
      resolved.path == URL(fileURLWithPath: other).resolvingSymlinksInPath().path
    {
      throw Problem("原片与精修需保存在不同文件夹。")
    }
    if edit
      && resolved.lastPathComponent.range(
        of: #"^(?:[0-9]+[_ -]?)?预览$"#,
        options: .regularExpression) != nil
    {
      throw Problem("这里可能有同名预览小图，请为精修成图选择单独的文件夹。")
    }
    finishEditing()
    if edit {
      book.edited = folder.path
    } else {
      let previous = book.original
      let automatic =
        book.edited.isEmpty
        || (!previous.isEmpty
          && URL(fileURLWithPath: previous).appendingPathComponent("精修").path == book.edited)
      book.original = folder.path
      if automatic {
        let sub = folder.appendingPathComponent("精修")
        book.edited = Stamp.directory(sub) ? sub.path : ""
      }
    }
    search = ""
    filter = .all
    resetScan()
    scheduleSave()
  }

  #if os(macOS)
    func chooseFolder(edit: Bool) {
      guard !locked else { return }
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      panel.canCreateDirectories = true
      panel.prompt = edit ? "设为精修目录" : "设为原片目录"
      panel.message = edit ? "选择 Pixelmator Pro 的精修导出文件夹。同名图片会自动更新。" : "选择原片所在的文件夹。重新定位会按原文件名匹配。"
      let path = edit ? book.edited : book.original
      if !path.isEmpty {
        panel.directoryURL = URL(fileURLWithPath: path)
      } else if edit && !book.original.isEmpty {
        panel.directoryURL = URL(fileURLWithPath: book.original).deletingLastPathComponent()
      }
      guard panel.runModal() == .OK, let folder = panel.url else { return }
      do {
        try connectFolder(folder, edit: edit)
      } catch {
        _ = alert("无法连接文件夹", error.localizedDescription)
      }
    }
  #endif
  func pin(_ key: Key, original: Bool, choice: Stamp? = nil) {
    guard !locked else { return }
    finishEditing()
    let previous = book
    var l = book.links[key] ?? Link()
    l.fixedOriginal = original
    if let choice {
      if choice.edit { l.editChoice = choice.file } else { l.originalChoice = choice.file }
    } else {
      l.editChoice = nil
      if !original { l.originalChoice = nil }
    }
    book.links[key] = l
    reconcile(listing)
    remember(previous, changedLink: key)
  }
  #if os(macOS)
    func locate(_ key: Key) {
      guard let s = source(key), s.stamp.matches(book) else { return }
      NSWorkspace.shared.activateFileViewerSelecting([s.stamp.url(book)])
    }
  #endif
  var requests = [String: Date]()
  func fetchVisible(_ key: Key) {
    guard choices[key]?.health == .download else { return }
    let snapshot = book
    let off = (listing.files[key] ?? []).filter { !$0.online }
    for f in off {
      let u = f.url(snapshot)
      if let t = requests[u.path], Date().timeIntervalSince(t) < 60 { continue }
      requests[u.path] = Date()
      scanQueue.async {
        try? FileManager.default.startDownloadingUbiquitousItem(at: u)
      }
    }
  }
  func download(_ key: Key) {
    for f in listing.files[key] ?? [] where !f.online {
      try? FileManager.default.startDownloadingUbiquitousItem(at: f.url(book))
    }
    notify("已请求从 iCloud 下载")
  }
  func jump(_ key: Key, to index: Int? = nil) {
    guard !locked, let target = index ?? book.usage(key).first,
      book.sheets.indices.contains(target),
      book.sheets[target].frames.contains(where: { $0.key == key })
    else { return }
    // go() is a no-op for the current spread. Finalize the old selection first.
    finishEditing()
    go(target)
    selected = Set(sheet.frames.filter { $0.key == key }.map(\.id))
    alignTarget = selected.count > 1 ? .selection : .spread
    if !focusedEditing { leadingPanel = .inspector }
  }
  func beginReview(_ key: Key) {
    guard !locked, let candidate = choices[key]?.candidate else { return }
    finishEditing()
    var refs = [(Int, UUID)]()
    for j in book.usage(key) {
      for f in book.sheets[j].frames where f.key == key { refs.append((j, f.id)) }
    }
    if refs.isEmpty {
      let previous = book
      book.links[key, default: Link()].current = candidate
      reconcile(listing)
      remember(previous, changedLink: key)
      return
    }
    review = Review(key: key, incoming: candidate, previous: book, refs: refs)
    book.links[key, default: Link()].current = candidate
    reviewAt(0)
  }
  func reviewAt(_ idx: Int) {
    guard var draft = review, draft.refs.indices.contains(idx) else { return }
    draft.index = idx
    review = draft
    book.cursor = draft.refs[idx].0
    selected = [draft.refs[idx].1]
    crop = selectedFrame
    resetView()
  }
  func endReview(_ keep: Bool) {
    guard let draft = review else { return }
    // A file may be overwritten while the review UI is open.
    let accepted = keep && draft.incoming.stamp.matches(book)
    if !accepted { book = draft.previous }
    if keep && !accepted { notify("照片在复查期间已变化，请刷新后重新检查。", seconds: 6) }
    crop = nil
    review = nil
    selected = []
    if accepted {
      remember(draft.previous, changedLink: draft.key)
    }
    reconcile(listing)
    scan()
  }
}
