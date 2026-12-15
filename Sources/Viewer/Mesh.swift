import Foundation
import simd

typealias Point = SIMD3<Float>
typealias FaceColor = SIMD4<UInt8>

struct ViewerError: LocalizedError {
  let message: String
  let files: [FileStamp]
  init(_ message: String, files: [FileStamp] = []) {
    self.message = message
    self.files = files
  }
  var errorDescription: String? { message }
}

struct Mesh: Sendable, Identifiable {
  let id = UUID()
  let vertices: [Point]
  // Each entry covers three vertices. Zero marks the viewer's default material.
  let colors: [FaceColor]
  let opaqueCount: Int
  let layers: [Range<Int>]
  let center: Point
  let size: Point
  var radius: Float { simd_length(size) / 2 }

  init(stl data: Data) throws {
    var points = [Point]()
    let invalid = ViewerError("This STL file has missing or invalid triangles.")

    // A binary header may also start with "solid". Inspect the record count first.
    let count =
      data.count >= 84
      ? data.withUnsafeBytes {
        Int($0.loadUnaligned(fromByteOffset: 80, as: UInt32.self))
      } : 0
    if data.count == 84 + count * 50 {
      points.reserveCapacity(3 * count)
      try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
        for index in 0..<count {
          if index.isMultiple(of: 4096) { try Task.checkCancellation() }
          let start = 84 + index * 50 + 12
          for offset in [start, start + 12, start + 24] {
            points.append(
              Point(
                bytes.loadUnaligned(fromByteOffset: offset, as: Float.self),
                bytes.loadUnaligned(fromByteOffset: offset + 4, as: Float.self),
                bytes.loadUnaligned(fromByteOffset: offset + 8, as: Float.self)
              ))
          }
        }
      }
    } else {
      try Self.readASCII(data) { points.append($0) }
    }
    guard !points.isEmpty else { throw invalid }
    try self.init(vertices: points, colors: Array(repeating: .zero, count: points.count / 3))
  }

  init(off data: Data) throws {
    let faces = try OFFReader(data).readFaces()
    try self.init(vertices: faces.vertices, colors: faces.colors)
  }

  init(vertices: [Point], colors: [FaceColor]) throws {
    guard !vertices.isEmpty, vertices.count == colors.count * 3 else {
      throw ViewerError("The model contains no visible triangles.")
    }
    var lower = Point(repeating: .infinity)
    var upper = -lower
    for point in vertices {
      guard point.x.isFinite, point.y.isFinite, point.z.isFinite else {
        throw ViewerError("The model has invalid coordinates.")
      }
      lower = simd_min(lower, point)
      upper = simd_max(upper, point)
    }
    size = upper - lower
    guard simd_length(size).isNormal else { throw ViewerError("The model has invalid dimensions.") }
    center = lower + size / 2
    self.vertices = vertices
    self.colors = colors
    // The reader stores opaque faces first, then one contiguous range per opacity.
    var ranges = [Range<Int>]()
    var start = colors.firstIndex { $0.w > 0 && $0.w < 255 } ?? colors.count
    opaqueCount = start * 3
    while start < colors.count {
      let alpha = colors[start].w
      let end = colors[start...].firstIndex { $0.w != alpha } ?? colors.count
      ranges.append((start * 3)..<(end * 3))
      start = end
    }
    layers = ranges
  }

  private static func readASCII(_ data: Data, append: (Point) throws -> Void) throws {
    let invalid = ViewerError("This ASCII STL file has missing or invalid triangles.")
    guard let text = String(data: data, encoding: .utf8) else { throw invalid }
    enum State {
      case outside, solid, facet
      case vertices(Int)
      case end
    }
    var state = State.outside
    func vertex(_ tokens: [Substring]) throws -> Point {
      guard tokens.count == 4, let posX = Float(tokens[1]), let posY = Float(tokens[2]),
        let posZ = Float(tokens[3])
      else { throw invalid }
      return Point(posX, posY, posZ)
    }
    func readLine(_ tokens: [Substring]) throws {
      guard let keyword = tokens.first else { return }
      switch (keyword.lowercased(), state) {
      case ("solid", .outside): state = .solid
      case ("endsolid", .solid): state = .outside
      case ("facet", .solid): state = .facet
      case ("outer", .facet): state = .vertices(0)
      case ("vertex", .vertices(let count)) where count < 3:
        try append(try vertex(tokens))
        state = .vertices(count + 1)
      case ("endloop", .vertices(3)): state = .end
      case ("endfacet", .end): state = .solid
      default: throw invalid
      }
    }
    for line in text.split(whereSeparator: \.isNewline) {
      try Task.checkCancellation()
      try readLine(line.split(whereSeparator: \.isWhitespace))
    }
    guard case .outside = state else { throw invalid }
  }
}
