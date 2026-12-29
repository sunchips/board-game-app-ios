import SwiftUI

struct RecordsListView: View {
    @Environment(UserDataStore.self) private var userData
    @Environment(PendingGamesStore.self) private var pendingGames
    @State private var mutationError: String?
    @State private var editingPending: PendingGame?

    private var filtered: FilteredRecordsStore { userData.filteredRecords }

    var body: some View {
        Group {
            if showsOnlyPendingGames {
                List { PendingGamesSection(game: filtered.game, editing: $editingPending) }
            } else if filtered.game != nil {
                filteredContent
            } else if userData.isHydratingRecords && userData.records.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let message = userData.errorMessage, userData.records.isEmpty {
                ContentUnavailableView(
                    "Couldn't load records",
                    systemImage: "wifi.exclamationmark",
                    description: Text(message),
                )
            } else if userData.records.isEmpty {
                ContentUnavailableView(
                    "No records yet",
                    systemImage: "tray",
                    description: Text("Submit a session from the Create tab to see it here."),
                )
            } else {
                list(of: userData.records, footer: RecordsListFooter(
                    isLoading: userData.isLoadingMoreRecords,
                    errorMessage: userData.loadMoreRecordsError,
                    hasMore: !userData.allRecordsLoaded,
                    loadMore: { await userData.loadMoreRecords() },
                    retry: { await userData.loadMoreRecords() },
                ))
            }
        }
        .navigationTitle("Records")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("All games") { userData.filterRecords(byGame: nil) }
                    Divider()
                    ForEach(GameCatalog.all) { g in
                        Button {
                            userData.filterRecords(byGame: g.slug)
                        } label: {
                            Label(g.displayName, image: g.slug)
                        }
                    }
                } label: {
                    Label(filterLabel, systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .navigationDestination(for: GameRecord.self) { record in
            RecordDetailView(record: record)
        }
        .refreshable { await refresh() }
        .pendingGameEditor($editingPending)
        .mutationErrorAlert("Couldn't delete record", message: $mutationError)
    }

    /// Uploads first, so the reloaded list includes what was waiting. Runs in its
    /// own task because uploads redraw the list, which can cancel `.refreshable`'s.
    private func refresh() async {
        await Task {
            await pendingGames.sync()
            if filtered.game != nil {
                await filtered.refresh()
            } else {
                await userData.refreshRecords()
            }
        }.value
    }

    /// There are games waiting to upload and no records to list them with.
    private var showsOnlyPendingGames: Bool {
        let hasRecords = filtered.game == nil
            ? !userData.records.isEmpty
            : !filtered.records.isEmpty || filtered.hasMore
        return !hasRecords && !pendingGames.games(of: filtered.game).isEmpty
    }

    @ViewBuilder
    private var filteredContent: some View {
        // Empty with more to come (everything loaded so far was deleted) still
        // needs the list, whose footer fetches the next page.
        if !filtered.records.isEmpty || filtered.hasMore {
            list(of: filtered.records, footer: RecordsListFooter(
                isLoading: filtered.isLoading || filtered.isLoadingMore,
                errorMessage: filtered.errorMessage,
                hasMore: filtered.hasMore,
                loadMore: { await filtered.loadMore() },
                retry: { await filtered.retry() },
            ))
        } else if filtered.isLoading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let message = filtered.errorMessage {
            ContentUnavailableView {
                Label("Couldn't load records", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Retry") {
                    Task { await filtered.retry() }
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView(
                "No \(filterLabel) records",
                systemImage: "tray",
                description: Text("You haven't recorded a session of this game yet."),
            )
        }
    }

    private func list(of records: [GameRecord], footer: RecordsListFooter) -> some View {
        List {
            PendingGamesSection(game: filtered.game, editing: $editingPending)

            ForEach(records) { record in
                NavigationLink(value: record) {
                    RecordRow(record: record)
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { records[$0].id }
                Task {
                    for id in ids {
                        if let message = await userData.deleteRecord(id: id) {
                            mutationError = message
                        }
                    }
                }
            }

            footer
        }
    }

    private var filterLabel: String {
        guard let slug = filtered.game else { return "All" }
        return GameCatalog.find(slug: slug)?.displayName ?? slug
    }
}

struct RecordRow: View {
    let record: GameRecord

    private var gameName: String {
        GameCatalog.find(slug: record.game)?.displayName ?? record.game
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(record.game)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(gameName)
                        .font(.headline)
                    Spacer()
                    Text(record.date).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Label("\(record.playerCount)", systemImage: "person.2")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !record.winners.isEmpty {
                        let winnerNames = record.winners.compactMap { idx -> String? in
                            guard idx < record.players.count else { return nil }
                            return record.players[idx].name
                        }
                        Text("Winner: \(winnerNames.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    NavigationStack { RecordsListView() }
        .environment(UserDataStore())
        .environment(PendingGamesStore())
}
