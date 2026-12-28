import AppKit
import AudioToolbox

private let systemID = AudioObjectID(kAudioObjectSystemObject)
private let outputScope = kAudioObjectPropertyScopeOutput
private let volumeKey = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
private func address(_ key: UInt32, _ scope: UInt32) -> AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
}
private let globalScope = kAudioObjectPropertyScopeGlobal
private func property<T>(_ id: UInt32, _ key: UInt32, _ initial: T, _ scope: UInt32 = globalScope)
  -> T?
{
  var value = initial
  var addr = address(key, scope)
  var bytes = UInt32(MemoryLayout<T>.size)
  let status = withUnsafeMutablePointer(to: &value) {
    AudioObjectGetPropertyData(id, &addr, 0, nil, &bytes, $0)
  }
  return status == 0 ? value : nil
}
func audioString(_ id: UInt32, _ key: UInt32) -> String? {
  let value: Unmanaged<CFString>? = property(id, key, Optional<Unmanaged<CFString>>.none) ?? nil
  return value?.takeRetainedValue() as String?
}
private func ids(_ id: UInt32, _ key: UInt32, _ scope: UInt32 = globalScope) -> [UInt32] {
  var addr = address(key, scope)
  var bytes: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &bytes) == 0, bytes > 0 else { return [] }
  var items = [UInt32](repeating: 0, count: Int(bytes) / 4)
  guard AudioObjectGetPropertyData(id, &addr, 0, nil, &bytes, &items) == 0 else { return [] }
  return Array(items.prefix(Int(bytes) / 4))
}
private func write<T>(_ id: UInt32, _ key: UInt32, _ value: T, _ scope: UInt32 = globalScope) throws
{
  var addr = address(key, scope)
  let status = withUnsafePointer(to: value) {
    AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<T>.size), $0)
  }
  if status != 0 { throw Issue("Устройство отклонило изменение (\(status)).") }
}

func attenuate(
  _ source: UnsafePointer<Float>, _ target: UnsafeMutablePointer<Float>, _ samples: Int,
  _ gain: Float
) {
  for i in 0..<samples { target[i] = source[i] * gain }
}

private final class AtomicWord {
  private let storage = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
  init(_ value: UInt32) { storage.initialize(to: value) }
  deinit {
    storage.deinitialize(count: 1)
    storage.deallocate()
  }
  var value: UInt32 {
    get { MCLoad(storage) }
    set { MCStore(storage, newValue) }
  }
}

private final class Mixer {
  var tap: UInt32 = 0, device: UInt32 = 0
  var callback: AudioDeviceIOProcID?
  let level = AtomicWord(Float(1).bitPattern)
  private let failure = AtomicWord(0)
  var invalid: Bool {
    get { failure.value != 0 }
    set { failure.value = newValue ? 1 : 0 }
  }
  var gain: Float {
    get { Float(bitPattern: level.value) }
    set { level.value = newValue.bitPattern }
  }
  @available(macOS 14.2, *)
  func start(processes: [UInt32], output: UInt32) throws {
    guard let uid = audioString(output, kAudioDevicePropertyDeviceUID) else {
      throw Issue("Выход недоступен.")
    }
    guard !processes.isEmpty,
      processes.allSatisfy({ ids($0, kAudioProcessPropertyDevices, outputScope) == [output] })
    else { throw Issue("Аудиовыход приложения изменился. Повторите попытку.") }
    let description = CATapDescription(processes: processes, deviceUID: uid, stream: 0)
    description.name = "MacCenter"
    description.isPrivate = true
    description.muteBehavior = .mutedWhenTapped
    func check(_ status: OSStatus) throws {
      if status != noErr {
        throw Issue(
          "Не удалось включить микшер (\(status)). Проверьте разрешение на запись системного аудио в настройках конфиденциальности."
        )
      }
    }
    try check(AudioHardwareCreateProcessTap(description, &tap))
    guard let tapUID = audioString(tap, kAudioTapPropertyUID) else {
      throw Issue("Нет доступа к аудиопотоку.")
    }
    let config: [String: Any] = [
      kAudioAggregateDeviceNameKey: "MacCenter Mix",
      kAudioAggregateDeviceUIDKey: UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceMainSubDeviceKey: uid,
      kAudioAggregateDeviceSubDeviceListKey: [
        [kAudioSubDeviceUIDKey: uid, kAudioSubDeviceInputChannelsKey: 0]
      ],
      kAudioAggregateDeviceTapAutoStartKey: true,
      kAudioAggregateDeviceTapListKey: [
        [kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true]
      ],
    ]
    try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device))
    // Never route a physical input or a mix of unrelated streams.
    guard ids(device, kAudioAggregateDevicePropertySubTapList).count == 1,
      ids(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).count == 1,
      let format = property(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()),
      format.mChannelsPerFrame == 2, format.mBitsPerChannel == 32,
      format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
      let stream = ids(device, kAudioDevicePropertyStreams, outputScope).first,
      let out = property(stream, kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription()),
      out.mChannelsPerFrame == 2, out.mBitsPerChannel == 32,
      out.mFormatFlags & kAudioFormatFlagIsFloat != 0
    else { throw Issue("Для микшера нужен стереовыход Float32.") }
    try check(
      AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) {
        [weak self] _, input, _, output, _ in
        guard let self else { return }
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        guard inputs.count == 1, let src = inputs.first, let dst = outputs.first,
          src.mNumberChannels == 2, dst.mNumberChannels == 2,
          src.mDataByteSize == dst.mDataByteSize, let from = src.mData, let to = dst.mData
        else {
          self.invalid = true
          return
        }
        attenuate(
          from.assumingMemoryBound(to: Float.self), to.assumingMemoryBound(to: Float.self),
          Int(src.mDataByteSize) / 4, self.gain)
      })
    try check(AudioDeviceStart(device, callback))
  }
  func close() {
    if let callback {
      AudioDeviceStop(device, callback)
      AudioDeviceDestroyIOProcID(device, callback)
      self.callback = nil
    }
    if device != 0 {
      AudioHardwareDestroyAggregateDevice(device)
      device = 0
    }
    if #available(macOS 14.2, *), tap != 0 {
      AudioHardwareDestroyProcessTap(tap)
      tap = 0
    }
  }
  deinit { close() }
}

struct Output: Identifiable, Equatable { let id: UInt32, name: String }
struct Player: Identifiable, Equatable { let id: String, name: String, processes: [UInt32] }
private final class AudioEngine {
  var current: UInt32 = 0
  var outputs: [Output] = []
  var volume: Float?
  var players: [Player] = []
  var error: String?
  var muted = false
  private var mixes: [String: Mixer] = [:]
  var mixing: Bool { !mixes.isEmpty }
  func reset() {
    for mix in mixes.values { mix.close() }
    mixes.removeAll()

  }
  func refresh() {
    let next = property(systemID, kAudioHardwarePropertyDefaultOutputDevice, UInt32(0)) ?? 0
    if current != next {
      reset()
      current = next
    }
    outputs = ids(systemID, kAudioHardwarePropertyDevices).compactMap { id in
      guard !ids(id, kAudioDevicePropertyStreams, outputScope).isEmpty,
        let name = audioString(id, kAudioObjectPropertyName), name != "MacCenter Mix"
      else { return nil }
      return Output(id: id, name: name)
    }
    volume = property(current, volumeKey, Float(0), outputScope)
    muted = property(current, kAudioDevicePropertyMute, UInt32(0), outputScope) == 1
    guard #available(macOS 14.2, *) else { return }
    var groups: [String: [UInt32]] = [:]
    var names: [String: String] = [:]
    for id in ids(systemID, kAudioHardwarePropertyProcessObjectList) {
      guard property(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1,
        let pid = property(id, kAudioProcessPropertyPID, Int32(0)), pid > 1, pid != getpid(),
        ids(id, kAudioProcessPropertyDevices, outputScope) == [current]
      else { continue }
      let app = NSRunningApplication(processIdentifier: pid)
      let key =
        app?.bundleIdentifier ?? audioString(id, kAudioProcessPropertyBundleID) ?? String(pid)
      groups[key, default: []].append(id)
      names[key] = app?.localizedName ?? key
    }
    let updated = groups.map {
      Player(id: $0.key, name: names[$0.key] ?? $0.key, processes: $0.value.sorted())
    }.sorted { $0.name < $1.name }
    for player in players
    where groups[player.id]?.sorted() != player.processes
      || mixes[player.id]?.invalid == true
    {
      if let mix = mixes.removeValue(forKey: player.id) {
        if mix.invalid {
          error = "Формат выхода не поддерживается. Исходный звук восстановлен."
        }
        mix.close()
      }
    }
    players = updated
  }
  func select(_ device: UInt32) {
    guard property(systemID, kAudioHardwarePropertyDefaultOutputDevice, UInt32(0)) != device else {
      refresh()
      return
    }
    do {
      reset()
      try write(systemID, kAudioHardwarePropertyDefaultOutputDevice, device)
      refresh()
    } catch { self.error = error.localizedDescription }
  }
  func setVolume(_ value: Float) {
    do {
      try write(current, volumeKey, value, outputScope)
      volume = value
      if muted && value > 0 {
        try write(current, kAudioDevicePropertyMute, UInt32(0), outputScope)
        muted = false
      }
    } catch { self.error = error.localizedDescription }
  }
  func gain(_ player: Player) -> Float { mixes[player.id]?.gain ?? 1 }
  func adjust(_ player: Player, _ gain: Float) {
    guard #available(macOS 14.2, *), players.contains(player) else { return }
    if gain >= 1 {
      mixes.removeValue(forKey: player.id)?.close()
    } else if let mix = mixes[player.id] {
      mix.gain = gain
    } else {
      let mix = Mixer()
      mix.gain = gain
      do {
        try mix.start(processes: player.processes, output: current)
        mixes[player.id] = mix
      } catch {
        mix.close()
        self.error = error.localizedDescription
      }
    }

  }
}

// One queue owns all HAL resources. Keep device enumeration and tap teardown off the UI thread.
private struct AudioState: Equatable {
  var current: UInt32 = 0, outputs: [Output] = [], volume: Float?, players: [Player] = [],
    muted = false, mixing = false, gains: [String: Float] = [:]
}
final class Sound: ObservableObject {
  private let queue = DispatchQueue(label: "MacCenter.audio", qos: .userInitiated)
  private let engine = AudioEngine()
  @Published private var state = AudioState()
  var onMixingChange: (() -> Void)?
  private var pending = 0
  var busy: Bool { pending > 0 }
  var current: UInt32 { state.current }
  var outputs: [Output] { state.outputs }
  var volume: Float? { state.volume }
  var players: [Player] { state.players }
  var muted: Bool { state.muted }
  var mixing: Bool { state.mixing }
  var error: String?
  func gain(_ player: Player) -> Float { state.gains[player.id] ?? 1 }
  private func submit(_ action: @escaping (AudioEngine) -> Void) {
    pending += 1
    queue.async { [self] in
      action(engine)
      let snapshot = AudioState(
        current: engine.current, outputs: engine.outputs, volume: engine.volume,
        players: engine.players, muted: engine.muted, mixing: engine.mixing,
        gains: Dictionary(uniqueKeysWithValues: engine.players.map { ($0.id, engine.gain($0)) }))
      let issue = engine.error
      engine.error = nil
      DispatchQueue.main.async { [self] in
        pending -= 1
        if let issue { error = issue }
        if !busy && state != snapshot {
          let changed = state.mixing != snapshot.mixing
          state = snapshot
          if changed { onMixingChange?() }
        }
      }
    }
  }
  func refresh() { if !busy { submit { $0.refresh() } } }
  func select(_ device: UInt32) { submit { $0.select(device) } }
  func close(_ completion: @escaping () -> Void) {
    queue.async { [self] in
      engine.reset()
      DispatchQueue.main.async { completion() }
    }
  }
  func reset() { submit { $0.reset() } }
  func setVolume(_ value: Float) {
    state.volume = value
    submit { $0.setVolume(value) }
  }
  func adjust(_ player: Player, _ gain: Float) {
    state.gains[player.id] = gain
    submit { $0.adjust(player, gain) }
  }
}

// Subscribe to output transitions so the music panel never polls for silent apps.
final class MusicOutputs {
  private let queue = DispatchQueue(label: "MacCenter.music.outputs", qos: .utility)
  private var watched = Set<UInt32>()
  private var callback: (([String: [UInt32]]) -> Void)?
  private var manual = [String]()
  private var previous: [String: [UInt32]]?
  private var pendingRead = false
  private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
    // HAL can publish a process before its output flag settles. Coalesce each burst.
    guard let self, !pendingRead else { return }
    pendingRead = true
    queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
      self?.pendingRead = false
      self?.read()
    }
  }
  private func observe(_ id: UInt32, _ key: UInt32, _ on: Bool) {
    var addr = address(key, globalScope)
    if on {
      AudioObjectAddPropertyListenerBlock(id, &addr, queue, listener)
    } else {
      AudioObjectRemovePropertyListenerBlock(id, &addr, queue, listener)
    }
  }
  func configure(manual: [String], callback: (([String: [UInt32]]) -> Void)?) {
    queue.async { [self] in
      if (self.callback == nil) != (callback == nil) {
        observe(systemID, kAudioHardwarePropertyProcessObjectList, callback != nil)
      }
      self.callback = callback
      self.manual = manual
      previous = nil
      read()
    }
  }
  private func read() {
    let clients: Set<UInt32> =
      callback == nil ? [] : Set(ids(systemID, kAudioHardwarePropertyProcessObjectList))
    for id in watched.symmetricDifference(clients) {
      for key in [
        kAudioProcessPropertyIsRunning, kAudioProcessPropertyIsRunningOutput,
        kAudioProcessPropertyDevices,
      ] {
        observe(id, key, clients.contains(id))
      }
    }
    watched = clients
    guard let callback else { return }
    var result = [String: [UInt32]]()
    for id in clients.sorted() {
      guard property(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1,
        let pid = property(id, kAudioProcessPropertyPID, Int32(0)), pid > 1, pid != getpid()
      else { continue }
      let bundle = audioString(id, kAudioProcessPropertyBundleID) ?? ""
      let running = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
      if let owner = MusicSource.owner(bundle, manual: manual)
        ?? MusicSource.owner(running, manual: manual)
      {
        result[owner, default: []].append(id)
      }
    }
    guard previous != result else { return }
    previous = result
    DispatchQueue.main.async { callback(result) }
  }
}
