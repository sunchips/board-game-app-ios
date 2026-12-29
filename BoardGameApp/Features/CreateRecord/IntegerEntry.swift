import Foundation

/// Text rules for typing an integer end-state value: what the field may show
/// while it is being edited, and which in-range integer that text stands for.
/// Pure, so it can be tested without a view.
struct IntegerEntry: Hashable, Sendable {
    /// Upper limit for fields whose schema sets no `maximum`.
    static let defaultMaximum = 999

    let range: ClosedRange<Int>

    init(min: Int, max: Int?) {
        range = min...Swift.max(min, max ?? Self.defaultMaximum)
    }

    var allowsNegative: Bool { range.lowerBound < 0 }

    /// What an empty field means: zero, or the nearest allowed value to it.
    var emptyValue: Int { clamp(0) }

    func clamp(_ value: Int) -> Int {
        Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
    }

    /// The in-range value that `text` stands for, even if it is half-typed.
    func value(for text: String) -> Int {
        Self.parse(text).map(clamp) ?? emptyValue
    }

    /// Text to keep in the field while editing. Digits stay exactly as typed,
    /// even when out of range, so clamping never fights the user mid-number.
    /// Anything else (a paste such as "1,234 pts") is reduced to its number.
    func editingText(for text: String) -> String {
        let hasSign = text.first == "-"
        let digits = hasSign ? text.dropFirst() : text[...]
        if !hasSign || allowsNegative, digits.unicodeScalars.allSatisfy({ Self.digit($0) != nil }) {
            return text
        }
        guard let parsed = Self.parse(text) else {
            return allowsNegative && Self.isSign(text) ? "-" : ""
        }
        return String(allowsNegative ? parsed : Swift.max(parsed, 0))
    }

    /// Whether typed or pasted text may go into the field. Text without a
    /// number is refused, so it cannot wipe out the value it would replace.
    func accepts(_ replacement: String) -> Bool {
        replacement.isEmpty
            || replacement.unicodeScalars.contains { Self.digit($0) != nil }
            || (allowsNegative && Self.isSign(replacement))
    }

    /// Flips the sign of the text being edited. Zero and empty become a lone
    /// minus sign, ready for digits.
    func togglingSign(of text: String) -> String {
        guard allowsNegative else { return text }
        if text.hasPrefix("-") { return String(text.dropFirst()) }
        return (Self.parse(text) ?? 0) == 0 ? "-" : "-" + text
    }

    // MARK: - Parsing

    /// Reads the first whole number in `text`, in any script's decimal digits.
    /// Accepts a leading minus and thousands separators, ignores a fraction,
    /// and saturates instead of overflowing. Nil when there are no digits.
    static func parse(_ text: String) -> Int? {
        // Drop invisible marks, which some locales put next to the sign.
        let scalars = Array(text.unicodeScalars).filter { $0.properties.generalCategory != .format }
        guard let start = scalars.firstIndex(where: { digit($0) != nil }) else { return nil }

        var isNegative = false
        if start > scalars.startIndex {
            let signIndex = scalars.index(before: start)
            // "10-5" and "A-5" hold a hyphen, not a minus sign.
            isNegative = minusSigns.contains(scalars[signIndex])
                && (signIndex == scalars.startIndex
                    || scalars[scalars.index(before: signIndex)].properties.isWhitespace)
        }

        var digits: [Int] = []
        var isGrouped = false
        var rest = scalars[start...]
        while let scalar = rest.first {
            if let next = digit(scalar) {
                digits.append(next)
                rest = rest.dropFirst()
            } else if groupSeparators.contains(scalar), isGrouped || digits.count <= 3,
                      rest.dropFirst().prefix(while: { digit($0) != nil }).count == 3 {
                isGrouped = true
                rest = rest.dropFirst()
            } else {
                break
            }
        }

        var magnitude = 0
        for next in digits {
            let (product, overflowed) = magnitude.multipliedReportingOverflow(by: 10)
            let (sum, carried) = product.addingReportingOverflow(next)
            if overflowed || carried {
                magnitude = .max
                break
            }
            magnitude = sum
        }
        return isNegative ? -magnitude : magnitude
    }

    private static let minusSigns: Set<Unicode.Scalar> = ["-", "\u{2212}", "\u{FE63}", "\u{FF0D}"]

    /// Comma, full stop, apostrophes, no-break spaces and the Arabic separator.
    private static let groupSeparators: Set<Unicode.Scalar> = [
        ",", ".", "'", "\u{2019}", "\u{00A0}", "\u{202F}", "\u{066C}",
    ]

    private static func digit(_ scalar: Unicode.Scalar) -> Int? {
        guard scalar.properties.numericType == .decimal,
              let value = scalar.properties.numericValue else { return nil }
        return Int(value)
    }

    private static func isSign(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        return scalars.count == 1 && scalars.allSatisfy { minusSigns.contains($0) }
    }
}
