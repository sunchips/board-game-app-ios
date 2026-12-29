import SwiftUI

/// One player's results against each opponent they have faced.
struct HeadToHeadView: View {
    let player: PlayerStats
    let matchups: [Matchup]

    var body: some View {
        Group {
            if matchups.isEmpty {
                ContentUnavailableView(
                    "No head-to-head yet",
                    systemImage: "person.2.slash",
                    description: Text("\(player.name) hasn't played against anyone in these records. Cooperative games and games on the same team don't count."),
                )
            } else {
                List {
                    Section {
                        ForEach(matchups) { matchup in
                            MatchupRow(player: player, matchup: matchup)
                        }
                    } footer: {
                        Text("Cooperative games and games on the same team aren't included. Games won by someone else, or by both, mean the wins may not add up to the games played.")
                    }
                }
            }
        }
        .navigationTitle(player.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MatchupRow: View {
    let player: PlayerStats
    let matchup: Matchup

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("vs \(matchup.opponent.name)")
                    .font(.headline)
                Text(countLabel(matchup.games, "game"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(matchup.wins) – \(matchup.opponentWins)")
                .font(.headline)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(player.name) against \(matchup.opponent.name)")
        .accessibilityValue(
            "\(countLabel(matchup.games, "game")). \(player.name) won \(matchup.wins), \(matchup.opponent.name) won \(matchup.opponentWins).",
        )
    }
}

#Preview {
    let alex = PlayerStats(key: "a", savedPlayerId: nil, name: "Alex", isSelf: true, plays: 5, wins: 3, winRate: 0.6)
    let bea = PlayerStats(key: "b", savedPlayerId: nil, name: "Bea", isSelf: false, plays: 5, wins: 2, winRate: 0.4)
    NavigationStack {
        HeadToHeadView(player: alex, matchups: [Matchup(opponent: bea, games: 5, wins: 3, opponentWins: 2)])
    }
}
