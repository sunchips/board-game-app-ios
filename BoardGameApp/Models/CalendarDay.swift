import Foundation

/// A calendar day with no time and no time zone: the meaning of a record's
/// `date`. Converting to or from a `Date` needs a time zone, so callers pass
/// the one the user is in. Always Gregorian, whatever calendar the device uses.
struct CalendarDay: Hashable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    /// The day that `instant` falls on in `timeZone`.
    init(containing instant: Date, in timeZone: TimeZone) {
        let parts = Self.gregorian(in: timeZone).dateComponents([.year, .month, .day], from: instant)
        self.year = parts.year ?? 1
        self.month = parts.month ?? 1
        self.day = parts.day ?? 1
    }

    /// Parses `yyyy-MM-dd`. Nil for any other shape and for impossible days.
    init?(iso: String) {
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2],
              parts.allSatisfy({ $0.allSatisfy { ("0"..."9").contains($0) } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              DateComponents(year: year, month: month, day: day)
                  .isValidDate(in: Self.gregorian(in: .gmt))
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    var iso: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Noon on this day in `timeZone`. Noon, because midnight does not exist
    /// on days when some zones start daylight saving time.
    func noon(in timeZone: TimeZone) -> Date? {
        Self.gregorian(in: timeZone)
            .date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }

    private static func gregorian(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}
