import Foundation
import simd

enum AnglePreset: String, CaseIterable {
  case isometric = "Isometric"
  case front = "Front"
  case right = "Right"
  case top = "Top"
  case back = "Back"
  case left = "Left"
  case bottom = "Bottom"

  var angles: SIMD2<Float> {
    switch self {
    case .isometric: [45, 35.26439]
    case .front: [0, 0]
    case .right: [90, 0]
    case .top: [0, 90]
    case .back: [180, 0]
    case .left: [-90, 0]
    case .bottom: [0, -90]
    }
  }
}

struct Camera: Equatable {
  var angles = AnglePreset.isometric.angles
  var zoom: Float = 1
  private(set) var offset = Point.zero
  var target: Point { center + offset }
  var scale: Float { zoom * 0.82 / radius }
  var perspective = false
  private(set) var center = Point.zero
  private(set) var radius: Float = 1

  var basis: simd_float3x3 {
    let radians = angles * (.pi / 180)
    let right = Point(cos(radians.x), sin(radians.x), 0)
    let vertical = Point(-right.y * sin(radians.y), right.x * sin(radians.y), cos(radians.y))
    return simd_float3x3(rows: [right, vertical, simd_cross(right, vertical)])
  }

  mutating func orbit(_ delta: SIMD2<Float>) {
    angles.x = (angles.x - delta.x * 0.4).truncatingRemainder(dividingBy: 360)
    angles.y = (angles.y + delta.y * 0.4).truncatingRemainder(dividingBy: 360)
  }

  mutating func pan(by translation: SIMD2<Float>) {
    offset -= basis.transpose * Point(translation.x, translation.y, 0) / scale
  }

  mutating func magnify(by factor: Float, around anchor: SIMD2<Float> = .zero) {
    let newZoom = min(250, max(0.02, zoom * factor))
    pan(by: anchor * (zoom / newZoom - 1))
    zoom = newZoom
  }

  // A lower viewing angle shows the parts inside a transparent assembly.
  mutating func frameAssembly(_ mesh: Mesh, in viewport: CGSize) {
    guard viewport.width > 0, viewport.height > 0 else { return }
    angles = [25, 30]
    let half = mesh.size / 2
    let width = simd_dot(abs(basis.transpose[0]), half)
    let height = simd_dot(abs(basis.transpose[1]), half)
    let shortest = min(viewport.width, viewport.height)
    let projected = max(
      width * Float(shortest / viewport.width), height * Float(shortest / viewport.height))
    zoom = min(1.6, radius / projected) * (perspective ? 0.8 : 1)
  }

  mutating func fit(_ mesh: Mesh? = nil) {
    if let mesh {
      center = mesh.center
      radius = mesh.radius
    }
    zoom = 1
    offset = .zero
  }
}
