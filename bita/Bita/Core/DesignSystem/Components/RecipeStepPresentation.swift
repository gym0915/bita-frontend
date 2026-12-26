/**
 * [INPUT]: 依赖 Recipe 和设计系统的高亮颜色。
 * [OUTPUT]: 提供带用量目标的步骤展示片段、食谱数量与可替代食材格式。
 * [POS]: 详情页和灶单共用的展示层。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 仅构造展示片段，不改写菜谱正文或已保存的用量。
struct RecipeStepPresentation: Equatable {
    struct Segment: Equatable {
        var text: String
        var isQuantity = false
        var usage: Recipe.IngredientUsage? = nil
    }

    let segments: [Segment]
    let unanchoredUsages: [Recipe.IngredientUsage]
    let additionalTimers: [Recipe.Timer]

    init(details: String, usages: [Recipe.IngredientUsage], timers: [Recipe.Timer], locale: Locale) {
        let characters = Array(details)
        var insertions: [Int: [Recipe.IngredientUsage]] = [:]
        var fallback: [Recipe.IngredientUsage] = []
        for usage in usages {
            if let anchor = usage.anchor, !anchor.isEmpty, let range = details.range(of: anchor) {
                let end = details.distance(from: details.startIndex, to: range.upperBound)
                insertions[end, default: []].append(usage)
            } else {
                fallback.append(usage)
            }
        }
        var result: [Segment] = []
        func append(_ text: String, isQuantity: Bool = false) {
            if result.last?.isQuantity == isQuantity {
                result[result.count - 1].text += text
            } else {
                result.append(.init(text: text, isQuantity: isQuantity))
            }
        }
        for index in characters.indices {
            append(String(characters[index]))
            if let values = insertions[index + 1] {
                for usage in values {
                    let amount = RecipeDisplayFormat.amount(usage.quantityValue, unit: usage.quantityUnit, modifier: usage.quantityModifier, locale: locale)
                    let label = values.count > 1 ? usage.name + " " + amount : amount
                    result.append(.init(text: "（" + label + "）", isQuantity: true, usage: usage))
                }
            }
        }
        segments = result
        unanchoredUsages = fallback
        additionalTimers = timers.filter { $0.text.isEmpty || !details.contains($0.text) }
    }

    static func highlightedText(_ text: String, highlights: [String]) -> AttributedString {
        attributed(
            text,
            highlightedOffsets: highlightedCharacterOffsets(in: text, highlights: highlights),
            characterOffset: 0
        )
    }

    static func highlightedTokens(
        _ tokens: [String],
        sourceText: String,
        highlights: [String]
    ) -> [AttributedString] {
        let highlightedOffsets = highlightedCharacterOffsets(in: sourceText, highlights: highlights)
        var characterOffset = 0
        return tokens.map { token in
            defer { characterOffset += token.count }
            return attributed(token, highlightedOffsets: highlightedOffsets, characterOffset: characterOffset)
        }
    }

    static func highlightedCharacterOffsets(in text: String, highlights: [String]) -> Set<Int> {
        let characters = Array(text)
        var result = Set<Int>()

        for rawHighlight in highlights {
            let highlight = rawHighlight.trimmingCharacters(in: .whitespacesAndNewlines)
            let highlightedCharacters = Array(highlight)
            guard !highlightedCharacters.isEmpty, highlightedCharacters.count <= characters.count else { continue }

            for start in 0...(characters.count - highlightedCharacters.count) {
                let end = start + highlightedCharacters.count
                guard characters[start..<end].elementsEqual(highlightedCharacters) else { continue }
                result.formUnion(start..<end)
            }
        }
        return result
    }

    private static func attributed(
        _ text: String,
        highlightedOffsets: Set<Int>,
        characterOffset: Int
    ) -> AttributedString {
        var result = AttributedString()
        for (offset, character) in text.enumerated() {
            var value = AttributedString(String(character))
            if highlightedOffsets.contains(characterOffset + offset) {
                value.backgroundColor = QiShiColor.readingHighlight
                value.inlinePresentationIntent = .stronglyEmphasized
            }
            result += value
        }
        return result
    }
}

enum RecipeDisplayFormat {
    static func amount(_ value: Double, unit: String, modifier: String? = nil, locale: Locale) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0...6)).locale(locale))
        return unit.isEmpty ? number : number + " " + (modifier ?? "") + unit
    }

    static func ingredientAmount(_ ingredient: Recipe.Ingredient, locale: Locale) -> String {
        guard !ingredient.quantities.isEmpty else {
            return localized("recipeDetail.amountUnavailable", locale: locale)
        }
        let amount = ingredient.quantities.map {
            self.amount($0.value, unit: $0.unit, modifier: $0.modifier, locale: locale)
        }.joined(separator: " + ")
        guard ingredient.isEstimated else { return amount }
        return String(
            format: localized("recipeDetail.approximateAmountFormat", locale: locale),
            locale: locale,
            amount
        )
    }

    static func ingredientSubstitutes(_ substitutes: [String], locale: Locale) -> String? {
        var seen = Set<String>()
        let normalized = substitutes.compactMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return nil }
            return trimmed
        }
        guard !normalized.isEmpty else { return nil }
        let prefix = localized("recipeDetail.ingredient.substitutePrefix", locale: locale)
        let separator = locale.language.languageCode == .english ? ", " : "、"
        return prefix + normalized.joined(separator: separator)
    }

    static func localized(_ key: String, locale: Locale) -> String {
        let language = locale.language.languageCode == .english ? "en" : "zh-Hans"
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    static func minutes(_ value: Double, locale: Locale) -> String {
        String(format: localized("duration.minutesFormat", locale: locale), locale: locale,
               amount(value, unit: "", locale: locale))
    }

    static func totalTime(_ time: Recipe.Time, locale: Locale) -> String {
        let statedText = time.stated?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let minutes = time.totalMinutes, minutes.isFinite else {
            if let statedText, !statedText.isEmpty { return statedText }
            return localized("recipeDetail.timeUnavailable", locale: locale)
        }

        if minutes < 60, let statedText, !statedText.isEmpty {
            return statedText
        }

        let formattedTime = QiShiFormat.duration(minutes: minutes, locale: locale)
        guard let statedText, isApproximate(statedText) else { return formattedTime }
        return String(format: localized("recipeDetail.approximateTimeFormat", locale: locale), locale: locale, formattedTime)
    }

    private static func isApproximate(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return ["约", "左右", "about", "approx", "around", "roughly"].contains(where: lowercased.contains)
    }

    static func servings(_ servings: Recipe.Servings, locale: Locale) -> String {
        if let stated = servings.stated { return stated }
        guard let people = servings.estimatedPeople, people.isFinite else {
            return localized("recipeDetail.servingsUnavailable", locale: locale)
        }
        return String(format: localized("recipeDetail.peopleFormat", locale: locale), locale: locale,
                      amount(people, unit: "", locale: locale))
    }

    static func timer(_ timer: Recipe.Timer, locale: Locale) -> String {
        if !timer.text.isEmpty { return timer.text }
        return String(format: localized("recipeDetail.secondsFormat", locale: locale), locale: locale,
                      timer.seconds.formatted(.number.locale(locale)))
    }
}
