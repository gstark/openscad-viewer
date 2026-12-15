import SwiftUI

struct CustomizerPanel: View {
  let session: Session

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Customizer").font(.headline)
        Spacer()
        Button("Reset", action: session.resetChoices)
          .buttonStyle(.link)
          .disabled(session.customizer.overrides.isEmpty)
          .help("Restore the file’s preview defaults")
      }
      Divider()
      ViewThatFits(in: .vertical) {
        controls.fixedSize(horizontal: false, vertical: true)
        ScrollView { controls }
      }
      .frame(maxHeight: 320)
    }
    .padding(16)
    .frame(width: 308)
    .labelStyle(.titleAndIcon)
  }

  private var controls: some View {
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
      ForEach(session.customizer.fields) { field in
        GridRow {
          Text(field.title).lineLimit(2).help(field.id)
          if field.isToggle {
            Toggle(
              field.title,
              isOn: Binding(
                get: { session.customizer.value(for: field) == "true" },
                set: { session.choose(field, value: String($0)) })
            )
            .toggleStyle(.switch).controlSize(.small).labelsHidden()
          } else {
            Picker(
              field.title,
              selection: Binding(
                get: { session.customizer.value(for: field) },
                set: { session.choose(field, value: $0) })
            ) {
              ForEach(field.options) { option in
                Text(option.label).tag(option.id)
              }
            }
            .pickerStyle(.menu).labelsHidden()
            .frame(maxWidth: .infinity, alignment: .trailing)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
