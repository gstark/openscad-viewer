import AppKit
import CryptoKit
import Darwin
import Foundation

struct FileStamp: Codable, Equatable, Sendable {
  let url: URL
  let modified: Date?
  let size: Int?
  let inode: UInt64?

  init(_ url: URL) {
    self.url = url
    // Follow symlinks without fetching extended attributes on every watch cycle.
    var info = stat()
    guard stat(url.path, &info) == 0 else {
      modified = nil
      size = nil
      inode = nil
      return
    }
    let time = info.st_mtimespec
    modified = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) * 1e-9)
    size = Int(info.st_size)
    inode = info.st_ino
  }

  var changed: Bool { self != FileStamp(url) }
}

struct LoadResult: Sendable {
  let mesh: Mesh
  let files: [FileStamp]
  var warning: String?
  var cached = false

  var missingDependency: Bool {
    guard let warning else { return false }
    return warning.contains("Can't find include file") || warning.contains("Can't open library")
  }
}

enum ModelMode: String, CaseIterable, Sendable {
  case preview = "Preview"
  case solid = "Solid"

  var arguments: [String] {
    switch self {
    case .preview: ["-D", "$preview=true", "--enable", "lazy-union", "--export-format", "off"]
    case .solid: ["--export-format", "binstl"]
    }
  }

  func mesh(_ data: Data) throws -> Mesh {
    switch self {
    case .preview: try Mesh(off: data)
    case .solid: try Mesh(stl: data)
    }
  }
}

struct Loader: Sendable {
  var mode: ModelMode = .preview
  var customizer = Customizer()
  var cacheDirectory = URL.cachesDirectory.appending(path: "local.openscad.viewer")
  var executable: URL? = Self.locateOpenSCAD()

  private var definitions: [String] {
    guard mode == .preview else { return [] }
    return customizer.overrides.map { "\($0.key)=\($0.value)" }.sorted()
  }

  private static func locateOpenSCAD() -> URL? {
    let primary = "/Applications/OpenSCAD.app/Contents/MacOS/OpenSCAD"
    let paths = [primary, "/opt/homebrew/bin/openscad", "/usr/local/bin/openscad"]
    if let path = paths.first(where: FileManager.default.isExecutableFile) {
      return URL(filePath: path)
    }
    guard
      let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.openscad.OpenSCAD")
    else { return nil }
    return Bundle(url: app)?.executableURL
  }

  private struct CacheEntry: Codable {
    let files: [FileStamp]
    let positions: Data
    let materials: Data

    init(files: [FileStamp], mesh: Mesh) {
      self.files = files
      positions = mesh.vertices.withUnsafeBytes { Data($0) }
      materials = mesh.colors.withUnsafeBytes { Data($0) }
    }

    // Save the decoded buffers so a cache hit skips all text and polygon parsing.
    func mesh() throws -> Mesh {
      let stride = MemoryLayout<Point>.stride
      guard materials.count.isMultiple(of: 4),
        positions.count == (materials.count / 4) * 3 * stride
      else {
        throw ViewerError("Incomplete cached mesh.")
      }
      let points = positions.withUnsafeBytes { bytes in
        (0..<(positions.count / stride)).map {
          bytes.loadUnaligned(fromByteOffset: $0 * stride, as: Point.self)
        }
      }
      let colors = materials.withUnsafeBytes { bytes in
        (0..<(materials.count / 4)).map {
          bytes.loadUnaligned(fromByteOffset: $0 * 4, as: FaceColor.self)
        }
      }
      return try Mesh(vertices: points, colors: colors)
    }
  }

  func load(_ url: URL, refresh: Bool = false) async throws -> LoadResult {
    let source = FileStamp(url)
    switch url.pathExtension.lowercased() {
    case "stl":
      let mesh = try Mesh(stl: Data(contentsOf: url, options: .mappedIfSafe))
      return LoadResult(mesh: mesh, files: [source])
    case "scad": break
    default: throw ViewerError("Choose a .scad or .stl file.")
    }
    guard let executable else {
      throw ViewerError(
        "OpenSCAD is required for .scad files. Put OpenSCAD.app in Applications. You can open STL files directly."
      )
    }
    let libraryPath = ProcessInfo.processInfo.environment["OPENSCADPATH"] ?? ""
    let inputs = [mode.rawValue, url.path, executable.path, libraryPath] + definitions
    let key = SHA256.hash(data: Data(inputs.joined(separator: "\0").utf8))
      .map { String(format: "%02x", $0) }.joined()
    let cache = cacheDirectory.appending(path: key)
    if !refresh, let result = cachedResult(cache, source) { return result }
    while true {
      try Task.checkCancellation()
      if let result = try await render(FileStamp(url), executable, cache) { return result }
    }
  }

  private func cachedResult(_ cache: URL, _ source: FileStamp) -> LoadResult? {
    guard let bytes = try? Data(contentsOf: cache, options: .mappedIfSafe),
      let entry = try? PropertyListDecoder().decode(CacheEntry.self, from: bytes),
      entry.files.contains(source), !entry.files.contains(where: \.changed),
      let mesh = try? entry.mesh()
    else { return nil }
    return LoadResult(mesh: mesh, files: entry.files, cached: true)
  }

  private func render(_ source: FileStamp, _ tool: URL, _ cache: URL) async throws -> LoadResult? {
    let url = source.url
    try Task.checkCancellation()
    let manager = FileManager.default
    let work = manager.temporaryDirectory.appending(path: UUID().uuidString)
    try manager.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: work) }
    let output = work.appending(path: mode == .preview ? "model.off" : "model.stl")
    let deps = work.appending(path: "inputs.d")
    let log = work.appending(path: "output.log")
    manager.createFile(atPath: log.path, contents: nil)
    let handle = try FileHandle(forWritingTo: log)
    defer { try? handle.close() }

    let process = Process()
    process.qualityOfService = .utility
    process.executableURL = tool
    process.currentDirectoryURL = url.deletingLastPathComponent()
    process.arguments =
      mode.arguments + definitions.flatMap { ["-D", $0] }
      + ["-o", output.path, "-d", deps.path, url.path]
    process.standardError = handle
    process.standardOutput = handle
    let started = Date()
    try await run(process)
    let paths = Self.dependencies((try? String(contentsOf: deps, encoding: .utf8)) ?? "")
    let files =
      [source, FileStamp(tool)]
      + paths.filter { $0.path != url.path }.map(FileStamp.init)
    try Task.checkCancellation()
    // A newly discovered include can change before the watcher knows about it.
    let finished = Date()
    if files.contains(where: { stamp in
      guard let date = stamp.modified else { return false }
      return date > started && date <= finished
    }) {
      return nil
    }
    let diagnostics = try check(process.terminationStatus, log, output, files)
    let data = try Data(contentsOf: output, options: .mappedIfSafe)
    let mesh = try mode.mesh(data)
    try Task.checkCancellation()
    // Do not reuse partial results, or results from files saved during evaluation.
    let stable = files.allSatisfy { ($0.modified ?? .distantFuture) <= started }
    if diagnostics.isEmpty, !paths.isEmpty, !source.changed, stable {
      try? store(CacheEntry(files: files, mesh: mesh), at: cache)
    } else {
      try? manager.removeItem(at: cache)
    }
    return LoadResult(mesh: mesh, files: files, warning: diagnostics.isEmpty ? nil : diagnostics)
  }

  private func run(_ process: Process) async throws {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        process.terminationHandler = { _ in continuation.resume() }
        do {
          try process.run()
          if Task.isCancelled && process.isRunning { process.terminate() }
        } catch {
          process.terminationHandler = nil
          continuation.resume(throwing: error)
        }
      }
    } onCancel: {
      if process.isRunning { process.terminate() }
    }
    try Task.checkCancellation()
  }

  private func check(_ code: Int32, _ log: URL, _ url: URL, _ files: [FileStamp]) throws -> String {
    let messages = try String(contentsOf: log, encoding: .utf8)
    let diagnostics = messages.components(separatedBy: .newlines).filter {
      $0.hasPrefix("WARNING:") || $0.hasPrefix("ERROR:") || $0.hasPrefix("Parser error")
    }.joined(separator: "\n")
    let empty = messages.contains("Current top level object is empty")
    if code != 0 && empty && diagnostics.isEmpty {
      throw ViewerError("The model contains no geometry.", files: files)
    }
    if code != 0 && messages.contains("not a 3D object") {
      throw ViewerError("This model is 2D. Choose a 3D model to view it.", files: files)
    }
    guard code == 0, FileManager.default.fileExists(atPath: url.path),
      !diagnostics.contains("ERROR:")
    else {
      let detail = diagnostics.isEmpty ? messages : diagnostics
      throw ViewerError(
        detail.isEmpty ? "OpenSCAD could not render this file." : String(detail.prefix(2000)),
        files: files)
    }

    return diagnostics
  }

  static func dependencies(_ text: String) -> [URL] {
    // OpenSCAD emits a Make target followed by one escaped path per line.
    text.split(separator: "\n").dropFirst().compactMap { line in
      var path = line.trimmingCharacters(in: .whitespaces)
      if path.hasSuffix(" \\") { path.removeLast(2) }
      guard path.hasPrefix("/") else { return nil }
      return URL(filePath: path.replacingOccurrences(of: "\\ ", with: " "))
    }
  }

  private func store(_ entry: CacheEntry, at url: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    try PropertyListEncoder().encode(entry).write(to: url, options: .atomic)
    let urls = try manager.contentsOfDirectory(
      at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
      options: .skipsHiddenFiles)
    let stamps = urls.filter {
      $0.lastPathComponent.count == 64 && $0.lastPathComponent.allSatisfy(\.isHexDigit)
    }.map(FileStamp.init).sorted {
      ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast)
    }
    var total = 0
    for file in stamps {
      total += file.size ?? 0
      if total > 512 * 1024 * 1024 { try? manager.removeItem(at: file.url) }
    }
  }
}
