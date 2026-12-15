import AppKit
import Observation
import UniformTypeIdentifiers

private actor ModelLoader {
  func choices(_ file: URL, keeping selections: [String: String]) throws -> Customizer {
    try Task.checkCancellation()
    let data = try Data(contentsOf: file, options: .mappedIfSafe)
    return Customizer(source: String(data: data, encoding: .utf8) ?? "", keeping: selections)
  }

  func prepare(
    _ file: URL, mode: ModelMode, customizer: Customizer, refresh: Bool
  ) async throws -> (LoadResult, PreparedModel) {
    let loader = Loader(mode: mode, customizer: customizer)
    while true {
      try Task.checkCancellation()
      let result = try await loader.load(file, refresh: refresh)
      try Task.checkCancellation()
      let model = try PreparedModel(result.mesh)
      // A save can arrive during decoding or buffer creation, before the next watch cycle.
      if !result.files.contains(where: \.changed) { return (result, model) }
    }
  }
}

@MainActor @Observable
final class Session {
  var url: URL?
  private let loader = ModelLoader()
  private(set) var model: PreparedModel?
  var mesh: Mesh? { model?.mesh }
  var section: SectionCut?
  var layers = LayerSettings()
  private var savedModel: PreparedModel?
  private var savedMode: ModelMode?
  private(set) var pinned = false
  var compare = false
  var holdingSpace = false
  var reference: PreparedModel? {
    guard savedMode == displayedMode, savedModel?.mesh.id != model?.mesh.id else { return nil }
    return savedModel
  }
  var showingReference: Bool { reference != nil && (compare != holdingSpace) }
  var preparingPrint = false
  var camera = Camera()
  private(set) var mode = ModelMode.preview
  private var displayedMode: ModelMode?
  private(set) var customizer = Customizer()
  private var appliedChoices: [String: String] = [:]
  var hasChoices: Bool { isSCAD && mode == .preview && !customizer.fields.isEmpty }
  var viewportSize = CGSize.zero
  var isSCAD: Bool { url?.pathExtension.lowercased() == "scad" }

  func togglePin() {
    if pinned {
      clearReference()
    } else if let visibleModel {
      savedModel = visibleModel
      savedMode = displayedMode
      pinned = true
    }
  }

  private func clearReference() {
    savedModel = nil
    savedMode = nil
    pinned = false
    compare = false
    holdingSpace = false
  }

  private func show(_ prepared: PreparedModel, mode selection: ModelMode) {
    if selection == .preview { appliedChoices = customizer.overrides }
    if !pinned {
      savedModel = displayedMode == selection ? model : nil
      savedMode = selection
    }
    if displayedMode != selection || !pinned {
      compare = false
      holdingSpace = false
    }
    displayedMode = selection
    model = prepared
  }

  func select(_ selection: ModelMode) {
    guard isSCAD, let url, selection != mode else { return }
    mode = selection
    load(url)
  }

  func choose(_ field: Customizer.Field, value: String) {
    guard hasChoices, let url, customizer.fields.contains(field),
      customizer.value(for: field) != value
    else { return }
    customizer.select(field, value: value)
    load(url)
  }

  func resetChoices() {
    guard hasChoices, let url, !customizer.overrides.isEmpty else { return }
    customizer.restore([:])
    load(url)
  }

  var edges = false
  var grid = true
  var loading = false
  private(set) var needsReload = false
  var cached = false
  var message: String?
  var failed = false
  var recent = NSDocumentController.shared.recentDocumentURLs
  private var job: Task<Void, Never>?
  private var watched: [FileStamp] = []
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
      clearReference()
      customizer = Customizer()
      appliedChoices = [:]
      section = nil
      layers = LayerSettings()
      model = nil
      needsReload = false
      camera = Camera(perspective: camera.perspective)
      mode = .preview
      displayedMode = nil
      url = file
      watch([], source: file)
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
    restoreDisplayedOptions()
    if mesh == nil { close() }
  }

  private func restoreDisplayedOptions() {
    guard let displayedMode else { return }
    mode = displayedMode
    customizer.restore(appliedChoices)
  }

  func close() {
    job?.cancel()
    watcher?.cancel()
    clearReference()
    customizer = Customizer()
    appliedChoices = [:]
    model = nil
    displayedMode = nil
    url = nil
    message = nil
    loading = false
    needsReload = false
  }

  func setView(_ preset: AnglePreset) {
    camera.angles = preset.angles
    camera.fit(visibleModel?.mesh)
  }

  private func load(_ file: URL, refresh: Bool = false) {
    job?.cancel()
    loading = true
    message = nil
    let selection = mode
    job = Task(priority: .utility) {
      do {
        try Task.checkCancellation()
        if isSCAD && selection == .preview {
          let choices = try await loader.choices(file, keeping: customizer.overrides)
          try Task.checkCancellation()
          customizer = choices
        }
        let (result, prepared) = try await loader.prepare(
          file, mode: selection, customizer: customizer, refresh: refresh)
        try Task.checkCancellation()
        if mesh != nil, result.missingDependency, let warning = result.warning {
          throw ViewerError(warning, files: result.files)
        }
        if mesh == nil {
          camera.fit(result.mesh)
          if !result.mesh.layers.isEmpty { camera.frameAssembly(result.mesh, in: viewportSize) }
        }
        show(prepared, mode: selection)
        needsReload = result.missingDependency
        cached = result.cached
        message = result.warning
        failed = false
        watch(result.files)
        if !refresh, recent.first != file {
          NSDocumentController.shared.noteNewRecentDocumentURL(file)
          recent = NSDocumentController.shared.recentDocumentURLs
        }
      } catch {
        if Task.isCancelled { return }
        if let failure = error as? ViewerError, !failure.files.isEmpty {
          let reported = Set(failure.files.map(\.url))
          watch(failure.files + watched.filter { !reported.contains($0.url) })
        }
        restoreDisplayedOptions()
        failed = true
        needsReload = true
        message = error.localizedDescription
      }
      loading = false
    }
  }

  // Compare paths rather than open descriptors so atomic saves and replacements work.
  private func watch(_ files: [FileStamp], source: URL? = nil) {
    watcher?.cancel()
    watched = files
    watcher = Task.detached(priority: .utility) { [weak self] in
      var previous = files
      if let source { previous.append(FileStamp(source)) }
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: .milliseconds(400))
          guard previous.contains(where: \.changed) else { continue }
          await MainActor.run {
            if !Task.isCancelled { self?.needsReload = true }
          }
          repeat {
            previous = previous.map { FileStamp($0.url) }
            try await Task.sleep(for: .milliseconds(150))
          } while previous.contains(where: \.changed)
          await MainActor.run { [previous] in
            guard !Task.isCancelled else { return }
            self?.watched = previous
            self?.reload()
          }
        } catch { return }
      }
    }
  }
}
