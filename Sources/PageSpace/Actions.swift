import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
  import AppKit
  import CryptoKit
#endif

extension Studio {
  func remember(_ old: Book, changedLink: Key? = nil) {
    guard old != book else { return }
    undo.append(HistoryStep(book: old, changedLink: changedLink))
    if undo.count > 100 { undo.removeFirst() }
    redo = []
    scheduleSave()
  }
  func history(_ forward: Bool) {
    guard !locked else { return }
    finishEditing()
    guard let step = forward ? redo.popLast() : undo.popLast() else { return }
    let reverse = HistoryStep(book: book, changedLink: step.changedLink)
    if forward { undo.append(reverse) } else { redo.append(reverse) }
    var prev = step.book
    prev.links = book.links
    if let key = step.changedLink, prev.original == book.original, prev.edited == book.edited {
      prev.links[key] = step.book.links[key]
    }
    prev.original = book.original
    prev.edited = book.edited
    let before = sheet.id
    let previousExtent = paper.full(single)
    book = prev
    if sheet.id == before {
      selected.formIntersection(sheet.frames.map(\.id))
      if previousExtent != paper.full(single) { resetView() }
    } else {
      selected = []
      resetView()
    }
    reconcile(listing)
    scheduleSave()
  }
  func resetView() {
    scale = 1
    pan = .zero
  }
  func beginGesture() { if transaction == nil && crop == nil && !locked { transaction = book } }
  func finishGesture() {
    if var before = transaction {
      transaction = nil
      // The folder watcher can refresh a link during a drag. A source refresh
      // alone must not create a phantom undo entry.
      before.links = book.links
      remember(before)
    }
  }
  func finishEditing() {
    finishGesture()
    finishCrop(true)
  }
  func commit(_ body: (inout Book) -> Void) {
    guard !locked else { return }
    finishEditing()
    let old = book
    var b = old
    body(&b)
    book = b
    remember(old)
  }
  func setPaper(_ property: WritableKeyPath<Paper, CGFloat>, _ v: CGFloat) {
    var p = paper
    p[keyPath: property] = v
    commit { $0.changePaper(p) }
  }
  func setPageGrid(_ preset: GridPreset) {
    guard !locked else { return }
    var next = paper
    next.cols = preset.rawValue
    next.rows = preset.rawValue
    next.grid = true
    next.guides = true
    next.normalize()
    guard next != paper else { return }
    let old = book
    book.paper = next
    // A guide change during cropping must never commit the draft frame.
    if crop == nil { remember(old) } else { scheduleSave() }
  }
  func setCompositionGrid(_ preset: GridPreset) {
    guard crop != nil, paper.compositionGrid != preset else { return }
    book.paper.cropGrid = preset
    scheduleSave()
  }
  func toggle(_ property: WritableKeyPath<Paper, Bool>) {
    guard !preview, photoLook == nil else { return }
    var next = paper
    if property == \Paper.grid {
      // If the master switch hid an enabled grid, one tap reveals it.
      next.grid = !next.showsGrid
    } else {
      next[keyPath: property].toggle()
    }
    if property != \Paper.snap && property != \Paper.guides && next[keyPath: property] {
      next.guides = true
    }
    book.paper = next
    scheduleSave()
  }
  func go(_ idx: Int) {
    guard book.sheets.indices.contains(idx), review == nil, photoLook == nil else { return }
    if idx == i { return }
    finishEditing()
    selected = []
    #if os(iOS)
      multiSelect = false
    #endif
    book.cursor = idx
    resetView()
    scheduleSave()
  }
  func togglePreview() {
    guard photoLook == nil, review == nil else { return }
    finishEditing()
    if preview {
      preview = false
      if let prior = returnView, prior.id == sheet.id {
        selected = prior.selection
        scale = prior.scale
        zoomBasis = prior.basis
        pan = prior.pan
      } else {
        selected = []
        resetView()
      }
      returnView = nil
    } else {
      returnView = (sheet.id, selected, scale, pan, zoomBasis)
      selected = []
      preview = true
      resetView()
    }
    #if os(macOS)
      window?.makeFirstResponder(nil)
    #endif
  }
  func newSpread(copy: Bool = false) {
    guard !locked else { return }
    finishEditing()
    var add = Spread()
    if copy {
      guard !single else { return }
      add.frames = sheet.frames.map {
        var f = $0
        f.id = UUID()
        return f
      }
    }
    let at = min(book.sheets.count - 1, i + 1)
    commit { b in
      b.sheets.insert(add, at: at)
      b.cursor = at
    }
    selected = []
    resetView()
  }
  func deleteSpread() {
    guard !locked, !single else { return }
    let idx = i
    commit { b in
      b.sheets.remove(at: idx)
      b.cursor = min(idx, b.sheets.count - 1)
    }
    selected = []
    resetView()
  }
  func reorder(_ id: UUID, to: Int) {
    guard let a = book.sheets.firstIndex(where: { $0.id == id }), !locked else { return }
    commit { $0.move(from: a, to: to) }
    selected = []
  }
  func acceptsDrop(at point: CGPoint) -> Bool {
    !locked && crop == nil && !showOverview && paper.full(single).contains(point)
  }
  func add(_ key: Key, at point: CGPoint? = nil) {
    guard !locked, crop == nil else { return }
    if let point, !acceptsDrop(at: point) { return }
    guard let src = source(key), choices[key]?.usable != false else {
      if choices[key]?.health == .download { download(key) } else { notify("请在素材菜单里检查文件") }
      return
    }
    let right =
      !single && sheet.frames.contains { $0.box.midX <= paper.width }
      && !sheet.frames.contains { $0.box.midX > paper.width }
    let side =
      single
      ? 0 : ((point?.x ?? (right ? paper.width * 1.5 : paper.width * 0.5)) >= paper.width ? 1 : 0)
    let target = paper.pages(single)[side]
    let safe = paper.safeRects(single)[side]
    let w = min(safe.width, safe.height * src.ratio) * 0.85
    let h = w / src.ratio
    let pos = point ?? CGPoint(x: target.midX, y: target.midY)
    let f = Placement(
      key: key, box: CGRect(x: pos.x - w / 2, y: pos.y - h / 2, width: w, height: h))
    let idx = i
    commit { $0.sheets[idx].frames.append(f) }
    selected = [f.id]
    alignTarget = single ? .spread : (side == 0 ? .left : .right)
  }
  func replaceSelected(with key: Key) {
    guard !locked, crop == nil, selected.count == 1, let frame = selectedFrame,
      frame.key != key, source(key) != nil, choices[key]?.usable != false
    else { return }
    changeSelected { f in
      f.key = key
      f.reset(f.fit)
    }
  }
  func mutateFrame(_ id: UUID, _ body: (inout Placement) -> Void) {
    guard let j = sheet.frames.firstIndex(where: { $0.id == id }) else { return }
    let idx = i
    var f = sheet.frames[j]
    body(&f)
    book.sheets[idx].frames[j] = f
  }
  func changeSelected(_ body: (inout Placement) -> Void) {
    guard !preview, photoLook == nil else { return }
    let old = book
    for id in selected { mutateFrame(id, body) }
    if crop == nil && review == nil { remember(old) }
  }
  func startCrop() {
    guard let f = selectedFrame, !locked, crop == nil else { return }
    finishGesture()
    selected = [f.id]
    #if os(iOS)
      multiSelect = false
    #endif
    crop = f
    if scale > 1, !viewport.opening.isEmpty {
      let projection = CanvasSpace(viewport.size, self, false, i)
      let bounds = CGRect(
        x: projection.origin.x + f.box.minX * projection.scale,
        y: projection.origin.y + f.box.minY * projection.scale,
        width: f.box.width * projection.scale, height: f.box.height * projection.scale)
      if !viewport.opening.insetBy(dx: 12, dy: 12).contains(bounds) { revealSelection() }
    }
  }
  func finishCrop(_ keep: Bool) {
    guard let old = crop, review == nil else { return }
    crop = nil
    if keep, let j = sheet.frames.firstIndex(where: { $0.id == old.id }) {
      var before = book
      before.sheets[i].frames[j] = old
      remember(before)
    } else {
      mutateFrame(old.id) { $0 = old }
    }
  }
  func zoomCrop(_ factor: CGFloat) {
    guard crop != nil else { return }
    changeSelected { $0.zoom = ($0.zoom * factor).limited(1, 12) }
  }
  func fillPage(_ side: Int?) {
    let rect = paper.full(single, side: side)
    changeSelected {
      $0.box = rect
      $0.reset()
    }
  }
  func nudge(_ dx: CGFloat, _ dy: CGFloat) {
    if preview || selected.isEmpty {
      if dx != 0 { go(i + (dx < 0 ? -1 : 1)) }
    } else if crop != nil, let f = selectedFrame {
      let ratio = source(f.key)?.ratio ?? 1
      changeSelected { $0.pan(CGPoint(x: dx, y: dy), ratio: ratio) }
    } else {
      changeSelected { $0.box = $0.box.offsetBy(dx: dx, dy: dy) }
    }
  }
  func removeSelected() {
    guard !locked else { return }
    let idx = i
    let ids = selected
    commit { $0.sheets[idx].frames.removeAll { ids.contains($0.id) } }
    selected = []
  }
  func copySelection() { copyBuffer = sheet.frames.filter { selected.contains($0.id) } }
  func pasteSelection() {
    guard !locked else { return }
    let idx = i
    let pasted = copyBuffer.map { old in
      var new = old
      new.id = UUID()
      if sheet.frames.contains(where: { $0.id == old.id }) {
        new.box = new.box.offsetBy(dx: 4, dy: 4)
      }
      return new
    }
    commit { $0.sheets[idx].frames += pasted }
    selected = Set(pasted.map(\.id))
  }
  func layer(_ front: Bool) {
    let a = sheet.frames.filter { selected.contains($0.id) }
    let b = sheet.frames.filter { !selected.contains($0.id) }
    let idx = i
    commit { $0.sheets[idx].frames = front ? b + a : a + b }
  }
  func centerSelection(on side: Int?) {
    let group = sheet.boundsOf(selected)
    guard !locked, crop == nil, !group.isNull else { return }
    let target: CGRect
    if !single, let side = side, (0...1).contains(side) {
      target = paper.pages(false)[side]
      alignTarget = side == 0 ? .left : .right
    } else {
      target = paper.bounds(single)
      alignTarget = .spread
    }
    let dx = target.midX - group.midX
    let dy = target.midY - group.midY
    changeSelected { $0.box = $0.box.offsetBy(dx: dx, dy: dy) }
    if scale > 1 { revealSelection() }
  }
  func align(_ op: AlignOp) {
    let ids = selected
    let idx = i
    let t = alignTarget
    let p = paper
    let one = single
    commit { $0.sheets[idx].align(op, ids: ids, target: t, paper: p, single: one) }
  }
  func scheduleSave() {
    guard !transient, review == nil else { return }
    saving = true
    status = ""
    saveJob?.cancel()
    let job = DispatchWorkItem { [weak self] in _ = self?.flush() }
    saveJob = job
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: job)
  }
  static var support: URL {
    #if os(iOS)
      Self.docs
    #else
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("页间")
    #endif
  }
  static func draft(in support: URL) -> URL {
    try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    return support.appendingPathComponent(
      "样书 \(Date().formatted(.iso8601).replacingOccurrences(of:":",with:"-")) \(UUID().uuidString).photobook"
    )
  }
  // A URL may cache resource values across atomic replacements. Compare bytes,
  // not dates, so writing the project cannot look like a concurrent edit.
  func currentBytes(_ u: URL) -> Data? { try? Data(contentsOf: u) }
  @discardableResult func flush(_ url: URL? = nil) -> Bool {
    guard !transient else { return true }
    saveJob?.cancel()
    if !saving && url == nil { return true }
    let draftFolder =
      testing
      ? path?.deletingLastPathComponent() ?? FileManager.default.temporaryDirectory : Self.support
    var target = url ?? path ?? Studio.draft(in: draftFolder)
    let sameDocument = url == nil || path?.standardizedFileURL == target.standardizedFileURL
    let conflict = sameDocument && onDisk.map { currentBytes(target) != $0 } == true
    if conflict { target = Studio.draft(in: draftFolder) }
    var b = review?.previous ?? transaction ?? book
    if transaction != nil && review == nil { b.links = book.links }
    if review == nil, let c = crop,
      let j = b.sheets[b.cursor].frames.firstIndex(where: { $0.id == c.id })
    {
      b.sheets[b.cursor].frames[j] = c
    }
    do {
      let written = try b.save(target)
      if path != target { path = target }
      onDisk = written
      if conflict { notify("工程在外部发生变化，已另存本地副本", seconds: 6) }
      if !testing {
        UserDefaults.standard.set(target.path, forKey: "lastBook")
        #if os(macOS)
          rememberRoots(b, at: target)
        #endif
      }
      saving = false
      status = ""
      return true
    } catch {
      saving = true
      status = "保存失败"
      #if os(iOS)
        padError = "样书未保存，请检查存储空间或另存为。\n" + error.localizedDescription
      #else
        notify(error.localizedDescription, seconds: 7)
      #endif
      return false
    }
  }
  #if os(macOS)
    func saveCommand() {
      guard review == nil else { return }
      finishEditing()
      if path?.deletingLastPathComponent().standardizedFileURL.path
        == Studio.support.standardizedFileURL.path || path == nil
      {
        saveAs()
      } else {
        saving = true
        flush()
      }
    }
    func saveAs() {
      guard review == nil else { return }
      finishEditing()
      let panel = NSSavePanel()
      panel.nameFieldStringValue = name + " 副本.photobook"
      panel.canCreateDirectories = true
      panel.allowedContentTypes = [UTType(filenameExtension: "photobook") ?? .json]
      if panel.runModal() == .OK, var url = panel.url {
        if url.pathExtension.isEmpty { url.appendPathExtension("photobook") }
        if flush(url) { notify("已保存为「\(name)」") }
      }
    }
  #endif
  func replaceBook(_ b: Book, _ url: URL?, bytes: Data? = nil) {
    saveJob?.cancel()
    undo = []
    redo = []
    copyBuffer = []
    selected = []
    crop = nil
    transaction = nil
    review = nil
    preview = false
    closePhotoLook()
    returnView = nil
    focusedEditing = false
    showOverview = false
    showDPI = false
    search = ""
    filter = .all
    log = []
    resetView()
    book = b
    path = url
    onDisk = url.flatMap { bytes ?? currentBytes($0) }
    status = ""
    saving = false
    messageJob?.cancel()
    message = ""
    #if os(iOS)
      exportWarning = nil
      releaseUnusedGrants()
    #endif
    alignTarget = .spread
    if !transient && !testing, let url { UserDefaults.standard.set(url.path, forKey: "lastBook") }
    resetScan()
  }
  #if os(macOS)
    // A downloaded document must not silently enumerate a local photo
    // directory. Bind consent to this document location and both roots.
    private func rootsKey(_ document: Book, at url: URL) -> String {
      let values = [url.standardizedFileURL.path, document.original, document.edited]
      return SHA256.hash(data: Data(values.joined(separator: "\0").utf8))
        .map { String(format: "%02x", $0) }.joined()
    }
    private func rememberRoots(_ document: Book, at url: URL) {
      guard !document.original.isEmpty || !document.edited.isEmpty else { return }
      let defaults = UserDefaults.standard
      let key = rootsKey(document, at: url)
      let history = defaults.stringArray(forKey: "approvedBooks") ?? []
      if history.first == key { return }
      defaults.set([key] + Array(history.filter { $0 != key }.prefix(99)), forKey: "approvedBooks")
    }
    private func openDocument(_ document: (book: Book, data: Data), at url: URL) {
      let b = document.book
      let roots = [b.original, b.edited].filter { !$0.isEmpty }
      let approved = UserDefaults.standard.stringArray(forKey: "approvedBooks") ?? []
      if !testing && !roots.isEmpty && !approved.contains(rootsKey(b, at: url)) {
        let dialog = NSAlert()
        dialog.messageText = "允许读取这本样书关联的照片目录吗？"
        dialog.informativeText =
          roots.joined(separator: "\n")
          + "\n\n只有信任工程来源时才连接目录。也可以仅打开排版副本，之后手动选择文件夹。"
        dialog.addButton(withTitle: "连接目录")
        dialog.addButton(withTitle: "仅打开排版副本")
        dialog.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        switch dialog.runModal() {
        case .alertFirstButtonReturn: rememberRoots(b, at: url)
        case .alertSecondButtonReturn:
          replaceBook(b.portableCopy(), nil)
          notify("已打开无路径副本，请重新选择照片文件夹。", seconds: 6)
          return
        default: return
        }
      }
      replaceBook(b, url, bytes: document.data)
    }
    func exportPortableCopy() {
      guard review == nil, !transient else { return }
      finishEditing()
      let panel = NSSavePanel()
      panel.nameFieldStringValue = name + " 无路径副本.photobook"
      panel.message = "保留已用照片的文件名和排版，移除目录路径和未使用的照片记录。"
      panel.allowedContentTypes = [UTType(filenameExtension: "photobook") ?? .json]
      guard panel.runModal() == .OK, let url = panel.url else { return }
      guard url.resolvingSymlinksInPath() != path?.resolvingSymlinksInPath() else {
        notify("请选择新文件，避免覆盖正在编辑的样书。")
        return
      }
      do {
        try book.portableCopy().save(url)
        notify("已导出无路径副本，仍包含已用照片的文件名。")
      } catch { _ = alert("未能导出工程副本", error.localizedDescription) }
    }
    func newBook() {
      guard review == nil else { return }
      finishEditing()
      guard flush() else {
        saveAs()
        return
      }
      replaceBook(Book(), nil)
      scheduleSave()
      chooseFolder(edit: false)
    }
    func read(_ url: URL) {
      guard review == nil else { return }
      finishEditing()
      guard flush() else {
        saveAs()
        return
      }
      do {
        let document = try Book.read(url)
        openDocument(document, at: url)
      } catch {
        _ = alert("工程未打开", error.localizedDescription)
      }
    }
    func openPanel() {
      let p = NSOpenPanel()
      p.allowedContentTypes = [UTType(filenameExtension: "photobook") ?? .json]
      if p.runModal() == .OK, let u = p.url { read(u) }
    }
  #endif
  // Scan off the UI thread on both platforms. A project or folder change
  // invalidates this request before it can open a save panel or share sheet.
  func prepareProof(_ present: @escaping @MainActor @Sendable (ProofPlan) -> Void) {
    guard !exporting, review == nil else { return }
    finishEditing()
    exporting = true
    let snapshot = book
    let title = name
    let target = targetDPI
    let previous = listing
    let session = scanID
    scanQueue.async { [weak self] in
      let catalog = Listing.scan(snapshot, last: previous)
      let plan = ProofPlan(snapshot, catalog: catalog, name: title, targetDPI: target)
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.exporting = false
        guard session == self.scanID, self.review == nil else { return }
        self.reconcile(catalog)
        present(plan)
      }
    }
  }
  #if os(macOS)
    func export() {
      prepareProof { [weak self] plan in self?.saveProof(plan) }
    }
    private func saveProof(_ plan: ProofPlan) {
      let missing = plan.missing
      if !missing.isEmpty {
        _ = alert("仍有图片无法读取", "请重新定位目录、等待同步或切回原片。\n\n" + missing.joined(separator: "\n"))
        return
      }
      if let confirmation = plan.confirmation {
        let prompt = NSAlert()
        prompt.messageText = "样书导出检查"
        prompt.informativeText = confirmation
        prompt.addButton(withTitle: "继续导出")
        if plan.resolution.exportWarning != nil { prompt.addButton(withTitle: "查看 DPI") }
        prompt.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        let response = prompt.runModal()
        if response == .alertSecondButtonReturn, plan.resolution.exportWarning != nil { openDPI() }
        guard response == .alertFirstButtonReturn else { return }
      }
      let panel = NSSavePanel()
      panel.nameFieldStringValue = plan.name + ".pdf"
      panel.allowedContentTypes = [.pdf]
      guard panel.runModal() == .OK, let url = panel.url else { return }
      let b = plan.book
      exporting = true
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let result = Result { try Drawing.pdf(b, to: url) }
        DispatchQueue.main.async { [weak self] in
          self?.exporting = false
          switch result {
          case .success:
            self?.notify("样书 PDF 已导出")
            NSWorkspace.shared.activateFileViewerSelecting([url])
          case .failure(let e): _ = self?.alert("未能导出", e.localizedDescription)
          }
        }
      }
    }
  #endif
}
