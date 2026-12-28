import Foundation

// Replace only a previous build of this product with the same identifier.
func install() throws {
  guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileWriteInvalidFileName) }
  let source = URL(fileURLWithPath: CommandLine.arguments[1])
  let dest = URL(fileURLWithPath: CommandLine.arguments[2])
  let fm = FileManager.default
  guard let bundle = Bundle(url: source), let id = bundle.bundleIdentifier,
    bundle.executableURL?.lastPathComponent == "PageSpace"
  else { throw CocoaError(.fileReadCorruptFile) }
  if fm.fileExists(atPath: dest.path) {
    let values = try dest.resourceValues(forKeys: [.isSymbolicLinkKey])
    guard values.isSymbolicLink != true, let old = Bundle(url: dest),
      old.bundleIdentifier == id, old.executableURL?.lastPathComponent == "PageSpace"
    else { throw CocoaError(.fileWriteFileExists) }
    _ = try fm.replaceItemAt(dest, withItemAt: source)
  } else {
    try fm.moveItem(at: source, to: dest)
  }
}
do { try install() } catch {
  FileHandle.standardError.write(
    Data(("未能放置应用，请选择空的输出目录。" + error.localizedDescription + "\n").utf8))
  exit(1)
}
