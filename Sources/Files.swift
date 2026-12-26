import Combine
import CoreServices
import Foundation

struct AgedFile: Identifiable, Equatable {
  let id: URL, size: Int64, inode: UInt64, modified: Date, opened: Date?
  var last: Date { opened ?? modified }
  init?(_ url: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard attributes[.type] as? FileAttributeType == .typeRegular,
      let size = attributes[.size] as? NSNumber,
      let inode = attributes[.systemFileNumber] as? NSNumber,
      let modified = attributes[.modificationDate] as? Date
    else { return nil }
    self.id = url
    self.size = size.int64Value
    self.inode = inode.uint64Value
    self.modified = modified
    opened = MDItemCreateWithURL(nil, url as CFURL).flatMap {
      MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date
    }
  }
  var unchanged: Bool { (try? AgedFile(id)) == self }
  func trash() throws {
    guard unchanged else { throw Issue("Файл изменился или недоступен. Обновите список.") }
    try FileManager.default.trashItem(at: id, resultingItemURL: nil)
  }
}
struct ScanProgress {
  var checked = 0, skipped = 0
}
func scan(_ directory: URL, days: Int, progress: (ScanProgress) -> Void = { _ in }) throws
  -> [AgedFile]
{
  let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
  let blocked: Set<String> = [
    "/System", "/Library", "/Applications", "/Volumes", "/private", "/usr", "/bin", "/sbin", "/opt",
    "/dev", "/cores", "/Network",
  ]
  let ignore: Set<String> = [
    "node_modules", "DerivedData", "Pods", "Library", "vendor", "__pycache__", "venv", "Carthage",
    "target", "build",
  ]
  let keys: [URLResourceKey] = [
    .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey,
    .isPackageKey,
  ]
  let requested = Set(keys)
  var counts = ScanProgress()
  var hits = [AgedFile]()
  let root = directory.resolvingSymlinksInPath()
  guard !ignore.contains(root.lastPathComponent),
    (try root.resourceValues(forKeys: [.isPackageKey])).isPackage != true
  else { throw Issue("Выберите папку вне приложений и зависимостей.") }
  guard
    !blocked.contains(where: { root.path == $0 || root.path.hasPrefix($0 + "/") })
      || root.path.hasPrefix(
        FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/")
  else { throw Issue("Выберите папку с пользовательскими файлами.") }
  guard
    let walker = FileManager.default.enumerator(
      at: root, includingPropertiesForKeys: keys,
      options: [.skipsHiddenFiles, .skipsPackageDescendants],
      errorHandler: { _, _ in
        counts.skipped += 1
        return true
      })
  else { throw Issue("Не удалось открыть папку.") }
  for case let url as URL in walker {
    try Task.checkCancellation()
    counts.checked += 1
    if counts.checked % 500 == 0 { progress(counts) }
    do {
      let info = try url.resourceValues(forKeys: requested)
      if info.isSymbolicLink == true { continue }
      if info.isDirectory == true {
        if blocked.contains(url.path) || ignore.contains(url.lastPathComponent)
          || info.isPackage == true || url.pathExtension == "app"
        {
          walker.skipDescendants()
        }
        continue
      }
      guard info.isRegularFile == true, let date = info.contentModificationDate, date <= cutoff
      else { continue }
      try autoreleasepool {
        if let entry = try AgedFile(url), entry.last <= cutoff { hits.append(entry) }
      }
    } catch { counts.skipped += 1 }
  }
  progress(counts)
  try Task.checkCancellation()
  return hits.sorted { $0.last < $1.last }
}

@MainActor final class FileSearch: ObservableObject {
  @Published var root = URL(fileURLWithPath: "/")
  @Published var days = 30
  @Published var progress = ScanProgress()
  @Published var entries: [AgedFile]?
  @Published var active = false
  @Published var message: String?
  private var task: Task<Void, Never>?
  func clear() {
    entries = nil
    message = nil
    progress = ScanProgress()
  }
  func start() {
    guard !active else { return }
    clear()
    active = true
    let directory = root
    let period = days
    task = Task {
      let work = Task.detached(priority: .utility) { [self] in
        try scan(directory, days: period) { count in
          DispatchQueue.main.async { self.progress = count }
        }
      }
      defer {
        active = false
        task = nil
      }
      do {
        let result = try await withTaskCancellationHandler(
          operation: { try await work.value }, onCancel: { work.cancel() })
        try Task.checkCancellation()
        entries = result
      } catch is CancellationError { message = "Поиск остановлен." } catch {
        message = error.localizedDescription
      }
    }
  }
  func cancel() { task?.cancel() }
}
