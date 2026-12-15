import SwiftUI

struct ViewerWindow: View {
  @Bindable var session: Session
  @State private var targeted = false

  var body: some View {
    ZStack {
      if let model = session.model {
        Viewport(model: model, camera: $session.camera, edges: session.edges, grid: session.grid)
          .overlay(alignment: .topTrailing) {
            Compass(camera: session.camera).padding(18).allowsHitTesting(false)
          }
          .overlay(alignment: .bottom) { information(model.mesh) }
      } else if session.url == nil {
        Welcome(session: session)
      } else if !session.loading {
        ContentUnavailableView {
          Label("Cannot Display Model", systemImage: "cube.transparent")
        } description: {
          Text(session.message ?? "").textSelection(.enabled).lineLimit(10)
        } actions: {
          Button("Try Again", action: session.reload)
          Button("Open Another Model…", action: session.chooseFile)
        }
      }
      if session.loading && session.mesh == nil {
        HStack(spacing: 12) {
          ProgressView().controlSize(.small)
          Text("Loading model…")
          Button("Cancel", action: session.cancel)
        }.padding(12).background(.regularMaterial, in: Capsule())
      } else if let message = session.message, session.mesh != nil {
        HStack(alignment: .top) {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
          VStack(alignment: .leading) {
            Text(session.failed ? "Reload failed. Showing the previous model." : "OpenSCAD warning")
              .bold()
            ScrollView { Text(message).textSelection(.enabled) }.frame(maxHeight: 74)
          }
          Button("Dismiss", systemImage: "xmark") { session.message = nil }.labelStyle(.iconOnly)
        }.padding().frame(maxWidth: 480).background(
          .regularMaterial, in: RoundedRectangle(cornerRadius: 16)
        )
        .frame(maxHeight: .infinity, alignment: .top).padding()
      }
    }
    .frame(minWidth: 580, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
    .overlay {
      if targeted {
        RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor, lineWidth: 3).padding(10)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      guard let file = urls.first, file.isFileURL else { return false }
      return session.open(file)
    } isTargeted: {
      targeted = $0
    }
    .onGeometryChange(for: CGSize.self) {
      $0.size
    } action: {
      session.viewportSize = $0
    }
    .navigationTitle(session.url?.lastPathComponent ?? "OpenSCAD Viewer")
    .toolbar {
      if session.url != nil {
        ToolbarItemGroup(placement: .navigation) {
          Button("Open", systemImage: "folder", action: session.chooseFile).help(
            "Open a model (⌘O)")
          reloadButton
          if session.loading && session.mesh != nil {
            Button(action: session.cancel) {
              ProgressView().controlSize(.small).frame(width: 16, height: 16)
            }
            .accessibilityLabel("Cancel reload").help("Updating model. Cancel (⌘.)")
          }
        }
      }
      if session.isSCAD {
        ToolbarItem(placement: .principal) {
          Picker("Model", selection: Binding(get: { session.mode }, set: session.select)) {
            ForEach(ModelMode.allCases, id: \.self) { mode in
              Text(mode.rawValue).tag(mode)
            }
          }
          .pickerStyle(.segmented).labelsHidden()
          .help("Preview shows colors and reference parts. Solid shows the final geometry.")
        }
      }
      if session.mesh != nil {
        ToolbarItemGroup {
          Menu("Camera", systemImage: "cube") { Presets(session: session) }
            .help("Standard views")
          Button("Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") {
            session.camera.fit(session.mesh)
          }
          .help("Fit model (⌘0)")
          Menu("Display", systemImage: "slider.horizontal.3") { DisplayOptions(session: session) }
            .help("Projection, edges and grid")
        }
      }
    }
  }

  private var reloadButton: some View {
    let pending = session.needsReload
    return Button(action: session.reload) {
      HStack(spacing: 5) {
        Image(systemName: "arrow.clockwise")
        Text("Reload")
      }
      .fixedSize()
      .foregroundStyle(pending ? Color.accentColor : Color.primary)
      .overlay(alignment: .topTrailing) {
        if pending {
          Circle().fill(Color.accentColor).frame(width: 6, height: 6).offset(x: 6, y: -2)
        }
      }
    }
    .accessibilityLabel("Reload")
    .accessibilityValue(pending ? "Refresh needed" : "")
    .help(pending ? "Model changed. Reload from disk (⌘R)" : "Reload from disk (⌘R)")
  }

  private func information(_ mesh: Mesh) -> some View {
    HStack(spacing: 14) {
      Label(
        [mesh.size.x, mesh.size.y, mesh.size.z].map {
          $0.formatted(.number.precision(.fractionLength(0...2)))
        }.joined(separator: " × ") + " mm", systemImage: "ruler")
      Divider().frame(height: 13)
      Text(
        mesh.vertices.count == 3
          ? "1 triangle" : "\( (mesh.vertices.count / 3).formatted() ) triangles")
      Divider().frame(height: 13)
      Text(session.camera.perspective ? "Perspective" : "Orthographic")
    }
    .font(.callout).monospacedDigit()
    .padding(.horizontal, 16).padding(.vertical, 9)
    .background(.regularMaterial, in: Capsule()).shadow(
      color: .black.opacity(0.08), radius: 8, y: 2
    )
    .help(
      (session.cached ? "Loaded from cache. " : "")
        + "Drag to orbit. Shift-drag or Control-drag to pan. Pinch or scroll to zoom. Double-click to fit."
    )
    .padding(.bottom, 18)
  }
}

private struct Compass: View {
  var camera: Camera
  var body: some View {
    Canvas { context, _ in
      let origin = CGPoint(x: 46, y: 46)
      let colors: [Color] = [.red, .green, .blue]
      for index in (0..<3).sorted(by: { camera.basis[$0].z < camera.basis[$1].z }) {
        let axis = camera.basis[index]
        let tip = CGPoint(x: 46 + CGFloat(axis.x) * 32, y: 46 - CGFloat(axis.y) * 32)
        var path = Path()
        path.move(to: origin)
        path.addLine(to: tip)
        context.stroke(path, with: .color(colors[index]), lineWidth: 2)
        context.fill(
          Path(ellipseIn: CGRect(x: tip.x - 9, y: tip.y - 9, width: 18, height: 18)),
          with: .color(colors[index]))
        context.draw(
          Text(["X", "Y", "Z"][index]).font(.system(size: 10, weight: .bold)).foregroundColor(
            .white), at: tip)
      }
    }.frame(width: 92, height: 92).accessibilityLabel("Model orientation")
  }
}

private struct Welcome: View {
  let session: Session
  var body: some View {
    VStack(spacing: 0) {
      Image(nsImage: NSApplication.shared.applicationIconImage)
        .resizable().frame(width: 132, height: 132).padding(.bottom, 10)
      Text("Open a model").font(.system(size: 29, weight: .semibold))
      Text("Drop a SCAD or STL file here.").font(.title3).foregroundStyle(.secondary).padding(
        .top, 7)
      HStack(spacing: 10) {
        Button("Open Model…", action: session.chooseFile)
          .buttonStyle(.borderedProminent).controlSize(.large)
        if !session.recent.isEmpty {
          Menu("Recent") {
            ForEach(session.recent, id: \.self) { url in
              Button(url.lastPathComponent) { session.open(url) }
            }
          }.fixedSize().controlSize(.large)
        }
      }.padding(.top, 24)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      Canvas { context, size in
        for column in stride(from: 0, to: size.width, by: 22) {
          for row in stride(from: 0, to: size.height, by: 22) {
            context.fill(
              Path(ellipseIn: CGRect(x: column, y: row, width: 1.5, height: 1.5)), with: .foreground
            )
          }
        }
      }.opacity(0.13).mask(
        RadialGradient(colors: [.clear, .black], center: .center, startRadius: 125, endRadius: 320))
    }
  }
}
