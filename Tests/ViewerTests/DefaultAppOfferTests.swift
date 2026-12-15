import AppKit
import Testing
import UniformTypeIdentifiers

@testable import Viewer

@MainActor
struct DefaultAppOfferTests {
  private let suite = "DefaultAppOfferTests.\(UUID())"
  private let preferences: UserDefaults
  private let viewer: Bundle

  init() throws {
    preferences = try #require(UserDefaults(suiteName: suite))
    // SwiftPM runs tests outside an app bundle. Use Finder as a stand-in for the viewer.
    viewer = try #require(Bundle(path: "/System/Library/CoreServices/Finder.app"))
  }

  @Test func alreadyDefault() {
    let offer = DefaultAppOffer(preferences: preferences, viewer: viewer)
    offer.check { _ in viewer.bundleURL }
    #expect(!offer.isPresented)
  }

  @Test func deferAndSuppress() throws {
    defer { preferences.removePersistentDomain(forName: suite) }
    let first = DefaultAppOffer(preferences: preferences, viewer: viewer)
    first.check { _ in nil }
    #expect(first.isPresented)
    first.isPresented = false
    first.check { _ in nil }
    #expect(!first.isPresented)

    let next = DefaultAppOffer(preferences: preferences, viewer: viewer)
    next.check { _ in URL(filePath: "/Applications/Other.app") }
    #expect(next.isPresented)
    next.stopAsking()
    let saved = try #require(UserDefaults(suiteName: suite))
    let later = DefaultAppOffer(preferences: saved, viewer: viewer)
    later.check { _ in nil }
    #expect(!later.isPresented)
  }

  @Test func registerOnlySCADOnAcceptance() async {
    var requests = [URL]()
    let offer = DefaultAppOffer(preferences: preferences, viewer: viewer) { url, type in
      #expect(type == UTType(filenameExtension: "scad"))
      requests.append(url)
    }
    offer.check { _ in nil }
    #expect(requests.isEmpty)
    await offer.makeDefault()
    #expect(requests == [viewer.bundleURL])
    #expect(offer.failure == nil)
  }

  @Test func registrationErrors() async {
    for code in [CocoaError.Code.userCancelled, .fileWriteNoPermission] {
      let offer = DefaultAppOffer(preferences: preferences, viewer: viewer) { _, _ in
        throw CocoaError(code)
      }
      offer.check { _ in nil }
      await offer.makeDefault()
      #expect((offer.failure == nil) == (code == .userCancelled))
    }
  }
}
