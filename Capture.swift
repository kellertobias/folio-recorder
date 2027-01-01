import AVFoundation
import Accelerate
import CoreAudio
import Foundation

struct Device: Identifiable, Hashable {
  let id: AudioDeviceID, name: String, uid: String, inputs: Int, outputs: Int, rate: Double
  static func address(
    _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }
  static func devices() -> [Device] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var a = address(kAudioHardwarePropertyDevices)
    var n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &n) == 0, n > 0 else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(n) / 4)
    guard AudioObjectGetPropertyData(system, &a, 0, nil, &n, &ids) == 0 else { return [] }
    return ids.compactMap { id in
      func channels(_ scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &bytes) == 0, bytes > 0 else {
          return 0
        }
        let p = UnsafeMutableRawPointer.allocate(byteCount: Int(bytes), alignment: 16)
        defer { p.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &bytes, p) == 0 else { return 0 }
        return UnsafeMutableAudioBufferListPointer(p.assumingMemoryBound(to: AudioBufferList.self))
          .reduce(0) { $0 + Int($1.mNumberChannels) }
      }
      func string(_ selector: AudioObjectPropertySelector) -> String {
        var a = address(selector)
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &s) == 0, let s else { return "" }
        return s.takeRetainedValue() as String
      }
      var b = address(kAudioDevicePropertyNominalSampleRate)
      var rate: Double = 0
      var size: UInt32 = 8
      AudioObjectGetPropertyData(id, &b, 0, nil, &size, &rate)
      return Device(
        id: id, name: string(kAudioObjectPropertyName), uid: string(kAudioDevicePropertyDeviceUID),
        inputs: channels(kAudioDevicePropertyScopeInput),
        outputs: channels(kAudioDevicePropertyScopeOutput), rate: rate)
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
  static func preferred(_ input: Bool) -> UInt32 {
    var addr = address(
      input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
    var d: UInt32 = 0
    var n: UInt32 = 4
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &n, &d)
    return d
  }
}
struct Batch {
  var peaks = [Float](), hits = [Double](), level: Float = 0, frames = 0, glitches: UInt32 = 0,
    issue: String?
}
final class Capture {
  private let stream: OpaquePointer
  private let overrideRate: RateOverride
  let rate: Double, block: UInt32
  private let worker = DispatchQueue(label: "folio.master", qos: .userInitiated)
  private var timer: DispatchSourceTimer?
  private var writer: Master?, dsp: ScannerDSP
  private var batch = Batch(), recording = false, lastData = Date()
  init(
    _ input: UInt32, _ ch: Int, _ output: UInt32, _ quantum: UInt32, _ gain: Float,
    _ requestedRate: Int
  ) throws {
    overrideRate = try RateOverride(input, requestedRate)
    var err: Int32 = 0
    guard let h = frOpen(input, UInt32(ch), output, quantum, &err) else {
      throw Problem(
        "Cannot open this device pair (Core Audio \(err)). Refresh devices or choose another input."
      )
    }
    stream = h
    rate = frRate(h)
    block = frBuffer(h)
    dsp = ScannerDSP(rate)
    if requestedRate > 0 && rate != Double(requestedRate) {
      throw Problem("The interface did not switch to the chosen rate.")
    }
    frGain(h, gain)
    let code = frStart(h)
    guard code == 0 else { throw Problem("Could not start the audio device (\(code)).") }
    let t = DispatchSource.makeTimerSource(queue: worker)
    t.schedule(deadline: .now(), repeating: .milliseconds(15))
    t.setEventHandler { [weak self] in self?.drain() }
    timer = t
    t.resume()
  }
  deinit {
    timer?.cancel()
    frClose(stream)
  }
  func gain(_ value: Float) { frGain(stream, value) }
  private func drain() {
    if batch.issue != nil { return }
    do {
      var left = frPending(stream)
      if left > 0 { lastData = Date() }
      while left > 0 {
        var audio = [Float](repeating: 0, count: min(16384, Int(left)))
        let count = frRead(stream, &audio, UInt32(audio.count))
        if count == 0 { break }
        left -= count
        batch.level = audio.reduce(batch.level) { max($0, abs($1)) }
        if recording, let writer {
          try writer.add(audio)
          batch.frames = writer.frames
          let (p, h) = dsp.process(audio)
          batch.peaks += p
          batch.hits += h
        }
      }
      batch.glitches = frGlitches(stream)
      let e = frError(stream)
      if e != 0 {
        throw Problem("The audio stream was interrupted (\(e)). Check devices and buffer size.")
      }
      if Date().timeIntervalSince(lastData) > 3 {
        throw Problem("No input buffers received. Check that the input is still connected.")
      }
    } catch {
      batch.issue = error.localizedDescription
      recording = false
    }
  }
  func begin(_ url: URL, _ append: Bool, _ threshold: Float, _ frames: Int) throws {
    try worker.sync {
      let w = try Master(url, rate, append: append, limit: frames)
      drain()
      writer = w
      batch = Batch()
      batch.frames = w.frames
      dsp = ScannerDSP(rate, threshold)
      dsp.total = w.frames
      recording = true
    }
  }
  func pause(_ value: Bool) {
    worker.sync {
      drain()
      recording = !value
    }
  }
  func take(_ end: Bool = false) -> Batch {
    worker.sync {
      if end {
        frStop(stream)
        drain()
        do { try writer?.finish() } catch { batch.issue = error.localizedDescription }
        writer = nil
        recording = false
        timer?.cancel()
      }
      let b = batch
      batch = Batch()
      batch.frames = b.frames
      return b
    }
  }
}
struct Scanned {
  var session: Session, peaks: [Float], frames: Int
}
func loadAudio(_ dir: URL, _ existing: Session, _ input: URL?, _ clicks: Bool, _ threshold: Float)
  throws -> Scanned
{
  var s = existing
  let url = dir.appendingPathComponent("Original.wav")
  var peaks = [Float]()
  var frames = 0
  var scanner = ScannerDSP(s.rate, threshold)
  func scan(_ a: [Float]) {
    let (p, h) = scanner.process(a)
    peaks += p
    frames += a.count
    if input != nil && clicks { for t in h { mergeClick(t, &s.cuts) } }
  }
  if let input {
    let src = try AVAudioFile(forReading: input)
    s.rate = src.processingFormat.sampleRate
    scanner = ScannerDSP(s.rate, threshold)
    let master = try Master(url, s.rate)
    guard let b = AVAudioPCMBuffer(pcmFormat: src.processingFormat, frameCapacity: 32768) else {
      throw Problem("Cannot read this recording.")
    }
    while src.framePosition < src.length {
      try src.read(into: b)
      if b.frameLength == 0 { break }
      let a = Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
      try master.add(a)
      scan(a)
    }
    try master.finish()
  } else {
    s = try JSONDecoder().decode(
      Session.self, from: Data(contentsOf: dir.appendingPathComponent("Session.json")))
    guard s.rate >= 8000 && s.rate <= 768000, [16, 24, 32].contains(s.bits),
      [0, 44100, 48000, 96000].contains(s.target)
    else { throw Problem("Invalid session format.") }
    scanner = ScannerDSP(s.rate, threshold)
    guard !(try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink ?? true),
      ["de", "en", "auto"].contains(s.language)
    else { throw Problem("Invalid project master or language.") }
    let src = try FileHandle(forReadingFrom: url)
    let length = try masterCount(src, s.rate)
    frames = try s.activeLength(length)
    let maxTime = Double(length) / s.rate + 1
    let valid = 0...maxTime
    let cuts = s.cuts + (s.undone ?? []).flatMap { $0.cuts }
    let marks = s.marks + (s.undone ?? []).flatMap { $0.marks }
    guard Set(cuts.map { $0.id }).count == cuts.count,
      Set(marks.map { $0.id }).count == marks.count,
      cuts.allSatisfy({ c in
        [c.start, c.end, c.click, c.last].allSatisfy { valid.contains($0) } && c.last >= c.click
      }),
      marks.allSatisfy({ valid.contains($0.time) }),
      (s.starts ?? []).allSatisfy({ $0 >= 0 && $0 <= length })
    else { throw Problem("Invalid project time or duplicate edit.") }
    if let settings = s.silence {
      guard (0.5...30).contains(settings.duration), (-100...0).contains(settings.threshold),
        (0...1).contains(settings.keep)
      else { throw Problem("Invalid silence settings.") }
    }
    let step = Int(s.rate * 0.004)
    peaks.reserveCapacity(length / step)
    var pos = 0
    while pos < length {
      let end = min(length, pos + step * 1024)
      let data = try readSamples(src, pos..<end)
      data.withUnsafeBufferPointer { buf in
        for k in 0..<(data.count / step) {
          var v: Float = 0
          vDSP_maxmgv(buf.baseAddress! + k * step, 1, &v, vDSP_Length(step))
          peaks.append(v)
        }
      }
      pos = end
    }
    for i in s.cuts.indices where s.cuts[i].pending { s.cuts[i].state = "Listening" }
  }
  s.gaps = s.silence?.detect(peaks, rate: s.rate, frames: frames)
  return Scanned(session: s, peaks: peaks, frames: frames)
}

// A rate override is opt-in. Keep the system setting when the selected device
// cannot switch, and restore only if nobody else changed it in the meantime.
extension Device {
  static func rateNow(_ id: UInt32) -> Double {
    var a = address(kAudioDevicePropertyNominalSampleRate)
    var n: UInt32 = 8
    var v: Double = 0
    AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v)
    return v
  }
  var choices: [Int] {
    var a = Self.address(kAudioDevicePropertyAvailableNominalSampleRates)
    var n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &n) == 0, n > 0 else { return [] }
    var ranges = [AudioValueRange](
      repeating: AudioValueRange(), count: Int(n) / MemoryLayout<AudioValueRange>.stride)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &n, &ranges) == 0 else { return [] }
    return [44100, 48000, 88200, 96000, 176400, 192000].filter { hz in
      ranges.contains { $0.mMinimum <= Double(hz) && $0.mMaximum >= Double(hz) }
    }
  }
  static func change(_ id: UInt32, _ rate: Double) -> Bool {
    var a = address(kAudioDevicePropertyNominalSampleRate)
    var v = rate
    guard AudioObjectSetPropertyData(id, &a, 0, nil, 8, &v) == 0 else { return false }
    for _ in 0..<75 {
      if rateNow(id) == rate { return true }
      Thread.sleep(forTimeInterval: 0.01)
    }
    return false
  }
}
final class RateOverride {
  let id: UInt32, original: Double, chosen: Double
  init(_ id: UInt32, _ hz: Int) throws {
    self.id = id
    original = Device.rateNow(id)
    chosen = Double(hz)
    if chosen > 0 && original != chosen && !Device.change(id, chosen) {
      throw Problem(
        "This input could not switch to \(hz) Hz. Choose Device or check Audio MIDI Setup.")
    }
  }
  deinit {
    if original > 0 && chosen > 0 && original != chosen && Device.rateNow(id) == chosen {
      _ = Device.change(id, original)
    }
  }
}

// Playback uses the export reader and its splice fades. Schedule a short
// lookahead, so seeking through a long chapter never renders a temporary WAV.
final class Preview {
  let engine = AVAudioEngine(), node = AVAudioPlayerNode()
  let reader: EditReader, format: AVAudioFormat
  var queued = 0, ended = false, finished = false
  init(_ url: URL, _ rate: Double, _ spans: [Range<Int>], _ frames: Int, _ device: UInt32) throws {
    reader = try EditReader(url, rate, spans, frames)
    format = floatFormat(rate)
    engine.attach(node)
    if device != 0 {
      func select(_ maybe: AudioUnit?) throws {
        guard let unit = maybe else { throw Problem("Cannot configure the playback device.") }
        var output = device
        guard
          AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &output, 4)
            == noErr
        else { throw Problem("The playback output is unavailable.") }
      }
      #if compiler(>=6.4)
        if #available(macOS 27, *) {
          try engine.outputNode.withAudioUnit { unit in try select(unit) }
        } else {
          try select(engine.outputNode.audioUnit)
        }
      #else
        try select(engine.outputNode.audioUnit)
      #endif
    }
    #if compiler(>=6.4)
      if #available(macOS 27, *) {
        try engine.connectNode(node, to: engine.mainMixerNode, format: format)
      } else {
        engine.connect(node, to: engine.mainMixerNode, format: format)
      }
    #else
      engine.connect(node, to: engine.mainMixerNode, format: format)
    #endif
    engine.prepare()
    try engine.start()
    try fill(0)
    #if compiler(>=6.4)
      if #available(macOS 27, *) { try node.playAudio(at: nil) } else { node.play() }
    #else
      node.play()
    #endif
  }
  func fill(_ played: Int) throws {
    while !ended && queued - played < Int(reader.rate * 1.25) {
      guard let a = try reader.pull(16384) else {
        ended = true
        break
      }
      guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(a.count))
      else { throw Problem("Not enough memory for playback.") }
      b.frameLength = b.frameCapacity
      b.floatChannelData![0].update(from: a, count: a.count)
      queued += a.count
      let last = reader.idx >= reader.ranges.count
      if last {
        ended = true
        node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in
          DispatchQueue.main.async { self?.finished = true }
        }
      } else {
        node.scheduleBuffer(b)
      }
    }
  }
  func advance() throws -> Double? {
    if finished || !engine.isRunning { return nil }
    var n = 0
    if let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t) {
      n = max(0, Int(p.sampleTime))
    }
    try fill(n)
    for span in reader.ranges {
      if n < span.count { return Double(span.lowerBound + n) / reader.rate }
      n -= span.count
    }
    return Double(reader.ranges.last!.upperBound) / reader.rate
  }
  func stop() {
    node.stop()
    engine.stop()
  }
  deinit { stop() }
}
