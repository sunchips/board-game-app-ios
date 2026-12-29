import SwiftUI

extension View {
    /// Asks before signing out with games that haven't been uploaded.
    func signOutWarning(isPresented: Binding<Bool>) -> some View {
        modifier(SignOutWarning(isPresented: isPresented))
    }
}

private struct SignOutWarning: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(AuthStore.self) private var auth

    func body(content: Content) -> some View {
        content.alert("Sign out with games not uploaded?", isPresented: $isPresented) {
            Button("Sign Out", role: .destructive) { auth.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Games not uploaded yet: \(auth.pendingGames.games.count). They stay on this device and upload the next time you sign in here with the same account.")
        }
    }
}
