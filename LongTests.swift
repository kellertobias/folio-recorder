import Foundation

@main struct LongTests {
  static func main() throws {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let f = dir.appendingPathComponent("Original.wav")
    let m = try Master(f, 48000)
    let block = [Float](repeating: 0.013, count: 48000)
    let start = Date()
    var dsp = ScannerDSP(48000)
    for _ in 0..<1800 {
      try m.add(block)
      _ = dsp.process(block)
    }
    precondition(m.frames == 86_400_000 && dsp.total == m.frames)
    print(
      "30 minutes of audio through disk writer and live scanner", Date().timeIntervalSince(start))
    // Fast-forward by extending with a sparse region; then write across the RIFF limit.
    try m.finish()
    let handle = try FileHandle(forWritingTo: f)
    try handle.truncate(atOffset: UInt64(80 + 1_073_741_800 * 4))
    try handle.close()
    let resumed = try Master(f, 48000, append: true)
    try resumed.add(block)
    try resumed.finish()
    var s = Session()
    s.marks = [Mark(time: 22000, name: "Chapter 24")]
    try s.save(dir)
    let scan = try loadAudio(dir, Session(), nil, false, 0.16)
    precondition(scan.frames == 1_073_741_800 + 48000)
    let a = try readSamples(FileHandle(forReadingFrom: f), scan.frames - 48000..<scan.frames)
    precondition(a == block)
    print("RF64 reopened", scan.frames, scan.peaks.count, Date().timeIntervalSince(start))
    try render(
      f, dir.appendingPathComponent("RF64.wav"), 48000, 48000, 32, s.spans(scan.frames), s.marks,
      scan.frames)
    print("RF64 rendered", Date().timeIntervalSince(start))
  }
}
