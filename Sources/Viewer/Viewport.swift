import MetalKit
import SwiftUI

struct Viewport: NSViewRepresentable {
  let model: PreparedModel
  @Binding var camera: Camera
  var style: RenderStyle
  let session: Session
  @Environment(\.colorScheme) private var colorScheme

  func makeNSView(context: Context) -> MetalView {
    MetalView(frame: .zero, device: model.metalDevice)
  }

  func updateNSView(_ view: MetalView, context: Context) {
    view.onMove = { camera = $0 }
    var appearance = style
    appearance.dark = colorScheme == .dark
    view.session = session
    view.update(model, camera, appearance)
  }
}

final class MetalView: MTKView {
  private static var sharedPipelines: Pipelines?
  private var pipelines: Pipelines?
  private let errorLabel = NSTextField(wrappingLabelWithString: "")
  private var model: PreparedModel?
  private var camera = Camera()
  private var style = RenderStyle()
  weak var session: Session?
  private var keyMonitor: Any?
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

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    super.viewWillMove(toWindow: newWindow)
    if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    keyMonitor = nil
    guard newWindow != nil else { return }
    let events: NSEvent.EventTypeMask = [.keyDown, .keyUp]
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
      guard let self, let window, event.window == window, let session,
        let key = event.charactersIgnoringModifiers?.lowercased()
      else { return event }
      let down = event.type == .keyDown
      if down {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
          !(window.firstResponder is NSTextView), !(window.firstResponder is NSControl)
        else { return event }
      }
      switch key {
      case " " where session.reference != nil:
        session.holdingSpace = down
      case "h" where session.layers.hideShell || session.visibleModel?.mesh.layers.isEmpty == false:
        session.layers.hideShell = down
      default: return event
      }
      return nil
    }
  }

  func update(_ model: PreparedModel, _ camera: Camera, _ style: RenderStyle) {
    guard self.model?.mesh.id != model.mesh.id || camera != self.camera || self.style != style
    else { return }
    self.model = model
    self.camera = camera
    self.style = style
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let pipelines, let model, drawableSize.width > 0,
      drawableSize.height > 0,
      let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
      let command = pipelines.queue.makeCommandBuffer(),
      let encoder = command.makeRenderCommandEncoder(descriptor: pass)
    else { return }
    let scene = RenderScene(model: model, camera: camera, style: style)
    scene.encode(encoder, pipelines, size: drawableSize)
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
