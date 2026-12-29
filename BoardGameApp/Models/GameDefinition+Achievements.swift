import Foundation

extension GameDefinition {
    /// Earned state of every achievement the app can work out from the other
    /// end-state values, keyed by achievement slug. Achievements that are also
    /// an `endStateFields` entry are self-reported by the user and left out.
    /// One the app can't judge keeps the state it was stored with, if any.
    func detectedAchievements(integers: [String: Int], booleans: [String: Bool]) -> [String: Bool] {
        let selfReported = Set(endStateFields.map(\.key))
        var result: [String: Bool] = [:]
        for achievement in achievements where !selfReported.contains(achievement.slug) {
            result[achievement.slug] = achievement.condition.isSupported
                ? achievement.isMet(integers: integers, booleans: booleans)
                : booleans[achievement.slug]
        }
        return result
    }

    /// Display name for an `end_state` key that is an achievement, else nil.
    func achievementName(for key: String) -> String? {
        achievements.first { $0.slug == key }?.name
    }
}

extension GameAchievement {
    /// Its condition reads its own flag, so only the player knows.
    var isSelfReported: Bool { condition.keys.contains(slug) }
}

extension AchievementCondition {
    /// False if any part of the condition is unknown, since the outcome is then
    /// uncertain too.
    var isSupported: Bool {
        switch self {
        case .unsupported: return false
        case .anyOf(let conditions), .allOf(let conditions): return conditions.allSatisfy(\.isSupported)
        case .integerAtLeast, .integerAtMost, .sumAtLeast, .booleanEquals: return true
        }
    }

    /// Every end-state key the condition looks at.
    var keys: Set<String> {
        switch self {
        case .integerAtLeast(let key, _), .integerAtMost(let key, _), .booleanEquals(let key, _): return [key]
        case .sumAtLeast(let keys, _): return Set(keys)
        case .anyOf(let conditions), .allOf(let conditions): return Set(conditions.flatMap(\.keys))
        case .unsupported: return []
        }
    }
}
