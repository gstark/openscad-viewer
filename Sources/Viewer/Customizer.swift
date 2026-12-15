import Foundation

// Only offer discrete choices from the main file's Customizer header.
struct Customizer: Sendable, Equatable {
  struct Option: Identifiable, Equatable {
    let id: String
    let label: String
  }

  struct Field: Identifiable, Equatable {
    let id: String
    let initial: String
    let options: [Option]

    var title: String {
      id == "view_mode" ? "View" : id.replacingOccurrences(of: "_", with: " ").capitalized
    }

    var isToggle: Bool { initial == "true" || initial == "false" }
  }

  private(set) var fields: [Field] = []
  private(set) var overrides: [String: String] = [:]

  init() {}

  init(source: String, keeping selections: [String: String] = [:]) {
    var hidden = false
    var inComment = false
    var header = source[...]
    while !header.isEmpty {
      let line = header.prefix { !$0.isNewline }
      header = header[line.endIndex...].drop(while: \.isNewline)
      let text = line.trimmingCharacters(in: .whitespaces)
      if inComment {
        inComment = !text.contains("*/")
        continue
      }
      if text.hasPrefix("/*") {
        inComment = !text.contains("*/")
        if let group = text.wholeMatch(of: #/\/\*\s*\[([^\]]+)\]\s*\*\//#) {
          hidden = group.1.trimmingCharacters(in: .whitespaces) == "Hidden"
        }
        continue
      }
      guard !text.hasPrefix("//") else { continue }
      if text.prefix(while: { $0 != "/" && $0 != "\"" }).contains("{") { break }
      guard !hidden, let field = Self.field(text),
        !fields.contains(where: { $0.id == field.id })
      else { continue }
      fields.append(field)
    }
    restore(selections)
  }

  func value(for field: Field) -> String { overrides[field.id] ?? field.initial }

  mutating func select(_ field: Field, value: String) {
    guard field.options.contains(where: { $0.id == value }) else { return }
    overrides[field.id] = value == field.initial ? nil : value
  }

  mutating func restore(_ selections: [String: String]) {
    overrides.removeAll()
    for field in fields {
      if let value = selections[field.id] { select(field, value: value) }
    }
  }

  // Store literal values, never arbitrary expressions from a comment.
  private static func field(_ text: String) -> Field? {
    guard
      let assignment = text.wholeMatch(
        of:
          #/([a-zA-Z_][a-zA-Z_0-9]*)\s*=\s*("[^"\\]*"|true|false|[-+.0-9eE]+)\s*;\s*(?:\/\/(.*))?/#)
    else { return nil }
    let name = String(assignment.1)
    let literal = String(assignment.2)
    if literal == "true" || literal == "false" {
      return Field(
        id: name, initial: literal,
        options: [Option(id: "true", label: "On"), Option(id: "false", label: "Off")])
    }
    guard let list = assignment.3?.wholeMatch(of: #/\s*\[([^\]]+)\]\s*/#),
      list.1.contains(",")
    else { return nil }
    let string = literal.hasPrefix("\"")
    func expression(_ raw: String) -> String? {
      if string {
        guard !raw.contains("\""), !raw.contains("\\"), !raw.contains("\0") else { return nil }
        return "\"\(raw)\""
      }
      guard let number = Double(raw), number.isFinite else { return nil }
      return String(number)
    }
    guard let initial = expression(string ? String(literal.dropFirst().dropLast()) : literal)
    else { return nil }
    var options: [Option] = []
    for item in list.1.split(separator: ",") {
      let parts = item.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
      guard let value = expression(parts[0]), !options.contains(where: { $0.id == value })
      else { continue }
      options.append(Option(id: value, label: parts.last ?? parts[0]))
    }
    guard options.count > 1, options.contains(where: { $0.id == initial }) else { return nil }
    return Field(id: name, initial: initial, options: options)
  }
}
