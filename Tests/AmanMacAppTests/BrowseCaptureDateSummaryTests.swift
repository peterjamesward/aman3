import XCTest
@testable import AmanMacApp

final class BrowseCaptureDateSummaryTests: XCTestCase {
    func testSameCaptureDayShowsOneDate() throws {
        let calendar = makeCalendar()
        let dates = [
            try date(day: 4, hour: 8, calendar: calendar),
            try date(day: 4, hour: 19, calendar: calendar)
        ]

        XCTAssertEqual(
            BrowseCaptureDateSummary.formatted(dates, calendar: calendar),
            formattedDate(dates[0])
        )
    }

    func testTwoCaptureDaysShowBothDates() throws {
        let calendar = makeCalendar()
        let earlier = try date(day: 4, hour: 8, calendar: calendar)
        let later = try date(day: 5, hour: 19, calendar: calendar)

        XCTAssertEqual(
            BrowseCaptureDateSummary.formatted([later, earlier], calendar: calendar),
            "\(formattedDate(earlier)) · \(formattedDate(later))"
        )
    }

    func testMoreThanTwoCaptureDaysShowEarliestAndLatestAsRange() throws {
        let calendar = makeCalendar()
        let earliest = try date(day: 2, hour: 8, calendar: calendar)
        let middle = try date(day: 4, hour: 12, calendar: calendar)
        let latest = try date(day: 8, hour: 19, calendar: calendar)

        XCTAssertEqual(
            BrowseCaptureDateSummary.formatted([middle, latest, earliest], calendar: calendar),
            "\(formattedDate(earliest)) – \(formattedDate(latest))"
        )
    }

    func testNoCaptureDatesShowsNothing() {
        XCTAssertNil(BrowseCaptureDateSummary.formatted([]))
    }

    private func makeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(day: Int, hour: Int, calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026,
            month: 12,
            day: day,
            hour: hour
        )))
    }

    private func formattedDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
}
