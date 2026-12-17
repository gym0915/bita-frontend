import Foundation
import Testing
@testable import YouPu

struct WeeklyCalendarDatesTests {
    private func model(zone: String = "Asia/Shanghai", lower: Date? = nil, upper: Date? = nil) -> WeeklyCalendarDates {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return WeeklyCalendarDates(calendar: calendar, lowerBound: lower, upperBound: upper)
    }
    private func date(_ year: Int, _ month: Int, _ day: Int, in dates: WeeklyCalendarDates) -> Date {
        dates.calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test func mondayAndYearBoundary() {
        let dates = model()
        let sunday = date(2027, 1, 3, in: dates)
        #expect(dates.week(sunday) == date(2026, 12, 28, in: dates))
        #expect(dates.adjacentSelection(from: sunday, direction: 1) == date(2027, 1, 10, in: dates))
    }

    @Test func partialWeekUsesActualWeekdayAfterClamp() {
        let base = model()
        let dates = model(upper: date(2026, 10, 30, in: base))
        let sunday = date(2026, 10, 25, in: dates)
        let friday = dates.adjacentSelection(from: sunday, direction: 1)!
        #expect(friday == date(2026, 10, 30, in: dates))
        #expect(dates.adjacentSelection(from: friday, direction: -1) == date(2026, 10, 23, in: dates))
        #expect(dates.adjacentSelection(from: friday, direction: 1) == nil)
    }

    @Test func bothBoundsAndSameDayTime() {
        let base = model()
        let lower = date(2026, 10, 28, in: base)
        let upper = date(2026, 10, 30, in: base)
        let dates = model(lower: lower, upper: upper)
        #expect(!dates.contains(base.adding(-1, to: lower)))
        #expect(!dates.contains(base.adding(1, to: upper)))
        #expect(dates.contains(upper.addingTimeInterval(3600)))
        #expect(dates.clamped(base.adding(-10, to: lower)) == lower)
        #expect(dates.clamped(base.adding(10, to: upper)) == upper)
    }

    @Test func leapDayAndDaylightSaving() {
        let dates = model(zone: "America/Los_Angeles")
        let leap = date(2024, 2, 29, in: dates)
        #expect(dates.adding(1, to: leap) == date(2024, 3, 1, in: dates))
        let before = date(2026, 3, 7, in: dates)
        let after = dates.adjacentSelection(from: before, direction: 1)!
        #expect(after == date(2026, 3, 14, in: dates))
        #expect(after.timeIntervalSince(before) != 7 * 86400)
    }

    @Test func unlimitedPastAndFuture() {
        let dates = model()
        #expect(dates.contains(date(1900, 1, 1, in: dates)))
        #expect(dates.contains(date(2200, 1, 1, in: dates)))
    }
}
