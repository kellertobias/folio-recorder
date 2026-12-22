import Foundation

@main struct ManuscriptTests {
  static func main() throws {
    func words(_ text: String) -> [Word] {
      text.split(separator: " ").enumerated().map {
        Word(text: String($0.element), time: Double($0.offset))
      }
    }
    let right = "Golden birds flew over the quiet river."
    let wrong = "Silver birds flew over the quiet river."
    let book = Manuscript("The journey began. " + right)
    let old = words("The journey began. " + wrong)
    let new = words(right)
    precondition(book.decision(old, new) == .replace(3, 6))
    precondition(book.decision(new, words(wrong)) == .review)
    precondition(book.decision(old, words("Golden birds flew")) == .review)
    precondition(book.decision(old, words("We went home.")) == .unknown)
    precondition(Manuscript(right + " " + right).decision(words(wrong), new) == .review)
    precondition(book.decision(words("Golden birds over the quiet river."), new) == .replace(0, 6))
    precondition(
      book.decision(words("Golden birds flew quickly over the quiet river."), new) == .replace(0, 7)
    )
    let reading = book.reading(old, near: nil)
    precondition(reading[3].differs && reading[3].position == 3 && !reading[4].differs)
    precondition(reading.indexAt(3.9) == 3 && reading.indexAt(50) == 9)
    precondition(
      book.reading(words("Golden birds over the quiet river"), near: nil)[2].missing == "flew")
    precondition(Manuscript("Auf der Straße.").align(words("auf der STRASSE"))?.hits == 3)
    let long = Manuscript(
      String(repeating: "Later in the day we stepped into the sun. ", count: 12000) + right)
    precondition(long.decision(words(wrong), new) == .replace(0, 6))
    print(
      "Script alignment passed, including repeated text, insertions, omissions and a 108,000-word book"
    )

    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let engine = Recognizer(resources: dir)
    for name in ["misread", "falsch", "prefix"] {
      let out = dir.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: out) }
      let text =
        (name == "prefix" ? "The journey began. " : "")
        + (name == "falsch" ? "Am Morgen öffnete ich die blaue Tür zum Garten." : right)
      var session = Session(language: name == "falsch" ? "de" : "en", manuscript: text)
      let data = try loadAudio(out, session, dir.appendingPathComponent(name + ".wav"), true, 0.16)
      session = data.session
      let src = out.appendingPathComponent("Original.wav")
      let length = Double(data.frames) / session.rate
      precondition(session.cuts.count == 1)
      let cut = try engine.propose(src, session, session.cuts[0], length)
      print(name, cut.state, cut.start, cut.end, cut.phrase)
      precondition(cut.enabled && cut.state == "Script" && cut.end > cut.last)
      precondition(name == "prefix" ? (0.9...1.4).contains(cut.start) : cut.start < 0.1)
      if name == "misread" {
        var plain = session
        plain.manuscript = nil
        let inferred = try engine.propose(src, plain, plain.cuts[0], length)
        precondition(inferred.enabled && inferred.start < 0.1)
      }
      session.cuts = [cut]
      let edit = out.appendingPathComponent("edit.wav")
      try render(
        src, edit, session.rate, session.rate, 32, session.spans(data.frames), [], data.frames)
      // Re-read the exported WAV through the same importer as a new project.
      let review = out.appendingPathComponent("review")
      try FileManager.default.createDirectory(at: review, withIntermediateDirectories: false)
      let reopened = try loadAudio(review, Session(), edit, false, 0.16)
      let heard = try engine.words(
        review.appendingPathComponent("Original.wav"), reopened.session.rate, 0,
        Double(reopened.frames) / reopened.session.rate, session.language)
      print("Edited", heard.map { $0.text }.joined(separator: " "))
      precondition(heard.map { $0.key } == Manuscript(text).keys)
    }
  }
}
