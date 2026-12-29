import SwiftUI

struct StatsView: View {
    @State private var model: StatsViewModel

    init(model: StatsViewModel = StatsViewModel()) {
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .navigationTitle("Stats")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { filterMenu }
            }
            // Runs on every appearance, so a record saved in another tab shows
            // up here, and again whenever the filter changes.
            .task(id: model.selectedGame) { await model.load() }
            .refreshable { await model.load() }
    }

    @ViewBuilder
    private var content: some View {
        if let stats = model.stats {
            if stats.totalPlays == 0 {
                placeholder {
                    ContentUnavailableView(
                        "No stats yet",
                        systemImage: "chart.bar",
                        description: Text(emptyDescription),
                    )
                }
            } else {
                statsList(stats)
            }
        } else if let message = model.errorMessage {
            placeholder {
                ContentUnavailableView {
                    Label("Couldn't load stats", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") {
                        Task { await model.load() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isLoading)
                }
            }
        } else {
            ProgressView("Loading stats")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Full-height scroll view, because pull-to-refresh needs something to pull.
    private func placeholder<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .containerRelativeFrame([.horizontal, .vertical])
        }
    }

    private func statsList(_ stats: Stats) -> some View {
        List {
            if let message = model.errorMessage {
                Section {
                    Label("Couldn't refresh: \(message)", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                LabeledContent("Total plays") {
                    Text(stats.totalPlays, format: .number).monospacedDigit()
                }
            }

            Section {
                ForEach(stats.players) { player in
                    NavigationLink {
                        HeadToHeadView(player: player, matchups: stats.matchups(for: player))
                    } label: {
                        PlayerStatsRow(player: player)
                    }
                }
            } header: {
                Text("Players")
            } footer: {
                Text("Select a player to see their head-to-head results. A tie counts as a win for each winner.")
            }

            Section("Games") {
                ForEach(stats.games) { game in
                    GameStatsRow(stats: game)
                }
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker(
                "Game",
                selection: Binding(
                    get: { model.selectedGame },
                    set: { model.select(game: $0) },
                ),
            ) {
                Text("All games").tag(String?.none)
                ForEach(model.availableGames, id: \.self) { slug in
                    Text(gameDisplayName(slug)).tag(String?.some(slug))
                }
            }
        } label: {
            Label(
                model.selectedGame.map(gameDisplayName) ?? "All",
                systemImage: model.selectedGame == nil
                    ? "line.3.horizontal.decrease.circle"
                    : "line.3.horizontal.decrease.circle.fill",
            )
        }
        .accessibilityLabel("Filter by game")
        .accessibilityValue(model.selectedGame.map(gameDisplayName) ?? "All games")
    }

    private var emptyDescription: String {
        guard let slug = model.selectedGame else {
            return "Submit a session from the Create tab and your stats will appear here."
        }
        return "There are no plays of \(gameDisplayName(slug))."
    }
}

private func gameDisplayName(_ slug: String) -> String {
    GameCatalog.find(slug: slug)?.displayName ?? slug
}

private struct PlayerStatsRow: View {
    let player: PlayerStats

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.isSelf ? "\(player.name) (you)" : player.name)
                    .font(.headline)
                Text("\(countLabel(player.plays, "play")) · \(countLabel(player.wins, "win"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(player.winRate, format: .percent.precision(.fractionLength(0)))
                .font(.headline)
                .monospacedDigit()
                .accessibilityLabel(
                    "Win rate \(player.winRate.formatted(.percent.precision(.fractionLength(0))))",
                )
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct GameStatsRow: View {
    let stats: GameStats

    var body: some View {
        HStack(spacing: 12) {
            Image(stats.game)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(gameDisplayName(stats.game))
                    .font(.headline)
                Text("Last played \(stats.lastPlayed)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(countLabel(stats.plays, "play"))
                .font(.subheadline)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// "1 play", "2 plays".
func countLabel(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)\(count == 1 ? "" : "s")"
}
