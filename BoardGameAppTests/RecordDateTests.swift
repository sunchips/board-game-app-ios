import Foundation
import Testing
@testable import BoardGameApp

/// A record's `date` is the calendar day where the user is. Time zones are
/// injected; nothing here changes the process-wide default.
@Suite("Record date — calendar day round trips")
@MainActor
struct RecordDateTests {
    private let catan = GameCatalog.find(slug: "catan")!

    private func makeZone(_ identifier: String) throws -> TimeZone {
        try #require(TimeZone(identifier: identifier))
    }

    private func instant(_ iso: String) throws -> Date {
        try Date(iso, strategy: .iso8601)
    }

    private func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private func record(on date: String) -> GameRecord {
        GameRecord(
            id: UUID(),
            game: "catan",
            yearPublished: 1995,
            variants: [],
            date: date,
            playerCount: 1,
            winners: [0],
            notes: nil,
            players: [
                RecordPlayer(
                    name: "Alex", email: nil, identity: nil,
                    team: nil, eliminated: nil,
                    endState: [:],
                    savedPlayerID: nil,
                ),
            ],
            createdAt: Date(timeIntervalSince1970: 0),
        )
    }

    @Test("A new record gets the local day, not the UTC day", arguments: [
        // 19:30 on the 19th in Los Angeles; already the 20th in UTC.
        ("America/Los_Angeles", "2026-04-20T02:30:00Z", "2026-04-19"),
        // 08:30 on the 20th in Tokyo; still the 19th in UTC.
        ("Asia/Tokyo", "2026-04-19T23:30:00Z", "2026-04-20"),
        // 22:00 on New Year's Eve in Sao Paulo; the next year in UTC.
        ("America/Sao_Paulo", "2027-01-01T01:00:00Z", "2026-12-31"),
    ])
    func newRecordUsesLocalDay(zoneID: String, now: String, expected: String) throws {
        let zone = try makeZone(zoneID)
        let model = CreateRecordViewModel(game: catan, now: try instant(now), timeZone: { zone })
        #expect(model.buildDraft().date == expected)
    }

    @Test("Editing shows the stored day and saves it unchanged", arguments: [
        ("America/Los_Angeles", "2026-04-19"),
        ("Asia/Tokyo", "2026-04-19"),
        ("Pacific/Kiritimati", "2026-04-19"),
        ("Pacific/Pago_Pago", "2026-04-19"),
        // Daylight saving time began at midnight, so 00:00 did not exist.
        ("America/Sao_Paulo", "2018-11-04"),
        ("America/Los_Angeles", "2024-02-29"),
    ])
    func editRoundTrips(zoneID: String, day: String) throws {
        let zone = try makeZone(zoneID)
        let model = CreateRecordViewModel(game: catan, editing: record(on: day), timeZone: { zone })

        // What a picker in this zone displays.
        let shown = gregorian(zone).dateComponents([.year, .month, .day], from: model.date)
        #expect(day == String(format: "%04d-%02d-%02d", shown.year ?? 0, shown.month ?? 0, shown.day ?? 0))
        #expect(model.buildDraft().date == day)

        // The picker writing back the value it was given changes nothing.
        model.date = model.date
        #expect(model.buildDraft().date == day)
    }

    @Test("A picked day is saved at any time of day", arguments: [0, 1, 12, 23])
    func pickedDayIsSaved(hour: Int) throws {
        let zone = try makeZone("America/Los_Angeles")
        let model = CreateRecordViewModel(game: catan, editing: record(on: "2026-04-19"), timeZone: { zone })
        model.date = try #require(gregorian(zone).date(
            from: DateComponents(year: 2026, month: 3, day: 8, hour: hour)))
        #expect(model.buildDraft().date == "2026-03-08")
    }

    @Test("The first instant of a day without midnight belongs to that day")
    func pickedDayWithoutMidnight() throws {
        let zone = try makeZone("America/Sao_Paulo")
        let model = CreateRecordViewModel(game: catan, timeZone: { zone })
        // 03:00Z is 01:00 local, right after the clock skipped 00:00.
        model.date = try instant("2018-11-04T03:00:00Z")
        #expect(model.buildDraft().date == "2018-11-04")
    }

    @Test("Changing time zone while the form is open keeps the day")
    func timeZoneChangeKeepsDay() throws {
        let tokyo = try makeZone("Asia/Tokyo")
        var current = try makeZone("America/Los_Angeles")
        let model = CreateRecordViewModel(
            game: catan, now: try instant("2026-04-20T02:30:00Z"), timeZone: { current })

        current = tokyo
        #expect(model.buildDraft().date == "2026-04-19")
        #expect(gregorian(tokyo).component(.day, from: model.date) == 19)

        // A day picked after the change is read in the new zone.
        model.date = try instant("2026-04-20T15:30:00Z")
        #expect(model.buildDraft().date == "2026-04-21")
    }

    @Test("Only real yyyy-MM-dd days parse", arguments: [
        "", "2026-4-19", "2026-02-30", "2026-13-01", "2026-04-19T00:00:00Z", "+026-04-19", "19-04-2026",
    ])
    func rejectsMalformedDays(text: String) {
        #expect(CalendarDay(iso: text) == nil)
    }
}
