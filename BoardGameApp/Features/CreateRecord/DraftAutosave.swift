import SwiftUI

extension View {
    /// Keeps `model` on disk while it is being filled in: shortly after each
    /// change, and right away when the form or the app goes away.
    func autosavesDraft(_ model: CreateRecordViewModel, in store: DraftStore) -> some View {
        modifier(DraftAutosave(model: model, store: store))
    }
}

private struct DraftAutosave: ViewModifier {
    let model: CreateRecordViewModel
    let store: DraftStore
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: model.savedDraft) {
                // Restarted by every change, so this waits for a pause in typing.
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                store.save(model)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { store.save(model) }
            }
            .onDisappear { store.save(model) }
    }
}
