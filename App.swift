import AppKit
import SwiftUI

@main
final class FolioApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
  var studio: Studio!
  var window: NSWindow!
  var clock: Timer?
  var keys: Any?
  var pendingProject: URL?
  func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.first(where: { $0.pathExtension == "folio" }) else { return }
    if let studio {
      if studio.locked {
        studio.issue = "Stop the recording or finish the current task before opening a project."
        return
      }
      studio.load(url, false)
    } else {
      pendingProject = url
    }
  }
  static func main() {
    let app = NSApplication.shared
    let delegate = FolioApp()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    #if TEST_DESK
      studio = Studio(defaults: UserDefaults(suiteName: "folio.fixture." + UUID().uuidString)!)
    #else
      studio = Studio()
    #endif
    if let url = pendingProject {
      studio.load(url, false)
    } else {
      #if !TEST_DESK
        studio.showWelcome()
      #endif
    }
    NSApp.appearance = NSAppearance(named: .darkAqua)
    setupMenu()
    let content = NSHostingView(rootView: Desk(s: studio))
    content.sizingOptions = []
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1210, height: 808),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = "Folio Recorder"
    window.titlebarAppearsTransparent = true
    window.backgroundColor = NSColor(red: 0.067, green: 0.078, blue: 0.087, alpha: 1)
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.contentView = content
    window.contentMinSize = NSSize(width: 1040, height: 714)
    window.center()
    window.setFrameAutosaveName("FolioDesk")
    let s = studio!
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.window.isKeyWindow, !(self.window.firstResponder is NSTextView) else {
        return event
      }
      if s.welcome != nil { return event }
      if event.modifierFlags.contains(.command),
        event.charactersIgnoringModifiers?.lowercased() == "z"
      {
        if !event.isARepeat { s.history(event.modifierFlags.contains(.shift)) }
        return nil
      }
      guard
        event.modifierFlags.intersection([.command, .option, .control]).isEmpty, s.busy.isEmpty
      else { return event }
      if event.isARepeat { return nil }
      switch event.charactersIgnoringModifiers?.lowercased() {
      case " ": if s.recording { s.stop() } else { s.play() }
      case "r": if s.recording { s.pause() } else if !s.playing { s.arm(true) }
      case "m": s.mark()
      case "n": s.noise()
      case "e": s.errorMark()
      case "\u{1b}": s.stop()
      default: return event
      }
      return nil
    }
    let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in s.tick() }
    RunLoop.main.add(t, forMode: .common)
    clock = t
    #if TEST_DESK
      if let file = ProcessInfo.processInfo.environment["FOLIO_FIXTURE"],
        let folder = ProcessInfo.processInfo.environment["FOLIO_TEST"]
      {
        let d = URL(fileURLWithPath: folder)
        let data = try! loadAudio(
          d, Session(title: "Preface · Engineering organizations"), URL(fileURLWithPath: file),
          true, 0.16)
        s.directory = d
        s.session = data.session
        s.frames = data.frames
        s.rebuildPeaks(data.peaks)
        s.zoom = 0
        s.mark("Preface")
        if let manuscript = ProcessInfo.processInfo.environment["FOLIO_SCRIPT"] {
          s.session.title = "The journey · Chapter one"
          s.cursor = 1.53
          s.setManuscript(manuscript)
        } else {
          s.cursor = 6.67
          s.mark("Hiring")
        }
        s.selected = s.session.cuts.last?.id
        s.analyze()
        var savedTimes: [Double]?
        func snapshot() {
          if s.listening || s.readingPending || !s.busy.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { snapshot() }
            return
          }
          s.save()
          if s.session.manuscript != nil {
            print(s.reading.map { ($0.word.text, $0.word.time, $0.differs) })
            precondition(!s.reading.isEmpty && s.wordIssue == nil)
            if let savedTimes {
              precondition(s.reading.map { $0.word.time } == savedTimes && s.session.speech != nil)
              print("Restored word times", savedTimes.count)
            } else {
              savedTimes = s.reading.map { $0.word.time }
              s.load(
                d, false,
                resuming: ResumePoint(
                  url: d, title: s.session.title, cursor: s.cursor, zoom: 0, selected: s.selected))
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { snapshot() }
              return
            }
          }
          let rect = content.bounds
          let rep = content.bitmapImageRepForCachingDisplay(in: rect)!
          content.cacheDisplay(in: rect, to: rep)
          try! rep.representation(using: .png, properties: [:])!.write(
            to: d.appendingPathComponent("desk.png"))
          print("Matched:", s.session.cuts.filter { $0.enabled }.count, "Devices:", s.devices.count)
          NSApp.terminate(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { snapshot() }
        return
      }
    #endif
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func setupMenu() {
    let menu = NSMenu()
    func submenu(_ title: String) -> NSMenu {
      let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
      let sub = NSMenu(title: title)
      item.submenu = sub
      return sub
    }
    let main = submenu("Folio Recorder")
    main.addItem(
      withTitle: "About Folio Recorder",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    main.addItem(.separator())
    main.addItem(
      withTitle: "Hide Folio Recorder", action: #selector(NSApplication.hide(_:)),
      keyEquivalent: "h")
    main.addItem(
      withTitle: "Quit Folio Recorder", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    let file = submenu("File")
    for (i, pair) in [
      ("New Chapter", "n"), ("Open Project…", "o"), ("Import Audio…", "i"), ("Save Project", "s"),
      ("Export WAV…", "e"), ("Export Markers…", ""), ("Save Project As…", "S"),
      ("Append Recording", ""), ("Move Recording to Trash…", ""),
    ].enumerated() {
      let item = file.addItem(
        withTitle: pair.0, action: #selector(command(_:)), keyEquivalent: pair.1)
      item.tag = i
      item.target = self
    }
    file.addItem(.separator())
    file.addItem(
      withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let edit = submenu("Edit")
    for (tag, title) in [(9, "Undo Recording"), (10, "Redo Recording"), (11, "Recheck Retake")] {
      let item = edit.addItem(withTitle: title, action: #selector(command(_:)), keyEquivalent: "")
      item.target = self
      item.tag = tag
    }
    edit.addItem(.separator())
    for (name, key, sel) in [
      ("Undo", "z", "undo:"), ("Redo", "Z", "redo:"), ("Cut", "x", "cut:"), ("Copy", "c", "copy:"),
      ("Paste", "v", "paste:"), ("Select All", "a", "selectAll:"),
    ] {
      edit.addItem(withTitle: name, action: NSSelectorFromString(sel), keyEquivalent: key)
    }
    let view = submenu("Window")
    view.addItem(
      withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    view.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
    NSApp.mainMenu = menu
  }
  @objc func command(_ sender: NSMenuItem) {
    if studio.welcome != nil && ![0, 1, 2].contains(sender.tag) { return }
    switch sender.tag {
    case 0: studio.reset()
    case 1: studio.open("Open")
    case 2: studio.open("Import")
    case 3: studio.saveProject()
    case 4: if !studio.listening { studio.export() }
    case 5: studio.export(true)
    case 6: studio.saveProject(true)
    case 7: studio.arm(true)
    case 8: studio.deleteRecording()
    case 9: studio.history(false)
    case 10: studio.history(true)
    case 11: studio.recheck()
    default: break
    }
  }
  func prepareToClose() -> Bool {
    if !studio.busy.isEmpty {
      NSSound.beep()
      return false
    }
    window.makeFirstResponder(nil)
    return studio.finishForClose()
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool { prepareToClose() }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    prepareToClose() ? .terminateNow : .terminateCancel
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
