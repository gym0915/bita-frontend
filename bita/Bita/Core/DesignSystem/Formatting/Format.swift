/**
 * [INPUT]: 依赖 Foundation、区域设置和应用语言包。
 * [OUTPUT]: 提供时长、份量、质量和本地化文案查询。
 * [POS]: 设计系统为界面按区域格式化数值，并按指定语言读取文案。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum QiShiFormat {
    /// 按 60 分钟/小时、24 小时/天、7 天/周、30 天/月和 365 天/年换算。
    static func duration(minutes: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let formatKey: String
        let value: Double
        switch minutes {
        case ..<60:
            formatKey = "duration.minutesFormat"
            value = minutes
        case ..<(60 * 24):
            formatKey = "duration.hoursFormat"
            value = minutes / 60
        case ..<(60 * 24 * 7):
            formatKey = "duration.daysFormat"
            value = minutes / (60 * 24)
        case ..<(60 * 24 * 30):
            formatKey = "duration.weeksFormat"
            value = minutes / (60 * 24 * 7)
        case ..<(60 * 24 * 365):
            formatKey = "duration.monthsFormat"
            value = minutes / (60 * 24 * 30)
        default:
            formatKey = "duration.yearsFormat"
            value = minutes / (60 * 24 * 365)
        }

        let amount = value.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        let format = localizedString(formatKey, locale: locale)
        return String(format: format, locale: locale, amount)
    }

    static func date(_ date: Date, locale: Locale = .autoupdatingCurrent) -> String {
        date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted)
                .locale(locale)
        )
    }

    static func decimal(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        value.formatted(
            .number
                .precision(.fractionLength(0...1))
                .locale(locale)
        )
    }

    static func calories(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: value, unit: UnitEnergy.kilocalories)
            .formatted(
                .measurement(
                    width: .abbreviated,
                    usage: .food,
                    numberFormatStyle: .number.precision(.fractionLength(0))
                )
                .locale(locale)
            )
    }

    static func portion(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let count = value.formatted(
            .number
                .precision(.fractionLength(0...1))
                .locale(locale)
        )
        let unit = localizedString("unit.serving", locale: locale)
        return "\(count) \(unit)"
    }

    static func massInGrams(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: value, unit: UnitMass.grams)
            .formatted(
                .measurement(
                    width: .abbreviated,
                    numberFormatStyle: .number.precision(.fractionLength(0...1))
                )
                .locale(locale)
            )
    }

    static func localizedString(_ key: String, locale: Locale) -> String {
        let requestedLanguage = locale.language.languageCode
        let localization = Bundle.main.localizations.first { identifier in
            Locale(identifier: identifier).language.languageCode == requestedLanguage
        }

        guard
            let localization,
            let path = Bundle.main.path(forResource: localization, ofType: "lproj"),
            let bundle = Bundle(path: path)
        else {
            return String(localized: String.LocalizationValue(key), locale: locale)
        }

        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }
}
