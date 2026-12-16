import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

final class Studio: ObservableObject {
  @Published var session = Session() { didSet { dirty = true } }
  @Published var devices = [Device]()
  @Published var input: UInt32 = 0
  @Published var output: UInt32 = 0
  @Published var channel = 0
  @Published var requestedRate = 0
  @Published var rates = [Int]()
  @Published var quantum: UInt32 = 64
  @Published var monitoring = false
  @Published var gain: Float = 0.28 { didSet { capture?.gain(gain) } }
  @Published var detect = true
  @Published var threshold: Float = 0.16
  @Published var recording = false
  @Published var paused = false
  @Published var playing = false
  @Published var edited = true
  @Published var frames = 0
  @Published var level: Float = 0
  @Published var glitches: UInt32 = 0
  @Published var capture: Capture?
  @Published var directory: URL?
  @Published var busy = ""
  @Published var notice = ""
  @Published var issue: String?
  @Published var cursor = 0.0
  @Published var zoom = 30.0
  @Published var offset = 0.0
  @Published var selected: UUID?
  @Published var draft = "" { didSet { if draft != oldValue { viewChanged = true } } }
  @Published var welcome: StartupProject?
  private var viewChanged = false
  private let defaults: UserDefaults
  private let recent: ProjectHistory
  @Published var clipHold = false
  var drag: Cut?, mode = 0
  @Published var rangeStart: Double?
  @Published var rangeEnd: Double?
  var peaks = [Float](), coarse = [Float]()
  private var dirty = false, ticks = 0, matching = false, epoch = UUID()
  private var activity: NSObjectProtocol?
  private var player: Preview?
  private let analyzer = DispatchQueue(label: "folio.whisper", qos: .utility)
  var mic: Device? { devices.first { $0.id == input } }
  var phones: Device? { devices.first { $0.id == output } }
  var duration: Double { Double(frames) / session.rate }
  var source: URL? { directory?.appendingPathComponent("Original.wav") }
  var locked: Bool { recording || !busy.isEmpty }
  var active: Bool { capture != nil }
  var width: Double { zoom == 0 ? max(1, duration * 1.03) : zoom }
  var listening: Bool { session.cuts.contains { $0.pending } }
  var selectedIndex: Int? { session.cuts.firstIndex { $0.id == selected } }
  let root: URL
  init(defaults: UserDefaults = .standard, root: URL? = nil) {
    let location =
      root
      ?? FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Folio Recordings")
    self.root = location
    self.defaults = defaults
    self.recent = ProjectHistory(defaults: defaults, root: location)
    refresh()
    if let lang = defaults.string(forKey: "language") { session.language = lang }
    if defaults.integer(forKey: "bits") > 0 { session.bits = defaults.integer(forKey: "bits") }
    session.target = defaults.integer(forKey: "rate")
    dirty = false
  }
  func refresh() {
    devices = Device.devices()
    let def = defaults
    let ins = devices.filter { $0.inputs > 0 }
    let outs = devices.filter { $0.outputs > 0 }
    input =
      ins.first { $0.uid == def.string(forKey: "mic") }?.id ?? ins.first {
        $0.id == Device.preferred(true)
      }?.id ?? ins.first?.id ?? 0
    output =
      outs.first { $0.uid == def.string(forKey: "phones") }?.id ?? outs.first {
        $0.id == Device.preferred(false)
      }?.id ?? outs.first?.id ?? 0
    channel = 0
    rates = mic?.choices ?? []
    requestedRate = 0
  }
  // Preserve the full master for redo until the narrator starts a new branch.
  var canUndo: Bool { frames > 0 && !locked }
  var canRedo: Bool { session.undone?.last?.start == frames && !locked }
  var quiet: Silence { session.silence ?? Silence() }
  func recalculate() {
    let settings = quiet
    session.gaps = settings.detect(peaks, rate: session.rate, frames: frames)
  }
  func history(_ redo: Bool) {
    guard redo ? canRedo : canUndo else { return }
    stop()
    epoch = UUID()
    matching = false
    var next = session
    let n = redo ? next.redoTake(frames) : next.undoTake(frames)
    for i in next.cuts.indices where next.cuts[i].pending { next.cuts[i].state = "Listening" }
    do {
      guard let dir = directory else { return }
      try next.save(dir)
      session = next
      frames = n
      cursor = duration
      offset = max(0, duration - width)
      selected = session.cuts.last?.id
      recalculate()
      analyze()
      notice = redo ? "Recording restored" : "Last recording undone"
    } catch { issue = error.localizedDescription }
  }
  func saveProject(_ saveAs: Bool = false) {
    guard !locked, welcome == nil else { return }
    NSApp.keyWindow?.makeFirstResponder(nil)
    stop()
    if !saveAs, session.named == true, let dir = directory {
      do {
        try session.save(dir)
        dirty = false
        rememberView()
        notice = "Saved " + dir.lastPathComponent
      } catch { issue = error.localizedDescription }
      return
    }
    let p = NSSavePanel()
    p.title = "Save Project As"
    p.nameFieldStringValue = session.title.replacingOccurrences(of: "/", with: "-") + ".folio"
    p.allowedContentTypes = [UTType("local.folio.project") ?? .package]
    p.canCreateDirectories = true
    p.message =
      "Choose a new name. The project includes audio, markers, edits and recording history."
    guard p.runModal() == .OK, let dest = p.url else { return }
    guard !FileManager.default.fileExists(atPath: dest.path) else {
      issue = "Choose a new project name to keep the existing version."
      return
    }
    var value = session
    if directory == nil {
      value.rate = requestedRate > 0 ? Double(requestedRate) : (mic?.rate ?? 48000)
      if value.rate < 8000 { value.rate = 48000 }
    }
    value.named = true
    value.title = dest.deletingPathExtension().lastPathComponent
    let snapshot = value
    let master = source
    busy = "Saving project"
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { try snapshot.projectCopy(from: master, to: dest) }
      DispatchQueue.main.async {
        self.busy = ""
        do {
          try result.get()
          self.directory = dest
          self.session.named = true
          self.session.title = snapshot.title
          self.session.rate = snapshot.rate
          self.save()
          self.notice = "Saved " + dest.lastPathComponent
          NSDocumentController.shared.noteNewRecentDocumentURL(dest)
        } catch { self.issue = error.localizedDescription }
      }
    }
  }
  func deleteRecording() {
    guard let dir = directory, !locked else { return }
    let alert = NSAlert()
    alert.messageText = "Move this recording to Trash?"
    alert.informativeText =
      "This moves the entire project including all takes, edits and markers to Trash.\n\n"
      + dir.path
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
    guard alert.runModal() == .alertSecondButtonReturn else { return }
    stop()
    do {
      try ProjectTrash.move(dir)
      recent.forget()
      draft = ""
      dirty = false
      viewChanged = false
      epoch = UUID()
      matching = false
      directory = nil
      reset()
      notice = "Moved to Trash"
    } catch { issue = error.localizedDescription }
  }
  func recheck() {
    guard let i = selectedIndex, !locked, !session.cuts[i].pending else { return }
    stopPlayer()
    let old = session.cuts[i]
    var c = makeCut(old.click)
    c.last = old.last
    c.id = old.id
    session.cuts[i] = c
    analyze()
  }
  func noise() {
    guard let source, frames > 0, !playing else { return }
    let t = cursor
    let existing = session.cuts.firstIndex { abs($0.click - t) < 0.48 && !$0.manual }
    let time = existing.map { session.cuts[$0].click } ?? t
    do {
      if let event = try NoiseEvent.detect(
        FileHandle(forReadingFrom: source), session.rate, time, t, duration, manual: existing == nil
      ) {
        var cut = makeCut(time)
        cut.adjust(event.start, event.end, duration)
        cut.noise = true
        cut.phrase = "Noise"
        cut.state = "Noise"
        if let existing { session.cuts[existing] = cut } else { session.cuts.append(cut) }
        selected = cut.id
        save()
      } else {
        notice = "No isolated sound found. Option-drag across the noise in the waveform."
        if recording {
          var c = makeCut(t)
          c.noise = true
          c.state = "Review"
          c.phrase = "Noise"
          session.cuts.append(c)
          selected = c.id
        }
      }
    } catch { issue = error.localizedDescription }
  }
  func noiseRange(_ a: Double, _ b: Double) {
    guard !recording, abs(a - b) > 0.015 else { return }
    stopPlayer()
    var c = makeCut(max(a, b))
    c.adjust(min(a, b), max(a, b), duration)
    c.noise = true
    c.phrase = "Noise"
    c.state = "Noise"
    session.cuts.append(c)
    selected = c.id
    save()
  }
  func appendPeaks(_ block: [Float]) {
    let old = peaks.count
    peaks += block
    guard peaks.count / 128 > old / 128 else { return }
    for i in old / 128..<peaks.count / 128 {
      coarse.append(peaks[(i * 128)..<((i + 1) * 128)].max() ?? 0)
    }
  }
  func rebuildPeaks(_ data: [Float]) {
    peaks = []
    coarse = []
    appendPeaks(data)
  }
  func peak(_ a: Int, _ b: Int) -> Float {
    let high = min(b, frames / Int(session.rate * 0.004), peaks.count)
    if a >= high { return 0 }
    let l = (a + 127) / 128
    let r = high / 128
    if l >= r || r > coarse.count { return peaks[a..<high].max() ?? 0 }
    return max(
      peaks[a..<(l * 128)].max() ?? 0, coarse[l..<r].max() ?? 0, peaks[(r * 128)..<high].max() ?? 0)
  }
  func prefs() {
    let d = defaults
    d.set(session.language, forKey: "language")
    d.set(session.bits, forKey: "bits")
    d.set(session.target, forKey: "rate")
    d.set(mic?.uid, forKey: "mic")
    d.set(phones?.uid, forKey: "phones")
  }
  func showWelcome() {
    guard directory == nil, !locked else { return }
    welcome = recent.startup()
  }
  func continueProject() {
    guard let choice = welcome, choice.available else { return }
    load(choice.point.url, false, resuming: choice.point)
  }
  private func rememberView() {
    guard let dir = directory else { return }
    recent.remember(
      ResumePoint(
        url: dir, title: session.title, cursor: cursor, zoom: zoom, offset: offset,
        selected: selected, edited: edited, draft: draft))
    viewChanged = false
  }
  private func restoreView(_ point: ResumePoint) {
    cursor = min(duration, max(0, point.cursor))
    zoom = [0, 2, 5, 15, 30, 60, 180, 600].contains(point.zoom) ? point.zoom : 0
    offset = max(0, min(duration - width, point.offset))
    if session.cuts.contains(where: { $0.id == point.selected }) { selected = point.selected }
    edited = point.edited
    draft = point.draft
  }
  @discardableResult
  func save() -> Bool {
    if welcome != nil && directory == nil { return true }
    prefs()
    do {
      if directory == nil && (dirty || viewChanged) {
        // A titled draft or a marker note is work, even before the first take.
        if session.title != Session().title || !draft.isEmpty || session.silence != nil {
          let dir = try newFolder(session.title)
          try Master(dir.appendingPathComponent("Original.wav"), session.rate).finish()
          directory = dir
          dirty = true
        } else {
          dirty = false
          viewChanged = false
        }
      }
      guard let dir = directory else { return true }
      if dirty {
        guard
          FileManager.default.fileExists(atPath: dir.appendingPathComponent("Original.wav").path)
        else {
          throw Problem(
            "The project audio is unavailable. Reconnect its drive or restore the project folder.")
        }
        try session.save(dir)
        dirty = false
      }
      rememberView()
      return true
    } catch {
      dirty = true
      issue = "Folio could not autosave this project. " + error.localizedDescription
      return false
    }
  }
  func finishForClose() -> Bool {
    guard busy.isEmpty else { return false }
    let finishingRecording = recording
    stop()
    let saved = save()
    return saved && !(finishingRecording && issue != nil)
  }
  func newFolder(_ title: String) throws -> URL {
    let safe = String(title.replacingOccurrences(of: "/", with: "-").prefix(80))
    let dir = root.appendingPathComponent(
      safe + " " + Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-") + " "
        + UUID().uuidString.prefix(4))
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }
  @discardableResult
  func reset() -> Bool {
    guard !locked else { return false }
    stop()
    guard save() else { return false }
    welcome = nil
    epoch = UUID()
    matching = false
    directory = nil
    peaks = []
    coarse = []
    rangeStart = nil
    rangeEnd = nil
    frames = 0
    cursor = 0
    offset = 0
    zoom = 30
    selected = nil
    draft = ""
    notice = ""
    clipHold = false
    glitches = 0
    session = Session(bits: session.bits, target: session.target, language: session.language)
    dirty = false
    viewChanged = false
    edited = true
    return true
  }
  func open(_ kind: String) {
    guard !locked else { return }
    stop()
    guard save() else { return }
    let p = NSOpenPanel()
    p.canChooseDirectories = kind == "Open"
    p.canChooseFiles = true
    p.allowedContentTypes =
      kind == "Open" ? [.json, UTType("local.folio.project") ?? .package, .folder] : [.audio]
    p.message =
      kind == "Open"
      ? "Choose a .folio project, a recording folder, or Session.json."
      : "Choose a recording. Folio uses the first channel and keeps the original file untouched."
    if kind == "Open" { p.directoryURL = root }
    guard p.runModal() == .OK, let url = p.url else { return }
    load(url, kind != "Open")
  }
  func load(_ url: URL, _ importing: Bool, resuming: ResumePoint? = nil) {
    guard !locked else { return }
    stop()
    guard save() else { return }
    do {
      let dir =
        try importing
        ? newFolder(url.deletingPathExtension().lastPathComponent)
        : (url.hasDirectoryPath || url.pathExtension == "folio"
          ? url : url.deletingLastPathComponent())
      var s = session
      s.starts = nil
      s.undone = nil
      s.named = nil
      s.gaps = nil
      s.marks = []
      s.cuts = []
      s.title = url.deletingPathExtension().lastPathComponent
      let snapshot = s
      let clicks = detect
      let sensitivity = threshold
      busy = "Reading audio"
      DispatchQueue.global(qos: .userInitiated).async {
        let result = Result {
          try loadAudio(dir, snapshot, importing ? url : nil, clicks, sensitivity)
        }
        DispatchQueue.main.async {
          self.busy = ""
          do {
            let data = try result.get()
            guard self.reset() else { return }
            self.session = data.session
            self.frames = data.frames
            self.rebuildPeaks(data.peaks)
            self.directory = dir
            if self.rates.contains(Int(self.session.rate)) {
              self.requestedRate = Int(self.session.rate)
            }
            self.zoom = 0
            self.selected = self.session.cuts.first?.id
            if let resuming { self.restoreView(resuming) }
            // Reading an existing project does not itself edit its metadata.
            self.dirty = importing
            self.save()
            self.analyze()
          } catch { self.issue = error.localizedDescription }
        }
      }
    } catch { issue = error.localizedDescription }
  }
  func arm(_ start: Bool) {
    guard !locked, welcome == nil else { return }
    NSApp.keyWindow?.makeFirstResponder(nil)
    stopPlayer()
    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
      busy = "Waiting for microphone access"
      AVCaptureDevice.requestAccess(for: .audio) { ok in
        DispatchQueue.main.async {
          self.busy = ""
          self.arm(start)
        }
      }
      return
    }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      issue = "Allow Folio Recorder under Privacy & Security → Microphone in System Settings."
      return
    }
    do {
      guard input != 0, !monitoring || output != 0 else {
        throw Problem("Select an available input and monitor device.")
      }
      if capture == nil {
        capture = try Capture(input, channel, monitoring ? output : 0, quantum, gain, requestedRate)
      }
      guard let c = capture else { return }
      notice = ""
      glitches = 0
      clipHold = false
      prefs()
      if !start { return }
      if directory != nil && (frames > 0 || canRedo) && session.rate != c.rate {
        throw Problem(
          "For an append, the input must run at \(Int(session.rate)) Hz. Adjust it in Audio MIDI Setup or start a new chapter."
        )
      }
      let append = directory != nil
      let dir = try directory ?? newFolder(session.title)
      if append, frames == 0, !canRedo, session.rate != c.rate {
        let file = dir.appendingPathComponent("Original.wav")
        guard try masterCount(FileHandle(forReadingFrom: file), session.rate) == 0 else {
          throw Problem("Reopen the project first.")
        }
        try header(c.rate, 32, 0).write(to: file, options: .atomic)
      }
      try c.begin(dir.appendingPathComponent("Original.wav"), append, threshold, frames)
      session.rate = c.rate
      if canRedo { rebuildPeaks(Array(peaks.prefix(frames / Int(c.rate * 0.004)))) }
      session.beginTake(frames)
      activity = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .idleSystemSleepDisabled], reason: "Recording narration")
      directory = dir
      recording = true
      paused = false
      cursor = duration
      save()
    } catch {
      stop()
      issue = error.localizedDescription
    }
  }
  func pause() {
    guard recording else { return }
    paused.toggle()
    capture?.pause(paused)
  }
  func ingest(_ b: Batch) {
    level = max(level * 0.81, b.level)
    glitches = b.glitches
    if b.level >= 0.999 { clipHold = true }
    if recording {
      appendPeaks(b.peaks)
      frames = b.frames
      cursor = duration
      if detect {
        for t in b.hits {
          mergeClick(t, &session.cuts)
          selected = session.cuts.last?.id
        }
      }
      follow()
    }
    if let error = b.issue { issue = error }
  }
  func stop() {
    stopPlayer()
    if let c = capture {
      ingest(c.take(true))
      capture = nil
      if let activity {
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
      }
      if recording { recalculate() }
      recording = false
      offset = max(0, min(offset, duration - width))
      paused = false
      level = 0
      save()
      analyze()
    }
  }
  func tick() {
    ticks += 1
    if let capture {
      let b = capture.take()
      ingest(b)
      if b.issue != nil { stop() }
    }
    if let p = player {
      do {
        if let time = try p.advance() {
          cursor = time
          follow()
        } else {
          stopPlayer()
          cursor = 0
          offset = 0
        }
      } catch {
        stopPlayer()
        issue = error.localizedDescription
      }
    }
    if ticks % 90 == 0 && recording && quiet.enabled { recalculate() }
    if ticks % 15 == 0 {
      if (dirty || viewChanged) && issue == nil {
        save()
      } else if ticks % 90 == 0 && directory != nil && !dirty {
        rememberView()
      }
      analyze()
    }
  }
  func follow() {
    if zoom == 0 {
      if offset != 0 { offset = 0 }
      return
    }
    if recording {
      offset = max(0, cursor - width * 0.93)
      return
    }
    if cursor > offset + width * 0.94 || cursor < offset {
      offset = max(0, min(max(0, duration - width), cursor - width * 0.76))
    }
  }
  func seek(_ t: Double) {
    guard !recording else { return }
    stopPlayer()
    cursor = max(0, min(duration, t))
    follow()
  }
  func mark(_ label: String = "") {
    guard directory != nil || recording else { return }
    if recording, let capture { ingest(capture.take()) }
    NSApp.keyWindow?.makeFirstResponder(nil)
    let text = (label.isEmpty ? draft : label).trimmingCharacters(in: .whitespacesAndNewlines)
    session.marks.append(
      Mark(time: cursor, name: text.isEmpty ? "Marker \(session.marks.count+1)" : text))
    draft = ""
    save()
  }
  func errorMark() {
    guard frames > 0 else { return }
    if recording, let capture { ingest(capture.take()) }
    let t = cursor
    if let i = session.cuts.firstIndex(where: { abs($0.click - t) < 0.42 }) {
      selected = session.cuts[i].id
      return
    }
    var c = makeCut(t)
    if !recording { c.end = min(c.end, duration) }
    session.cuts.append(c)
    session.cuts.sort { $0.click < $1.click }
    selected = c.id
    save()
    analyze()
  }
  func analyze() {
    guard busy.isEmpty, !matching, let file = source,
      let i = session.cuts.firstIndex(where: {
        $0.state == "Listening" && (!recording || duration - $0.last > 8)
      })
    else { return }
    matching = true
    session.cuts[i].state = "Matching"
    let snapshot = session
    let cut = session.cuts[i]
    let length = duration
    let gen = epoch
    analyzer.async {
      let r = Result {
        try Recognizer(resources: Bundle.main.resourceURL!).propose(file, snapshot, cut, length)
      }
      DispatchQueue.main.async {
        guard self.epoch == gen else { return }
        self.matching = false
        if let j = self.session.cuts.firstIndex(where: { $0.id == cut.id && $0.state == "Matching" }
        ) {
          do { self.session.cuts[j] = try r.get() } catch {
            self.session.cuts[j].state = "Review"
            self.notice = error.localizedDescription
          }
          self.save()
        }
        self.analyze()
      }
    }
  }
  func adjust(_ id: UUID, _ a: Double, _ b: Double) {
    guard let i = session.cuts.firstIndex(where: { $0.id == id }) else { return }
    stopPlayer()
    let d = duration
    session.cuts[i].adjust(a, b, d)
  }
  func stopPlayer() {
    player?.stop()
    player = nil
    playing = false
  }
  func play(_ audition: Cut? = nil) {
    if playing {
      stopPlayer()
      return
    }
    guard !locked, let src = source, frames > 0 else { return }
    if active { stop() }
    if cursor >= duration - 0.01 {
      cursor = 0
      offset = 0
    }
    if let c = audition {
      cursor = max(0, c.start - 1.6)
      follow()
    }
    let s = session
    let n = frames
    let clean = edited || audition != nil
    let start = Int(cursor * s.rate)
    let end = audition.map { min(n, Int(($0.end + 2.5) * s.rate)) } ?? n
    let spans = (clean ? s.spans(n) : [0..<n]).compactMap { span -> Range<Int>? in
      let a = max(start, span.lowerBound)
      let b = min(end, span.upperBound)
      return a < b ? a..<b : nil
    }
    guard !spans.isEmpty else {
      notice = "No audio remains at the playhead. Rewind or switch to Original."
      return
    }
    do {
      player = try Preview(src, s.rate, spans, n, output)
      playing = true
    } catch {
      stopPlayer()
      issue = error.localizedDescription
    }
  }
  func export(_ csv: Bool = false) {
    guard !locked, let src = source else { return }
    save()
    let panel = NSSavePanel()
    panel.allowedContentTypes = csv ? [.commaSeparatedText] : [.wav]
    panel.nameFieldStringValue = session.title + (csv ? " markers.csv" : ".wav")
    guard panel.runModal() == .OK, let dest = panel.url else { return }
    guard
      dest.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        != src.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
    else {
      issue = "Choose another filename to protect the master."
      return
    }
    let s = session
    let n = frames
    busy = "Exporting"
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result {
        if csv {
          try s.csv(n).write(to: dest, atomically: true, encoding: .utf8)
        } else {
          try render(
            src, dest, s.rate, s.target == 0 ? s.rate : Double(s.target), s.bits, s.spans(n),
            s.cues(n), n)
        }
      }
      DispatchQueue.main.async {
        self.busy = ""
        do {
          try result.get()
          self.notice = "Saved " + dest.lastPathComponent
        } catch { self.issue = error.localizedDescription }
      }
    }
  }
}
