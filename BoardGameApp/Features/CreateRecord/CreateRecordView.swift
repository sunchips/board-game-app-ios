import SwiftUI

struct CreateRecordView: View {
    @State private var showingRoster = false
    @State private var earnedAchievements: [(playerName: String, achievement: GameAchievement)] = []
    @State private var showingAchievements = false
    @State private var showingResetConfirm = false
    @State private var showingQueuedNotice = false
    @State private var submittedDraft = SubmittedDraft()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeZone) private var timeZone
    @Environment(UserDataStore.self) private var userData
    @Environment(DraftStore.self) private var draftStore
    @Environment(PendingGamesStore.self) private var pendingGames

    let game: GameDefinition
    let editing: GameRecord?
    /// Edits live only as long as the edit sheet, so every way of closing it
    /// drops them and the next edit is seeded from the current record. Only
    /// new-session drafts are kept in `DraftStore`.
    @State private var editModel: CreateRecordViewModel?

    init(game: GameDefinition, editing: GameRecord? = nil) {
        self.game = game
        self.editing = editing
        _editModel = State(initialValue: editing.map { CreateRecordViewModel(game: game, editing: $0) })
    }

    /// Edit a game that is still waiting to be uploaded.
    init(game: GameDefinition, pending: PendingGame) {
        self.game = game
        self.editing = pending.preview
        _editModel = State(initialValue: CreateRecordViewModel(game: game, pending: pending))
    }

    private var isEditing: Bool { editing != nil }

    private var model: CreateRecordViewModel {
        // Once saved, keep rendering the saved draft: asking the store again
        // would silently re-create the draft that was just discarded.
        if let submitted = submittedDraft.model { return submitted }
        if let editModel { return editModel }
        return draftStore.draft(for: game)
    }

    var body: some View {
        Form {
            Section("Session") {
                DatePicker("Date", selection: Bindable(model).date, displayedComponents: .date)
                    // Rebuild on a time zone change so the picker keeps showing the saved day.
                    .id(timeZone.identifier)
                if let year = model.game.yearPublished {
                    LabeledContent("Year Published", value: "\(year)")
                }
            }

            Section("Players") {
                ForEach(Bindable(model).players) { $entry in
                    PlayerEditorView(entry: $entry, game: model.game)
                }
                .onDelete { model.removePlayer(at: $0) }

                if let me = userData.players.first(where: \.isSelf),
                   !model.hasSelf, !model.pickedSavedPlayerIDs.contains(me.id) {
                    Button {
                        model.addPlayers(from: [me])
                    } label: {
                        Label("Add Me", systemImage: "person.crop.circle.badge.plus")
                    }
                }

                Button {
                    showingRoster = true
                } label: {
                    Label("Pick from Roster", systemImage: "person.2.circle.fill")
                }

                Button {
                    model.addPlayer()
                } label: {
                    Label("Add Player Manually", systemImage: "plus.circle.fill")
                }
            }

            let variantChoices = model.game.variantChoices(including: model.selectedVariants)
            if !variantChoices.isEmpty {
                Section {
                    ForEach(variantChoices, id: \.self) { variant in
                        Toggle(isOn: Binding(
                            get: { model.selectedVariants.contains(variant) },
                            set: { on in
                                if on { model.selectedVariants.insert(variant) } else { model.selectedVariants.remove(variant) }
                            },
                        )) {
                            Text(variant.replacingOccurrences(of: "-", with: " ").capitalized)
                        }
                        .disabled(!model.selectedVariants.contains(variant) && model.game.requiredVariantCount != nil && model.selectedVariants.count >= model.game.requiredVariantCount!)
                    }
                } header: {
                    if let count = model.game.requiredVariantCount {
                        Text("Scoring Criteria (\(model.selectedVariants.count)/\(count))")
                    } else {
                        Text("Variants")
                    }
                }
            }

            if model.game.isCooperative && !model.game.endStateFields.isEmpty {
                Section("Team Result") {
                    ForEach(model.game.endStateFields, id: \.key) { field in
                        EndStateFieldView(field: field, integers: Bindable(model).teamIntegers, booleans: Bindable(model).teamBooleans)
                    }
                }
            }

            Section(model.game.isCooperative ? "Outcome" : "Winners") {
                if model.players.isEmpty {
                    Text("Add players first").foregroundStyle(.secondary)
                } else if model.game.isCooperative {
                    Toggle("Team won this game", isOn: Bindable(model).teamWon)
                    Text(model.teamWon
                        ? "Every player will be recorded as a winner."
                        : "Nobody will be recorded as a winner — this is a team loss.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(model.players.enumerated()), id: \.element.id) { index, entry in
                        Toggle(isOn: Binding(
                            get: { model.winnerIndexes.contains(index) },
                            set: { on in
                                if on { model.winnerIndexes.insert(index) } else { model.winnerIndexes.remove(index) }
                            },
                        )) {
                            Text(entry.name.isEmpty ? "Player \(index + 1)" : entry.name)
                        }
                    }
                }
            }

            Section("Notes") {
                TextField("Optional", text: Bindable(model).notes, axis: .vertical)
                    .lineLimit(3...8)
            }

            if let errorMessage = model.errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }

            if !isEditing {
                Section {
                    Button("Reset Draft", role: .destructive) {
                        showingResetConfirm = true
                    }
                    .disabled(model.isSubmitting)
                }
            }
        }
        .navigationTitle(isEditing ? "Edit \(model.game.displayName)" : model.game.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await save() }
                } label: {
                    if model.isSubmitting {
                        ProgressView()
                    } else {
                        Text("Save")
                    }
                }
                .disabled(!model.canSubmit || submittedDraft.model != nil)
            }
        }
        .autosavesDraft(model, in: draftStore)
        .alert("Saved on this device", isPresented: $showingQueuedNotice) {
            Button("OK") { showAchievementsOrDismiss() }
        } message: {
            Text("The server can't be reached right now. The game uploads by itself later; until then you'll find it in Records.")
        }
        .sheet(isPresented: $showingRoster) {
            RosterPickerSheet(alreadyPickedIDs: model.pickedSavedPlayerIDs) { picked in
                model.addPlayers(from: picked)
            }
        }
        .sheet(isPresented: $showingAchievements, onDismiss: { dismiss() }) {
            AchievementsRevealView(earnedAchievements: earnedAchievements)
        }
        .onDisappear {
            if !isEditing, model.isPristine {
                draftStore.discard(slug: game.slug)
            }
        }
        .confirmationDialog("Reset this draft?", isPresented: $showingResetConfirm, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                draftStore.discard(slug: game.slug)
                dismiss()
            }
        } message: {
            Text("All entered data for this game will be cleared.")
        }
    }

    /// Runs to the end even if the user leaves the form meanwhile, so a saved
    /// game never leaves its draft behind.
    private func save() async {
        let submitted = model
        await submitted.submit(to: pendingGames)
        guard submitted.didSubmit != nil || submitted.isQueued else { return }

        // `pendingGames` hands new records to `userData` itself.
        if isEditing, !submitted.isEditingPendingGame, let record = submitted.didSubmit {
            userData.replaceRecord(record)
            Task { await userData.refreshPlayers() }
        }
        earnedAchievements = submittedDraft.finish(submitted, in: draftStore)
        if submitted.isQueued {
            showingQueuedNotice = true
        } else {
            showAchievementsOrDismiss()
        }
    }

    private func showAchievementsOrDismiss() {
        if earnedAchievements.isEmpty {
            dismiss()
        } else {
            showingAchievements = true
        }
    }
}

#Preview {
    NavigationStack { CreateRecordView(game: GameCatalog.catan) }
        .environment(UserDataStore())
        .environment(DraftStore())
        .environment(PendingGamesStore())
}
