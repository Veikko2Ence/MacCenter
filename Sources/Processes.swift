import AppKit

func listeners(_ output: String) -> [Int32: Set<Int>] {
  var result: [Int32: Set<Int>] = [:]
  var pid: Int32?
  for line in output.split(separator: "\n") {
    if line.first == "p" { pid = Int32(line.dropFirst()) }
    if line.first == "n", let pid, let raw = line.split(separator: ":").last, let port = Int(raw),
      (1...65535).contains(port)
    {
      result[pid, default: []].insert(port)
    }
  }
  return result
}

struct Issue: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

func command(_ path: String, _ args: [String], allowEmpty: Bool = false, timeout: Double = 8) throws
  -> String
{
  let process = Process()
  let pipe = Pipe()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = args
  process.environment = [
    "LC_ALL": "C", "HOME": NSHomeDirectory(),
    "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
  ]
  process.standardOutput = pipe
  process.standardError = FileHandle.nullDevice
  try process.run()
  DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
    if process.isRunning { process.terminate() }
  }
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  guard process.terminationStatus == 0 || (allowEmpty && process.terminationStatus == 1) else {
    throw Issue(
      "Не удалось выполнить \(URL(fileURLWithPath:path).lastPathComponent). Проверьте состояние службы и повторите попытку."
    )
  }
  return String(decoding: data, as: UTF8.self)
}

private func birth(_ pid: Int32) -> UInt64? {
  var info = proc_bsdinfo()
  let size = Int32(MemoryLayout.size(ofValue: info))
  guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
    info.pbi_uid == getuid(), info.pbi_ruid == getuid()
  else { return nil }
  return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
}

private func directory(_ pid: Int32) -> String? {
  var info = proc_vnodepathinfo()
  let size = Int32(MemoryLayout.size(ofValue: info))
  guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
  let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) {
    String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
  }
  return path.isEmpty || path == "/" ? nil : path
}

private func executablePath(_ pid: Int32) -> String? {
  var buffer = [CChar](repeating: 0, count: 4096)
  guard proc_pidpath(pid, &buffer, 4096) > 0 else { return nil }
  return String(cString: buffer)
}
struct MacProcess: Identifiable {
  let id: Int32, start: UInt64, name: String, executable: String, cpu: Double, memory: Int64,
    ports: [Int], folder: String?
  var age: Double { max(0, Date().timeIntervalSince1970 - Double(start) / 1_000_000) }
  var priority: Int {
    if !canStop { return 3 }
    if ports.contains(where: {
      [3000, 3001, 4200, 5000, 5173, 5174, 8000, 8080, 8081, 8888].contains($0)
    }) {
      return 0
    }
    if executable.contains(".app/") { return 2 }
    return 1
  }
  var icon: NSImage {
    let bundle = executable.range(of: ".app/").map { String(executable[..<$0.upperBound]) }
    return NSWorkspace.shared.icon(forFile: bundle ?? executable)
  }
  var canStop: Bool {
    guard id != getpid(), !executable.isEmpty else { return false }
    return !["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains(
      where: executable.hasPrefix)
  }
  func stop() throws {
    guard canStop, birth(id) == start, executablePath(id) == executable else {
      throw Issue("Процесс изменился или защищён. Обновите список.")
    }
    if let app = NSRunningApplication(processIdentifier: id), app.activationPolicy == .regular {
      guard app.terminate() else { throw Issue("Приложение отклонило завершение.") }
    } else if kill(id, SIGTERM) != 0 {
      throw Issue(String(cString: strerror(errno)))
    }
  }
}

func jobs() throws -> [MacProcess] {
  let user = String(getuid())
  let ports = listeners(
    try command(
      "/usr/sbin/lsof", ["-nP", "-a", "-u", user, "-iTCP", "-sTCP:LISTEN", "-Fpn"], allowEmpty: true
    ))
  let rows = try command("/bin/ps", ["-ww", "-U", user, "-o", "pid=,pcpu=,rss=,comm="])
  var result: [MacProcess] = []
  for row in rows.split(separator: "\n") {
    let parts = row.split(maxSplits: 3, whereSeparator: { $0.isWhitespace })
    guard parts.count == 4, let pid = Int32(parts[0]), let start = birth(pid),
      let cpu = Double(parts[1]), let rss = Int64(parts[2])
    else { continue }
    guard let path = executablePath(pid) else { continue }
    let name = URL(fileURLWithPath: path).lastPathComponent
    if name == "ps" && path == "/bin/ps" { continue }
    result.append(
      MacProcess(
        id: pid, start: start, name: name, executable: path, cpu: cpu, memory: rss * 1024,
        ports: ports[pid]?.sorted() ?? [], folder: ports[pid] == nil ? nil : directory(pid)))
  }
  return result.sorted { $0.cpu == $1.cpu ? $0.memory > $1.memory : $0.cpu > $1.cpu }
}
