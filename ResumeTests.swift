import Foundation

@main struct ResumeTests {
  static func waitForLoad(_ studio: Studio) {
    let deadline = Date().addingTimeInterval(10)
    while !studio.busy.isEmpty && Date() < deadline {
      RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(
      studio.busy.isEmpty && studio.issue == nil, studio.issue ?? "Loading did not finish")
  }

  static func main() throws {
    let fm = FileManager.default
    let suite = "folio.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let root = fm.temporaryDirectory.appendingPathComponent(suite)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? fm.removeItem(at: root)
    }
    func launch() -> Studio {
      let s = Studio(defaults: defaults, root: root)
      s.showWelcome()
      return s
    }
    let blank = launch()
    precondition(blank.welcome == nil && blank.finishForClose() && blank.directory == nil)
    blank.session.title = "New draft"
    blank.draft = "Chapter note"
    for _ in 0..<15 { blank.tick() }
    precondition(blank.directory != nil)
    let check = launch()
    precondition(check.welcome?.point.title == "New draft")
    check.continueProject()
    waitForLoad(check)
    precondition(check.draft == "Chapter note" && check.frames == 0)
    precondition(check.reset())
    precondition(check.finishForClose() && check.directory == nil)
    precondition(launch().welcome?.point.title == "New draft")

    let named = root.appendingPathComponent("Narration.folio", isDirectory: true)
    var s = Session(title: "Narration")
    s.named = true
    try s.projectCopy(from: nil, to: named)
    let master = try Master(named.appendingPathComponent("Original.wav"), s.rate, append: true)
    try master.add([Float](repeating: 0.01, count: 480000))
    try master.finish()
    let open = launch()
    open.load(named, false)
    waitForLoad(open)
    precondition(open.welcome == nil && open.directory == named)
    open.session.cuts = [
      Cut(click: 1, last: 1, start: 0.5, end: 1.75, state: "Edited", enabled: true, manual: true)
    ]
    open.session.marks = [Mark(time: 3.25, name: "A voice")]
    open.session.title = "Chapter seven"
    open.cursor = 7
    open.zoom = 5
    open.offset = 4
    open.selected = open.session.cuts[0].id
    open.edited = false
    precondition(open.finishForClose())
    let reopen = launch()
    precondition(
      reopen.welcome?.available == true && reopen.welcome?.point.title == "Chapter seven")
    reopen.continueProject()
    waitForLoad(reopen)
    precondition(reopen.frames == 480000 && reopen.session.marks.first?.name == "A voice")
    precondition(
      reopen.session.cuts.first?.start == 0.5 && reopen.session.cuts.first?.enabled == true)
    precondition(reopen.cursor == 7 && reopen.zoom == 5 && reopen.offset == 4 && !reopen.edited)
    precondition(
      reopen.selected == open.selected && !reopen.active && !reopen.recording && !reopen.playing)
    precondition(
      reopen.reset() && reopen.directory == nil && reopen.frames == 0
        && reopen.session.marks.isEmpty)
    let stillThere = try loadAudio(named, Session(), nil, false, 0.16)
    precondition(stillThere.frames == 480000 && stillThere.session.marks.count == 1)
    let offline = root.appendingPathComponent("Unavailable.wav")
    let wav = named.appendingPathComponent("Original.wav")
    try fm.moveItem(at: wav, to: offline)
    let lost = launch()
    precondition(lost.welcome?.available == false && lost.reset())
    open.session.title = "Unsaved"
    precondition(!open.finishForClose() && open.issue != nil && open.directory == named)
    try fm.moveItem(at: offline, to: wav)
    precondition(open.finishForClose())
    let remembered = ProjectHistory(defaults: defaults, root: root)
    remembered.forget()
    precondition(launch().welcome == nil)
    defaults.removePersistentDomain(forName: suite)
    let migrated = launch()
    precondition(migrated.welcome?.available == true && migrated.welcome?.point.title == "Unsaved")
    let script = Studio(defaults: defaults, root: root)
    let line = "Die Tür war blau."
    script.setManuscript(line)
    precondition(script.directory != nil && script.finishForClose())
    let scriptResume = launch()
    scriptResume.continueProject()
    waitForLoad(scriptResume)
    precondition(scriptResume.session.manuscript == line && scriptResume.frames == 0)
    scriptResume.session.cuts = [
      Cut(click: 0, last: 0, start: 0, end: 0, state: "Bypassed"),
      Cut(click: 0, last: 0, start: 0, end: 0, state: "Edited", enabled: true, manual: true),
      Cut(click: 0, last: 0, start: 0, end: 0, state: "Noise", enabled: true, noise: true),
    ]
    scriptResume.setManuscript("Die Tür war rot.", recheck: true)
    precondition(scriptResume.session.cuts.map { $0.state } == ["Bypassed", "Edited", "Noise"])
    precondition(scriptResume.reset() && scriptResume.session.manuscript == nil)
    print(
      "Validated blank launch, autosaved draft, direct open, quit and resume, editor state, New Project, offline files, failed-save protection and legacy migration."
    )
  }
}
