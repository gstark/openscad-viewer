import Foundation
import Testing

@testable import Viewer

private let assembly = """
  view_mode = "Ghost"; // [Ghost, Loaded, Exploded, Bare]
  wiring = "All"; // [All:All wires, Power, Control, Off]
  /* [Hidden] */
  if ($preview)
    cube([view_mode == "Exploded" ? 42 : 10, wiring == "Off" ? 1 : 5, 2]);
  else
    cube(3);
  """

@Test func discoverChoices() throws {
  let source = """
    // A comment with a brace { and a fake choice.
    /*
    commented = "A"; // [A,B]
    */
    /* [Assembly] */
    \(assembly)
    hidden = true;
    /* [Options] */
    spacing = 1; // [0.5:Small, 1:Regular, 1.5:Large]
    motor_enabled = false;
    radius = 4; // [0:1:10]
    label = "sample";
    module part() {
      nested = "A"; // [A,B]
    }
    """
  var choices = Customizer(source: source)
  #expect(choices.fields.map(\.title) == ["View", "Wiring", "Spacing", "Motor Enabled"])
  let view = try #require(choices.fields.first)
  #expect(choices.value(for: view) == "\"Ghost\"")
  #expect(view.options.map(\.label) == ["Ghost", "Loaded", "Exploded", "Bare"])
  let wire = try #require(choices.fields.first { $0.id == "wiring" })
  #expect(wire.options.first?.label == "All wires")
  #expect(choices.value(for: wire) == "\"All\"")
  let spacing = try #require(choices.fields.first { $0.id == "spacing" })
  #expect(spacing.options.map(\.id) == ["0.5", "1.0", "1.5"])
  let toggle = try #require(choices.fields.last)
  #expect(toggle.isToggle)
  choices.select(toggle, value: "true")
  choices.select(view, value: "arbitrary()")
  #expect(choices.overrides == ["motor_enabled": "true"])
  choices.select(toggle, value: "false")
  #expect(choices.overrides.isEmpty)
}

@Test func reconcileChoices() throws {
  var choices = Customizer(source: assembly)
  for (field, option) in zip(choices.fields, ["\"Exploded\"", "\"Off\""]) {
    choices.select(field, value: option)
  }
  #expect(choices.overrides.count == 2)
  let edited = assembly.replacingOccurrences(of: ", Exploded", with: "")
  let updated = Customizer(source: edited, keeping: choices.overrides)
  #expect(updated.overrides == ["wiring": "\"Off\""])
  let changedDefault = edited.replacingOccurrences(of: "\"All\"", with: "\"Off\"")
  #expect(Customizer(source: changedDefault, keeping: choices.overrides).overrides.isEmpty)
}

@Test(.enabled(if: Loader().executable != nil))
func customizerLiterals() async throws {
  let source = """
    width = 3; // [3:Small, 7.5:Large]
    tall = false;
    label = "Black"; // [Black, Warm White:White]
    cube([width, tall ? 10 : 1, label == "Warm White" ? 6 : 2]);
    """
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".scad")
  defer { try? FileManager.default.removeItem(at: file) }
  try source.write(to: file, atomically: true, encoding: .utf8)
  var choices = Customizer(source: source)
  for field in choices.fields {
    let value = try #require(field.options.first { $0.id != field.initial })
    choices.select(field, value: value.id)
  }
  let result = try await Loader(customizer: choices).load(file)
  #expect(result.mesh.size == [7.5, 10, 6])
  let solid = try await Loader(mode: .solid, customizer: choices).load(file)
  #expect(solid.mesh.size == [3, 1, 2])
}

@Test(.enabled(if: hasMetal && Loader().executable != nil))
@MainActor func failedChoiceKeepsPreview() async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".scad")
  defer { try? FileManager.default.removeItem(at: file) }
  let source = """
    style = "Good"; // [Good,Bad]
    assert(style == "Good");
    cube(5);
    """
  try source.write(to: file, atomically: true, encoding: .utf8)
  let session = Session()
  defer { session.close() }
  session.recent = [file]
  session.open(file)
  try await waitFor { !session.loading }
  let original = try #require(session.mesh)
  let style = try #require(session.customizer.fields.first)
  session.choose(style, value: "\"Bad\"")
  try await waitFor { !session.loading }
  #expect(session.failed)
  #expect(session.mesh?.id == original.id)
  #expect(session.customizer.value(for: style) == style.initial)
}

@Test(.enabled(if: hasMetal && Loader().executable != nil))
@MainActor func customizePreview() async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".scad")
  defer { try? FileManager.default.removeItem(at: file) }
  try assembly.write(to: file, atomically: true, encoding: .utf8)
  let session = Session()
  defer { session.close() }
  session.recent = [file]
  session.open(file)
  try await waitFor { !session.loading }
  #expect(session.mesh?.size == [10, 5, 2])
  session.camera.orbit([90, 230])
  let camera = session.camera
  let view = try #require(session.customizer.fields.first)
  let wiring = try #require(session.customizer.fields.last)
  session.choose(view, value: "\"Exploded\"")
  session.choose(wiring, value: "\"Off\"")
  try await waitFor { !session.loading }
  #expect(session.mesh?.size == [42, 1, 2])
  #expect(session.camera == camera)
  #expect(try String(contentsOf: file, encoding: .utf8) == assembly)
  session.select(.solid)
  try await waitFor { !session.loading }
  #expect(!session.hasChoices)
  #expect(session.mesh?.size == [3, 3, 3])
  session.select(.preview)
  try await waitFor { !session.loading }
  #expect(session.cached)
  #expect(session.mesh?.size == [42, 1, 2])
  session.resetChoices()
  try await waitFor { !session.loading }
  #expect(session.cached)
  #expect(session.mesh?.size == [10, 5, 2])
  session.choose(view, value: "\"Loaded\"")
  session.cancel()
  #expect(session.customizer.overrides.isEmpty)
  session.choose(view, value: "\"Exploded\"")
  try await waitFor { !session.loading }
  #expect(session.mesh?.size == [42, 5, 2])
  let edited = assembly.replacingOccurrences(of: "42", with: "51")
  try edited.write(to: file, atomically: true, encoding: .utf8)
  try await waitFor { session.mesh?.size.x == 51 }
  #expect(session.camera == camera)
  session.close()
  #expect(!session.hasChoices)
  #expect(session.customizer.overrides.isEmpty)
}
