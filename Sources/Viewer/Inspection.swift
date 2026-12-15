import Foundation
import simd

enum CutAxis: Int, CaseIterable {
  case axisX, axisY, axisZ
  var title: String { ["X", "Y", "Z"][rawValue] }

  func bounds(_ mesh: Mesh) -> ClosedRange<Float> {
    let mid = mesh.center[rawValue]
    let half = mesh.size[rawValue] / 2
    return (mid - half)...(mid + half)
  }
}

struct SectionCut: Equatable, Sendable {
  var axis: CutAxis
  var position: Float
  var flipped = false

  init(_ mesh: Mesh, axis: CutAxis = .axisZ) {
    self.axis = axis
    position = mesh.center[axis.rawValue]
  }

  var plane: SIMD4<Float> {
    var normal = Point.zero
    normal[axis.rawValue] = -1
    return SIMD4(normal, position) * (flipped ? -1 : 1)
  }
}

struct LayerSettings: Equatable, Sendable {
  var hidden: Set<UInt8> = []
  var opacity: [UInt8: Float] = [:]
  var hideShell = false

  func value(_ alpha: UInt8) -> Float {
    opacity[alpha] ?? Float(alpha) / 255
  }

  func passes(for mesh: Mesh) -> [(range: Range<Int>, opacity: Float)] {
    // Solid and STL have no preview layers.
    if mesh.layers.isEmpty { return [(0..<mesh.vertices.count, 1)] }
    let shell = mesh.layerAlpha(mesh.layers[mesh.layers.count - 1])
    var passes: [(range: Range<Int>, opacity: Float)] = []
    for range in mesh.layerRanges {
      let alpha = mesh.layerAlpha(range)
      let opacity = value(alpha)
      if !hidden.contains(alpha), !(hideShell && alpha == shell), opacity > 0 {
        passes.append((range, opacity))
      }
    }
    return passes.sorted { $0.opacity > $1.opacity }
  }
}

extension Mesh {
  var layerRanges: [Range<Int>] {
    opaqueCount == 0 ? layers : [0..<opaqueCount] + layers
  }

  func layerAlpha(_ range: Range<Int>) -> UInt8 {
    range.lowerBound < opaqueCount ? 255 : colors[range.lowerBound / 3].w
  }
}

struct RenderStyle: Equatable, Sendable {
  var section: SectionCut?
  var layers = LayerSettings()
  var edges = false
  var grid = true
  var dark = false
  var paper = false
  var comparisonExtent: Float = 0
}

extension Session {
  var visibleModel: PreparedModel? {
    showingReference ? reference : model
  }

  var renderStyle: RenderStyle {
    var style = RenderStyle(section: section, layers: layers, edges: edges, grid: grid)
    // Perspective must use the same depth scale for both sides of a comparison.
    if let model, let reference {
      for mesh in [model.mesh, reference.mesh] {
        let extent = mesh.radius + simd_distance(camera.target, mesh.center)
        style.comparisonExtent = max(style.comparisonExtent, extent)
      }
    }
    return style
  }

  func toggleSection() {
    guard let mesh = visibleModel?.mesh else { return }
    section = section == nil ? SectionCut(mesh) : nil
  }

  func setAxis(_ axis: CutAxis) {
    guard let mesh = visibleModel?.mesh else { return }
    section?.axis = axis
    section?.position = mesh.center[axis.rawValue]
  }
}
