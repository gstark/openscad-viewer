import SwiftUI

@main
struct ViewerApp: App {
  @State private var session = Session()
  @State private var defaultAppOffer = DefaultAppOffer()

  var body: some Scene {
    let hasModel = session.model != nil
    let canPrint = hasModel && !session.preparingPrint
    let sectionTitle = session.section == nil ? "Show Section" : "Hide Section"
    Window("OpenSCAD Viewer", id: "viewer") {
      ViewerWindow(session: session)
        .modifier(DefaultAppPrompt(offer: defaultAppOffer))
        .onOpenURL { session.open($0) }
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in
          session.close()
        }
        .onDisappear { session.close() }
    }
    .defaultSize(width: 1200, height: 720)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("Open…", action: session.chooseFile).keyboardShortcut("o")
        Menu("Open Recent") {
          ForEach(session.recent, id: \.self) { url in
            Button(url.lastPathComponent) { session.open(url) }
          }
          Divider()
          Button("Clear Menu") {
            NSDocumentController.shared.clearRecentDocuments(nil)
            session.recent = []
          }
        }.disabled(session.recent.isEmpty)
        Button("Reload", action: session.reload).keyboardShortcut("r").disabled(session.url == nil)
        Button("Cancel Load", action: session.cancel).keyboardShortcut(".").disabled(
          !session.loading)
        Button("Close Model", action: session.close).keyboardShortcut(
          "w", modifiers: [.command, .shift]
        )
        .disabled(session.url == nil)
      }
      CommandGroup(replacing: .printItem) {
        Button("Print…", action: session.printModel).keyboardShortcut("p")
          .disabled(!canPrint)
      }
      CommandGroup(after: .toolbar) {
        Group {
          Button("Fit Model") { session.camera.fit(session.visibleModel?.mesh) }.keyboardShortcut(
            "0")
          Button("Zoom In") { session.camera.magnify(by: 1.25) }.keyboardShortcut("=")
          Button("Zoom Out") { session.camera.magnify(by: 0.8) }.keyboardShortcut("-")
          Divider()
          Presets(session: session)
          Divider()
          DisplayOptions(session: session)
          Button(sectionTitle, action: session.toggleSection).keyboardShortcut("k")
          Divider()
          CompareCommands(session: session)
        }.disabled(!hasModel)
      }
    }
  }
}

struct Presets: View {
  let session: Session
  var body: some View {
    ForEach(Array(AnglePreset.allCases.enumerated()), id: \.offset) { index, preset in
      Button(preset.rawValue) { session.setView(preset) }
        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
    }
  }
}

struct DisplayOptions: View {
  @Bindable var session: Session
  var body: some View {
    Toggle("Perspective", isOn: $session.camera.perspective)
      .keyboardShortcut("p", modifiers: [.command, .shift])
    Toggle("Show Edges", isOn: $session.edges).keyboardShortcut("e")
    Toggle("Show Grid", isOn: $session.grid).keyboardShortcut("g")
  }
}
