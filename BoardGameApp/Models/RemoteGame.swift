import Foundation

/// One entry of `GET /api/games`. Decoding is lenient, because the server can be
/// newer or older than the app: unknown members are ignored, and one that is
/// missing or has an unexpected type only costs that one detail. The slug is the
/// only thing a game can't do without.
struct RemoteGame: Decodable, Sendable {
    struct Field: Decodable, Sendable {
        let key: String
        let type: String
        let min: Int?
        let max: Int?
        let label: String?
        let group: String?
    }

    let slug: String
    let displayName: String?
    let yearPublished: Int?
    let identityOptions: [String]?
    let supportsTeams: Bool?
    let supportsElimination: Bool?
    let isCooperative: Bool?
    let variants: [String]?
    let requiredVariantCount: Int?
    let scoreFormula: [String: Int]?
    let endStateFields: [Field]?
    /// Nil only from a server too old to describe achievements, labels, groups
    /// and the variant count. Newer ones send an empty list.
    let achievements: [GameAchievement]?

    private enum CodingKeys: String, CodingKey {
        case slug, displayName, yearPublished, identityOptions, supportsTeams, supportsElimination
        case isCooperative, variants, requiredVariantCount, scoreFormula, endStateFields, achievements
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slug = try c.decode(String.self, forKey: .slug)
        displayName = try? c.decode(String.self, forKey: .displayName)
        yearPublished = try? c.decode(Int.self, forKey: .yearPublished)
        identityOptions = try? c.decode([String].self, forKey: .identityOptions)
        supportsTeams = try? c.decode(Bool.self, forKey: .supportsTeams)
        supportsElimination = try? c.decode(Bool.self, forKey: .supportsElimination)
        isCooperative = try? c.decode(Bool.self, forKey: .isCooperative)
        variants = try? c.decode([String].self, forKey: .variants)
        requiredVariantCount = try? c.decode(Int.self, forKey: .requiredVariantCount)
        scoreFormula = try? c.decode([String: Int].self, forKey: .scoreFormula)
        endStateFields = (try? c.decode(LossyList<Field>.self, forKey: .endStateFields))?.elements
        achievements = (try? c.decode(LossyList<GameAchievement>.self, forKey: .achievements))?.elements
    }

    /// The games in a response body, or nil if it holds none that can be read.
    static func list(from data: Data) -> [RemoteGame]? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let games = try? decoder.decode(LossyList<RemoteGame>.self, from: data).elements,
              !games.isEmpty
        else { return nil }
        return games
    }
}

// MARK: - Turning it into a GameDefinition

extension RemoteGame {
    /// `bundled` is the app's own definition of the same game. It fills in what
    /// an older server doesn't send.
    func definition(bundled: GameDefinition?) -> GameDefinition {
        // On a current server a missing count, formula or group means "none".
        let isComplete = self.achievements != nil
        let achievements = self.achievements ?? bundled?.achievements ?? []
        let variants = (self.variants ?? bundled?.variantOptions ?? []).uniqued()
        let count = isComplete ? requiredVariantCount : requiredVariantCount ?? bundled?.requiredVariantCount
        return GameDefinition(
            slug: slug,
            displayName: displayName ?? bundled?.displayName ?? Self.words(slug, separator: "-"),
            yearPublished: yearPublished ?? bundled?.yearPublished,
            identityOptions: (identityOptions ?? bundled?.identityOptions ?? []).uniqued(),
            supportsTeams: supportsTeams ?? bundled?.supportsTeams ?? false,
            supportsElimination: supportsElimination ?? bundled?.supportsElimination ?? false,
            isCooperative: isCooperative ?? bundled?.isCooperative ?? false,
            variantOptions: variants,
            // A count that can't be reached would make the game impossible to save.
            requiredVariantCount: count.flatMap { (1...max(1, variants.count)).contains($0) ? $0 : nil },
            achievements: achievements,
            scoreFormula: isComplete ? scoreFormula : scoreFormula ?? bundled?.scoreFormula,
            endStateFields: fields(bundled: bundled, achievements: achievements, isComplete: isComplete),
        )
    }

    private func fields(
        bundled: GameDefinition?,
        achievements: [GameAchievement],
        isComplete: Bool,
    ) -> [EndStateField] {
        guard let endStateFields else { return bundled?.endStateFields ?? [] }
        let known = Dictionary((bundled?.endStateFields ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        // Achievements are end-state keys too. The app works them out, so they
        // aren't form fields, unless the player has to report one.
        var skipped = Set(achievements.filter { !$0.isSelfReported }.map(\.slug))

        return endStateFields.compactMap { field in
            guard skipped.insert(field.key).inserted else { return nil }
            let bundledField = known[field.key]
            let label = field.label ?? bundledField?.label ?? Self.words(field.key, separator: "_")
            let group = isComplete ? field.group : field.group ?? bundledField?.group
            switch field.type {
            case "integer":
                var minimum = field.min
                if minimum == nil, case .integer(_, _, let bundledMin, _, _)? = bundledField { minimum = bundledMin }
                return .integer(
                    key: field.key,
                    label: label,
                    // No minimum in the schema means the value may be negative.
                    min: minimum ?? -IntegerEntry.defaultMaximum,
                    max: field.max,
                    group: group,
                )
            case "boolean":
                return .boolean(key: field.key, label: label, group: group)
            default:
                return nil
            }
        }
    }

    /// "fief_vp" becomes "Fief VP".
    private static func words(_ key: String, separator: Character) -> String {
        key.split(separator: separator)
            .map { word -> String in
                word == "vp" ? "VP" : word.prefix(1).uppercased() + String(word.dropFirst())
            }
            .joined(separator: " ")
    }
}

extension GameCatalog {
    /// The bundled games, with every game the server also lists replaced by the
    /// server's version, plus the games only the server knows.
    static func merge(bundled: [GameDefinition], remote: [RemoteGame]) -> [GameDefinition] {
        let own = Dictionary(bundled.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        var merged = own
        for (slug, candidates) in Dictionary(grouping: remote, by: \.slug) {
            // Two games can share a title and slug (Coup). Stay with the edition
            // the app already has.
            let game = candidates.first { $0.yearPublished == own[slug]?.yearPublished } ?? candidates[0]
            merged[slug] = game.definition(bundled: own[slug])
        }
        return merged.values.sorted { ($0.displayName, $0.slug) < ($1.displayName, $1.slug) }
    }
}

// MARK: - Achievements

extension GameAchievement: Decodable {
    private enum CodingKeys: String, CodingKey {
        case slug, name, description, condition
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            slug: try c.decode(String.self, forKey: .slug),
            name: try c.decode(String.self, forKey: .name),
            description: (try? c.decode(String.self, forKey: .description)) ?? "",
            condition: (try? c.decode(AchievementCondition.self, forKey: .condition)) ?? .unsupported,
        )
    }
}

extension AchievementCondition: Decodable {
    private enum CodingKeys: String, CodingKey {
        case type, key, keys, value, conditions
    }

    /// Never fails on an object: a type this version doesn't know, or one with
    /// members it can't read, becomes `.unsupported`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self = (try? Self.known(in: c)) ?? .unsupported
    }

    private static func known(in c: KeyedDecodingContainer<CodingKeys>) throws -> AchievementCondition {
        switch try c.decode(String.self, forKey: .type) {
        case "integer_at_least":
            return .integerAtLeast(key: try c.decode(String.self, forKey: .key), value: try c.decode(Int.self, forKey: .value))
        case "integer_at_most":
            return .integerAtMost(key: try c.decode(String.self, forKey: .key), value: try c.decode(Int.self, forKey: .value))
        case "sum_at_least":
            return .sumAtLeast(keys: try c.decode([String].self, forKey: .keys), value: try c.decode(Int.self, forKey: .value))
        case "boolean_equals":
            return .booleanEquals(key: try c.decode(String.self, forKey: .key), value: try c.decode(Bool.self, forKey: .value))
        case "any_of":
            return .anyOf(try c.decode([AchievementCondition].self, forKey: .conditions))
        case "all_of":
            return .allOf(try c.decode([AchievementCondition].self, forKey: .conditions))
        default:
            return .unsupported
        }
    }
}

// MARK: - Helpers

/// An array that leaves out the elements it can't decode.
private struct LossyList<Element: Decodable>: Decodable {
    /// Decodes anything but null, so one bad element can't fail the array.
    private struct Attempt: Decodable {
        let element: Element?

        init(from decoder: Decoder) {
            element = try? Element(from: decoder)
        }
    }

    let elements: [Element]

    init(from decoder: Decoder) throws {
        elements = try decoder.singleValueContainer().decode([Attempt?].self).compactMap { $0?.element }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
