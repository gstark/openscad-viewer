import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class DefaultAppOffer {
  private let preferences: UserDefaults
  private let viewer: Bundle
  private let register: (URL, UTType) async throws -> Void
  private let optOutKey = "skipSCADDefaultAppOffer"
  private var checked = false
  private var contentType: UTType?
  var isPresented = false
  var failure: String?

  init(
    preferences: UserDefaults = .standard, viewer: Bundle = .main,
    register: @escaping (URL, UTType) async throws -> Void = {
      try await NSWorkspace.shared.setDefaultApplication(at: $0, toOpen: $1)
    }
  ) {
    self.preferences = preferences
    self.viewer = viewer
    self.register = register
  }

  func check(
    handler: (UTType) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
  ) {
    guard !checked else { return }
    checked = true
    guard !preferences.bool(forKey: optOutKey), viewer.bundleURL.pathExtension == "app",
      let identifier = viewer.bundleIdentifier,
      let type = UTType(filenameExtension: "scad"), type.preferredFilenameExtension == "scad"
    else { return }
    if let current = handler(type) {
      if current == viewer.bundleURL || Bundle(url: current)?.bundleIdentifier == identifier {
        return
      }
    }
    contentType = type
    isPresented = true
  }

  func stopAsking() {
    preferences.set(true, forKey: optOutKey)
  }

  func makeDefault() async {
    guard let contentType else { return }
    do {
      try await register(viewer.bundleURL, contentType)
    } catch CocoaError.userCancelled {
      return
    } catch {
      failure = error.localizedDescription
    }
  }
}

struct DefaultAppPrompt: ViewModifier {
  @Bindable var offer: DefaultAppOffer

  func body(content: Content) -> some View {
    content
      .onAppear { offer.check() }
      .alert("Make OpenSCAD Viewer the default for .scad files?", isPresented: $offer.isPresented) {
        Button("Make Default") { Task { await offer.makeDefault() } }
        Button("Don’t Ask Again") { offer.stopAsking() }
        Button("Not Now", role: .cancel) {}
      } message: {
        Text("When you double-click a .scad file in Finder, it will open in OpenSCAD Viewer.")
      }
      .alert(
        "Could Not Change the Default App",
        isPresented: Binding(get: { offer.failure != nil }, set: { if !$0 { offer.failure = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(offer.failure ?? "")
      }
  }
}
