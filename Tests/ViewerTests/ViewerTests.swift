import AppKit
import Foundation
import Metal
import Testing
import simd

@testable import Viewer

let hasMetal = MTLCreateSystemDefaultDevice() != nil

let ascii = """
  solid triangle
    facet normal 0 0 1
      outer loop
        vertex -1 0 0
        vertex 2 0 0
        vertex 0 4 0
      endloop
    endfacet
  endsolid triangle
  """

@Test func textSTL() throws {
  let mesh = try Mesh(stl: Data(ascii.utf8))
  #expect(mesh.size == Point(3, 4, 0))
  #expect(mesh.center == Point(0.5, 2, 0))
  #expect(mesh.radius == 2.5)
  #expect(throws: ViewerError.self) { try Mesh(stl: Data(ascii.dropLast(17).utf8)) }
  #expect(throws: ViewerError.self) {
    try Mesh(stl: Data(ascii.replacingOccurrences(of: "-1", with: "inf").utf8))
  }
}

@Test func binarySTL() throws {
  var bytes = Data("solid".utf8) + Data(count: 75)
  bytes += [1, 0, 0, 0]
  for coordinate: Float in [0, 0, 1, -1, 0, 0, 2, 0, 0, 0, 4, 0] {
    withUnsafeBytes(of: coordinate) { bytes.append(contentsOf: $0) }
  }
  bytes += [0, 0]
  #expect(try Mesh(stl: bytes).size == Point(3, 4, 0))
  #expect(throws: ViewerError.self) { try Mesh(stl: bytes.dropLast()) }
  bytes[80] = 255
  #expect(throws: ViewerError.self) { try Mesh(stl: bytes) }
}

@Test func cameraNavigation() {
  var camera = Camera()
  for preset in AnglePreset.allCases {
    camera.angles = preset.angles
    #expect(abs(simd_determinant(camera.basis) - 1) < 0.0001)
  }
  camera.angles = AnglePreset.front.angles
  #expect(camera.basis * Point(0, 0, 1) == Point(0, 1, 0))
  camera.magnify(by: 2, around: [0.5, 0])
  let target = camera.target
  #expect(abs(target.x * camera.scale - 0.5) < 0.001)
  camera.orbit([30, 45])
  #expect(camera.target == target)
  camera.angles = AnglePreset.front.angles
  camera.fit()
  #expect(camera.offset == .zero)
  #expect(camera.angles == AnglePreset.front.angles)
}

@Test(arguments: [Float(1), Float(-1)])
func continuousVerticalOrbit(direction: Float) {
  var camera = Camera()
  camera.angles = AnglePreset.front.angles
  let quarterTurn = SIMD2<Float>(0, 225 * direction)
  let worldUp = Point(0, 0, 1)
  for _ in 0..<2 {
    camera.orbit(quarterTurn)
    #expect(abs((camera.basis * worldUp).z - direction) < 0.0001)
    camera.orbit(quarterTurn)
    #expect((camera.basis * worldUp).y < -0.9999)
    camera.orbit(quarterTurn)
    #expect(abs((camera.basis * worldUp).z + direction) < 0.0001)
    camera.orbit(quarterTurn)
    #expect(camera.angles == AnglePreset.front.angles)
  }
}

@Test(.enabled(if: hasMetal)) @MainActor func dragModifiers() throws {
  let view = MetalView(
    frame: CGRect(x: 0, y: 0, width: 800, height: 600), device: MTLCreateSystemDefaultDevice())
  var camera = Camera()
  view.onMove = { camera = $0 }
  let drag = try #require(
    CGEvent(
      mouseEventSource: nil, mouseType: .leftMouseDragged,
      mouseCursorPosition: .zero, mouseButton: .left))
  drag.setIntegerValueField(.mouseEventDeltaX, value: 30)
  drag.setIntegerValueField(.mouseEventDeltaY, value: 15)
  drag.flags = .maskShift
  view.mouseDragged(with: try #require(NSEvent(cgEvent: drag)))
  let shiftOffset = camera.offset
  #expect(shiftOffset != .zero)
  drag.flags = .maskControl
  view.mouseDragged(with: try #require(NSEvent(cgEvent: drag)))
  #expect(camera.offset == shiftOffset * 2)
  #expect(camera.angles == Camera().angles)
  drag.flags = []
  view.mouseDragged(with: try #require(NSEvent(cgEvent: drag)))
  #expect(camera.angles != Camera().angles)
  #expect(camera.offset == shiftOffset * 2)
}

@Test(.enabled(if: hasMetal)) func shaderLibrary() throws {
  let device = try #require(MTLCreateSystemDefaultDevice())
  let library = try device.makeLibrary(source: shaderSource, options: nil)
  #expect(library.functionNames.count == 4)
}

@Test func independentSTL() async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".STL")
  defer { try? FileManager.default.removeItem(at: file) }
  try ascii.write(to: file, atomically: true, encoding: .utf8)
  let result = try await Loader(executable: nil).load(file)
  #expect(result.mesh.vertices.count == 3)
  #expect(result.files.count == 1)
}

@Test(.enabled(if: Loader().executable != nil))
func openSCADIntegration() async throws {
  let folder = URL.temporaryDirectory.appending(path: "Viewer test \(UUID())")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let source = folder.appending(path: "main model.scad")
  let include = folder.appending(path: "part size.scad")
  let loader = Loader(cacheDirectory: folder.appending(path: "cache"))
  try "include <part size.scad>\ncube(width);".write(to: source, atomically: true, encoding: .utf8)
  try "width=5;".write(to: include, atomically: true, encoding: .utf8)
  let start = ContinuousClock.now
  let first = try await loader.load(source)
  let midpoint = ContinuousClock.now
  let second = try await loader.load(source)
  print(
    "Cube with include. Cold \(start.duration(to: midpoint)). Cached \(midpoint.duration(to: .now))."
  )
  #expect(first.mesh.size == Point(repeating: 5))
  #expect(first.warning == nil)
  #expect(second.cached)
  #expect(second.mesh.vertices == first.mesh.vertices)
  try "width=9;".write(to: include, atomically: true, encoding: .utf8)
  #expect(second.files.contains { $0.changed })
  let changed = try await loader.load(source)
  #expect(!changed.cached)
  #expect(changed.mesh.size == Point(repeating: 9))
  #expect(try await !loader.load(source, refresh: true).cached)
  try "include <missing.scad>\ncube(3);".write(to: source, atomically: true, encoding: .utf8)
  let partial = try await loader.load(source)
  #expect(partial.warning != nil)
  #expect(try await !loader.load(source).cached)
  try "circle(2);".write(to: source, atomically: true, encoding: .utf8)
  await #expect(throws: ViewerError.self) { try await loader.load(source) }
}

@MainActor func waitFor(_ ready: () -> Bool) async throws {
  for _ in 0..<100 {
    if ready() { return }
    try await Task.sleep(for: .milliseconds(50))
  }
  Issue.record("The viewer did not update after an atomic save.")
}

@Test(.enabled(if: hasMetal)) @MainActor func liveReloadKeepsCameraAndValidMesh() async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".stl")
  defer { try? FileManager.default.removeItem(at: file) }
  let session = Session()
  defer { session.close() }
  session.recent = [file]
  try ascii.write(to: file, atomically: true, encoding: .utf8)
  session.open(file)
  try await waitFor { session.mesh != nil }
  #expect(!session.needsReload)
  let id = session.mesh?.id
  session.camera.orbit([20, 10])
  session.camera.magnify(by: 3)
  let camera = session.camera
  try "broken".write(to: file, atomically: true, encoding: .utf8)
  try await waitFor { session.failed }
  #expect(session.mesh?.id == id)
  #expect(session.needsReload)
  try ascii.replacingOccurrences(of: "vertex 2", with: "vertex 5").write(
    to: file, atomically: true, encoding: .utf8)
  try await waitFor { session.mesh?.size.x == 6 }
  #expect(!session.failed)
  #expect(!session.needsReload)
  #expect(session.camera == camera)
  #expect(!session.open(file.appendingPathExtension("png")))
  #expect(session.mesh?.size.x == 6)
  session.camera.fit(session.mesh)
  #expect(session.camera.radius != camera.radius)
}

@Test(.enabled(if: hasMetal && Loader().executable != nil))
@MainActor func reloadAfterCancellation() async throws {
  let source = URL.temporaryDirectory.appending(path: UUID().uuidString + ".scad")
  defer { try? FileManager.default.removeItem(at: source) }
  let session = Session()
  defer { session.close() }
  session.recent = [source]
  try "cube(4);".write(to: source, atomically: true, encoding: .utf8)
  session.open(source)
  try await waitFor { session.mesh?.size.x == 4 }
  #expect(!session.needsReload)
  try "for(i=[1:500]) translate([i,0,0]) sphere(2);".write(
    to: source, atomically: true, encoding: .utf8)
  try await waitFor { session.loading }
  #expect(session.needsReload)
  session.cancel()
  #expect(session.needsReload)
  #expect(session.mesh?.size.x == 4)
  try "cube(9);".write(to: source, atomically: true, encoding: .utf8)
  session.reload()
  #expect(session.loading)
  #expect(session.needsReload)
  try await waitFor { session.mesh?.size.x == 9 }
  #expect(!session.needsReload)
  #expect(!session.cached)
}

@Test(.enabled(if: Loader().executable != nil))
func cancelEvaluation() async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".scad")
  defer { try? FileManager.default.removeItem(at: file) }
  try "for(i=[1:500]) translate([i,0,0]) sphere(2);".write(
    to: file, atomically: true, encoding: .utf8)
  let task = Task { try await Loader().load(file) }
  try await Task.sleep(for: .milliseconds(40))
  task.cancel()
  await #expect(throws: CancellationError.self) { try await task.value }
}

@Test(.enabled(if: hasMetal && Loader().executable != nil))
@MainActor func failedIncludeRecovery() async throws {
  let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let source = folder.appending(path: "main.scad")
  let part = folder.appending(path: "part.scad")
  try "include <part.scad>\ncube(width);".write(to: source, atomically: true, encoding: .utf8)
  let session = Session()
  defer { session.close() }
  session.recent = [source]
  for width in [5, 8] {
    let previous = session.mesh?.id
    try "assert(false);".write(to: part, atomically: true, encoding: .utf8)
    session.open(source)
    try await waitFor { session.failed && !session.loading }
    #expect(session.mesh?.id == previous)
    try "width=\(width);".write(to: part, atomically: true, encoding: .utf8)
    try await waitFor { session.mesh?.size.x == Float(width) }
    #expect(!session.failed)
  }
}

@Test(.enabled(if: hasMetal && Loader().executable != nil))
@MainActor func automaticSCADRefresh() async throws {
  let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let source = folder.appending(path: "main.scad")
  let library = folder.appending(path: "library.scad")
  let part = folder.appending(path: "part size.scad")
  let assembly = "use <library.scad>\ncube(1); part();"
  try "width=3;".write(to: part, atomically: true, encoding: .utf8)
  try "include <part size.scad>\nmodule part() { cube(width); }".write(
    to: library, atomically: true, encoding: .utf8)
  try assembly.write(to: source, atomically: true, encoding: .utf8)
  let session = Session()
  defer { session.close() }
  session.recent = [source]
  session.open(source)
  try await waitFor { session.mesh?.size.x == 3 }
  let original = try #require(session.mesh)

  // Save again while OpenSCAD is still evaluating the first change.
  try "for(i=[1:500]) translate([i,0,0]) sphere(2);".write(
    to: source, atomically: true, encoding: .utf8)
  try await waitFor { session.loading }
  #expect(session.mesh?.id == original.id)
  session.camera.orbit([24, 9])
  session.camera.pan(by: [0.1, 0.2])
  let camera = session.camera
  try (assembly + " cube(4);").write(to: source, atomically: true, encoding: .utf8)
  try await waitFor { session.mesh?.size.x == 4 }
  for width in [5, 6, 7] {
    try "width=\(width);".write(to: part, atomically: true, encoding: .utf8)
  }
  try await waitFor { session.mesh?.size.x == 7 }
  let complete = try #require(session.mesh)
  try FileManager.default.removeItem(at: part)
  try await waitFor { session.failed }
  #expect(session.needsReload)
  #expect(session.mesh?.id == complete.id)
  try "width=8;".write(to: part, atomically: true, encoding: .utf8)
  try await waitFor { session.mesh?.size.x == 8 }
  #expect(!session.needsReload)
  #expect(!session.failed)
  #expect(session.camera == camera)
}

@Test func previewLayers() throws {
  let off = """
    OFF
    5 5 0
    0 0 0
    1 0 0
    1 1 0
    0 1 0
    0 0 9
    4 0 1 2 3 54 79 110 51
    3 0 2 3 12 34 56
    3 1 2 3 200 100 50 198
    3 0 1 4 12 34 56 0
    3 0 1 2
    """
  let mesh = try Mesh(off: Data(off.utf8))
  #expect(mesh.size == Point(1, 1, 0))
  #expect(mesh.opaqueCount == 6)
  #expect(mesh.layers == [6..<9, 9..<15])
  let housing = FaceColor(54, 79, 110, 51)
  let equipment = FaceColor(200, 100, 50, 198)
  #expect(mesh.colors == [FaceColor(12, 34, 56, 255), .zero, equipment, housing, housing])
  for replacement in ["3 0 1 5", "3 0 1 -1", "3 0 1 2 255 0 0 256", "5 0 1 2"] {
    let broken = off.replacingOccurrences(of: "\n3 0 1 2", with: "\n" + replacement)
    #expect(throws: ViewerError.self) { try Mesh(off: Data(broken.utf8)) }
  }
}

@Test(.enabled(if: hasMetal && Loader().executable != nil))
@MainActor func ghostAndSolidModes() async throws {
  let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let source = folder.appending(path: "assembly.scad")
  let part = folder.appending(path: "equipment.scad")
  let model = """
    if ($preview) {
      include <equipment.scad>
      color("#364f6e", 0.2) render() cube(10, center=true);
    } else {
      cube(10, center=true);
    }
    """
  try model.write(to: source, atomically: true, encoding: .utf8)
  try "color([1,0,0], 0.78) cube(3);".write(to: part, atomically: true, encoding: .utf8)
  let session = Session()
  defer { session.close() }
  session.recent = [source]
  session.viewportSize = CGSize(width: 900, height: 600)
  session.open(source)
  try await waitFor { !session.loading }
  let preview = try #require(session.mesh)
  #expect(preview.layers.count == 2)
  #expect(preview.colors.contains(FaceColor(54, 79, 110, 51)))
  #expect(preview.colors.contains(FaceColor(255, 0, 0, 198)))
  session.camera.orbit([5, 10])
  let camera = session.camera
  session.togglePin()
  session.layers.hideShell = true
  #expect(session.layers.passes(for: preview).map(\.range) == [preview.layers[0]])
  session.select(.solid)
  try await waitFor { !session.loading }
  #expect(session.reference == nil)
  let solid = try #require(session.mesh)
  #expect(solid.layers.isEmpty)
  #expect(solid.vertices.count == 36)
  #expect(session.camera == camera)
  session.select(.preview)
  try await waitFor { !session.loading }
  #expect(session.reference?.mesh.id == preview.id)
  #expect(session.cached)
  #expect(session.mesh?.colors == preview.colors)
  #expect(session.mesh?.vertices == preview.vertices)
  #expect(session.camera == camera)
  try "color([0,1,0], 0.78) cube(3);".write(to: part, atomically: true, encoding: .utf8)
  try await waitFor { session.mesh?.colors.contains(FaceColor(0, 255, 0, 198)) == true }
}
