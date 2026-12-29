import SwiftUI
import UIKit

/// One integer end-state value: a label, a field to type the number in, and
/// +/- buttons for small adjustments.
struct IntegerFieldRow: View {
    let label: String
    let entry: IntegerEntry
    @Binding var value: Int

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var fieldWidth: CGFloat = 64
    @ScaledMetric(relativeTo: .body) private var fieldHeight: CGFloat = 36

    var body: some View {
        // Large text sizes leave no room beside the label, so stack instead.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout())

        layout {
            Text(label)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            HStack {
                IntegerTextField(label: label, entry: entry, value: $value)
                    .frame(width: fieldWidth, height: fieldHeight)
                    .background(.quaternary, in: .rect(cornerRadius: 8))
                Stepper(label, value: $value, in: entry.range)
                    .labelsHidden()
                    .accessibilityValue("\(value)")
            }
            .fixedSize()
        }
    }
}

/// Number-pad text field. UIKit rather than `TextField` because its accessory
/// bar belongs to the field: SwiftUI keyboard toolbars add up when a form
/// shows many fields at once.
///
/// Every edit writes an in-range value to the binding straight away, so saving
/// while the field is focused keeps it. Only the visible text waits for editing
/// to end before it is clamped.
private struct IntegerTextField: UIViewRepresentable {
    let label: String
    let entry: IntegerEntry
    @Binding var value: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextField {
        let coordinator = context.coordinator
        let field = UITextField()
        field.delegate = coordinator
        field.addTarget(coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        field.text = String(value)
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textAlignment = .center
        field.keyboardType = .numberPad
        field.autocorrectionType = .no
        field.smartInsertDeleteType = .no
        // SwiftUI sets the size; long pasted text must not widen the row.
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.inputAccessoryView = makeAccessoryBar(for: field, coordinator: coordinator)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.currentValue = value
        field.placeholder = String(entry.emptyValue)
        field.accessibilityLabel = label
        field.accessibilityHint = "Enter a number from \(entry.range.lowerBound) to \(entry.range.upperBound)"

        // Mid-edit, leave text that already stands for the value alone (such as
        // an empty field for zero). The +/- buttons still replace it.
        let text = field.text ?? ""
        if field.isFirstResponder, entry.value(for: text) == value { return }
        if text != String(value) { field.text = String(value) }
    }

    private func makeAccessoryBar(for field: UITextField, coordinator: Coordinator) -> UIToolbar {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.autoresizingMask = .flexibleWidth
        var items: [UIBarButtonItem] = []
        if entry.allowsNegative {
            // The number pad has no minus key.
            coordinator.field = field
            let sign = UIBarButtonItem(
                title: "±", style: .plain,
                target: coordinator, action: #selector(Coordinator.toggleSign))
            sign.accessibilityLabel = "Change sign"
            items.append(sign)
        }
        items.append(UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil))
        items.append(UIBarButtonItem(
            barButtonSystemItem: .done,
            target: field, action: #selector(UIResponder.resignFirstResponder)))
        bar.items = items
        return bar
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: IntegerTextField
        /// Copy of the bound value. Editing can end because the player's row
        /// was deleted, when reading the binding is no longer safe.
        var currentValue: Int
        weak var field: UITextField?

        init(_ parent: IntegerTextField) {
            self.parent = parent
            currentValue = parent.value
        }

        @objc func textChanged(_ field: UITextField) {
            // Wait for an input method to finish composing.
            guard field.markedTextRange == nil else { return }
            let text = field.text ?? ""
            let cleaned = parent.entry.editingText(for: text)
            if cleaned != text { field.text = cleaned }

            let newValue = parent.entry.value(for: cleaned)
            guard newValue != currentValue else { return }
            currentValue = newValue
            parent.value = newValue
        }

        @objc func toggleSign() {
            guard let field else { return }
            field.text = parent.entry.togglingSign(of: field.text ?? "")
            textChanged(field)
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            // After the tap has placed the caret, or it would undo the selection.
            Task { @MainActor in
                guard field.isFirstResponder else { return }
                field.selectedTextRange = field.textRange(
                    from: field.beginningOfDocument, to: field.endOfDocument)
            }
        }

        func textField(
            _ field: UITextField,
            shouldChangeCharactersIn range: NSRange,
            replacementString string: String
        ) -> Bool {
            parent.entry.accepts(string)
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            field.text = String(currentValue)
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
        }
    }
}
