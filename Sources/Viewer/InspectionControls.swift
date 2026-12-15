import SwiftUI

struct SectionBar: View {
  @Bindable var session: Session
  let mesh: Mesh
  let cut: SectionCut

  var body: some View {
    let limits = cut.axis.bounds(mesh)
    let range = min(limits.lowerBound, cut.position)...max(limits.upperBound, cut.position)
    let position = Binding<Float>(
      get: { session.section?.position ?? cut.position },
      set: { value in
        guard value.isFinite else { return }
        session.section?.position = min(max(value, limits.lowerBound), limits.upperBound)
      })
    HStack(spacing: 12) {
      Picker("Cut axis", selection: Binding(get: { cut.axis }, set: session.setAxis)) {
        ForEach(CutAxis.allCases, id: \.self) { axis in
          Text(axis.title).tag(axis)
        }
      }.pickerStyle(.segmented).labelsHidden().frame(width: 106)
      Button("Flip section", systemImage: "arrow.left.arrow.right") {
        session.section?.flipped.toggle()
      }
      .help("Show the other side")
      if range.lowerBound < range.upperBound {
        Slider(value: position, in: range).frame(minWidth: 90, maxWidth: 180)
          .accessibilityLabel("Section position in millimeters")
      }
      HStack(spacing: 4) {
        TextField("Position", value: position, format: .number.precision(.fractionLength(0...2)))
          .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 68)
        Text("mm").foregroundStyle(.secondary)
      }
      Divider().frame(height: 16)
      Button("Close section", systemImage: "xmark", action: session.toggleSection)
        .help("Close section (⌘K)")
    }
    .buttonStyle(.borderless).labelStyle(.iconOnly)
    .padding(.horizontal, 16).padding(.vertical, 10)
    .background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.09), radius: 8)
  }
}

struct LayerPanel: View {
  @Bindable var session: Session
  let mesh: Mesh

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Layers").font(.headline)
        Spacer()
        Button("Reset") { session.layers = LayerSettings() }.buttonStyle(.link)
      }
      Text("Grouped by original opacity. Hold H to hide the most transparent layer.")
        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
      Divider()
      ScrollView {
        VStack(spacing: 10) {
          ForEach(mesh.layerRanges.reversed(), id: \.lowerBound) { range in
            row(mesh.layerAlpha(range))
          }
        }.padding(.vertical, 2)
      }.frame(height: min(286, CGFloat(mesh.layerRanges.count) * 27))
    }
    .padding(18).frame(width: 332)
  }

  private func row(_ alpha: UInt8) -> some View {
    let hidden = session.layers.hidden.contains(alpha)
    let name = alpha == 255 ? "Opaque" : "\(Int((Double(alpha) / 2.55).rounded()))% layer"
    let opacity = Binding<Float>(
      get: { session.layers.value(alpha) },
      set: { session.layers.opacity[alpha] = $0 })
    return HStack(spacing: 10) {
      Button(hidden ? "Show \(name)" : "Hide \(name)", systemImage: hidden ? "eye.slash" : "eye") {
        if hidden {
          session.layers.hidden.remove(alpha)
        } else {
          session.layers.hidden.insert(alpha)
        }
      }.buttonStyle(.borderless).labelStyle(.iconOnly).frame(width: 20)
      Text(name).frame(width: 72, alignment: .leading)
      Slider(value: opacity, in: 0...1).disabled(hidden).accessibilityLabel("\(name) opacity")
      Text(opacity.wrappedValue, format: .percent.precision(.fractionLength(0)))
        .monospacedDigit().frame(width: 42, alignment: .trailing)
    }
  }
}

struct InspectionTools: ToolbarContent {
  @Bindable var session: Session
  let labels: ToolbarLabelStyle
  @State private var layersOpen = false

  var body: some ToolbarContent {
    ToolbarItemGroup {
      Toggle(
        "Section", systemImage: "cube.transparent",
        isOn: Binding(get: { session.section != nil }, set: { _ in session.toggleSection() })
      )
      .toggleStyle(.button).labelStyle(labels).help("Section cut (⌘K)")
      if let mesh = session.visibleModel?.mesh, !mesh.layers.isEmpty {
        Button("Layers", systemImage: "square.3.layers.3d") { layersOpen.toggle() }
          .labelStyle(labels).help("Layer visibility and opacity")
          .popover(isPresented: $layersOpen, arrowEdge: .bottom) {
            LayerPanel(session: session, mesh: mesh)
          }
      }
      Menu("Compare", systemImage: "rectangle.split.2x1") {
        CompareCommands(session: session)
      }
      .labelStyle(labels).help("Compare renders. Hold Space to switch.")
    }
  }
}

struct CompareCommands: View {
  @Bindable var session: Session
  var body: some View {
    Toggle(session.pinned ? "Show Reference" : "Show Previous Render", isOn: $session.compare)
      .disabled(session.reference == nil)
    Button(session.pinned ? "Unpin Reference" : "Pin as Reference", action: session.togglePin)
  }
}
