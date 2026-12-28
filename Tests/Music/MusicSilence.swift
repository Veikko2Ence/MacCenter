import AVFoundation

let engine = AVAudioEngine()
let node = AVAudioPlayerNode()
engine.attach(node)
let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
buffer.frameLength = 44100
for i in 0..<2 { memset(buffer.floatChannelData![i], 0, 44100 * 4) }
engine.connect(node, to: engine.mainMixerNode, format: format)
Thread.sleep(forTimeInterval: 0.9)
for _ in 1...2 {
  try engine.start()
  node.scheduleBuffer(buffer, at: nil, options: .loops)
  node.play()
  Thread.sleep(forTimeInterval: 1.2)
  node.stop()
  engine.stop()
  Thread.sleep(forTimeInterval: 1)
}
