import SwiftUI

extension View {
    /// Confirms, runs and reports account deletion when `isRequested` turns true.
    func accountDeletion(isRequested: Binding<Bool>) -> some View {
        modifier(AccountDeletionModifier(isRequested: isRequested))
    }
}

private struct AccountDeletionModifier: ViewModifier {
    @Binding var isRequested: Bool

    @Environment(AuthStore.self) private var auth
    @State private var flow = AccountDeletionFlow()

    func body(content: Content) -> some View {
        content
            .disabled(flow.isDeleting)
            .overlay {
                if flow.isDeleting {
                    ProgressView("Deleting account…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .alert("Delete your account?", isPresented: $isRequested) {
                Button("Delete Account", role: .destructive) { run(askingApple: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your account, all your game records and all your saved players. It can't be undone. Apple may ask you to confirm it's you.")
            }
            .alert("Delete without Apple?", isPresented: $flow.offersSkippingApple) {
                Button("Delete Account", role: .destructive) { run(askingApple: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Nothing has been deleted yet. You can still delete your account, but you'll have to remove this app from Sign in with Apple yourself in Settings.")
            }
            .alert("Couldn't delete account", isPresented: showsError, presenting: flow.errorMessage) { _ in
                Button("OK", role: .cancel) {}
            } message: { message in
                Text(message)
            }
    }

    private var showsError: Binding<Bool> {
        Binding(
            get: { flow.errorMessage != nil },
            set: { if !$0 { flow.errorMessage = nil } },
        )
    }

    private func run(askingApple: Bool) {
        // Taken now: a request rejected during the deletion can end the session first.
        let userID = auth.session?.user.id
        Task {
            guard await flow.run(askingApple: askingApple) else { return }
            auth.finishAccountDeletion(of: userID)
        }
    }
}
