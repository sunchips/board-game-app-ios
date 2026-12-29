import Foundation

extension GameDefinition {
    /// Earned state of every achievement the app can work out from the other
    /// end-state values, keyed by achievement slug. Achievements that are also
    /// an `endStateFields` entry are self-reported by the user and left out.
    func detectedAchievements(integers: [String: Int], booleans: [String: Bool]) -> [String: Bool] {
        let selfReported = Set(endStateFields.map(\.key))
        var result: [String: Bool] = [:]
        for achievement in achievements where !selfReported.contains(achievement.slug) {
            result[achievement.slug] = achievement.isMet(integers: integers, booleans: booleans)
        }
        return result
    }

    /// Display name for an `end_state` key that is an achievement, else nil.
    func achievementName(for key: String) -> String? {
        achievements.first { $0.slug == key }?.name
    }
}
