import AppKit

@main struct Probe {
  static func main() throws {
    let outputs = MusicOutputs()
    let bundle = "local.test.MacCenterSilence"
    var changes: [Bool] = []
    outputs.configure(manual: [bundle]) { values in
      let seen = values[bundle] != nil
      if changes.last != seen { changes.append(seen) }
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.7))
    let p = Process()
    p.executableURL = URL(fileURLWithPath: ".build/MusicSilence.app/Contents/MacOS/MusicSilence")
    try p.run()
    RunLoop.main.run(until: Date().addingTimeInterval(6.3))
    p.waitUntilExit()
    print("Test manual app output transitions", changes)
    outputs.configure(manual: [], callback: nil)
    if changes != [false, true, false, true, false] { exit(2) }
  }
}
