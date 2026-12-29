import Foundation

/// A game's definition can change after a record was saved. These keep a value
/// the record still holds on offer, so the person editing it can see and replace it.
extension GameDefinition {
    func identityChoices(including current: String) -> [String] {
        current.isEmpty || identityOptions.contains(current) ? identityOptions : identityOptions + [current]
    }

    func variantChoices(including selected: Set<String>) -> [String] {
        variantOptions + selected.subtracting(variantOptions).sorted()
    }
}
