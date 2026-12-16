import Foundation

@main struct ProjectTests {
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let project = dir.appendingPathComponent("Narration.folio")
    var session = Session()
    try session.projectCopy(from: nil, to: project)
    let file = project.appendingPathComponent("Original.wav")
    let first = try Master(file, 48000, append: true, limit: 0)
    session.beginTake(0)
    let speech = (0..<48000).map { 0.12 * sinf(Float($0) * 0.024) }
    try first.add(speech)
    try first.finish()
    session.marks.append(Mark(time: 0.1, name: "Chapter one"))
    let second = try Master(file, 48000, append: true, limit: 48000)
    session.beginTake(48000)
    try second.add([Float](repeating: 0, count: 144000))
    try second.add(speech)
    try second.finish()
    session.marks.append(Mark(time: 4.25, name: "After silence"))
    session.silence = Silence(enabled: true)
    try session.save(project)
    let scan = try loadAudio(project, Session(), nil, false, 0.16)
    session = scan.session
    precondition(scan.frames == 240000 && session.gaps == [55200..<184800])
    precondition(abs(session.cues(scan.frames)[1].time - 1.55) < 0.00001)
    let prior = session.undoTake(scan.frames)
    precondition(prior == 48000 && session.marks.count == 1)
    try session.save(project)
    let undo = try loadAudio(project, Session(), nil, false, 0.16)
    precondition(undo.frames == 48000 && undo.session.gaps?.count == 0)
    session = undo.session
    let restored = session.redoTake(prior)
    precondition(restored == 240000 && session.marks.count == 2)
    _ = session.undoTake(restored)
    let branch = try Master(file, 48000, append: true, limit: 48000)
    session.beginTake(48000)
    try branch.add(speech)
    try branch.finish()
    try session.save(project)
    let changed = try loadAudio(project, Session(), nil, false, 0.16)
    precondition(changed.frames == 96000 && changed.session.marks.count == 1)
    let data = try readSamples(FileHandle(forReadingFrom: file), 0..<96000)
    precondition(data == speech + speech)
    let copy = dir.appendingPathComponent("Copy.folio")
    try session.projectCopy(from: file, to: copy)
    let exported = copy.appendingPathComponent("keep.wav")
    try Data([1]).write(to: exported)
    do {
      try ProjectTrash.move(copy) { _ in throw Problem("simulated failure") }
      fatalError("Expected rollback")
    } catch {}
    let rollback = try loadAudio(copy, Session(), nil, false, 0.16)
    precondition(rollback.frames == 96000)
    let trash = dir.appendingPathComponent("Fake trash")
    try ProjectTrash.move(copy) { staged in try fm.moveItem(at: staged, to: trash) }
    precondition(fm.fileExists(atPath: exported.path) && fm.fileExists(atPath: file.path))
    let discarded = try loadAudio(trash, Session(), nil, false, 0.16)
    precondition(discarded.frames == 96000)
    let old = dir.appendingPathComponent("Legacy.wav")
    try (header(48000, 32, speech.count * 4, legacy: true) + pcm(speech, 32)).write(to: old)
    let upgrade = try Master(old, 48000, append: true)
    try upgrade.add(speech)
    try upgrade.finish()
    let check = try readSamples(FileHandle(forReadingFrom: old), 0..<96000)
    precondition(check == data)
    print(
      "Validated save, reopen, append, undo, redo, branch, legacy conversion, silence, markers and Trash rollback."
    )

    let noise = dir.appendingPathComponent("Noise.wav")
    let writer = try Master(noise, 48000)
    try writer.add(speech)
    try writer.add([Float](repeating: 0, count: 18000))
    var seed: UInt32 = 41
    let burst: [Float] = (0..<15000).map { i in
      seed = 1_664_525 &* seed &+ 1_013_904_223
      return Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.25 * expf(-Float(i) / 8500)
    }
    try writer.add(burst)
    try writer.add([Float](repeating: 0, count: 15000))
    try writer.add([1, -1, 1, -1])
    try writer.add([Float](repeating: 0, count: 9000))
    try writer.add(speech)
    try writer.finish()
    let cut = try Recognizer(resources: dir).propose(
      noise, Session(), makeCut(2), Double(writer.frames) / 48000)
    precondition(
      cut.enabled && cut.noise == true && cut.start > 1 && cut.start < 1.375 && cut.end > 2
        && cut.end < 2.1875)
    let vowel = try NoiseEvent.detect(FileHandle(forReadingFrom: noise), 48000, 1.25, 1.25, 2)
    precondition(vowel?.likely != true)
    let quietJoin = try SpeechJoin.find(
      FileHandle(forReadingFrom: noise), rate: 48000, prefix: 0..<1, anchor: 0.31,
      repeatRange: 2.13..<3.1, firstWord: false)
    precondition(quietJoin == nil)
    print("Validated isolated noise cut, voiced control and refusal to splice continuous tone.")
  }
}
