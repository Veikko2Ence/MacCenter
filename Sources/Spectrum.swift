import AudioToolbox
import Combine
import Foundation

final class SpectrumMeter {
  private let bands = UnsafeMutablePointer<MCBand>.allocate(capacity: 6)
  init(rate: Double) {
    for (i, hz) in [70.0, 180, 440, 1050, 2800, 7200].enumerated() {
      MCBandInit(bands + i, hz, rate)
    }
  }
  deinit { bands.deallocate() }
  func process(_ data: UnsafePointer<Float>, count: Int, stride: Int) {
    MCMeasure(bands, data, Int32(count), Int32(stride))
  }
  var levels: [Double] {
    (0..<6).map { log1p(40 * Double(MCLevel(bands, Int32($0))) / 1e6) / log(41) }
  }
}

// A private input-only tap. Unlike Mixer it never mutes or re-routes the player.
@available(macOS 14.2, *)
final class SpectrumTap {
  private var tap: UInt32 = 0, device: UInt32 = 0
  private var callback: AudioDeviceIOProcID?
  func start(_ processes: [UInt32]) throws -> SpectrumMeter {
    let description = CATapDescription(stereoMixdownOfProcesses: processes)
    description.name = "MacCenter Music"
    description.isPrivate = true
    description.muteBehavior = .unmuted
    func check(_ result: OSStatus) throws {
      if result != noErr {
        throw Issue("Спектр недоступен (\(result)). Проверьте доступ к системному аудио.")
      }
    }
    try check(AudioHardwareCreateProcessTap(description, &tap))
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    var format = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout.size(ofValue: format))
    try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format))
    guard format.mSampleRate >= 16000, format.mBitsPerChannel == 32,
      format.mFormatFlags & kAudioFormatFlagIsFloat != 0
    else { throw Issue("Спектр не поддерживает этот формат звука.") }
    guard let uid = audioString(tap, kAudioTapPropertyUID) else {
      throw Issue("Аудиопоток недоступен.")
    }
    let config: [String: Any] = [
      kAudioAggregateDeviceNameKey: "MacCenter Music",
      kAudioAggregateDeviceUIDKey: UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceTapAutoStartKey: true,
      kAudioAggregateDeviceTapListKey: [
        [kAudioSubTapUIDKey: uid, kAudioSubTapDriftCompensationKey: true]
      ],
    ]
    try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device))
    let meter = SpectrumMeter(rate: format.mSampleRate)
    try check(
      AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { _, input, _, _, _ in
        let buffer = input.pointee.mBuffers
        guard buffer.mNumberChannels > 0, let data = buffer.mData else { return }
        meter.process(
          data.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / 4,
          stride: Int(buffer.mNumberChannels))
      })
    try check(AudioDeviceStart(device, callback))
    return meter
  }
  deinit {
    if let callback {
      AudioDeviceStop(device, callback)
      AudioDeviceDestroyIOProcID(device, callback)
    }
    if device != 0 { AudioHardwareDestroyAggregateDevice(device) }
    if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
  }
}

final class MusicSpectrum: ObservableObject {
  @Published private(set) var meter: SpectrumMeter?
  @Published private(set) var failure: String?
  private let queue = DispatchQueue(label: "MacCenter.music.spectrum", qos: .utility)
  private var capture: AnyObject?
  private var active = [UInt32]()
  func select(_ ids: [UInt32]) {
    guard ids != active else { return }
    active = ids
    meter = nil
    failure = nil
    guard #available(macOS 14.2, *) else { return }
    queue.async { [self] in
      capture = nil
      guard !ids.isEmpty else { return }
      do {
        let tap = SpectrumTap()
        let next = try tap.start(ids)
        capture = tap
        DispatchQueue.main.async { if self.active == ids { self.meter = next } }
      } catch {
        DispatchQueue.main.async {
          if self.active == ids { self.failure = error.localizedDescription }
        }
      }
    }
  }
}
