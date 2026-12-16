import AVFoundation
import Foundation

@main struct Tests {
  static func main() throws {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let engine = Recognizer(resources: dir)
    for name in ["english", "german"] {
      let input = try AVAudioFile(forReading: dir.appendingPathComponent(name + ".wav"))
      let file = dir.appendingPathComponent(UUID().uuidString + ".wav")
      defer { try? FileManager.default.removeItem(at: file) }
      let master = try Master(file, 48000)
      var scanner = ScannerDSP(48000)
      var s = Session()
      s.language = name == "english" ? "en" : "de"
      let b = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 8171)!
      while input.framePosition < input.length {
        try input.read(into: b)
        let data = Array(
          UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
        try master.add(data)
        let (_, hits) = scanner.process(data)
        for t in hits { mergeClick(t, &s.cuts) }
      }
      try master.finish()
      let duration = Double(master.frames) / s.rate
      print(name, s.cuts.map { [$0.click, $0.last] })
      for i in s.cuts.indices {
        let c = try engine.propose(file, s, s.cuts[i], duration)
        print(c.state, c.start, c.end, c.phrase)
        s.cuts[i] = c
      }
      precondition(s.cuts.count == (name == "english" ? 3 : 1))
      precondition(s.cuts.allSatisfy { $0.enabled })
      let source = try FileHandle(forReadingFrom: file)
      for c in s.cuts {
        for t in [c.start, c.end] {
          let i = Int(t * s.rate)
          let a = try readSamples(source, i - 192..<i + 192)
          let mean = a.reduce(Float(0)) { $0 + $1 * $1 } / Float(a.count)
          precondition(mean < 0.003, "Splice landed in loud speech at \(t)")
        }
      }
      precondition(s.omissions(master.frames).count == (name == "english" ? 2 : 1))
      if name == "english" {
        precondition(s.cuts[2].start < s.cuts[1].start)
        precondition(s.cuts[2].last - s.cuts[2].click > 0.15)
        var copy = s
        copy.cuts[2].enabled = false
        precondition(copy.mapped(duration, master.frames) > s.mapped(duration, master.frames))
        precondition(
          s.mapped(s.cuts[2].start, master.frames) == s.mapped(s.cuts[2].last, master.frames))
        copy.cuts.removeAll()
        precondition(copy.spans(master.frames) == [0..<master.frames])
      }
      s.marks = [
        Mark(time: 0, name: "Chapter one"), Mark(time: duration - 1, name: "Stimme • Jörg"),
      ]
      for bits in [16, 24, 32] {
        let output = dir.appendingPathComponent(name + "-\(bits).wav")
        let rate: Double = bits == 16 ? 44100 : 48000
        try render(
          file, output, s.rate, rate, bits, s.spans(master.frames), s.cues(master.frames),
          master.frames)
        let reopened = try AVAudioFile(forReading: output)
        print(bits, reopened.length, s.mapped(duration, master.frames))
        precondition(
          abs(Double(reopened.length) / rate - s.mapped(duration, master.frames)) < 0.002)
      }
    }
  }
}
