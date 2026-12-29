import SwiftUI

extension View {
    /// Shows `message` in an alert whenever it's non-nil, and resets it to nil
    /// on dismissal so the same failure can be reported again.
    func mutationErrorAlert(_ title: LocalizedStringKey, message: Binding<String?>) -> some View {
        alert(
            title,
            isPresented: Binding(
                get: { message.wrappedValue != nil },
                set: { if !$0 { message.wrappedValue = nil } },
            ),
            presenting: message.wrappedValue,
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { text in
            Text(text)
        }
    }
}
