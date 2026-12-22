import AVFoundation
import Foundation

struct Problem: LocalizedError {
  var errorDescription: String?
  init(_ text: String) { errorDescription = text }
}
func stamp(_ seconds: Double, precise: Bool = true) -> String {
  let ms = Int((max(0, seconds) * 1000).rounded())
  return String(format: "%02d:%02d:%02d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60)
    + (precise ? String(format: ".%03d", ms % 1000) : "")
}
struct Mark: Codable, Identifiable {
  var id = UUID()
  var time: Double
  var name: String
}
struct Cut: Codable, Identifiable {
  var id = UUID()
  var click: Double
  var last: Double
  var start: Double
  var end: Double
  var state = "Listening"
  var phrase = ""
  var enabled = false
  var manual = false
  var noise: Bool?
  var pending: Bool { state == "Listening" || state == "Matching" }
  mutating func adjust(_ a: Double, _ b: Double, _ duration: Double) {
    start = min(max(0, a), max(0, duration - 0.01))
    end = min(duration, max(start + 0.01, b))
    manual = true
    enabled = true
    state = "Edited"
  }
}
struct Session: Codable {
  var title = "Untitled chapter"
  var rate: Double = 48000
  var bits = 24
  var target = 0
  var language = "en"
  var marks = [Mark]()
  var cuts = [Cut]()
  var starts: [Int]?
  var undone: [UndoTake]?
  var silence: Silence?
  var named: Bool?
  var manuscript: String?
  // Each recognition window is encoded once. Project copies carry the
  // timestamps without repeatedly re-encoding every word on autosave.
  var speech: [String: Data]?
  var gaps: [Range<Int>]?
  enum CodingKeys: String, CodingKey {
    case title, rate, bits, target, language, marks, cuts, starts, undone, silence, named,
      manuscript, speech
  }
  func save(_ dir: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(self).write(to: dir.appendingPathComponent("Session.json"), options: .atomic)
  }
  func omissions(_ frames: Int) -> [Range<Int>] {
    var merged = [Range<Int>]()
    var intervals = gaps ?? []
    for cut in cuts where cut.enabled {
      let a = max(0, Int((cut.start * rate).rounded()))
      let b = min(frames, Int((cut.end * rate).rounded()))
      guard a < b else { continue }
      intervals.append(a..<b)
    }
    for interval in intervals.sorted(by: { $0.lowerBound < $1.lowerBound }) {
      let a = interval.lowerBound
      let b = min(interval.upperBound, frames)
      guard a < b else { continue }
      if let last = merged.last, last.upperBound >= a {
        merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, b)
      } else {
        merged.append(a..<b)
      }
    }
    return merged
  }
  func spans(_ frames: Int) -> [Range<Int>] {
    var result = [Range<Int>]()
    var pos = 0
    for cut in omissions(frames) {
      if pos < cut.lowerBound { result.append(pos..<cut.lowerBound) }
      pos = cut.upperBound
    }
    if pos < frames { result.append(pos..<frames) }
    return result
  }
  func mapped(_ time: Double, _ frames: Int) -> Double {
    let position = min(frames, max(0, Int((time * rate).rounded())))
    let removed = omissions(frames).reduce(0) {
      $0 + max(0, min(position, $1.upperBound) - $1.lowerBound)
    }
    return Double(position - removed) / rate
  }
  func cues(_ frames: Int) -> [Mark] {
    marks.sorted { $0.time < $1.time }.map {
      Mark(id: $0.id, time: mapped($0.time, frames), name: $0.name)
    }
  }
  func csv(_ frames: Int) -> String {
    let header = "Name,Edited time,Seconds,Original time\r\n"
    return header
      + marks.sorted { $0.time < $1.time }.map { m in
        let t = mapped(m.time, frames)
        return "\"" + m.name.replacingOccurrences(of: "\"", with: "\"\"") + "\"," + stamp(t)
          + String(format: ",%.6f,", t) + stamp(m.time) + "\r\n"
      }.joined()
  }
}
extension Data {
  mutating func tag(_ s: String) { append(contentsOf: s.utf8) }
  mutating func u32(_ v: Int) {
    var n = UInt32(truncatingIfNeeded: v).littleEndian
    Swift.withUnsafeBytes(of: &n) { append(contentsOf: $0) }
  }
  mutating func u16(_ v: Int) {
    var n = UInt16(truncatingIfNeeded: v).littleEndian
    Swift.withUnsafeBytes(of: &n) { append(contentsOf: $0) }
  }
  mutating func chunk(_ name: String, _ data: Data) {
    tag(name)
    u32(data.count)
    append(data)
    if data.count % 2 == 1 { append(0) }
  }
}
func metadata(_ marks: [Mark], _ rate: Double, _ frames: Int) -> Data {
  if marks.isEmpty { return Data() }
  var cues = Data()
  var list = Data()
  var out = Data()
  cues.u32(marks.count)
  list.tag("adtl")
  for (i, m) in marks.enumerated() {
    let offset = max(0, min(frames - 1, Int((m.time * rate).rounded())))
    cues.u32(i + 1)
    cues.u32(offset)
    cues.tag("data")
    cues.u32(0)
    cues.u32(0)
    cues.u32(offset)
    var label = Data()
    label.u32(i + 1)
    label.tag(m.name)
    label.append(0)
    list.chunk("labl", label)
  }
  out.chunk("cue ", cues)
  out.chunk("LIST", list)
  return out
}
// Reserve 36 bytes for ds64 from the first frame. The audio never moves when a
// recording crosses the RIFF size limit. Existing 44-byte masters remain readable.
func header(_ rate: Double, _ bits: Int, _ bytes: Int, _ extra: Int = 0, legacy: Bool = false)
  -> Data
{
  var h = Data()
  let size = bytes + (legacy ? 36 : 72) + extra + bytes % 2
  let large = size > Int(UInt32.max)
  h.tag(large ? "RF64" : "RIFF")
  h.u32(large ? -1 : size)
  h.tag("WAVE")
  if !legacy {
    h.tag(large ? "ds64" : "JUNK")
    h.u32(28)
    for count in [size, bytes, bytes / (bits / 8)] {
      h.u32(large ? count : 0)
      h.u32(large ? count >> 32 : 0)
    }
    h.u32(0)
  }
  h.tag("fmt ")
  h.u32(16)
  h.u16(bits == 32 ? 3 : 1)
  h.u16(1)
  h.u32(Int(rate))
  h.u32(Int(rate) * bits / 8)
  h.u16(bits / 8)
  h.u16(bits)
  h.tag("data")
  h.u32(large ? -1 : bytes)
  return h
}
func payload(_ file: FileHandle) throws -> Int {
  var code: UInt32 = 0
  guard pread(file.fileDescriptor, &code, 4, 12) == 4 else { throw Problem("Missing WAV header.") }
  switch code {
  case 0x2074_6d66: return 44
  case 0x4b4e_554a, 0x3436_7364: return 80
  default: throw Problem("Unrecognized Folio master.")
  }
}
func masterCount(_ file: FileHandle, _ rate: Double) throws -> Int {
  let offset = try payload(file)
  let length = Int(try file.seekToEnd()) - offset
  var fmt = [UInt8](repeating: 0, count: 28)
  guard length >= 0, length % 4 == 0,
    pread(file.fileDescriptor, &fmt, 28, off_t(offset - 32)) == 28,
    Data(fmt) == header(rate, 32, 0)[48..<76]
  else { throw Problem("Original.wav does not match the project.") }
  return length / 4
}
final class Master {
  let file: FileHandle
  let rate: Double
  private(set) var frames = 0
  var updated = 0
  init(_ url: URL, _ rate: Double, append: Bool = false, limit: Int? = nil) throws {
    self.rate = rate
    if !append {
      try header(rate, 32, 0).write(to: url, options: .withoutOverwriting)
    } else {
      let old = try FileHandle(forReadingFrom: url)
      let count = try masterCount(old, rate)
      let active = limit ?? count
      guard active >= 0, active <= count else {
        throw Problem("Recording length changed. Reopen this project.")
      }
      let offset = try payload(old)
      if offset == 44 || active != count {
        // Fork only when replacing undone audio or upgrading a legacy master.
        let tmp = url.deletingLastPathComponent().appendingPathComponent(
          ".audio-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        if offset == 80 {
          try FileManager.default.copyItem(at: url, to: tmp)
          let f = try FileHandle(forUpdating: tmp)
          try f.truncate(atOffset: UInt64(80 + active * 4))
          try f.seek(toOffset: 0)
          try f.write(contentsOf: header(rate, 32, active * 4))
          try f.close()
        } else {
          try header(rate, 32, active * 4).write(to: tmp)
          let f = try FileHandle(forWritingTo: tmp)
          try f.seekToEnd()
          try old.seek(toOffset: 44)
          var left = active * 4
          while left > 0 {
            guard let d = try old.read(upToCount: min(left, 1_048_576)), !d.isEmpty else {
              throw Problem("Cannot upgrade this master.")
            }
            try f.write(contentsOf: d)
            left -= d.count
          }
          try f.close()
        }
        guard rename(tmp.path, url.path) == 0 else {
          throw Problem("Cannot prepare the master for recording.")
        }
      }
    }
    file = try FileHandle(forUpdating: url)
    frames = try masterCount(file, rate)
    try checkpoint()
  }
  func add(_ samples: [Float]) throws {
    try samples.withUnsafeBytes { try file.write(contentsOf: $0) }
    frames += samples.count
    if frames - updated >= Int(rate / 2) { try checkpoint() }
  }
  func checkpoint() throws {
    let h = header(rate, 32, frames * 4)
    let n = h.withUnsafeBytes { pwrite(file.fileDescriptor, $0.baseAddress, h.count, 0) }
    guard n == h.count else { throw Problem("Could not update the WAV header. Check disk space.") }
    updated = frames
  }
  func finish() throws {
    try checkpoint()
    try file.synchronize()
    try file.close()
  }
}
func readSamples(_ file: FileHandle, _ range: Range<Int>) throws -> [Float] {
  let offset = try payload(file)
  var arr = [Float](repeating: 0, count: range.count)
  let bytes = range.count * 4
  let n = arr.withUnsafeMutableBytes {
    pread(file.fileDescriptor, $0.baseAddress, bytes, off_t(offset + range.lowerBound * 4))
  }
  guard n == bytes else { throw Problem("Short read from the master WAV.") }
  return arr
}
func floatFormat(_ rate: Double) -> AVAudioFormat {
  AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
}
func pcm(_ samples: [Float], _ bits: Int) -> Data {
  if bits == 32 { return samples.withUnsafeBytes { Data($0) } }
  let stride = bits / 8
  let scale = 1 << (bits - 1)
  var d = Data(count: samples.count * stride)
  d.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
    for (i, s) in samples.enumerated() {
      let v = min(scale - 1, Int((min(1, max(-1, s)) * Float(scale)).rounded()))
      p[i * stride] = UInt8(truncatingIfNeeded: v)
      p[i * stride + 1] = UInt8(truncatingIfNeeded: v >> 8)
      if bits == 24 { p[i * 3 + 2] = UInt8(truncatingIfNeeded: v >> 16) }
    }
  }
  return d
}
// Bounded-memory rendering. Fade just the exposed edges of removed sections.
func render(
  _ source: URL, _ destination: URL, _ rate: Double, _ target: Double, _ bits: Int,
  _ ranges: [Range<Int>], _ marks: [Mark], _ total: Int
) throws {
  let expected = Double(ranges.reduce(0) { $0 + $1.count }) * target / rate
  guard expected > 0 else { throw Problem("There is no audio left to export.") }
  guard !marks.contains(where: { $0.time * target > Double(UInt32.max) }) else {
    throw Problem(
      "A cue exceeds the WAV cue time limit. Export markers separately as CSV and choose a lower rate."
    )
  }
  let tmp = destination.deletingLastPathComponent().appendingPathComponent(
    ".folio-" + UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: tmp) }
  try header(target, bits, 0).write(to: tmp)
  let dst = try FileHandle(forWritingTo: tmp)
  try dst.seekToEnd()
  var written = 0
  let reader = try EditReader(source, rate, ranges, total)
  func push(_ a: [Float]) throws {
    try dst.write(contentsOf: pcm(a, bits))
    written += a.count
  }
  if rate == target {
    while let a = try reader.pull(32768) { try push(a) }
  } else {
    let input = floatFormat(rate)
    let output = floatFormat(target)
    guard let conv = AVAudioConverter(from: input, to: output),
      let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 16384)
    else { throw Problem("Cannot configure the sample-rate converter.") }
    conv.sampleRateConverterQuality = AVAudioQuality.max.rawValue
    var issue: Error?
    while true {
      var err: NSError?
      let status = conv.convert(to: out, error: &err) { count, state in
        do {
          if let a = try reader.pull(Int(count)),
            let b = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(a.count))
          {
            b.frameLength = b.frameCapacity
            b.floatChannelData![0].update(from: a, count: a.count)
            state.pointee = .haveData
            return b
          }
        } catch { issue = error }
        state.pointee = .endOfStream
        return nil
      }
      if let issue { throw issue }
      if let err { throw err }
      if out.frameLength > 0 {
        try push(
          Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))))
      }
      if status == .endOfStream { break }
      if status == .error || out.frameLength == 0 {
        throw Problem("WAV conversion stopped unexpectedly.")
      }
    }
  }
  let bytes = written * bits / 8
  let extra = metadata(marks, target, written)
  guard abs(Double(written) - expected) < 512 else {
    throw Problem("Unexpected WAV length. Export cancelled.")
  }
  if bytes % 2 == 1 { try dst.write(contentsOf: Data([0])) }
  try dst.write(contentsOf: extra)
  try dst.seek(toOffset: 0)
  try dst.write(contentsOf: header(target, bits, bytes, extra.count))
  try dst.close()
  if rename(tmp.path, destination.path) != 0 {
    throw Problem("Cannot save WAV at the selected location.")
  }
}

final class EditReader {
  let src: FileHandle, rate: Double, ranges: [Range<Int>], total: Int
  var idx = 0, pos: Int
  init(_ url: URL, _ rate: Double, _ ranges: [Range<Int>], _ total: Int) throws {
    self.src = try FileHandle(forReadingFrom: url)
    self.rate = rate
    self.ranges = ranges
    self.total = total
    pos = ranges.first?.lowerBound ?? 0
  }
  func pull(_ maxFrames: Int) throws -> [Float]? {
    if idx >= ranges.count { return nil }
    let span = ranges[idx]
    let end = min(span.upperBound, pos + maxFrames)
    var a = try readSamples(src, pos..<end)
    let edge = Int(rate * 0.004)
    if pos - span.lowerBound < edge || span.upperBound - end < edge {
      for j in a.indices {
        let left = span.lowerBound == 0 ? edge : pos + j - span.lowerBound
        let right = span.upperBound == total ? edge : span.upperBound - pos - j - 1
        a[j] *= Float(min(edge, left, right)) / Float(edge)
      }
    }
    pos = end
    if pos == span.upperBound {
      idx += 1
      if idx < ranges.count { pos = ranges[idx].lowerBound }
    }
    return a
  }
}

struct UndoTake: Codable {
  let start: Int, end: Int, marks: [Mark], cuts: [Cut]
}
struct Silence: Codable, Equatable {
  var enabled = false
  var duration: Double = 2
  var threshold: Double = -55
  var keep: Double = 0.30
  func detect(_ peaks: [Float], rate: Double, frames: Int) -> [Range<Int>] {
    guard enabled, duration.isFinite, duration >= 0.2, keep >= 0, keep <= 10 else { return [] }
    let step = Int(rate * 0.004)
    let count = min(peaks.count, frames / step)
    let limit = Float(pow(10, threshold / 20))
    let pad = Int(rate * min(keep, duration * 0.9) / 2)
    var result = [Range<Int>]()
    var began = 0
    for i in 0...count where i == count || peaks[i] > limit {
      if Double((i - began) * step) > duration * rate {
        result.append((began * step + pad)..<(i * step - pad))
      }
      began = i + 1
    }
    return result
  }
}
extension Session {
  mutating func beginTake(_ n: Int) {
    var list = starts ?? (n > 0 ? [0] : [])
    if list.last != n { list.append(n) }
    starts = list
    undone = []
  }
  mutating func undoTake(_ frames: Int) -> Int {
    guard frames > 0 else { return 0 }
    var list = (starts ?? [0]).filter { $0 < frames }
    let start = list.popLast() ?? 0
    let time = Double(start) / rate
    let removed = UndoTake(
      start: start, end: frames, marks: marks.filter { start == 0 || $0.time > time },
      cuts: cuts.filter { $0.click >= time })
    starts = list
    undone = (undone ?? []) + [removed]
    marks.removeAll { start == 0 || $0.time > time }
    cuts.removeAll { $0.click >= time }
    gaps = nil
    return start
  }
  mutating func redoTake(_ frames: Int) -> Int {
    guard var stack = undone, let last = stack.popLast(), last.start == frames else {
      return frames
    }
    undone = stack
    starts = (starts ?? []) + [frames]
    marks += last.marks
    cuts += last.cuts
    return last.end
  }
  func activeLength(_ length: Int) throws -> Int {
    var n = length
    for take in undone ?? [] {
      guard take.end == n, take.start >= 0, take.start < n else {
        throw Problem("The undo history does not match the master.")
      }
      n = take.start
    }
    return n
  }
  func projectCopy(from original: URL?, to destination: URL) throws {
    let fm = FileManager.default
    let staging = destination.deletingLastPathComponent().appendingPathComponent(
      ".folio-" + UUID().uuidString)
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: staging) }
    let out = staging.appendingPathComponent("Original.wav")
    if let original {
      try fm.copyItem(at: original, to: out)
    } else {
      try Master(out, rate).finish()
    }
    try save(staging)
    try fm.moveItem(at: staging, to: destination)
  }
}

// Never trash a folder containing unrelated documents or exported masters.
enum ProjectTrash {
  static func move(
    _ dir: URL,
    trash: (URL) throws -> Void = {
      try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }
  ) throws {
    let fm = FileManager.default
    let files = Set(try fm.contentsOfDirectory(atPath: dir.path))
    let owned: Set<String> = ["Session.json", "Original.wav"]
    guard owned.isSubset(of: files),
      !(try dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink ?? false)
    else { throw Problem("Cannot verify this project folder.") }
    if files.subtracting(owned.union([".DS_Store"])).isEmpty,
      dir.pathExtension == "folio"
        || dir.deletingLastPathComponent().lastPathComponent == "Folio Recordings"
    {
      try trash(dir)
      return
    }
    let staging = dir.appendingPathComponent("Folio Recording " + UUID().uuidString + ".folio")
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    var moved = [String]()
    do {
      for name in owned {
        try fm.moveItem(
          at: dir.appendingPathComponent(name), to: staging.appendingPathComponent(name))
        moved.append(name)
      }
      try trash(staging)
    } catch {
      for name in moved {
        try fm.moveItem(
          at: staging.appendingPathComponent(name), to: dir.appendingPathComponent(name))
      }
      try? fm.removeItem(at: staging)
      throw error
    }
  }
}
