import AVFoundation
import Accelerate
import Foundation

// A short onset must rise over the local floor, contain high-frequency energy
// and decay quickly. Keep history across arbitrary hardware buffer boundaries.
struct ScannerDSP {
  struct Block {
    var peak: Float = 0, rms: Float = 0, delta: Float = 0
    var frame = 0
  }
  let rate: Double
  var threshold: Float
  var total = 0, previous: Float = 0, bin = Block(), history = [Block](), last = -1.0
  var size: Int { Int(rate * 0.004) }
  init(_ rate: Double, _ threshold: Float = 0.16) {
    self.rate = rate
    self.threshold = threshold
  }
  mutating func process(_ data: [Float]) -> ([Float], [Double]) {
    var peaks = [Float]()
    var hits = [Double]()
    for x in data {
      let v = abs(x)
      if v > bin.peak {
        bin.peak = v
        bin.frame = total
      }
      bin.rms += x * x
      bin.delta = max(bin.delta, abs(x - previous))
      previous = x
      total += 1
      if total % size != 0 { continue }
      bin.rms = sqrt(bin.rms / Float(size))
      peaks.append(bin.peak)
      history.append(bin)
      bin = Block()
      if history.count < 23 { continue }
      let b = history[10]
      let t = Double(b.frame) / rate
      if b.peak > threshold && t - last > 0.085 && b.delta > b.peak * 0.38
        && b.peak >= history[9].peak && b.peak >= history[11].peak
      {
        let floor = history[0..<9].reduce(Float(0)) { $0 + $1.rms } / 9
        let tail = history[15...22].reduce(Float(0)) { $0 + $1.rms } / 8
        if b.peak > max(floor * 8, tail * 6) && b.rms > max(0.003, floor * 2) {
          hits.append(t)
          last = t
        }
      }
      history.removeFirst()
    }
    return (peaks, hits)
  }
}
func makeCut(_ t: Double) -> Cut {
  Cut(click: t, last: t, start: max(0, t - 0.15), end: t + 0.12)
}
func mergeClick(_ t: Double, _ cuts: inout [Cut]) {
  if let i = cuts.lastIndex(where: { abs(t - $0.last) < 0.48 && !$0.manual && $0.pending }) {
    cuts[i].last = max(cuts[i].last, t)
    cuts[i].end = cuts[i].last + 0.12
  } else {
    cuts.append(makeCut(t))
  }
}
struct Word: Codable {
  var text: String
  var time: Double
  static func normalize(_ text: String) -> String {
    text.lowercased().replacingOccurrences(of: "ß", with: "ss").filter {
      $0.isLetter || $0.isNumber
    }
  }
  var key: String { Self.normalize(text) }
}
struct Transcript: Decodable {
  struct Segment: Decodable {
    struct Offsets: Decodable { let from: Int }
    let text: String
    let offsets: Offsets
  }
  let transcription: [Segment]
}
struct Recognizer {
  let resources: URL
  func words(_ url: URL, _ rate: Double, _ start: Double, _ end: Double, _ lang: String) throws
    -> [Word]
  {
    guard end - start > 0.32 else { return [] }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let wav = dir.appendingPathComponent("speech.wav")
    let out = dir.appendingPathComponent("words")
    let lo = Int(start * rate)
    let hi = Int(end * rate)
    try render(url, wav, rate, 16000, 16, [lo..<hi], [], hi)
    let proc = Process()
    let engine = resources.appendingPathComponent("engine")
    proc.executableURL = engine.appendingPathComponent("whisper-cli")
    proc.currentDirectoryURL = engine
    proc.arguments = [
      "-m", resources.appendingPathComponent("ggml-base.bin").path, "-f", wav.path, "-ng", "-t",
      "4", "-np", "-oj", "-of", out.path, "-l", lang, "-ml", "1", "-sow", "-nf",
    ]
    proc.standardError = FileHandle.nullDevice
    proc.standardOutput = FileHandle.nullDevice
    try proc.run()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0 else {
      throw Problem("Whisper could not process this take. Check the bundled engine and model.")
    }
    let result = try JSONDecoder().decode(
      Transcript.self, from: Data(contentsOf: out.appendingPathExtension("json")))
    return result.transcription.compactMap { seg in
      let w = Word(
        text: seg.text.trimmingCharacters(in: .whitespacesAndNewlines),
        time: start + Double(seg.offsets.from) / 1000)
      return w.key.isEmpty ? nil : w
    }
  }
  // Search suffixes of previous attempts against the new prefix. Allow a
  // dropped word or substitution. Longer agreements win over short repeats.
  static func match(_ before: [Word], _ after: [Word]) -> (score: Int, first: Word, phrase: String)?
  {
    var best: (Int, Word, String)?
    let a = before.map { $0.key }
    let b = after.map { $0.key }
    for i in a.indices {
      for j in b.indices.prefix(2) where a[i] == b[j] {
        var x = i
        var y = j
        var good = 0
        var miss = 0
        while x < a.count && y < b.count && miss <= 2 {
          if a[x] == b[y] {
            good += 1
            x += 1
            y += 1
          } else {
            miss += 1
            if x + 1 < a.count && a[x + 1] == b[y] {
              x += 1
            } else if y + 1 < b.count && a[x] == b[y + 1] {
              y += 1
            } else {
              x += 1
              y += 1
            }
          }
        }
        let score = good * 4 - miss * 2 - j
        guard good >= 2, good > miss, score >= 7, x >= a.count - 2 || good >= 4,
          score > (best?.0 ?? 0)
        else { continue }
        best = (score, before[i], after[j..<y].map { $0.text }.joined(separator: " "))
      }
    }
    return best
  }
  func propose(
    _ source: URL, _ session: Session, _ cut: Cut, _ duration: Double, guide: Manuscript? = nil
  ) throws -> Cut {
    var result = cut
    result.state = "Review"
    result.enabled = false
    let r = session.rate
    let file = try FileHandle(forReadingFrom: source)
    func onset(_ a: Double, _ b: Double) throws -> Double {
      guard b > a + 0.05 else { return a }
      let samples = try readSamples(file, Int(a * r)..<Int(b * r))
      let step = Int(r * 0.008)
      let floor = max(Float(0.006), (samples.map { abs($0) }.max() ?? 0) * 0.037)
      for i in stride(from: 0, to: samples.count - step, by: step) {
        if samples[i..<i + step].contains(where: { abs($0) > floor }) {
          return max(a, a + Double(i) / r - 0.045)
        }
      }
      return a
    }
    let candidate = try NoiseEvent.detect(file, r, cut.click, cut.last, duration)
    if let event = candidate {
      result.start = event.start
      result.end = event.end
      result.noise = true
      result.phrase = "Isolated sound"
      if event.likely {
        result.enabled = true
        result.state = "Noise"
        return result
      }
    }
    let sorted = session.cuts.filter { $0.noise != true || $0.id == cut.id }.sorted {
      $0.click < $1.click
    }
    let next = sorted.first { $0.click > cut.last + 0.05 }?.click ?? duration
    let stop = min(next - 0.035, duration, cut.last + 10)
    let restart = try onset(min(duration, cut.last + 0.065), min(stop, cut.last + 3.5))
    if candidate == nil { result.end = min(duration, restart) }
    if stop - restart < 0.35 { return result }
    let after = try words(source, r, restart, stop, session.language)
    if candidate == nil { result.phrase = after.prefix(10).map { $0.text }.joined(separator: " ") }
    if after.count < 2 { return result }
    let book = guide ?? session.manuscript.map(Manuscript.init)
    var edge = cut.click - 0.04
    var best = 0
    let preceding = sorted.filter { $0.last < cut.click }.reversed().prefix(4)
    let windows = preceding.map { ($0.last, $0.click) } + [(0.0, 0.0)]
    for (previous, previousStart) in windows {
      let lower = max(previous == 0 ? 0 : previous + 0.065, edge - 17)
      let beginning = try onset(lower, min(edge, lower + 2.5))
      guard edge - beginning > 0.32 else {
        edge = previousStart - 0.04
        continue
      }
      let before = try words(source, r, beginning, edge, session.language)
      var decision = book?.decision(before, after) ?? .unknown
      // Without a script, allow a changed opening at an isolated take
      // boundary only when the entire following phrase agrees.
      if book == nil, before.count >= 4, after.count >= before.count,
        before[0].key != after[0].key,
        before.indices.dropFirst().allSatisfy({ before[$0].key == after[$0].key })
      {
        decision = .replace(0, before.count - 1)
      }
      switch decision {
      case .review:
        // A conflicting manuscript must not fall through to a weaker match.
        break
      case .replace(let index, let hits):
        let score = hits * 4 + 3
        if score > best {
          best = score
          let anchor = before[index].time
          result.noise = false
          result.start = anchor
          result.end = restart
          result.enabled = false
          result.state = "Review"
          result.phrase = after.prefix(10).map { $0.text }.joined(separator: " ")
          var pair: (Double, Double)?
          if index == 0 || before[index].key != after[0].key {
            // Different consonants cannot be acoustically aligned. Keep the
            // entire restart and require quiet pre-roll on both readings.
            let initial = previous == 0 ? 0 : previous + 0.065
            let first = try SpeechJoin(file, r, beginning..<edge)
            let second = try SpeechJoin(file, r, restart..<stop)
            if second.db(restart + 0.009, 0.018) < -20 {
              if index == 0, lower == initial,
                beginning == 0 || first.db(beginning + 0.009, 0.018) < -20
              {
                pair = (beginning, restart)
              } else if index > 0,
                let gap = first.phraseBreak(near: anchor, after: before[index - 1].time)
              {
                pair = (gap, restart)
              }
            }
          } else {
            pair = try SpeechJoin.find(
              file, rate: r, prefix: beginning..<edge, anchor: anchor,
              repeatRange: restart..<stop, firstWord: false)
          }
          if let pair {
            result.start = pair.0
            result.end = pair.1
            result.enabled = true
            result.state = book == nil ? "Matched" : "Script"
          }
        }
      case .unknown:
        // With a manuscript attached, a failed alignment is a request for
        // review. A chance shared suffix cannot overrule the text.
        if book == nil, let m = Self.match(before, after), m.score > best {
          best = m.score
          result.noise = false
          result.phrase = m.phrase
          result.start = m.first.time
          result.end = restart
          result.state = "Review"
          result.enabled = false
          // Text locates the passage. The two performances determine the splice.
          if let pair = try SpeechJoin.find(
            file, rate: r, prefix: beginning..<edge,
            anchor: m.first.time, repeatRange: restart..<stop,
            firstWord: m.first.time - beginning < 0.09)
          {
            result.start = pair.0
            result.end = pair.1
            result.enabled = true
            result.state = "Matched"
          }
        }
      }
      if previous <= 0 || cut.click - previous > 25 || (best >= 20 && result.enabled) { break }
      edge = previousStart - 0.04
    }
    return result
  }
}

// Compare short-time spectra across both readings. Use relative decibels so the
// speaker can change level between takes. Never substitute a raw token timestamp
// for a missing acoustic boundary.
struct SpeechJoin {
  let start: Double
  let rate: Double
  let samples: [Float]
  let power: [Double]
  let reference: Double
  init(_ file: FileHandle, _ rate: Double, _ range: Range<Double>) throws {
    start = range.lowerBound
    self.rate = rate
    samples = try readSamples(file, Int(start * rate)..<Int(range.upperBound * rate))
    var sum = [0.0]
    for v in samples { sum.append(sum.last! + Double(v) * Double(v)) }
    power = sum
    let n = Int(rate * 0.010)
    var levels = [Double]()
    for k in stride(from: 0, to: samples.count - n, by: n) {
      levels.append((sum[k + n] - sum[k]) / Double(n))
    }
    levels.sort()
    reference = levels.isEmpty ? 0 : levels[levels.count * 9 / 10]
  }
  var end: Double { start + Double(samples.count) / rate }
  func db(_ t: Double, _ width: Double) -> Double {
    let a = max(0, Int((t - start - width / 2) * rate))
    let b = min(samples.count, Int((t - start + width / 2) * rate))
    guard b > a, reference > 1e-12 else { return 0 }
    return 10 * log10(max(1e-10, (power[b] - power[a]) / Double(b - a) / reference))
  }
  // An isolated minimum inside a vowel is insufficient. Require low energy
  // across the fade and its neighbors and activity on either side.
  func valley(_ t: Double, radius: Double, before: Bool = false) -> (time: Double, cost: Double)? {
    var best: (Double, Double)?
    for p in stride(
      from: max(start + 0.009, t - radius), through: min(end - 0.01, t + (before ? 0.025 : radius)),
      by: 0.002)
    {
      let short = db(p, 0.012)
      let wide = db(p, 0.024)
      guard short < (before ? -21 : -15), wide < (before ? -16 : -10) else { continue }
      let score = max(-34, short) * 0.45 + max(-30, wide) * 0.55 + abs(p - t) * 150
      if score < (best?.1 ?? .infinity) { best = (p, score) }
    }
    return best
  }
  // A changed initial word needs a sustained gap. Reject an isolated
  // low-energy point inside a consonant or two competing nearby pauses.
  func phraseBreak(near t: Double, after previous: Double) -> Double? {
    let a = max(start + 0.04, previous + 0.08, t - 0.32)
    let b = min(end - 0.04, t + 0.12)
    var gaps = [Double]()
    var quiet = false
    for p in stride(from: a, through: b, by: 0.005) {
      let low = db(p, 0.075) < -26
      if low && !quiet { gaps.append(p) }
      quiet = low
    }
    return gaps.count == 1 ? gaps[0] : nil
  }
  func features(from t: Double) -> [[Float]] {
    let width = Int(rate * 0.025)
    let log2n = vDSP_Length(ceil(log2(Double(width))))
    let size = 1 << Int(log2n)
    guard let fft = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return [] }
    defer { vDSP_destroy_fftsetup(fft) }
    var re = [Float](repeating: 0, count: size)
    var im = re
    var mag = re
    let window = (0..<width).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(width))) }
    let ceiling = min(7200, rate * 0.46)
    let bins = Array(
      Set(
        (0...24).map {
          Int((80 * pow(ceiling / 80, Double($0) / 24) * Double(size) / rate).rounded())
        })
    ).sorted()
    var result = [[Float]]()
    var peak: Float = -200
    var i = 0
    while true {
      let j = Int(((t - start) + Double(i) * 0.01) * rate)
      if j < 0 || j + width > samples.count { break }
      for k in 0..<width { re[k] = samples[j + k] * window[k] }
      for k in width..<size { re[k] = 0 }
      im.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
      re.withUnsafeMutableBufferPointer { r in
        im.withUnsafeMutableBufferPointer { m in
          var z = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
          vDSP_fft_zip(fft, &z, 1, log2n, FFTDirection(FFT_FORWARD))
          vDSP_zvmags(&z, 1, &mag, 1, vDSP_Length(size / 2))
        }
      }
      var bands = [Float]()
      for (a, b) in zip(bins, bins.dropFirst()) {
        let d = 10 * log10f(1e-20 + mag[a..<b].reduce(0, +) / Float(b - a))
        bands.append(d)
        peak = max(peak, d)
      }
      result.append(bands)
      i += 1
    }
    for i in result.indices {
      for k in result[i].indices { result[i][k] = max(-52, result[i][k] - peak) }
    }
    return result
  }

  static func find(
    _ file: FileHandle, rate: Double, prefix: Range<Double>, anchor: Double,
    repeatRange: Range<Double>, firstWord: Bool
  ) throws -> (Double, Double)? {
    guard repeatRange.upperBound - repeatRange.lowerBound > 0.35,
      prefix.upperBound - prefix.lowerBound > 0.32,
      prefix.contains(anchor)
    else { return nil }
    let first = try SpeechJoin(
      file, rate, max(prefix.lowerBound, anchor - 0.9)..<min(prefix.upperBound, anchor + 2.7))
    let second = try SpeechJoin(
      file, rate, repeatRange.lowerBound..<min(repeatRange.upperBound, repeatRange.lowerBound + 1.5)
    )
    guard first.reference > 1e-10, second.reference > 1e-10 else { return nil }
    let restart = second.start
    let onset = stride(from: restart + 0.004, to: second.end - 0.015, by: 0.004).first {
      second.db($0, 0.012) > -22 && second.db($0 + 0.01, 0.02) > -24
    }
    guard let onset, onset - restart > 0.015, second.db(restart + 0.006, 0.012) < -15 else {
      return nil
    }
    let a = first.features(from: first.start)
    let b = Array(second.features(from: onset).prefix(120))
    guard a.count > 28, b.count > 25 else { return nil }
    // Subsequence dynamic time warping. Penalize skips and holds, but permit
    // normal variation in reading speed and an uncertain starting position.
    let n = min(b.count, max(26, Int((prefix.upperBound - anchor) * 85)))
    let m = a.count
    var row = [Float](repeating: 0, count: m + 2)
    var next = [Float](repeating: .infinity, count: m + 2)
    var path = [UInt8](repeating: 0, count: n * m)
    for i in (0..<n).reversed() {
      for j in 0..<m {
        var c: Float = 0
        for k in a[j].indices { c += abs(a[j][k] - b[i][k]) }
        let options = (row[j] + 1.8, row[j + 1], row[j + 2] + 1.8)
        let step = options.1 <= min(options.0, options.2) ? 1 : options.0 < options.2 ? 0 : 2
        path[i * m + j] = UInt8(step)
        next[j] = c / Float(a[j].count) + min(options.0, options.1, options.2)
      }
      swap(&row, &next)
      next[m] = .infinity
      next[m + 1] = .infinity
    }
    let candidates = (0..<m).filter {
      abs(first.start + Double($0) * 0.01 - anchor) < 0.8 && m - $0 > n / 2
    }
    guard let choice = candidates.min(by: { row[$0] < row[$1] }) else { return nil }
    let aligned = first.start + Double(choice) * 0.01
    let cost = row[choice] / Float(n)
    let competitor =
      candidates.filter { abs($0 - choice) > 16 }.map { row[$0] / Float(n) }.min() ?? .infinity
    guard cost < 9.5, competitor - cost > 0.1 else { return nil }
    if firstWord && aligned - first.start < 0.10 && first.db(first.start + 0.006, 0.012) < -15 {
      return (first.start, restart)
    }
    if let gap = first.valley(aligned, radius: 0.065, before: true) {
      return (gap.time, restart)
    }
    // Connected speech may offer no gap before the repeated phrase. Move
    // both boundaries together to the first shared gap in the same words.
    var j = choice
    var pair: (Double, Double, Double)?
    for i in 0..<min(n, 38) {
      if j >= m { break }
      let original = first.start + Double(j) * 0.01 + 0.0125
      let replacement = onset + Double(i) * 0.01 + 0.0125
      if i >= 6, let x = first.valley(original, radius: 0.016),
        let y = second.valley(replacement, radius: 0.016)
      {
        let cost = x.cost + y.cost + Double(i) * 0.20
        if cost < (pair?.2 ?? .infinity) { pair = (x.time, y.time, cost) }
      }
      j += Int(path[i * m + j])
    }
    return pair.map { ($0.0, $0.1) }
  }
}

// An isolated, mostly aperiodic burst with quiet on both sides can be removed
// without asking for a repeated sentence. Voiced or contiguous sounds need review.
struct NoiseEvent {
  let start: Double
  let end: Double
  let likely: Bool
  static func detect(
    _ file: FileHandle, _ rate: Double, _ click: Double, _ last: Double, _ duration: Double,
    manual: Bool = false
  ) throws -> Self? {
    let lower = max(0, click - 3.4)
    let upper = min(duration, click - (manual ? 0 : 0.035))
    guard upper - lower > 0.15 else { return nil }
    let audio = try readSamples(file, Int(lower * rate)..<Int(upper * rate))
    let step = Int(rate * 0.01)
    let power = stride(from: 0, to: audio.count - step, by: step).map { i in
      audio[i..<i + step].reduce(Float(0)) { $0 + $1 * $1 } / Float(step)
    }
    guard power.count >= 12 else { return nil }
    let sorted = power.sorted()
    let floor = max(Float(1e-10), sorted[sorted.count / 10])
    let gate = max(floor * 20, sorted[sorted.count * 95 / 100] * 0.001)
    guard let lastActive = power.lastIndex(where: { $0 > gate }), power.count - lastActive < 135
    else { return nil }
    var first = lastActive
    var quiet = 0
    for i in (0...lastActive).reversed() {
      if power[i] > gate {
        first = i
        quiet = 0
      } else {
        quiet += 1
        if quiet >= 10 { break }
      }
    }
    guard quiet >= 9 || (lower == 0 && first < 10), lastActive - first >= 6,
      lastActive - first < 135
    else { return nil }
    let peak = power[first...lastActive].max() ?? 0
    guard peak > floor * 50 else { return nil }
    let begin = max(0, lower + Double(first) * 0.01 - 0.045)
    let till = min(duration, last + (manual ? 0.01 : 0.055))
    var voiced = 0
    var total = 0
    let hop = max(1, Int(rate / 8000))
    let downRate = rate / Double(hop)
    for i in stride(from: first, through: lastActive, by: 2) where power[i] > peak * 0.025 {
      let start = i * step
      let length = min((audio.count - start) / hop, Int(downRate * 0.032))
      guard length > Int(downRate * 0.020) else { continue }
      var x = [Float](repeating: 0, count: length)
      for j in x.indices { x[j] = audio[start + j * hop] }
      let mean = x.reduce(0, +) / Float(length)
      for j in x.indices { x[j] -= mean }
      total += 1
      for lag in Int(downRate / 380)...Int(downRate / 70) {
        var aa: Float = 0
        var bb: Float = 0
        var ab: Float = 0
        for j in lag..<length {
          let a = x[j]
          let b = x[j - lag]
          aa += a * a
          bb += b * b
          ab += a * b
        }
        if ab > 0.55 * sqrt(aa * bb) {
          voiced += 1
          break
        }
      }
    }
    let likely = total >= 4 && voiced * 4 < total && lastActive - first <= 100 && quiet >= 10
    return Self(start: begin, end: till, likely: likely)
  }
}
