import SwiftUI

struct Tile: ButtonStyle {
  var tint: Color?
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 13).frame(
      height: 33
    )
    .foregroundStyle(tint == nil ? Color.white : Color.inset)
    .background(tint ?? Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.68 : 1)
  }
}
struct SettingsPane: View {
  @ObservedObject var s: Studio
  func section(_ title: String, _ symbol: String) -> some View {
    Label(title, systemImage: symbol).font(.system(size: 13, weight: .semibold))
  }
  func silence<T>(_ key: WritableKeyPath<Silence, T>) -> Binding<T> {
    Binding(
      get: { s.quiet[keyPath: key] },
      set: { v in
        s.stopPlayer()
        var cfg = s.quiet
        cfg[keyPath: key] = v
        s.session.silence = cfg
        s.recalculate()
      })
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 15) {
        HStack {
          Image(systemName: "book.pages.fill").font(.system(size: 24)).foregroundStyle(Color.sea)
          Text("Folio").font(.system(size: 27, weight: .semibold, design: .serif))
          Spacer()
          Button {
            s.refresh()
          } label: {
            Image(systemName: "arrow.clockwise")
          }.buttonStyle(.plain).foregroundStyle(Color.soft).disabled(s.active).help(
            "Refresh audio devices")
        }.padding(.bottom, 5)
        VStack(alignment: .leading, spacing: 9) {
          section("Input", "mic")
          Picker("Input", selection: $s.input) {
            if s.input == 0 { Text("No input device").tag(UInt32(0)) }
            ForEach(s.devices.filter { $0.inputs > 0 }) { d in Text(d.name).tag(d.id) }
          }.labelsHidden().onChange(of: s.input) { _, _ in
            s.channel = 0
            s.rates = s.mic?.choices ?? []
            s.requestedRate = 0
          }
          HStack {
            Picker("Channel", selection: $s.channel) {
              ForEach(0..<max(1, s.mic?.inputs ?? 1), id: \.self) { i in Text("Ch \(i+1)").tag(i) }
            }.labelsHidden()
            Spacer()
            Text("\(Int(s.mic?.rate ?? 0)) Hz").foregroundStyle(Color.soft).monospacedDigit()
          }
          Picker("Record at", selection: $s.requestedRate) {
            Text("Device").tag(0)
            ForEach(s.rates, id: \.self) { hz in Text("\(hz) Hz").tag(hz) }
          }.help("Temporarily changes the interface sample rate during input checks and recording.")
          Picker("Buffer", selection: $s.quantum) {
            ForEach([0, 32, 64, 128, 256, 512], id: \.self) { q in
              Text(q == 0 ? "Device" : "\(q) frames").tag(UInt32(q))
            }
          }.help("Requests a shared hardware buffer size while active. Device restores on stop.")
        }.disabled(s.active)
        Divider()
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            section("Monitor", "headphones")
            Spacer()
            Toggle("Monitor", isOn: $s.monitoring).toggleStyle(.switch).labelsHidden().disabled(
              s.active)
          }
          Picker("Monitor device", selection: $s.output) {
            if s.output == 0 { Text("No output device").tag(UInt32(0)) }
            ForEach(s.devices.filter { $0.outputs > 0 }) { d in Text(d.name).tag(d.id) }
          }.labelsHidden().disabled(s.active || s.playing)
          HStack {
            Image(systemName: "speaker.fill")
            Slider(value: $s.gain, in: 0...1).disabled(!s.monitoring)
            Text("\(Int(s.gain*100))%").monospacedDigit().frame(width: 38)
          }.foregroundStyle(Color.soft)
          Text("Use wired headphones to avoid feedback and delay.").foregroundStyle(Color.soft)
            .font(.caption).fixedSize(horizontal: false, vertical: true)
          Button {
            if s.active { s.stop() } else { s.arm(false) }
          } label: {
            Label(
              s.active ? "End input check" : "Check input",
              systemImage: s.active ? "stop.fill" : "waveform"
            ).frame(maxWidth: .infinity)
          }.buttonStyle(Tile()).disabled(s.locked || s.input == 0)
        }
        Divider()
        VStack(alignment: .leading, spacing: 10) {
          section("Retake detection", "scissors")
          Picker(
            "Language",
            selection: Binding(
              get: { s.session.language },
              set: { value in
                s.session.language = value
                s.resetReading()
              })
          ) {
            Text("English").tag("en")
            Text("Deutsch").tag("de")
            Text("Auto").tag("auto")
          }.labelsHidden().pickerStyle(.segmented).disabled(s.listening)
          Button {
            s.editManuscript()
          } label: {
            Label(
              s.session.manuscript == nil ? "Add manuscript…" : "Edit manuscript…",
              systemImage: s.session.manuscript == nil ? "doc.badge.plus" : "book.pages"
            ).frame(maxWidth: .infinity)
          }.buttonStyle(Tile()).disabled(s.locked)
          Toggle("Detect clicker", isOn: $s.detect)
          if s.detect {
            Picker("Threshold", selection: $s.threshold) {
              Text("−24 dB").tag(Float(0.063))
              Text("−16 dB").tag(Float(0.16))
              Text("−10 dB").tag(Float(0.316))
              Text("−6 dB").tag(Float(0.5))
            }
          }
        }.disabled(s.recording)
        Divider()
        VStack(alignment: .leading, spacing: 9) {
          Toggle("Trim silence", isOn: silence(\.enabled)).font(
            .system(size: 13, weight: .semibold))
          if s.quiet.enabled {
            Stepper(value: silence(\.duration), in: 0.5...30, step: 0.25) {
              Text(String(format: "Longer than %.2f s", s.quiet.duration)).monospacedDigit()
            }
            Picker("Below", selection: silence(\.threshold)) {
              ForEach([-75, -70, -65, -60, -55, -50, -45, -40, -35, -30], id: \.self) { n in
                Text("\(n) dB").tag(Double(n))
              }
            }
            Picker("Keep", selection: silence(\.keep)) {
              ForEach([0, 100, 200, 300, 400], id: \.self) { ms in
                Text("\(ms) ms").tag(Double(ms) / 1000)
              }
            }
            Text("\(s.session.gaps?.count ?? 0) pauses trimmed in Edited playback and export").font(
              .caption
            ).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
          }
        }
        Divider()
        VStack(alignment: .leading, spacing: 9) {
          section("WAV export", "waveform.path")
          Picker("Rate", selection: $s.session.target) {
            Text("Native").tag(0)
            Text("44.1 kHz").tag(44100)
            Text("48 kHz").tag(48000)
            Text("96 kHz").tag(96000)
          }
          Picker("Depth", selection: $s.session.bits) {
            Text("16-bit PCM").tag(16)
            Text("24-bit PCM").tag(24)
            Text("32-bit float").tag(32)
          }
          Text(
            "Master · Mono, 32-bit float\n\(Int(s.directory == nil ? s.capture?.rate ?? (s.requestedRate>0 ? Double(s.requestedRate):s.mic?.rate ?? 0):s.session.rate)) Hz at source"
          ).font(.caption).foregroundStyle(Color.soft).lineSpacing(2)
        }
      }.controlSize(.small).padding(.horizontal, 19).padding(.vertical, 22)
    }.frame(width: 248).background(Color.pane)
  }
}
struct MarkersPane: View {
  @ObservedObject var s: Studio
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Label("Markers", systemImage: "bookmark.fill").foregroundStyle(Color.honey)
        Text("\(s.session.marks.count)").foregroundStyle(Color.soft)
        Spacer()
        Button("Export CSV") { s.export(true) }.font(.caption).disabled(
          s.locked || s.session.marks.isEmpty)
      }.font(.headline)
      HStack {
        TextField("Chapter, character, note…", text: $s.draft).onSubmit { s.mark() }.textFieldStyle(
          .roundedBorder)
        Button {
          s.mark()
        } label: {
          Image(systemName: "plus")
        }.disabled(s.directory == nil).help("Add named marker")
      }
      Divider()
      if s.session.marks.isEmpty {
        Spacer()
        Text("Press M to mark a moment.\nRename it here as you read.").foregroundStyle(Color.soft)
          .multilineTextAlignment(.center).lineSpacing(3)
        Spacer()
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 9) {
              ForEach($s.session.marks) { $m in
                HStack {
                  Button(stamp(m.time)) { s.seek(m.time) }.font(
                    .system(size: 11, design: .monospaced)
                  ).foregroundStyle(Color.honey).disabled(s.recording)
                  TextField("Marker", text: $m.name).onSubmit {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                  }.textFieldStyle(.plain)
                  Button {
                    let id = m.id
                    s.session.marks.removeAll { $0.id == id }
                  } label: {
                    Image(systemName: "xmark").foregroundStyle(Color.soft)
                  }
                }.buttonStyle(.plain).id(m.id)
              }
            }
          }.onChange(of: s.session.marks.count) { _, _ in
            if let id = s.session.marks.last?.id { proxy.scrollTo(id) }
          }
        }
      }
    }.padding(15).frame(maxWidth: .infinity, maxHeight: .infinity).panel()
  }
}
struct RetakesPane: View {
  @ObservedObject var s: Studio
  func stepper(_ title: String, _ a: Double, _ b: Double, _ cut: Cut) -> some View {
    HStack(spacing: 4) {
      Text(title).foregroundStyle(Color.soft).font(.system(size: 12))
      Button {
        s.adjust(cut.id, cut.start - a, cut.end - b)
      } label: {
        Image(systemName: "minus").frame(width: 26, height: 26).contentShape(Rectangle())
          .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
      }
      Button {
        s.adjust(cut.id, cut.start + a, cut.end + b)
      } label: {
        Image(systemName: "plus").frame(width: 26, height: 26).contentShape(Rectangle()).background(
          .white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
      }
    }.font(.system(size: 12, weight: .semibold)).buttonStyle(.plain).frame(height: 28).fixedSize()
  }
  var body: some View {
    VStack(spacing: 9) {
      HStack {
        Label("Retakes", systemImage: "scissors").foregroundStyle(Color.sea)
        Text("\(s.session.cuts.count)").foregroundStyle(Color.soft)
        Spacer()
        if s.listening {
          ProgressView().controlSize(.small)
          Text(s.recording ? "Listening" : "Matching").font(.caption).foregroundStyle(Color.soft)
        } else if !s.session.cuts.isEmpty {
          if s.selectedIndex != nil {
            Button("Recheck") { s.recheck() }.controlSize(.small).disabled(s.locked).help(
              "Find the join again using both performances")
          }
        }
      }.font(.headline)
      if s.session.cuts.isEmpty {
        Spacer()
        Text(
          "Click once or twice, then repeat the phrase.\nYou can also press E to flag a mistake."
        ).multilineTextAlignment(.center).foregroundStyle(Color.soft).lineSpacing(3)
        Spacer()
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 2) {
              ForEach(s.session.cuts) { c in
                Button {
                  s.selected = c.id
                  if !s.recording {
                    s.seek(c.start)
                    s.offset = max(0, min(s.duration - s.width, c.start - s.width * 0.2))
                  }
                } label: {
                  HStack(spacing: 8) {
                    Image(systemName: c.enabled ? "checkmark.circle.fill" : "circle.dashed")
                      .foregroundStyle(c.enabled ? Color.sea : Color.honey)
                    Text(stamp(c.click)).font(.system(size: 11, design: .monospaced))
                      .foregroundStyle(Color.soft)
                    Text(
                      c.phrase.isEmpty
                        ? (c.pending ? "Waiting for speech…" : "No clear repeat") : c.phrase
                    ).lineLimit(1)
                    Spacer()
                    Text(c.state).font(.caption).foregroundStyle(
                      c.enabled ? Color.sea : Color.honey)
                  }.padding(.horizontal, 8).frame(height: 27).background(
                    c.id == s.selected ? Color.white.opacity(0.09) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5)
                  ).contentShape(Rectangle())
                }.buttonStyle(.plain).id(c.id)
              }
            }
          }.onChange(of: s.selected) { _, id in if let id { proxy.scrollTo(id) } }
        }
        if let i = s.selectedIndex {
          let c = s.session.cuts[i]
          Divider()
          HStack(spacing: 6) {
            Text(stamp(c.start) + " → " + stamp(c.end)).font(.system(size: 11, design: .monospaced))
            Spacer()
            Button(c.enabled ? "Bypass" : "Apply") {
              s.stopPlayer()
              if c.enabled {
                s.session.cuts[i].enabled = false
                s.session.cuts[i].state = "Bypassed"
              } else {
                s.adjust(c.id, c.start, c.end)
              }
            }.disabled(c.pending)
            Button {
              s.play(c)
            } label: {
              Image(systemName: s.playing ? "stop.fill" : "play.fill")
            }.help("Audition the join").disabled(!c.enabled || s.recording)
            Button {
              s.stopPlayer()
              s.session.cuts.removeAll { $0.id == c.id }
              s.selected = s.session.cuts.last?.id
            } label: {
              Image(systemName: "trash")
            }.help("Remove correction and restore audio")
          }.controlSize(.small)
          HStack {
            stepper("In", 0.02, 0, c)
            Spacer()
            stepper("Move", 0.02, 0.02, c)
            Spacer()
            stepper("Out", 0, 0.02, c)
            Text("20 ms").font(.caption).foregroundStyle(Color.soft)
          }.disabled(c.pending || s.recording)
        }
      }
    }.padding(15).frame(maxWidth: .infinity, maxHeight: .infinity).panel()
  }
}
struct Welcome: View {
  @ObservedObject var s: Studio
  let project: StartupProject
  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      HStack(spacing: 10) {
        Image(systemName: "book.pages.fill").font(.system(size: 25)).foregroundStyle(Color.sea)
        Text("Folio").font(.system(size: 28, weight: .semibold, design: .serif))
      }
      VStack(alignment: .leading, spacing: 8) {
        Text(project.available ? "Continue your last project?" : "Last project unavailable")
          .font(.system(size: 23, weight: .semibold))
        Text(
          project.available
            ? "Pick up where you left off or start a new recording."
            : "Choose the project in its new location or start a new recording."
        )
        .font(.body).foregroundStyle(Color.soft)
      }
      HStack(spacing: 14) {
        Image(systemName: project.available ? "waveform" : "externaldrive.badge.exclamationmark")
          .font(.system(size: 22, weight: .medium)).foregroundStyle(
            project.available ? Color.sea : Color.honey
          )
          .frame(width: 44, height: 44).background(
            Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
        VStack(alignment: .leading, spacing: 5) {
          Text(
            project.point.title.isEmpty ? project.point.url.lastPathComponent : project.point.title
          )
          .font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
          if let date = project.modified {
            Text("Saved " + date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
              .foregroundStyle(Color.soft)
          } else {
            Text(project.point.url.path).font(.caption).foregroundStyle(Color.soft).truncationMode(
              .middle
            ).lineLimit(1)
          }
        }
        Spacer(minLength: 0)
        if project.point.cursor > 0 {
          Text(stamp(project.point.cursor, precise: false)).font(
            .system(size: 13, design: .monospaced)
          ).foregroundStyle(Color.sea)
        }
      }.padding(14).panel(.inset).help(project.point.url.path)
      HStack(spacing: 10) {
        Button("Open Other…") { s.open("Open") }.buttonStyle(.plain).foregroundStyle(Color.soft)
        Spacer()
        Button {
          s.reset()
        } label: {
          Label("New Project", systemImage: "plus")
        }.buttonStyle(Tile())
        if project.available {
          Button {
            s.continueProject()
          } label: {
            Label("Continue", systemImage: "arrow.right")
          }
          .keyboardShortcut(.defaultAction).buttonStyle(Tile(tint: .sea))
        }
      }
    }.padding(30).frame(width: 490).panel().shadow(color: .black.opacity(0.28), radius: 28, y: 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.base)
  }
}

struct Desk: View {
  @ObservedObject var s: Studio
  var header: some View {
    HStack(spacing: 10) {
      TextField("Chapter title", text: $s.session.title).onSubmit {
        NSApp.keyWindow?.makeFirstResponder(nil)
      }.textFieldStyle(.plain).font(
        .system(size: 21, weight: .semibold))
      Group {
        Button {
          s.reset()
        } label: {
          Image(systemName: "plus")
        }.help("New chapter")
        Button {
          s.open("Open")
        } label: {
          Label("Open", systemImage: "folder")
        }.help("Open project")
        Button {
          s.open("Import")
        } label: {
          Label("Import", systemImage: "square.and.arrow.down")
        }.help("Import audio")
        Button {
          s.saveProject()
        } label: {
          Label("Save", systemImage: "square.and.arrow.down.on.square")
        }.help("Save Project · ⌘S")
      }.buttonStyle(Tile()).disabled(s.locked)
      Button {
        s.export()
      } label: {
        Label("Export WAV", systemImage: "square.and.arrow.up")
      }.buttonStyle(Tile(tint: .sea)).disabled(s.locked || s.frames == 0 || s.listening)
    }
  }
  var clock: some View {
    HStack(spacing: 18) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Circle().fill(s.recording ? Color.coral : Color.sea).frame(width: 7, height: 7)
          Text(
            s.paused
              ? "PAUSED"
              : s.recording
                ? "RECORDING" : s.playing ? "PLAYING" : s.active ? "INPUT CHECK" : "READY"
          ).eyebrow()
        }
        Text(stamp(s.cursor)).font(.system(size: 35, weight: .medium, design: .monospaced))
          .foregroundStyle(s.recording ? Color.coral : .white)
      }
      Spacer()
      VStack(alignment: .leading, spacing: 6) {
        Text("EDITED LENGTH").eyebrow()
        Text(stamp(s.session.mapped(s.duration, s.frames), precise: false)).font(
          .system(size: 16, design: .monospaced)
        ).foregroundStyle(Color.sea)
      }
      Divider().frame(height: 44)
      LevelBar(s: s).frame(maxWidth: 330)
    }.padding(.horizontal, 3).padding(.vertical, 4)
  }
  var transport: some View {
    HStack(spacing: 8) {
      Button {
        if s.recording { s.pause() } else { s.arm(true) }
      } label: {
        Label(
          s.paused ? "Resume" : s.recording ? "Pause" : s.frames == 0 ? "Record" : "Append",
          systemImage: s.recording && !s.paused ? "pause.fill" : "circle.fill"
        ).frame(minWidth: 76)
      }.buttonStyle(Tile(tint: .coral)).disabled(s.playing || s.input == 0)
      Button {
        s.stop()
      } label: {
        Image(systemName: "stop.fill")
      }.disabled(!s.active && !s.playing).help("Stop")
      Button {
        s.seek(0)
      } label: {
        Image(systemName: "backward.end.fill")
      }.disabled(s.recording || s.frames == 0).help("Rewind")
      Button {
        s.play()
      } label: {
        Image(systemName: s.playing ? "pause.fill" : "play.fill")
      }.disabled(s.recording || s.frames == 0).help("Play or pause")
      Picker("Playback", selection: $s.edited) {
        Text("Original").tag(false)
        Text("Edited").tag(true)
      }.pickerStyle(.segmented).labelsHidden().frame(width: 146).disabled(s.recording || s.playing)
      Spacer()
      Button {
        s.noise()
      } label: {
        Label("Noise  N", systemImage: "waveform.slash")
      }.help(
        "Remove the isolated sound just before the playhead. Option-drag to cut a precise range."
      ).disabled(s.frames == 0 || s.playing)
      Button {
        s.mark()
      } label: {
        Label("Marker  M", systemImage: "bookmark.fill").foregroundStyle(Color.honey)
      }.disabled(s.directory == nil)
      Button {
        s.errorMark()
      } label: {
        Label("Retake  E", systemImage: "scissors").foregroundStyle(Color.coral)
      }.disabled(s.frames == 0)
    }.buttonStyle(Tile())
  }
  var footer: some View {
    HStack(spacing: 10) {
      if let dir = s.directory {
        Button {
          NSWorkspace.shared.activateFileViewerSelecting([dir])
        } label: {
          Label("Show project", systemImage: "folder")
        }.buttonStyle(.plain)
      } else {
        Label("Saved in Music / Folio Recordings", systemImage: "folder")
      }
      Button {
        s.history(false)
      } label: {
        Label("Undo recording", systemImage: "arrow.uturn.backward")
      }.disabled(!s.canUndo).help("Undo last recording · ⌘Z")
      Button {
        s.history(true)
      } label: {
        Image(systemName: "arrow.uturn.forward")
      }.disabled(!s.canRedo).help("Redo recording · ⇧⌘Z")
      Button {
        s.deleteRecording()
      } label: {
        Label("Delete", systemImage: "trash")
      }.disabled(s.locked || s.directory == nil).help("Move recording to Trash…")
      Spacer()
      if s.glitches > 0 { Text("Monitor gaps: \(s.glitches)").foregroundStyle(Color.honey) }
      if let c = s.capture {
        Text(
          "\(c.block) frames · "
            + String(format: "%.2f ms per input buffer", 1000 * Double(c.block) / c.rate))
      } else if !s.notice.isEmpty {
        Text(s.notice).lineLimit(1)
      } else {
        Label("Whisper · On device", systemImage: "cpu")
      }
    }.font(.caption).foregroundStyle(Color.soft).buttonStyle(.plain)
  }
  var body: some View {
    Group {
      if let choice = s.welcome {
        Welcome(s: s, project: choice)
      } else {
        HStack(spacing: 0) {
          SettingsPane(s: s)
          Divider()
          VStack(spacing: s.session.manuscript == nil ? 14 : 10) {
            header
            clock
            Timeline(s: s)
            transport
            GeometryReader { geo in
              if s.showReader, let book = s.guide {
                ScriptReader(s: s, book: book)
              } else {
                HStack(spacing: 14) {
                  MarkersPane(s: s).frame(width: max(268, geo.size.width * 0.39))
                  RetakesPane(s: s)
                }
              }
            }.frame(height: 238)
            footer
          }.padding(.horizontal, 22).padding(.vertical, 18)
        }
      }
    }.background(Color.base).foregroundStyle(Color.white).tint(Color.sea).preferredColorScheme(
      .dark
    )
    .disabled(!s.busy.isEmpty)
    .overlay {
      if !s.busy.isEmpty {
        HStack {
          ProgressView().controlSize(.small)
          Text(s.busy)
        }.padding(20).panel()
      }
    }
    .alert(
      "Folio Recorder",
      isPresented: Binding(get: { s.issue != nil }, set: { if !$0 { s.issue = nil } })
    ) {
      Button("OK") { s.issue = nil }
    } message: {
      Text(s.issue ?? "")
    }
  }
}

extension Studio {
  func editManuscript() {
    guard !locked else { return }
    stopPlayer()
    let alert = NSAlert()
    alert.messageText = "Chapter manuscript"
    alert.informativeText =
      "Paste the text you plan to read or open a text file. Folio compares it with your voice on this Mac and saves it in this project."
    let scroll = NSTextView.scrollableTextView()
    scroll.frame = NSRect(x: 0, y: 0, width: 530, height: 300)
    let editor = scroll.documentView as! NSTextView
    editor.isRichText = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.textContainerInset = NSSize(width: 8, height: 10)
    editor.font = .systemFont(ofSize: 16)
    editor.string = session.manuscript ?? ""
    alert.accessoryView = scroll
    alert.window.initialFirstResponder = editor
    alert.addButton(withTitle: "Use manuscript")
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Open text file…")
    if session.manuscript != nil {
      alert.addButton(withTitle: "Remove").hasDestructiveAction = true
    }
    if session.cuts.contains(where: { !$0.manual && $0.state != "Bypassed" && $0.noise != true }) {
      alert.showsSuppressionButton = true
      alert.suppressionButton?.title = "Recheck automatic retakes with this manuscript"
      alert.suppressionButton?.state = session.manuscript == nil ? .on : .off
    }
    while true {
      let action = alert.runModal()
      if action == .alertFirstButtonReturn {
        guard editor.string.contains(where: { $0.isLetter || $0.isNumber }) else {
          alert.informativeText = "Enter the words you plan to read."
          continue
        }
        setManuscript(editor.string, recheck: alert.suppressionButton?.state == .on)
      } else if action == .alertThirdButtonReturn {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.plainText, .rtf]
        if open.runModal() == .OK, let url = open.url {
          do {
            if url.pathExtension.lowercased() == "rtf" {
              editor.string = try NSAttributedString(
                url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
              ).string
            } else {
              var encoding = String.Encoding.utf8
              editor.string = try String(contentsOf: url, usedEncoding: &encoding)
            }
            editor.scrollToBeginningOfDocument(nil)
          } catch { NSAlert(error: error).runModal() }
        }
        continue
      } else if action.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3 {
        setManuscript("")
      }
      return
    }
  }
}

// Keep several lines ahead of the latest recognized word while recording.
struct ScriptReader: View {
  @ObservedObject var s: Studio
  let book: Manuscript
  let block = 24
  var body: some View {
    let current = s.scriptPosition
    let row = current / block
    return ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 9) {
          ForEach(0..<((book.tokens.count + block - 1) / block), id: \.self) { i in
            let a = i * block
            let b = min(a + block, book.tokens.count)
            if i == row, current < b {
              let past = book.tokens[a..<current].joined(separator: " ")
              let next = book.tokens[(current + 1)..<b].joined(separator: " ")
              (Text(past.isEmpty ? "" : past + " ").foregroundColor(.soft)
                + Text(book.tokens[current]).foregroundColor(.sea).bold()
                + Text(" " + next)).id(i)
            } else {
              Text(book.tokens[a..<b].joined(separator: " ")).foregroundStyle(
                i < row ? Color.soft : Color.white
              ).id(i)
            }
          }
        }.font(.system(size: 21, design: .serif)).lineSpacing(6)
          .frame(maxWidth: .infinity, alignment: .leading).padding(18)
      }.onChange(of: row, initial: true) { _, r in proxy.scrollTo(r, anchor: .top) }
    }.panel()
  }
}
