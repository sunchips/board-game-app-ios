import Testing
@testable import BoardGameApp

@Suite("IntegerEntry — typing integer end-state values")
struct IntegerEntryTests {
    private let score = IntegerEntry(min: 0, max: nil)
    private let workers = IntegerEntry(min: 3, max: 7)
    private let signed = IntegerEntry(min: -24, max: nil)

    @Test("Reads the first whole number in the text", arguments: [
        ("42", 42),
        ("007", 7),
        (" 128 pts", 128),
        ("1,234", 1234),
        ("12,345,678", 12_345_678),
        ("1.234", 1234),
        ("1\u{202F}234", 1234),
        ("12.5", 12),
        ("1234,567", 1234),
        ("10-5", 10),
        ("-5", -5),
        ("\u{2212}5", -5),
        ("\u{200E}-5", -5),
        ("total -5", -5),
        ("٤٢", 42),
        ("१२८", 128),
        ("\u{FF14}\u{FF12}", 42),
    ])
    func parses(text: String, expected: Int) {
        #expect(IntegerEntry.parse(text) == expected)
    }

    @Test("Text without digits has no number", arguments: ["", " ", "-", "abc", "²"])
    func parsesNothing(text: String) {
        #expect(IntegerEntry.parse(text) == nil)
    }

    @Test("Huge numbers saturate instead of overflowing")
    func hugeNumbers() {
        let digits = String(repeating: "9", count: 60)
        #expect(score.value(for: digits) == 999)
        #expect(signed.value(for: "-" + digits) == -24)
    }

    @Test("Values are clamped to the field's range")
    func clamps() {
        #expect(score.value(for: "1000") == 999)
        #expect(score.value(for: "-5") == 0)
        #expect(workers.value(for: "1") == 3)
        #expect(workers.value(for: "12") == 7)
        #expect(signed.value(for: "-30") == -24)
        #expect(signed.value(for: "-8") == -8)
    }

    @Test("An empty field means zero, or the nearest allowed value")
    func emptyField() {
        #expect(score.value(for: "") == 0)
        #expect(workers.value(for: "") == 3)
        #expect(signed.value(for: "") == 0)
        #expect(signed.value(for: "-") == 0)
    }

    @Test("Typed digits are not changed while editing")
    func keepsTypedText() {
        #expect(workers.editingText(for: "1") == "1")
        #expect(score.editingText(for: "5000") == "5000")
        #expect(score.editingText(for: "") == "")
        #expect(score.editingText(for: "٤٢") == "٤٢")
        #expect(signed.editingText(for: "-") == "-")
        #expect(signed.editingText(for: "-8") == "-8")
    }

    @Test("Pasted text is reduced to its number")
    func cleansPastedText() {
        #expect(score.editingText(for: "1,234 pts") == "1234")
        #expect(score.editingText(for: "abc") == "")
        #expect(score.editingText(for: "-5") == "0")
        #expect(signed.editingText(for: "\u{2212}5") == "-5")
        #expect(signed.editingText(for: "\u{2212}") == "-")
    }

    @Test("Text without a number is refused")
    func refusesNonNumbers() {
        #expect(score.accepts("7"))
        #expect(score.accepts("7 pts"))
        #expect(score.accepts(""))
        #expect(!score.accepts("abc"))
        #expect(!score.accepts("-"))
        #expect(signed.accepts("-"))
    }

    @Test("The sign key flips the sign only where negatives are allowed")
    func togglesSign() {
        #expect(signed.togglingSign(of: "8") == "-8")
        #expect(signed.togglingSign(of: "-8") == "8")
        #expect(signed.togglingSign(of: "0") == "-")
        #expect(signed.togglingSign(of: "") == "-")
        #expect(score.togglingSign(of: "8") == "8")
    }

    @Test("Next Station: Tokyo's score can be negative but starts at zero")
    @MainActor
    func nextStationTokyoScore() throws {
        let game = try #require(GameCatalog.find(slug: "next-station-tokyo"))
        let field = try #require(game.endStateFields.first { $0.key == "score" })
        guard case .integer(_, _, let min, let max, _) = field else {
            Issue.record("score should be an integer field")
            return
        }
        #expect(IntegerEntry(min: min, max: max).allowsNegative)
        #expect(PlayerEntry.blank(for: game).integers["score"] == 0)
        #expect(CreateRecordViewModel(game: game).teamIntegers["score"] == 0)
    }

    @Test("Fields with a positive minimum still start at that minimum")
    func positiveMinimumDefault() throws {
        let game = try #require(GameCatalog.find(slug: "viticulture"))
        #expect(PlayerEntry.blank(for: game).integers["workers"] == 3)
    }
}
