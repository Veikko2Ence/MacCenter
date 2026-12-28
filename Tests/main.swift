import AppKit
import Foundation

let ports = listeners("p123\nn*:3000\nn[::1]:3000\nn127.0.0.1:8080\np456\nn*:9000\n")
precondition(ports == [123: [3000, 8080], 456: [9000]])
let server = Process()
server.executableURL = URL(
  fileURLWithPath: ProcessInfo.processInfo.environment["TEST_PYTHON"] ?? "/usr/bin/python3")
server.arguments = ["-m", "http.server", "0", "--bind", "127.0.0.1", "--directory", ".build"]
server.standardOutput = FileHandle.nullDevice
try server.run()
do {
  defer { if server.isRunning { server.terminate() } }
  var found: MacProcess?
  for _ in 0..<12 {
    Thread.sleep(forTimeInterval: 0.2)
    found = try jobs().first { $0.id == server.processIdentifier && !$0.ports.isEmpty }
    if found != nil { break }
  }
  guard let job = found else { fatalError("server missing") }
  precondition(job.canStop)
  try job.stop()
  for _ in 0..<20 where server.isRunning { Thread.sleep(forTimeInterval: 0.05) }
  precondition(!server.isRunning)
  precondition((try? job.stop()) == nil)
}
let now = Date()
let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: temp) }
let file = temp.appendingPathComponent("old.txt")
try Data("test".utf8).write(to: file)
try FileManager.default.setAttributes(
  [.modificationDate: now.addingTimeInterval(-32 * 86400)], ofItemAtPath: file.path)
try FileManager.default.createSymbolicLink(
  at: temp.appendingPathComponent("link"), withDestinationURL: file)
let old = try scan(temp, days: 30)
precondition(old.count == 1 && old.first?.size == 4)
try Data("new".utf8).write(to: file, options: .atomic)
precondition(!old[0].unchanged)
let recent = try scan(temp, days: 30)
precondition(recent.isEmpty)
let desktop = Performance(
  intel: false, battery: false, automatic: true, lowPower: false, thermal: .nominal)
let intel = Performance(
  intel: true, battery: false, automatic: true, lowPower: false, thermal: .nominal)
let saving = Performance(
  intel: true, battery: true, automatic: true, lowPower: false, thermal: .nominal)
let hot = Performance(
  intel: true, battery: false, automatic: false, lowPower: false, thermal: .serious)
precondition(desktop.fps == 10 && intel.fps < desktop.fps)
precondition(
  saving.saving && saving.fps < intel.fps && saving.sampleInterval > intel.sampleInterval)
precondition(hot.fps < saving.fps && hot.scanInterval > saving.scanInterval)
precondition(hot.ocrLimit <= saving.ocrLimit && saving.ocrLimit < intel.ocrLimit)
precondition(
  Performance(intel: true, battery: true, automatic: false, lowPower: false, thermal: .nominal)
    == intel)
precondition(
  Performance(intel: true, battery: false, automatic: false, lowPower: true, thermal: .nominal)
    == saving)
let ticks = Ticks()
Thread.sleep(forTimeInterval: 0.1)
let reading = Pulse(previous: ticks)
precondition((0...1).contains(reading.cpu) && reading.ram > 0 && reading.ram <= 1)
precondition(reading.totalDisk > reading.freeDisk && reading.freeDisk > 0)
let nextReading = Pulse(previous: reading.ticks, cached: reading)
precondition(nextReading.battery == reading.battery && nextReading.freeDisk == reading.freeDisk)
let sound = Sound()
for _ in 0..<100 { sound.refresh() }
let deadline = Date().addingTimeInterval(4)
while sound.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
precondition(!sound.busy)
precondition(!sound.outputs.isEmpty && sound.current != 0)
precondition(sound.outputs.contains { $0.id == sound.current })
var samples: [Float] = [1, -1, 0.5, -0.5]
var quieter = [Float](repeating: 0, count: 4)
attenuate(samples, &quieter, 4, 0.25)
precondition(quieter == [0.25, -0.25, 0.125, -0.125])
precondition(webLink("javascript:alert(0)") == nil && webLink("https://example.org") != nil)
let board = NSPasteboard.withUniqueName()
defer { board.releaseGlobally() }
let small = Clips(memory: 8 << 30)
precondition(small.limitMB == 24 && Clips(memory: 16 << 30).limitMB == 64)
for i in 1...3 {
  board.clearContents()
  board.setData(Data(repeating: UInt8(i), count: 12 << 20), forType: .png)
  small.read(board)
}
precondition(small.items.count == 2 && small.items.last?.data?.first == 2)
board.clearContents()
let clips = Clips()
board.setString("secret", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
board.setString("secret", forType: .string)
clips.read(board)
precondition(clips.items.isEmpty)
for i in 0...100 {
  board.clearContents()
  board.setString("line \(i)", forType: .string)
  clips.read(board)
}
precondition(clips.items.count == 100 && clips.items.first?.text == "line 100")
let intelHealth = BatteryHealth(
  system: nil, values: ["DesignCapacity": 5000, "MaxCapacity": 4100, "CycleCount": 812])
precondition(intelHealth.wear == 18 && intelHealth.estimated && intelHealth.cycles == 812)
precondition(
  BatteryHealth(system: 98, values: ["DesignCapacity": 4629, "NominalChargeCapacity": 4458]).wear
    == 2)
precondition(
  BatteryHealth(system: nil, values: ["MaxCapacity": 100, "DesignCapacity": 5000]).wear == nil)
precondition(
  BatteryHealth(system: nil, values: ["MaxCapacity": 5050, "DesignCapacity": 5000]).wear == 0)
if let actual = BatteryHealth.read() {
  print("Battery", actual.capacity as Any, actual.estimated, actual.cycles as Any)
}
precondition(memoryText(17_179_869_184) == "16 ГБ")
let cid = String(repeating: "a", count: 64)
let containerRows = containers(
  cid + "|api|project\n" + String(repeating: "b", count: 64) + "|db|project\ninvalid|bad|project",
  stats: cid + "|115MiB / 6GiB")
precondition(
  containerRows.count == 2 && containerRows.first?.memory == "115MiB"
    && containerRows.last?.memory == nil)
precondition(stopIDs(containerRows) == ["stop", cid, String(repeating: "b", count: 64)])
for part in ["Docs", "node_modules", ".hidden", "Demo.app"] {
  let dir = temp.appendingPathComponent(part)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  let f = dir.appendingPathComponent("saved.txt")
  try Data("x".utf8).write(to: f)
  try FileManager.default.setAttributes(
    [.modificationDate: now.addingTimeInterval(-45 * 86400)], ofItemAtPath: f.path)
}
let nested = try scan(temp, days: 30)
precondition(
  nested.count == 1 && nested.first?.id.deletingLastPathComponent().lastPathComponent == "Docs")

precondition(advice(pressure: 1, freeGB: 25, hot: false).isEmpty)
precondition(advice(pressure: 2, freeGB: 25, hot: false).first?.kind == .memory)
precondition(advice(pressure: 1, freeGB: 4, hot: true).count == 2)

precondition(MagicText.layout("Ghbdtn vbh!") == "Привет мир!")
precondition(MagicText.layout("Руддщ") == "Hello")
precondition(MagicText.spaces("  раз    два  \n три\t  четыре ") == "раз два\nтри четыре")
precondition(MagicText.list("первый\n\nвторой") == "• первый\n• второй")
precondition(MagicText.hex(" #a1B ") == 0xAA11BB)
precondition(MagicText.hex("zzzzzz") == nil)
precondition(calculate("150 * 1.2") == 180)
precondition(calculate("−(2,5 + 2) × 4 + 8 ÷ 2") == -14)
precondition(calculate("1 / 0") == nil && calculate("1 2+3") == nil && calculate("3+abc") == nil)
precondition(calculate("2 + 3 * 4") == 14)
let display = CGRect(x: -1440, y: 200, width: 1440, height: 900)
let region = captureArea(CGRect(x: -1340, y: 800, width: 200, height: 100), in: display)
precondition(region == CGRect(x: 100, y: 200, width: 200, height: 100))
precondition(
  pixelArea(region, in: display.size, pixels: CGSize(width: 2880, height: 1800))
    == CGRect(x: 200, y: 400, width: 400, height: 200))

precondition(MusicSource.site("https://music.youtube.com/watch?v=1") == "YouTube Music")
precondition(MusicSource.site("https://soundcloud.com/artist/track") == "SoundCloud")
precondition(MusicSource.site("https://music.youtube.com.example.org/video") == nil)
precondition(MusicSource.site("https://www.youtube.com/watch?v=1") == nil)
precondition(MusicSource.site("https://music.yandex.ru/album") == "Яндекс Музыка")
precondition(
  MusicSource.owner("ru.yandex.desktop.music.helper", manual: []) == "ru.yandex.desktop.music")
precondition(MusicSource.owner("org.example.Call", manual: []) == nil)
precondition(
  MusicSource.owner("org.example.Player.helper", manual: ["org.example.Player"])
    == "org.example.Player")
var playback = Playback()
let song = MusicTrack(app: MusicSource.music, service: "Музыка", title: "Трек", artist: "")
playback.update(song, at: now)
playback.update(nil, at: now)
playback.update(nil, at: now.addingTimeInterval(4.9))
precondition(playback.track == song && playback.pausedAt != nil)
playback.update(song, at: now.addingTimeInterval(5))
precondition(playback.pausedAt == nil)
playback.update(nil, at: now.addingTimeInterval(7))
playback.update(nil, at: now.addingTimeInterval(12))
precondition(playback.track == nil)

func strongestBand(_ hz: Double) -> Int {
  let meter = SpectrumMeter(rate: 48000)
  let signal = (0..<4800).map { Float(sin(2 * Double.pi * hz * Double($0) / 48000)) }
  signal.withUnsafeBufferPointer { meter.process($0.baseAddress!, count: $0.count, stride: 1) }
  let levels = meter.levels
  return levels.firstIndex(of: levels.max()!)!
}
precondition(strongestBand(70) < strongestBand(840))
precondition(strongestBand(840) < strongestBand(7200))

var timelineSong = MusicTrack(
  app: MusicSource.spotify, service: "Spotify", title: "Test", artist: "", position: 15,
  duration: 200)
precondition(timelineSong.seekTime(fraction: 0.25) == 50)
precondition(timelineSong.seekTime(fraction: -1) == 0)
precondition(timelineSong.seekTime(fraction: 1.5) == 200)
precondition(timelineSong.seekTime(fraction: .nan) == nil)
precondition(song.seekTime(fraction: 0.5) == nil)
timelineSong.duration = 0
precondition(timelineSong.seekTime(fraction: 0.5) == nil)
precondition(MusicSource.spotifyCover("https://i.scdn.co/image/abc") != nil)
precondition(MusicSource.spotifyCover("https://i.scdn.co.bad.example/image/abc") == nil)
precondition(MusicSource.spotifyCover("http://i.scdn.co/image/abc") == nil)

let yandexSong = MusicTrack(app: MusicSource.yandex, service: "Яндекс Музыка", title: "Трек",
  artist: "Группа", position: 24, duration: 180)
precondition(yandexSong.seekTime(fraction: 0.5) == 90)
precondition(MusicTrack(app: MusicSource.yandex, service: "", title: "", artist: "")
  .seekTime(fraction: 0.5) == nil)
precondition(YandexInfo.title(" Трек Живая вода  ") == "Живая вода")
precondition(YandexInfo.title("Track Track 1") == "Track 1")
precondition(YandexInfo.title("Яндекс Музыка — собираем музыку для вас") == nil)
precondition(YandexInfo.artist("Артист Группа") == "Группа")
precondition(YandexInfo.seconds(" 1 минута, 24 секунды.") == 84)
precondition(YandexInfo.seconds("3 минуты, 6 секунд.") == 186)
precondition(YandexInfo.seconds("1:02:03") == 3723)
precondition(YandexInfo.seconds("1:68") == nil)
precondition(YandexInfo.seconds("Громкость 44%") == nil)
precondition(!YandexInfo.isTimeline("Управление громкостью"))
precondition(YandexInfo.isTimeline("Управление таймкодом"))
precondition(YandexInfo.seconds("84") == 84)
precondition(YandexInfo.seconds("0") == 0)
precondition(YandexInfo.seconds("1:2:3:4") == nil)
precondition(YandexInfo.seconds("0:00") == 0)
let pair = YandexInfo.timing(" 1 минута, 24 секунды. / 3 минуты, 6 секунд.")
precondition(pair?.elapsed == 84 && pair?.duration == 186)
precondition(YandexInfo.timing("3:05 / 0:40") == nil)
precondition(YandexInfo.timing("0:00 / 0:00") == nil)
precondition(YandexInfo.timing("Управление громкостью") == nil)
