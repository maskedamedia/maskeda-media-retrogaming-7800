import AVFoundation
import EmulatorCore

/// Bounded stereo queue. The render callback never waits for the UI thread.
private final class PCMQueue: @unchecked Sendable {
  private let lock = NSLock()
  private var samples = [Int16](repeating: 0, count: 8192)
  private var read = 0
  private var count = 0
  private var buffering = true

  private var threshold = 2096
  private var previous = [Int32](repeating: 0, count: 2)

  func append(_ stereo: [Int16], options: Options) {
    lock.lock()
    defer { lock.unlock() }
    guard count + stereo.count <= samples.count else { return }
    threshold = stereo.count * options.latency
    for (index, value) in stereo.enumerated() {
      let channel = index % 2
      let sample = options.filter ? Int16((Int32(value) + previous[channel] * 3) / 4) : value
      previous[channel] = Int32(sample)
      samples[(read + count) % samples.count] = sample
      count += 1
    }
  }

  func render(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
    for buffer in buffers {
      if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
    }
    guard lock.try() else { return }
    defer { lock.unlock() }
    if buffering && count < threshold { return }
    buffering = count < frames * 2
    for i in 0..<min(frames, count / 2) {
      for channel in 0..<2 {
        buffers[channel].mData?.assumingMemoryBound(to: Float.self)[i] =
          Float(samples[read]) / 32768
        read = (read + 1) % samples.count
        count -= 1
      }
    }
  }
}

@MainActor
final class AudioOutput {
  private var engine: AVAudioEngine?
  private var queue: PCMQueue?

  func start(rate: Double) {
    stop()
    let engine = AVAudioEngine()
    guard engine.outputNode.outputFormat(forBus: 0).channelCount > 0,
      let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
    else { return }
    let queue = PCMQueue()
    let node = AVAudioSourceNode(format: format) { _, _, frames, list in
      queue.render(UnsafeMutableAudioBufferListPointer(list), frames: Int(frames))
      return noErr
    }
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    do {
      try engine.start()
      self.engine = engine
      self.queue = queue
    } catch {
      Retro7800Log.error("Audio unavailable: \(error.localizedDescription)")
    }
  }

  func configure(_ options: Options) {
    engine?.mainMixerNode.outputVolume =
      options.mute || options.speed != 1 ? 0 : Float(options.volume)
  }

  func enqueue(_ frame: Playback.Frame) {
    let options = Preferences.shared.options
    if options.speed == 1 { queue?.append(frame.stereo, options: options) }
  }

  func stop() {
    engine?.stop()
    engine = nil
    queue = nil
  }
}
