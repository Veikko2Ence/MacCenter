import SwiftUI

struct Container: Identifiable {
  let id: String, name: String, project: String, memory: String?
}
func containers(_ rows: String, stats: String) -> [Container] {
  var usage = [String: String]()
  for line in stats.split(separator: "\n") {
    let parts = line.components(separatedBy: "|")
    if parts.count == 2 { usage[parts[0]] = parts[1].components(separatedBy: " / ").first }
  }
  return rows.split(separator: "\n").compactMap { line in
    let p = line.components(separatedBy: "|")
    guard p.count == 3, p[0].count == 64, p[0].allSatisfy(\.isHexDigit) else { return nil }
    return Container(
      id: p[0], name: p[1], project: p[2].isEmpty ? "Без проекта" : p[2], memory: usage[p[0]])
  }
}
func stopIDs(_ rows: [Container]) -> [String] { ["stop"] + rows.map(\.id) }

struct DockerState {
  var running: Bool?
  var endpoint: String?
  var rows: [Container] = []
  var notice: String?
  static func tool(_ name: String) -> String? {
    ["/opt/homebrew/bin/", "/usr/local/bin/", "/Applications/Docker.app/Contents/Resources/bin/"]
      .map { $0 + name }.first(where: FileManager.default.isExecutableFile)
  }
  static func load() -> DockerState {
    var result = DockerState()
    if let colima = tool("colima"), let list = try? command(colima, ["list", "--json"]) {
      for record in list.split(separator: "\n") {
        if let info = try? JSONSerialization.jsonObject(with: Data(record.utf8)) as? [String: Any],
          info["name"] as? String == "default", let status = info["status"] as? String,
          ["Running", "Stopped"].contains(status)
        {
          result.running = status == "Running"
        }
      }
    }
    guard let docker = tool("docker") else {
      result.notice = "Docker CLI не найден."
      return result
    }
    for path in [
      NSHomeDirectory() + "/.colima/default/docker.sock",
      NSHomeDirectory() + "/.docker/run/docker.sock", "/var/run/docker.sock",
    ] where FileManager.default.fileExists(atPath: path) {
      let socket = "unix://" + path
      let args = ["-H", socket]
      guard
        let list = try? command(
          docker,
          args + [
            "ps", "--no-trunc", "--format",
            "{{.ID}}|{{.Names}}|{{.Label \"com.docker.compose.project\"}}",
          ])
      else { continue }
      result.endpoint = socket
      let stats =
        list.isEmpty
        ? ""
        : try? command(
          docker,
          args + ["stats", "--no-stream", "--no-trunc", "--format", "{{.ID}}|{{.MemUsage}}"])
      result.rows = containers(list, stats: stats ?? "")
      if stats == nil { result.notice = "Не удалось получить данные о памяти." }
      return result
    }
    result.notice = "Нет подключения к локальному Docker."
    return result
  }
}
enum DevAction {
  case colima(Bool)
  case stop(String, String, [Container])
  var question: String {
    switch self {
    case .colima(let start): return start ? "Запустить Colima?" : "Остановить Colima?"
    case .stop(let name, _, _): return "Остановить \(name)?"
    }
  }
  var info: String {
    switch self {
    case .colima(let start):
      return start
        ? "Будет запущена виртуальная машина профиля default. Контейнеры с автозапуском могут включиться."
        : "Все процессы и контейнеры в виртуальной машине default будут остановлены."
    case .stop(_, _, let rows):
      return rows.map(\.name).joined(separator: ", ") + "\nДанные контейнеров не удаляются."
    }
  }
  func run() throws {
    switch self {
    case .colima(let start):
      guard let tool = DockerState.tool("colima") else { throw Issue("Colima не найдена.") }
      _ = try command(tool, [start ? "start" : "stop", "--profile", "default"], timeout: 180)
    case .stop(_, let endpoint, let rows):
      guard let docker = DockerState.tool("docker"), !rows.isEmpty else {
        throw Issue("Docker недоступен.")
      }
      _ = try command(docker, ["-H", endpoint] + stopIDs(rows), timeout: 120)
    }
  }
}

@MainActor final class Developer: ObservableObject {
  @Published var snapshot = DockerState()
  @Published var busy = false
  @Published var failure: String?
  func refresh(_ action: DevAction? = nil) {
    guard !busy else { return }
    busy = true
    failure = nil
    Task {
      let (data, message) = await Task.detached(priority: .utility) {
        var problem: String?
        do { try action?.run() } catch { problem = error.localizedDescription }
        return (DockerState.load(), problem)
      }.value
      snapshot = data
      failure = message
      busy = false
    }
  }
}
