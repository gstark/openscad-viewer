import AppKit
import Testing
import simd

@testable import Viewer

private func sample() throws -> Mesh {
  let red = FaceColor(255, 0, 0, 255)
  let blue = FaceColor(0, 0, 255, 51)
  let left: [Point] = [[-2, -1, 0], [0, -1, 0], [-1, 1, 0]]
  let right: [Point] = [[0, -1, 0], [2, -1, 0], [1, 1, 0]]
  return try Mesh(vertices: left + right, colors: [red, blue])
}

@Test func sectionPlanes() throws {
  let mesh = try sample()
  for axis in CutAxis.allCases {
    var cut = SectionCut(mesh, axis: axis)
    cut.position = 2.5
    var point = SIMD4<Float>(0, 0, 0, 1)
    point[axis.rawValue] = 1
    #expect(simd_dot(cut.plane, point) == 1.5)
    cut.flipped = true
    #expect(simd_dot(cut.plane, point) == -1.5)
  }
}

@Test func layerVisibility() throws {
  let mesh = try sample()
  var settings = LayerSettings()
  #expect(settings.passes(for: mesh).map(\.opacity) == [1, 0.2])
  settings.opacity[51] = 0.7
  settings.opacity[255] = 0.3
  #expect(settings.passes(for: mesh).map(\.opacity) == [0.7, 0.3])
  settings.hideShell = true
  #expect(settings.passes(for: mesh).map(\.range) == [0..<3])
  settings.hidden.insert(255)
  #expect(settings.passes(for: mesh).isEmpty)
  settings.hideShell = false
  #expect(settings.passes(for: mesh).map(\.range) == [3..<6])
}

@Test(.enabled(if: hasMetal)) func paperColorsAndCuts() throws {
  let mesh = try sample()
  var camera = Camera()
  camera.fit(mesh)
  camera.angles = AnglePreset.top.angles
  let size = CGSize(width: 400, height: 300)
  var scene = RenderScene(
    model: try PreparedModel(mesh), camera: camera,
    style: RenderStyle(grid: true, dark: true))
  let full = try scene.paperImage(viewport: size, longEdge: 512)
  let bitmap = NSBitmapImageRep(cgImage: full)
  var pixel = [Int](repeating: 0, count: bitmap.samplesPerPixel)
  bitmap.getPixel(&pixel, atX: 0, y: 0)
  #expect(Array(pixel.prefix(3)) == [255, 255, 255])
  scene.style.section = SectionCut(mesh, axis: .axisX)
  let left = try scene.paperImage(viewport: size, longEdge: 512)
  #expect(left.width < full.width * 2 / 3)
  let red = try #require(
    NSBitmapImageRep(cgImage: left)
      .colorAt(x: left.width / 2, y: left.height / 2)?.usingColorSpace(.sRGB))
  #expect(red.redComponent > red.blueComponent)
  scene.style.section?.flipped = true
  let right = try scene.paperImage(viewport: size, longEdge: 512)
  let blue = try #require(
    NSBitmapImageRep(cgImage: right)
      .colorAt(x: right.width / 2, y: right.height / 2)?.usingColorSpace(.sRGB))
  #expect(blue.blueComponent > blue.redComponent)
  scene.style.layers.hidden = [51]
  #expect(throws: ViewerError.self) { try scene.paperImage(viewport: size, longEdge: 512) }
}

@Test(.enabled(if: hasMetal)) @MainActor func previousAndPinnedViews() async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".stl")
  defer { try? FileManager.default.removeItem(at: file) }
  let session = Session()
  defer { session.close() }
  session.recent = [file]
  try ascii.write(to: file, atomically: true, encoding: .utf8)
  session.open(file)
  try await waitFor { session.mesh != nil }
  let first = try #require(session.mesh)
  #expect(session.reference == nil)
  session.toggleSection()
  session.setAxis(.axisX)
  let cut = session.section
  session.camera.perspective = true
  let camera = session.camera
  session.reload()
  try await waitFor { !session.loading }
  let current = try #require(session.mesh)
  session.holdingSpace = true
  #expect(session.visibleModel?.mesh.id == first.id)
  session.holdingSpace = false
  #expect(session.visibleModel?.mesh.id == current.id)
  session.togglePin()
  for width in [4, 5] {
    try ascii.replacingOccurrences(of: "vertex 2", with: "vertex \(width)").write(
      to: file, atomically: true, encoding: .utf8)
    session.reload()
    try await waitFor { !session.loading }
    #expect(session.mesh?.size.x == Float(width + 1))
    #expect(session.reference?.mesh.id == current.id)
    #expect(session.section == cut)
    #expect(session.camera == camera)
  }
  let style = session.renderStyle
  session.compare = true
  #expect(session.visibleModel?.mesh.id == current.id)
  #expect(session.renderStyle == style)
  session.togglePin()
  #expect(session.reference == nil)
  #expect(session.visibleModel?.mesh.size.x == 6)
}
