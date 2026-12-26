import CoreServices
import Foundation

struct Download: Identifiable, Equatable {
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
  var unchanged: Bool { (try? Download(id)) == self }
  func trash() throws {
    guard unchanged else { throw Issue("Файл изменился или недоступен. Обновите список.") }
    try FileManager.default.trashItem(at: id, resultingItemURL: nil)
  }
}
func scan(_ directory: URL, days: Int) throws -> [Download] {
  let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
  let files = try FileManager.default.contentsOfDirectory(
    at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
  return files.compactMap { try? Download($0) }.filter { $0.last <= cutoff }.sorted {
    $0.last < $1.last
  }
}
