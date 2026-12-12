/**
 * [INPUT]: 依赖 Foundation 的公历、时区和日期。
 * [OUTPUT]: 提供食记归属日期键、日历区间和固定时区时分。
 * [POS]: 食记仓库和界面共用日期表示。归属日期独立于记录时刻。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum MealLocalDateFormatter {
    static func recordingTimezoneIdentifier(for timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let identifier = timeZone.identifier
        return identifier == "GMT" || TimeZone.knownTimeZoneIdentifiers.contains(identifier)
            ? identifier : "Asia/Shanghai"
    }

    static func localDateString(for date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    static func localDateString(from date: Date, in calendar: Calendar) -> String {
        localDateString(for: date, timeZone: calendar.timeZone)
    }

    static func date(fromLocalDate localDate: String, in calendar: Calendar) -> Date? {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let components = localDate.split(separator: "-").compactMap { Int($0) }
        guard components.count == 3,
              let date = gregorian.date(from: DateComponents(year: components[0], month: components[1], day: components[2])),
              localDateString(for: date, timeZone: calendar.timeZone) == localDate else { return nil }
        return calendar.startOfDay(for: date)
    }

    static func localDateRange(from start: Date, to end: Date, in calendar: Calendar)
        -> (startLocalDate: String, endExclusiveLocalDate: String) {
        (localDateString(from: start, in: calendar), localDateString(from: end, in: calendar))
    }

    static func formatMealTime(_ date: Date, timezoneIdentifier: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezoneIdentifier) ?? .autoupdatingCurrent
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0)
    }
}
