import AppKit
import Observation
import UniformTypeIdentifiers

@MainActor @Observable
final class Session {
  var url: URL?
  var mesh: Mesh?
  var camera = Camera()
  private(set) var mode = ModelMode.preview
  private var displayedMode: ModelMode?
  var viewportSize = CGSize.zero
  var isSCAD: Bool { url?.pathExtension.lowercased() == "scad" }

  func select(_ selection: ModelMode) {
    guard isSCAD, let url, selection != mode else { return }
    mode = selection
    load(url)
  }

  var edges = false
  var grid = true
  var loading = false
  var cached = false
  var message: String?
  var failed = false
  var recent = NSDocumentController.shared.recentDocumentURLs
  private var job: Task<Void, Never>?
  private var watched: Set<URL> = []
  private var watcher: Task<Void, Never>?

  func chooseFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = ["scad", "stl"].compactMap { UTType(filenameExtension: $0) }
    panel.begin { [weak self] response in
      if response == .OK, let url = panel.url { self?.open(url) }
    }
  }

  @discardableResult
  func open(_ file: URL) -> Bool {
    guard file.isFileURL, ["stl", "scad"].contains(file.pathExtension.lowercased()) else {
      return false
    }
    if url != file {
      mesh = nil
      camera = Camera(perspective: camera.perspective)
      mode = .preview
      displayedMode = nil
      url = file
      watch([FileStamp(file)])
    }
    load(file)
    return true
  }

  func reload() {
    if let url { load(url, refresh: true) }
  }

  func cancel() {
    job?.cancel()
    loading = false
    if let displayedMode { mode = displayedMode }
    if mesh == nil { close() }
  }

  func close() {
    job?.cancel()
    watcher?.cancel()
    mesh = nil
    displayedMode = nil
    url = nil
    message = nil
    loading = false
  }

  func setView(_ preset: AnglePreset) {
    camera.angles = preset.angles
    camera.fit(mesh)
  }

  private func load(_ file: URL, refresh: Bool = false) {
    job?.cancel()
    loading = true
    message = nil
    let selection = mode
    job = Task {
      do {
        let result = try await Loader(mode: selection).load(file, refresh: refresh)
        try Task.checkCancellation()
        if mesh == nil {
          camera.fit(result.mesh)
          if !result.mesh.layers.isEmpty { camera.frameAssembly(result.mesh, in: viewportSize) }
        }
        displayedMode = selection
        mesh = result.mesh
        cached = result.cached
        message = result.warning
        failed = false
        watch(result.files)
        if recent.first != file {
          NSDocumentController.shared.noteNewRecentDocumentURL(file)
          recent = NSDocumentController.shared.recentDocumentURLs
        }
      } catch {
        if Task.isCancelled { return }
        if let failure = error as? ViewerError, !failure.files.isEmpty {
          let retained = watched.subtracting(failure.files.map(\.url))
          watch(failure.files + retained.map(FileStamp.init))
        }
        if let displayedMode { mode = displayedMode }
        failed = true
        message = error.localizedDescription
      }
      loading = false
    }
  }

  // Compare paths rather than open descriptors so atomic saves and replacements work.
  private func watch(_ files: [FileStamp]) {
    watcher?.cancel()
    watched = Set(files.map(\.url))
    watcher = Task.detached(priority: .utility) { [weak self] in
      var previous = files
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: .milliseconds(650))
          if previous.contains(where: \.changed) {
            try await Task.sleep(for: .milliseconds(150))
            previous = previous.map { FileStamp($0.url) }
            await MainActor.run {
              if !Task.isCancelled { self?.reload() }
            }
          }
        } catch { return }
      }
    }
  }
}
