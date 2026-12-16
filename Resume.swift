import Foundation

// Window state is local to this Mac. The recording, edit decisions and history
// stay in the project, so continuing never depends on a cached copy of the audio.
struct ResumePoint: Codable, Equatable {
  var url: URL
  var bookmark: Data?
  var title: String
  var cursor: Double = 0
  var zoom: Double = 0
  var offset: Double = 0
  var selected: UUID?
  var edited = true
  var draft = ""
}

struct StartupProject {
  let point: ResumePoint
  let modified: Date?
  var available: Bool { modified != nil }
}

final class ProjectHistory {
  private let defaults: UserDefaults
  private let root: URL
  private let key = "folio.lastProject.v1"
  private let migrated = "folio.checkedLegacyProjects.v1"
  private var last: ResumePoint?

  init(defaults: UserDefaults, root: URL) {
    self.defaults = defaults
    self.root = root
    if let data = defaults.data(forKey: key) {
      last = try? JSONDecoder().decode(ResumePoint.self, from: data)
    }
  }

  private func date(_ dir: URL) -> Date? {
    guard dir.isFileURL, !dir.pathComponents.contains(".Trash"),
      !dir.pathComponents.contains(".Trashes")
    else { return nil }
    let file = dir.appendingPathComponent("Original.wav")
    let metadata = dir.appendingPathComponent("Session.json")
    guard
      let audio = try? file.resourceValues(forKeys: [
        .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
      ]),
      audio.isRegularFile == true, (audio.fileSize ?? 0) >= 44,
      let info = try? metadata.resourceValues(forKeys: [
        .isRegularFileKey, .contentModificationDateKey,
      ]),
      info.isRegularFile == true, let saved = info.contentModificationDate
    else { return nil }
    return max(saved, audio.contentModificationDate ?? saved)
  }

  func startup() -> StartupProject? {
    // Older builds autosaved anonymous folders but never tracked the active one.
    // Perform this lookup once, so deleting a project cannot resurrect an older one.
    if last == nil && !defaults.bool(forKey: migrated) {
      let folders =
        (try? FileManager.default.contentsOfDirectory(
          at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
      let ordered = folders.compactMap { dir in date(dir).map { (dir, $0) } }.sorted { $0.1 > $1.1 }
      for (dir, _) in ordered {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("Session.json")),
          let session = try? JSONDecoder().decode(Session.self, from: data)
        else { continue }
        remember(ResumePoint(url: dir, title: session.title))
        break
      }
      defaults.set(true, forKey: migrated)
    }
    guard var point = last else { return nil }
    if let bookmark = point.bookmark {
      var stale = false
      if let moved = try? URL(
        resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil,
        bookmarkDataIsStale: &stale),
        moved.isFileURL
      {
        if moved.pathComponents.contains(".Trash") || moved.pathComponents.contains(".Trashes") {
          forget()
          return nil
        }
        if moved.path != point.url.path || stale {
          point.url = moved
          point.bookmark = nil
          last = nil
          remember(point)
        }
      }
    }
    return StartupProject(point: point, modified: date(point.url))
  }

  func remember(_ point: ResumePoint) {
    var p = point
    if last?.url == p.url { p.bookmark = last?.bookmark }
    if last == p { return }
    if p.bookmark == nil {
      p.bookmark = try? p.url.bookmarkData(
        options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    guard let data = try? JSONEncoder().encode(p) else { return }
    defaults.set(data, forKey: key)
    defaults.set(true, forKey: migrated)
    last = p
  }

  func forget() {
    last = nil
    defaults.removeObject(forKey: key)
    defaults.set(true, forKey: migrated)
  }
}
