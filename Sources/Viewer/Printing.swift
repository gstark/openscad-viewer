import AppKit
import Metal

extension RenderScene {
  // Render independently of the window resolution, appearance and live file watcher.
  func paperImage(viewport: CGSize, longEdge: Int = 3600) throws -> CGImage {
    guard viewport.width > 0, viewport.height > 0 else {
      throw ViewerError("The model view has no printable area.")
    }
    let factor = CGFloat(longEdge) / max(viewport.width, viewport.height)
    let width = max(1, Int((viewport.width * factor).rounded()))
    let height = max(1, Int((viewport.height * factor).rounded()))
    let stride = (width * 4 + 255) & ~255
    let device = model.metalDevice
    let pipelines = try Pipelines(device: device, samples: 1)
    let pass = try paperPass(device, width, height)
    guard let texture = pass.colorAttachments[0].texture,
      let pixels = device.makeBuffer(length: stride * height, options: .storageModeShared),
      let command = pipelines.queue.makeCommandBuffer(),
      let encoder = command.makeRenderCommandEncoder(descriptor: pass)
    else { throw ViewerError("Metal could not prepare the print image.") }
    var scene = self
    scene.style.paper = true
    scene.encode(encoder, pipelines, size: CGSize(width: width, height: height))
    encoder.endEncoding()
    guard let copy = command.makeBlitCommandEncoder() else {
      throw ViewerError("Metal could not copy the print image.")
    }
    copy.copy(
      from: texture, sourceSlice: 0, sourceLevel: 0,
      sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1),
      to: pixels, destinationOffset: 0, destinationBytesPerRow: stride,
      destinationBytesPerImage: stride * height)
    copy.endEncoding()
    command.commit()
    command.waitUntilCompleted()
    if let error = command.error { throw error }
    let data = Data(bytes: pixels.contents(), count: stride * height)
    let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
    guard let provider = CGDataProvider(data: data as CFData),
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: stride, space: space, bitmapInfo: CGBitmapInfo(rawValue: flags),
        provider: provider, decode: nil, shouldInterpolate: true, intent: .relativeColorimetric)
    else { throw ViewerError("The print image could not be created.") }
    return try withExtendedLifetime(pixels) {
      try trimPaper(image, pixels.contents().assumingMemoryBound(to: UInt32.self))
    }
  }

  // A section or hidden layer can leave most of the viewport empty. Fit the ink to one page.
  private func trimPaper(_ image: CGImage, _ pixels: UnsafePointer<UInt32>) throws -> CGImage {
    var left = image.width
    var right = -1
    var top = image.height
    var bottom = -1
    for row in 0..<image.height {
      let start = pixels.advanced(by: row * image.bytesPerRow / 4)
      let line = UnsafeBufferPointer(start: start, count: image.width)
      guard let first = line.firstIndex(where: { $0 & 0xFFFFFF != 0xFFFFFF }),
        let last = line.lastIndex(where: { $0 & 0xFFFFFF != 0xFFFFFF })
      else { continue }
      left = min(left, first)
      right = max(right, last)
      top = min(top, row)
      bottom = row
    }
    guard right >= left else {
      throw ViewerError(
        "No geometry is visible. Check the section, layers, and camera before printing.")
    }
    let bounds = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    let margin = max(bounds.width, bounds.height) * 0.025
    return image.cropping(to: bounds.insetBy(dx: -margin, dy: -margin).integral) ?? image
  }

  private func paperPass(
    _ device: MTLDevice, _ width: Int, _ height: Int
  ) throws -> MTLRenderPassDescriptor {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    descriptor.storageMode = .private
    descriptor.usage = .renderTarget
    let pass = MTLRenderPassDescriptor()
    guard let color = pass.colorAttachments[0] else {
      throw ViewerError("Metal could not set the paper color.")
    }
    color.texture = device.makeTexture(descriptor: descriptor)
    color.loadAction = .clear
    color.clearColor = MTLClearColorMake(1, 1, 1, 1)
    color.storeAction = .store
    descriptor.pixelFormat = .depth32Float
    pass.depthAttachment.texture = device.makeTexture(descriptor: descriptor)
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 1
    pass.depthAttachment.storeAction = .dontCare
    guard color.texture != nil, pass.depthAttachment.texture != nil else {
      throw ViewerError("There is not enough graphics memory to print the view.")
    }
    return pass
  }
}

final class PaperView: NSView {
  let image: CGImage

  init(image: CGImage) {
    self.image = image
    super.init(frame: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  }

  @available(*, unavailable)
  required init(coder: NSCoder) { fatalError() }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.interpolationQuality = .high
    context.draw(image, in: bounds)
  }

  func operation(title: String) -> NSPrintOperation {
    let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
    info.orientation = image.width > image.height ? .landscape : .portrait
    info.horizontalPagination = .fit
    info.verticalPagination = .fit
    info.isHorizontallyCentered = true
    info.isVerticallyCentered = true
    let operation = NSPrintOperation(view: self, printInfo: info)
    operation.jobTitle = title
    operation.printPanel.options.insert([.showsOrientation, .showsPaperSize, .showsPreview])
    return operation
  }
}

extension Session {
  func printModel() {
    guard let model = visibleModel, !preparingPrint,
      let window = NSApp.mainWindow
        ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })
    else { return }
    let scene = RenderScene(model: model, camera: camera, style: renderStyle)
    let size = viewportSize
    let title = url?.lastPathComponent ?? "Model"
    preparingPrint = true
    Task {
      defer { preparingPrint = false }
      do {
        let image = try await Task.detached(priority: .userInitiated) {
          try scene.paperImage(viewport: size)
        }.value
        guard window.isVisible else { return }
        let operation = PaperView(image: image).operation(title: title)
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
      } catch {
        await NSAlert(error: error).beginSheetModal(for: window)
      }
    }
  }
}
