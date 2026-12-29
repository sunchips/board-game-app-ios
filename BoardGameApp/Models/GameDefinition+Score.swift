import Foundation

extension GameDefinition {
    /// Sum of value × multiplier over `scoreFormula`. A true boolean counts as
    /// 1; a missing key counts as 0. Nil when the game has no formula.
    func total(integers: [String: Int], booleans: [String: Bool]) -> Int? {
        guard let scoreFormula, !scoreFormula.isEmpty else { return nil }
        return scoreFormula.reduce(0) { sum, term in
            let value = booleans[term.key] == true ? 1 : (integers[term.key] ?? 0)
            return sum + value * term.value
        }
    }

    /// Total for a saved player. Nil when none of the scoring fields were
    /// recorded, so an empty end state doesn't read as a score of 0.
    func total(endState: [String: EndStateValue]) -> Int? {
        guard let scoreFormula, scoreFormula.keys.contains(where: { endState[$0] != nil }) else { return nil }
        var integers: [String: Int] = [:]
        var booleans: [String: Bool] = [:]
        for (key, value) in endState {
            switch value {
            case .integer(let i): integers[key] = i
            case .boolean(let b): booleans[key] = b
            }
        }
        return total(integers: integers, booleans: booleans)
    }
}
