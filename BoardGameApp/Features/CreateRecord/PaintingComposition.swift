import Foundation

/// The value logic behind `PaintingComposerView`. Card picks live under
/// app-only `composer_*` keys that are never sent to the server, so a record
/// opened for editing has stored totals but no picks. The totals are only
/// rewritten when a pick actually changes.
struct PaintingComposition {
    typealias SwatchColor = PaintingComposerView.SwatchColor
    typealias Element = PaintingComposerView.Element
    typealias SilverBonus = PaintingComposerView.SilverBonus

    let paintingNumber: Int
    var integers: [String: Int]
    var booleans: [String: Bool]

    // MARK: - Picks

    var hasPicks: Bool {
        SwatchColor.allCases.contains { color in
            (1...2).contains { element(color, slot: $0) != nil }
                || SilverBonus.allCases.contains { silver(color, bonus: $0) }
        }
    }

    /// True when the totals came from a saved record rather than from picks.
    var showsSavedTotals: Bool {
        !hasPicks && (storedSilver > 0 || Element.allCases.contains { storedCount($0) > 0 })
    }

    func element(_ color: SwatchColor, slot: Int) -> Element? {
        switch integers[swatchKey(color, slot: slot)] {
        case 1: .hue
        case 2: .shape
        case 3: .texture
        case 4: .tone
        default: nil
        }
    }

    func silver(_ color: SwatchColor, bonus: SilverBonus) -> Bool {
        booleans[silverKey(color, bonus: bonus)] ?? false
    }

    mutating func setElement(_ newValue: Element?, color: SwatchColor, slot: Int) {
        guard newValue != element(color, slot: slot) else { return }
        let encoded: Int = switch newValue {
        case .hue: 1
        case .shape: 2
        case .texture: 3
        case .tone: 4
        case nil: 0
        }
        integers[swatchKey(color, slot: slot)] = encoded
        storeTotals()
    }

    mutating func setSilver(_ newValue: Bool, color: SwatchColor, bonus: SilverBonus) {
        guard newValue != silver(color, bonus: bonus) else { return }
        booleans[silverKey(color, bonus: bonus)] = newValue
        storeTotals()
    }

    // MARK: - Totals

    func storedCount(_ element: Element) -> Int {
        integers["painting_\(paintingNumber)_\(element.rawValue)"] ?? 0
    }

    var storedSilver: Int {
        integers["painting_\(paintingNumber)_silver"] ?? 0
    }

    private func pickedCount(_ element: Element) -> Int {
        var count = 0
        for color in SwatchColor.allCases {
            for slot in 1...2 where self.element(color, slot: slot) == element {
                count += 1
            }
        }
        return count
    }

    private func pickedSilver() -> Int {
        var total = 0
        for color in SwatchColor.allCases {
            for bonus in SilverBonus.allCases where silver(color, bonus: bonus) {
                total += pickedCount(bonus.element)
            }
        }
        return total
    }

    private mutating func storeTotals() {
        let prefix = "painting_\(paintingNumber)"
        for element in Element.allCases {
            integers["\(prefix)_\(element.rawValue)"] = pickedCount(element)
        }
        integers["\(prefix)_silver"] = pickedSilver()
    }

    // MARK: - Keys

    private func swatchKey(_ color: SwatchColor, slot: Int) -> String {
        "composer_\(paintingNumber)_\(color.rawValue)_e\(slot)"
    }

    private func silverKey(_ color: SwatchColor, bonus: SilverBonus) -> String {
        "composer_\(paintingNumber)_\(color.rawValue)_silver_\(bonus.rawValue)"
    }
}
