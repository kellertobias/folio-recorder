import Foundation

@main struct Example {
  static func main() throws {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let target = URL(fileURLWithPath: CommandLine.arguments[2])
    let scanned = try loadAudio(dir, Session(), nil, false, 0.16)
    let s = scanned.session
    let n = scanned.frames
    guard s.marks.count == 2, s.cuts.filter({ $0.enabled }).count == 3 else {
      throw Problem("Example did not load correctly.")
    }
    print("Reopened session, \(n) frames. \(s.spans(n))")
    try render(
      dir.appendingPathComponent("Original.wav"), target, s.rate, s.rate, 24, s.spans(n), s.cues(n),
      n)
  }
}
