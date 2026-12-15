import Metal
import simd

// The worker fills both buffers before publication. The renderer only reads them.
struct PreparedModel: @unchecked Sendable {
  private static let device = MTLCreateSystemDefaultDevice()
  let mesh: Mesh
  var metalDevice: MTLDevice { vertices.device }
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

private struct Uniforms {
  let basis: simd_float3x3
  let centerRadius: SIMD4<Float>
  let scale: SIMD2<Float>
  let options: SIMD4<Float>
  let plane: SIMD4<Float>
}

struct Pipelines {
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

struct RenderScene: Sendable {
  let model: PreparedModel
  let camera: Camera
  var style: RenderStyle

  func encode(_ encoder: MTLRenderCommandEncoder, _ pipelines: Pipelines, size: CGSize) {
    let mesh = model.mesh
    let pixels = SIMD2<Float>(Float(size.width), Float(size.height))
    let aspect = min(pixels.x, pixels.y) / pixels
    let extent = max(
      camera.radius, style.comparisonExtent,
      mesh.radius + simd_distance(camera.target, mesh.center))
    let gridStrength: Float = mesh.layers.isEmpty ? 1 : 0.2
    var view = Uniforms(
      basis: camera.basis, centerRadius: SIMD4(camera.target, extent),
      scale: aspect * (camera.scale * extent),
      options: SIMD4(
        camera.perspective ? 0.32 : 0, style.paper ? -1 : (style.dark ? 1 : 0),
        style.edges ? 1 : 0, style.grid ? gridStrength : 0),
      plane: style.section?.plane ?? SIMD4(0, 0, 0, 1))
    encoder.setVertexBytes(&view, length: MemoryLayout<Uniforms>.stride, index: 1)
    encoder.setFragmentBytes(&view, length: MemoryLayout<Uniforms>.stride, index: 1)
    if !style.paper {
      encoder.setRenderPipelineState(pipelines.backdrop)
      encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
    encoder.setFrontFacing(.counterClockwise)
    encoder.setVertexBuffer(model.vertices, offset: 0, index: 0)
    encoder.setVertexBuffer(model.materials, offset: 0, index: 2)
    for (index, pass) in style.layers.passes(for: mesh).enumerated() {
      var opacity = pass.opacity
      encoder.setFragmentBytes(&opacity, length: MemoryLayout<Float>.size, index: 2)
      if opacity == 1 {
        encoder.setDepthStencilState(pipelines.depth)
        encoder.setRenderPipelineState(pipelines.surface)
        encoder.drawPrimitives(
          type: .triangle, vertexStart: pass.range.lowerBound, vertexCount: pass.range.count)
      } else {
        encoder.setDepthBias(Float(index + 1) * 32, slopeScale: 0, clamp: 0)
        blend(pass.range, encoder, pipelines)
      }
    }
  }

  // Resolve the nearest rear and front face per opacity layer.
  private func blend(
    _ range: Range<Int>, _ encoder: MTLRenderCommandEncoder, _ pipelines: Pipelines
  ) {
    for side: MTLCullMode in [.front, .back] {
      encoder.setCullMode(side)
      encoder.setDepthStencilState(pipelines.depth)
      encoder.setRenderPipelineState(pipelines.depthOnly)
      encoder.drawPrimitives(
        type: .triangle, vertexStart: range.lowerBound, vertexCount: range.count)
      encoder.setDepthStencilState(pipelines.visible)
      encoder.setRenderPipelineState(pipelines.transparent)
      encoder.drawPrimitives(
        type: .triangle, vertexStart: range.lowerBound, vertexCount: range.count)
    }
  }
}
