import Foundation

/// 所有日期按日历计算；范围包含上下限当天，周起始固定为周一。
struct WeeklyCalendarDates {
    var calendar: Calendar
    var lowerBound: Date?
    var upperBound: Date?

    init(calendar: Calendar = .autoupdatingCurrent, lowerBound: Date? = nil, upperBound: Date? = nil) {
        precondition(lowerBound == nil || upperBound == nil || calendar.startOfDay(for: lowerBound!) <= calendar.startOfDay(for: upperBound!))
        self.calendar = calendar
        self.lowerBound = lowerBound.map { calendar.startOfDay(for: $0) }
        self.upperBound = upperBound.map { calendar.startOfDay(for: $0) }
    }

    func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }
    func adding(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date)!
    }
    func week(_ date: Date) -> Date {
        adding(-((calendar.component(.weekday, from: date) + 5) % 7), to: day(date))
    }
    func contains(_ date: Date) -> Bool {
        let value = day(date)
        return (lowerBound.map { value >= $0 } ?? true) && (upperBound.map { value <= $0 } ?? true)
    }
    func clamped(_ date: Date) -> Date {
        var result = day(date)
        if let lowerBound { result = max(result, lowerBound) }
        if let upperBound { result = min(result, upperBound) }
        return result
    }
    func adjacentSelection(from date: Date, direction: Int) -> Date? {
        let proposed = adding(direction * 7, to: day(date))
        let result = clamped(proposed)
        return week(result) == week(proposed) ? result : nil
    }
}
