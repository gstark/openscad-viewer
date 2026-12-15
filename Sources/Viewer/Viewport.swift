import MetalKit
import SwiftUI

// The worker fills both buffers before publication. The renderer only reads them.
struct PreparedModel: @unchecked Sendable {
  private static let device = MTLCreateSystemDefaultDevice()
  let mesh: Mesh
  fileprivate let vertices: MTLBuffer
  fileprivate let materials: MTLBuffer

  init(_ mesh: Mesh) throws {
    guard let device = Self.device else { throw ViewerError("This viewer requires Metal.") }
    func upload<Element>(_ values: [Element]) throws -> MTLBuffer {
      try values.withUnsafeBytes { bytes in
        guard let pointer = bytes.baseAddress, bytes.count <= device.maxBufferLength,
          let buffer = device.makeBuffer(
            bytes: pointer, length: bytes.count, options: .storageModeShared)
        else { throw ViewerError("This model is too large for the graphics device.") }
        return buffer
      }
    }
    self.mesh = mesh
    vertices = try upload(mesh.vertices)
    materials = try upload(mesh.colors)
  }
}

struct Viewport: NSViewRepresentable {
  let model: PreparedModel
  @Binding var camera: Camera
  var edges: Bool
  var grid: Bool
  @Environment(\.colorScheme) private var colorScheme

  func makeNSView(context: Context) -> MetalView {
    MetalView(frame: .zero, device: model.vertices.device)
  }

  func updateNSView(_ view: MetalView, context: Context) {
    view.onMove = { camera = $0 }
    view.update(model, camera, edges, grid, colorScheme == .dark)
  }
}

private struct Uniforms {
  let basis: simd_float3x3
  let centerRadius: SIMD4<Float>
  let scale: SIMD2<Float>
  let options: SIMD4<Float>
}

@MainActor
private struct Pipelines {
  let queue: MTLCommandQueue
  let backdrop: MTLRenderPipelineState
  let surface: MTLRenderPipelineState
  let transparent: MTLRenderPipelineState
  let depth: MTLDepthStencilState
  let visible: MTLDepthStencilState
  let depthOnly: MTLRenderPipelineState

  init(device: MTLDevice, samples: Int) throws {
    let library = try device.makeLibrary(source: shaderSource, options: nil)
    enum Pass { case standard, blend, depth }
    func pipeline(_ name: String, _ pass: Pass = .standard) throws -> MTLRenderPipelineState {
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = library.makeFunction(name: name + "Vertex")
      if pass == .depth {
        descriptor.colorAttachments[0].writeMask = []
      } else {
        descriptor.fragmentFunction = library.makeFunction(name: name + "Fragment")
      }
      descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
      if pass == .blend, let color = descriptor.colorAttachments[0] {
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .sourceAlpha
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
      }
      descriptor.depthAttachmentPixelFormat = .depth32Float
      descriptor.rasterSampleCount = samples
      return try device.makeRenderPipelineState(descriptor: descriptor)
    }
    let state = MTLDepthStencilDescriptor()
    state.depthCompareFunction = .less
    state.isDepthWriteEnabled = true
    guard let queue = device.makeCommandQueue(),
      let depth = device.makeDepthStencilState(descriptor: state)
    else { throw ViewerError("Metal could not create a drawing context.") }
    state.isDepthWriteEnabled = false
    state.depthCompareFunction = .equal
    guard let visible = device.makeDepthStencilState(descriptor: state)
    else { throw ViewerError("Metal could not create the transparency pass.") }
    self.visible = visible
    depthOnly = try pipeline("model", .depth)
    self.queue = queue
    self.depth = depth
    backdrop = try pipeline("background")
    surface = try pipeline("model")
    transparent = try pipeline("model", .blend)
  }
}

final class MetalView: MTKView {
  private static var sharedPipelines: Pipelines?
  private var pipelines: Pipelines?
  private let errorLabel = NSTextField(wrappingLabelWithString: "")
  private var model: PreparedModel?
  private var camera = Camera()
  private var options = SIMD4<Float>.zero
  var onMove: ((Camera) -> Void)?

  override init(frame: CGRect, device: MTLDevice?) {
    super.init(frame: frame, device: device)
    isPaused = true
    enableSetNeedsDisplay = true
    colorPixelFormat = .bgra8Unorm
    depthStencilPixelFormat = .depth32Float
    errorLabel.translatesAutoresizingMaskIntoConstraints = false
    errorLabel.isHidden = true
    addSubview(errorLabel)
    errorLabel.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
    errorLabel.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
    errorLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.85).isActive =
      true
    setAccessibilityLabel(
      "Model. Drag to orbit. Shift-drag or Control-drag to pan. Scroll or pinch to zoom.")
    do {
      guard let device else { throw ViewerError("This viewer requires Metal.") }
      sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
      if Self.sharedPipelines?.queue.device.registryID != device.registryID {
        Self.sharedPipelines = try Pipelines(device: device, samples: sampleCount)
      }
      pipelines = Self.sharedPipelines
    } catch {
      errorLabel.stringValue = error.localizedDescription
      errorLabel.isHidden = false
    }
  }

  @available(*, unavailable)
  required init(coder: NSCoder) { fatalError() }

  func update(_ model: PreparedModel, _ camera: Camera, _ edges: Bool, _ grid: Bool, _ dark: Bool) {
    guard pipelines != nil else { return }
    let gridStrength: Float = model.mesh.layers.isEmpty ? 1 : 0.2
    let settings = SIMD4<Float>(
      camera.perspective ? 0.32 : 0, dark ? 1 : 0, edges ? 1 : 0, grid ? gridStrength : 0)
    guard self.model?.mesh.id != model.mesh.id || camera != self.camera || settings != options
    else { return }
    self.model = model
    self.camera = camera
    options = settings
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let pipelines, let model, drawableSize.width > 0,
      drawableSize.height > 0,
      let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
      let command = pipelines.queue.makeCommandBuffer(),
      let encoder = command.makeRenderCommandEncoder(descriptor: pass)
    else { return }
    let mesh = model.mesh
    let size = SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height))
    let aspect = min(size.x, size.y) / size
    // Expand the depth range for edits without changing the orbit center or world scale.
    let extent = max(camera.radius, mesh.radius + simd_distance(camera.target, mesh.center))
    let scale = aspect * (camera.scale * extent)
    var view = Uniforms(
      basis: camera.basis,
      centerRadius: SIMD4(camera.target, extent),
      scale: scale, options: options)
    encoder.setVertexBytes(&view, length: MemoryLayout<Uniforms>.stride, index: 1)
    encoder.setFragmentBytes(&view, length: MemoryLayout<Uniforms>.stride, index: 1)
    encoder.setRenderPipelineState(pipelines.backdrop)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.setDepthStencilState(pipelines.depth)
    encoder.setFrontFacing(.counterClockwise)
    encoder.setRenderPipelineState(pipelines.surface)
    encoder.setVertexBuffer(model.vertices, offset: 0, index: 0)
    encoder.setVertexBuffer(model.materials, offset: 0, index: 2)
    if mesh.opaqueCount > 0 {
      encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mesh.opaqueCount)
    }
    // Resolve the nearest rear and front surface of each layer on the GPU.
    // Coplanar triangles from the far side must not cover the equipment.
    for (index, layer) in mesh.layers.enumerated() {
      encoder.setDepthBias(Float(index + 1) * 32, slopeScale: 0, clamp: 0)
      for side: MTLCullMode in [.front, .back] {
        encoder.setCullMode(side)
        encoder.setDepthStencilState(pipelines.depth)
        encoder.setRenderPipelineState(pipelines.depthOnly)
        encoder.drawPrimitives(
          type: .triangle, vertexStart: layer.lowerBound, vertexCount: layer.count)
        encoder.setDepthStencilState(pipelines.visible)
        encoder.setRenderPipelineState(pipelines.transparent)
        encoder.drawPrimitives(
          type: .triangle, vertexStart: layer.lowerBound, vertexCount: layer.count)
      }
    }
    encoder.endEncoding()
    command.present(drawable)
    command.commit()
  }

  private var unit: Float { 2 / Float(max(1, min(bounds.width, bounds.height))) }

  private func drag(_ event: NSEvent, pan: Bool) {
    let delta = SIMD2<Float>(Float(event.deltaX), Float(event.deltaY))
    if pan || !event.modifierFlags.isDisjoint(with: [.shift, .control]) {
      camera.pan(by: delta * SIMD2(unit, -unit))
    } else {
      camera.orbit(delta)
    }
    onMove?(camera)
    needsDisplay = true
  }

  private func zoom(_ event: NSEvent, by factor: Float) {
    let point = convert(event.locationInWindow, from: nil)
    let anchor = SIMD2<Float>(Float(point.x - bounds.midX), Float(point.y - bounds.midY)) * unit
    camera.magnify(by: factor, around: anchor)
    onMove?(camera)
    needsDisplay = true
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 {
      camera.fit(model?.mesh)
      onMove?(camera)
      needsDisplay = true
    }
  }

  override func mouseDragged(with event: NSEvent) { drag(event, pan: false) }
  override func rightMouseDragged(with event: NSEvent) { drag(event, pan: true) }
  override func otherMouseDragged(with event: NSEvent) { drag(event, pan: true) }
  override func magnify(with event: NSEvent) {
    zoom(event, by: max(0.1, 1 + Float(event.magnification)))
  }
  override func scrollWheel(with event: NSEvent) {
    guard event.scrollingDeltaY != 0 else { return }
    let gain: Float = event.hasPreciseScrollingDeltas ? 0.009 : 0.12
    zoom(event, by: exp(Float(event.scrollingDeltaY) * gain))
  }
}
