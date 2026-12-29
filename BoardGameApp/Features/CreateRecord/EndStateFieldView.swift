import SwiftUI

struct EndStateFieldView: View {
    let field: EndStateField
    @Binding var integers: [String: Int]
    @Binding var booleans: [String: Bool]

    var body: some View {
        switch field {
        case let .integer(key, label, min, max, _):
            let entry = IntegerEntry(min: min, max: max)
            IntegerFieldRow(
                label: label,
                entry: entry,
                value: Binding(
                    get: { integers[key] ?? entry.emptyValue },
                    set: { integers[key] = $0 },
                ),
            )
        case let .boolean(key, label, _):
            Toggle(
                label,
                isOn: Binding(
                    get: { booleans[key] ?? false },
                    set: { booleans[key] = $0 },
                ),
            )
        }
    }
}
