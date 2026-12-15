import Foundation

// OpenSCAD's OFF export writes an optional RGB or RGBA byte tuple after each face.
// Keep opaque triangles together so they can fill the depth buffer before blending.
struct OFFReader {
  private static let invalid = ViewerError("OpenSCAD returned an invalid color mesh.")
  private let rows: ArraySlice<Substring>
  private let points: [Point]

  init(_ data: Data) throws {
    guard let text = String(data: data, encoding: .utf8) else { throw Self.invalid }
    var lines = text.split(separator: "\n")[...]
    guard lines.popFirst() == "OFF", let header = lines.popFirst() else { throw Self.invalid }
    let fields = header.split(separator: " ")
    guard fields.count == 3, let pointCount = Int(fields[0]), let faceCount = Int(fields[1]),
      pointCount > 0, faceCount > 0, pointCount < lines.count,
      faceCount == lines.count - pointCount
    else { throw Self.invalid }
    var points: [Point] = []
    points.reserveCapacity(pointCount)
    for line in lines.prefix(pointCount) {
      let values = line.split(separator: " ")
      guard values.count == 3, let posX = Float(values[0]), let posY = Float(values[1]),
        let posZ = Float(values[2]), posX.isFinite, posY.isFinite, posZ.isFinite
      else {
        throw Self.invalid
      }
      points.append(Point(posX, posY, posZ))
    }
    self.points = points
    rows = lines.dropFirst(pointCount)
  }

  private static func color(_ fields: ArraySlice<Substring>) throws -> FaceColor {
    if fields.isEmpty { return .zero }
    guard fields.count == 3 || fields.count == 4 else { throw invalid }
    var result = FaceColor(repeating: 255)
    for (index, field) in fields.enumerated() {
      guard let component = UInt8(field) else { throw invalid }
      result[index] = component
    }
    return result
  }

  struct Faces {
    var vertices: [Point] = []
    var colors: [FaceColor] = []

    mutating func add(_ polygon: [Point], _ color: FaceColor) {
      for index in 2..<polygon.count {
        vertices.append(polygon[0])
        vertices.append(polygon[index - 1])
        vertices.append(polygon[index])
        colors.append(color)
      }
    }
  }

  func readFaces() throws -> Faces {
    var opaque = Faces()
    var translucent: [UInt8: Faces] = [:]
    var polygon = [Point]()
    for (index, line) in rows.enumerated() {
      if index.isMultiple(of: 4096) { try Task.checkCancellation() }
      var fields = line.split(separator: " ")[...]
      guard let first = fields.popFirst(), let sides = Int(first),
        sides >= 3, sides <= fields.count
      else { throw Self.invalid }
      polygon.removeAll(keepingCapacity: true)
      for field in fields.prefix(sides) {
        guard let number = Int(field), points.indices.contains(number) else { throw Self.invalid }
        polygon.append(points[number])
      }
      let components = fields.dropFirst(sides)
      let color = try Self.color(components)
      if components.isEmpty || color.w == 255 {
        opaque.add(polygon, color)
      } else if color.w > 0 {
        translucent[color.w, default: Faces()].add(polygon, color)
      }
    }
    for (_, layer) in translucent.sorted(by: { $0.key > $1.key }) {
      opaque.vertices += layer.vertices
      opaque.colors += layer.colors
    }
    return opaque
  }
}
