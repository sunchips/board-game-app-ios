import SwiftUI

/// The games that aren't on the server yet, for the top of the Records list.
/// `game` is the list's filter. Pair with `pendingGameEditor` on the screen.
struct PendingGamesSection: View {
    let game: String?
    @Binding var editing: PendingGame?
    @Environment(PendingGamesStore.self) private var pendingGames

    var body: some View {
        let visible = pendingGames.games(of: game)
        if !visible.isEmpty {
            Section("Not uploaded yet") {
                ForEach(visible) { pending in
                    PendingGameRow(pending: pending, editing: $editing)
                }
            }
        }
    }
}

extension PendingGamesStore {
    /// Newest first, like the records they are shown with. Nil means every game.
    func games(of slug: String?) -> [PendingGame] {
        games.reversed().filter { slug == nil || $0.draft.game == slug }
    }
}

extension View {
    /// Presents the edit form for `editing`. Belongs on the screen, not the row,
    /// because the row goes away as soon as the edited game is uploaded.
    func pendingGameEditor(_ editing: Binding<PendingGame?>) -> some View {
        modifier(PendingGameEditor(editing: editing))
    }
}

private struct PendingGameEditor: ViewModifier {
    @Binding var editing: PendingGame?
    @Environment(PendingGamesStore.self) private var pendingGames

    func body(content: Content) -> some View {
        content.sheet(item: $editing, onDismiss: { pendingGames.endEditing() }) { pending in
            if let definition = GameCatalog.find(slug: pending.draft.game) {
                NavigationStack {
                    CreateRecordView(game: definition, pending: pending)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { editing = nil }
                            }
                        }
                }
            }
        }
    }
}

private struct PendingGameRow: View {
    let pending: PendingGame
    @Binding var editing: PendingGame?
    @Environment(PendingGamesStore.self) private var pendingGames
    @State private var confirmingDelete = false

    private var isUploading: Bool { pendingGames.uploadingID == pending.id }
    private var canEdit: Bool { !isUploading && GameCatalog.find(slug: pending.draft.game) != nil }

    var body: some View {
        Button(action: edit) {
            VStack(alignment: .leading, spacing: 6) {
                RecordRow(record: pending.preview)
                status.font(.caption)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canEdit)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { actions }
        .contextMenu { actions }
        .confirmationDialog(
            "Delete this game?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible,
        ) {
            Button("Delete", role: .destructive) { pendingGames.delete(pending.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pending.wasAttempted
                ? "It hasn't been confirmed by the server. If it did arrive, it shows up in your records, where you can delete it."
                : "It hasn't been uploaded, so this is the only copy.")
        }
    }

    @ViewBuilder
    private var status: some View {
        if isUploading {
            Label("Uploading…", systemImage: "arrow.up.circle")
                .foregroundStyle(.secondary)
        } else if let rejection = pending.rejection {
            Label("Not accepted, tap to fix: \(rejection)", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        } else {
            Label("Waiting to upload", systemImage: "clock.arrow.circlepath")
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if !isUploading {
            // No destructive role: that would remove the row before the user confirms.
            Button { confirmingDelete = true } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
            Button {
                Task { await pendingGames.retry(pending.id) }
            } label: {
                Label("Upload Now", systemImage: "arrow.up.circle")
            }
            .tint(.blue)
        }
    }

    private func edit() {
        guard pendingGames.beginEditing(pending.id) else { return }
        editing = pending
    }
}
