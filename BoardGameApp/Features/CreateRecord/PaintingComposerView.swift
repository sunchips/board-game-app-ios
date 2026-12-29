import SwiftUI

struct PaintingComposerView: View {
    let paintingNumber: Int
    @Binding var integers: [String: Int]
    @Binding var booleans: [String: Bool]

    enum SwatchColor: String, CaseIterable, Identifiable {
        case red, yellow, green, blue, purple
        var id: String { rawValue }

        var displayColor: Color {
            switch self {
            case .red: .red
            case .yellow: .yellow
            case .green: .green
            case .blue: .blue
            case .purple: .purple
            }
        }
    }

    enum Element: String, CaseIterable, Identifiable {
        case hue, shape, texture, tone
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var icon: String {
            switch self {
            case .hue: "paintpalette"
            case .shape: "pentagon"
            case .texture: "circle.grid.cross"
            case .tone: "circle.lefthalf.filled"
            }
        }
    }

    enum SilverBonus: String, CaseIterable, Identifiable {
        case hue, shape, texture, tone
        var id: String { rawValue }
        var label: String { "Silver/\(rawValue.capitalized)" }
        var element: Element {
            switch self {
            case .hue: .hue
            case .shape: .shape
            case .texture: .texture
            case .tone: .tone
            }
        }
    }

    private var composition: PaintingComposition {
        PaintingComposition(paintingNumber: paintingNumber, integers: integers, booleans: booleans)
    }

    var body: some View {
        if composition.showsSavedTotals {
            Text("The totals below are from the saved record. Choosing cards here replaces them.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        VStack(spacing: 0) {
            ForEach(SwatchColor.allCases) { color in
                swatchRow(color: color)
                if color != .purple {
                    Divider()
                }
            }
        }
        .padding(.vertical, 4)

        elementSummary
    }

    @ViewBuilder
    private func swatchRow(color: SwatchColor) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color.displayColor)
                .frame(width: 20, height: 20)

            Picker("", selection: elementBinding(color: color, slot: 1)) {
                Text("—").tag("")
                ForEach(Element.allCases) { e in
                    Label(e.label, systemImage: e.icon).tag(e.rawValue)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)

            Picker("", selection: elementBinding(color: color, slot: 2)) {
                Text("—").tag("")
                ForEach(Element.allCases) { e in
                    Label(e.label, systemImage: e.icon).tag(e.rawValue)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)

            silverBonusMenu(color: color)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func silverBonusMenu(color: SwatchColor) -> some View {
        let activeCount = SilverBonus.allCases.filter { bonus in
            composition.silver(color, bonus: bonus)
        }.count

        Menu {
            ForEach(SilverBonus.allCases) { bonus in
                Toggle(bonus.label, isOn: silverBinding(color: color, bonus: bonus))
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "star.fill")
                    .foregroundStyle(.gray)
                    .font(.caption)
                if activeCount > 0 {
                    Text("\(activeCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 36)
        }
    }

    private var elementSummary: some View {
        HStack {
            ForEach(Element.allCases) { element in
                Label("\(composition.storedCount(element))", systemImage: element.icon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Label("\(composition.storedSilver)", systemImage: "star.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bindings

    private func elementBinding(color: SwatchColor, slot: Int) -> Binding<String> {
        Binding(
            get: { composition.element(color, slot: slot)?.rawValue ?? "" },
            set: { newValue in
                var updated = composition
                updated.setElement(Element(rawValue: newValue), color: color, slot: slot)
                store(updated)
            }
        )
    }

    private func silverBinding(color: SwatchColor, bonus: SilverBonus) -> Binding<Bool> {
        Binding(
            get: { composition.silver(color, bonus: bonus) },
            set: { newValue in
                var updated = composition
                updated.setSilver(newValue, color: color, bonus: bonus)
                store(updated)
            }
        )
    }

    private func store(_ updated: PaintingComposition) {
        integers = updated.integers
        booleans = updated.booleans
    }
}
