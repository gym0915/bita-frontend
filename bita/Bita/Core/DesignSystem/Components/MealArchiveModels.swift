/**
 * [INPUT]: 依赖食记展示投影、分析状态和 SwiftUI。
 * [OUTPUT]: 提供营养界面状态、卡片贴纸、食物分类与识别进度。
 * [POS]: 食记列表与详情共用分析状态的渲染规则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import SwiftUI
import UIKit

enum MealFoodCategory {
    static func emoji(for code: String) -> String? {
        switch code {
        case "sauces_seasonings": "🥣"
        case "basics": "🥣"
        case "baking_desserts": "🍰"
        case "noodles_dough": "🍜"
        case "grains_tubers": "🍚"
        case "red_meat": "🥩"
        case "poultry": "🍗"
        case "seafood": "🐟"
        case "eggs": "🥚"
        case "legumes_soy": "🫘"
        case "vegetables": "🥬"
        case "soups": "🥣"
        case "fruits": "🥝"
        case "snacks": "🍿"
        case "beverages": "🥤"
        case "dairy": "🥛"
        case "water": "💧"
        case "supplements": "💊"
        case "other": "🍽️"
        default: nil
        }
    }
}

enum MealIngredientCategory {
    static func emoji(for code: String) -> String? {
        switch code {
        case "grains_tubers": "🌾"
        case "legumes_soy": "🫘"
        case "vegetables": "🥬"
        case "mushrooms_algae": "🍄"
        case "fruits": "🥝"
        case "nuts_seeds": "🥜"
        case "red_meat": "🥩"
        case "poultry": "🍗"
        case "seafood": "🐟"
        case "eggs": "🥚"
        case "dairy": "🥛"
        case "oils_fats": "🧀"
        case "sugars_sweeteners": "🍯"
        case "seasonings_spices": "🧂"
        case "tea_coffee_cocoa": "☕"
        case "alcohol": "🍷"
        case "water": "💧"
        case "other": "📦"
        default: nil
        }
    }
}

enum MealCookingMethod: String, CaseIterable {
    case deep_fry
    case saute
    case pan_fry
    case flash_fry
    case steam
    case boil
    case stew
    case braise
    case master_stock
    case hot_pot_dip
    case simmer_covered
    case thick_stew
    case blanch
    case long_simmer
    case griddle
    case roast
    case smoke
    case cold_mix
    case raw
    case pickle_cure
    case ferment
    case chill_set
    case blend_brew
    case other

    var title: LocalizedStringKey {
        switch self {
        case .deep_fry: "meal.cookingMethod.deep_fry"
        case .saute: "meal.cookingMethod.saute"
        case .pan_fry: "meal.cookingMethod.pan_fry"
        case .flash_fry: "meal.cookingMethod.flash_fry"
        case .steam: "meal.cookingMethod.steam"
        case .boil: "meal.cookingMethod.boil"
        case .stew: "meal.cookingMethod.stew"
        case .braise: "meal.cookingMethod.braise"
        case .master_stock: "meal.cookingMethod.master_stock"
        case .hot_pot_dip: "meal.cookingMethod.hot_pot_dip"
        case .simmer_covered: "meal.cookingMethod.simmer_covered"
        case .thick_stew: "meal.cookingMethod.thick_stew"
        case .blanch: "meal.cookingMethod.blanch"
        case .long_simmer: "meal.cookingMethod.long_simmer"
        case .griddle: "meal.cookingMethod.griddle"
        case .roast: "meal.cookingMethod.roast"
        case .smoke: "meal.cookingMethod.smoke"
        case .cold_mix: "meal.cookingMethod.cold_mix"
        case .raw: "meal.cookingMethod.raw"
        case .pickle_cure: "meal.cookingMethod.pickle_cure"
        case .ferment: "meal.cookingMethod.ferment"
        case .chill_set: "meal.cookingMethod.chill_set"
        case .blend_brew: "meal.cookingMethod.blend_brew"
        case .other: "meal.cookingMethod.other"
        }
    }
}

enum MealRecognitionError: Error { case failed }

struct MealAnalysisDisplay {
    var isAnalyzing = true
    var name = ""
    var recognition: ObjectRecognition? = nil
    var failed = false
    var startedAt = Date()
    var messageChoices = [5, 3, 3, 3, 3, 4].map { Int.random(in: 0..<$0) }
}

enum MealNutritionPresentation: Equatable {
    case analyzing, inedible, completed, retry

    init(photo: MealPhoto, analysis: MealAnalysisDisplay?, hasNutrition: Bool) {
        if analysis?.isAnalyzing == true || photo.imageRecognitionStatus == "analyzing" {
            self = .analyzing
        } else if (photo.edible ?? photo.snapshot?.recognition?.edible ?? analysis?.recognition?.edible) == false {
            self = .inedible
        } else {
            self = hasNutrition ? .completed : .retry
        }
    }
}

enum MealCardLabel: Equatable {
    case analyzing, name(String), retry, none

    init(photo: MealPhoto, analysis: MealAnalysisDisplay?) {
        let state = MealNutritionPresentation(photo: photo, analysis: analysis, hasNutrition: photo.revisedName != nil)
        let name = [photo.revisedName, analysis?.name, photo.name].compactMap { $0 }.first { !$0.isEmpty }
        if state == .analyzing {
            self = .analyzing
        } else if state != .inedible && state != .completed &&
                    (photo.imageRecognitionStatus == "failed" || photo.recognitionFailed || analysis?.failed == true) {
            self = .retry
        } else {
            self = name.map(Self.name) ?? .none
        }
    }
}

enum MealStickerGenerationState: String {
    case pending, generating, failed, completed
}

struct MealAnalysisProgressView: View {
    let analysis: MealAnalysisDisplay

    nonisolated static func stage(elapsed: TimeInterval) -> Int {
        switch elapsed {
        case ..<3: 0
        case ..<8: 1
        case ..<15: 2
        case ..<25: 3
        case ..<60: 4
        default: 5
        }
    }

    var body: some View {
        TimelineView(.periodic(from: analysis.startedAt, by: 1)) { context in
            let stage = Self.stage(elapsed: context.date.timeIntervalSince(analysis.startedAt))
            let key = "mealArchive.progress.\(stage).\(analysis.messageChoices[stage])"
            ProgressView { Text(LocalizedStringKey(key)).qiShiTypography(.detailStepNumber) }
                .accessibilityIdentifier("meal-analysis-loading")
        }
    }
}

/// 只读取顶层字符串，避免把 foods 或 ingredients 中的 name 当作图片名称。
enum MealAnalysisJSONPreview {
    static func value(_ key: String, in input: String) -> String? {
        let chars = Array(input)
        var depth = 0
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "{" || c == "[" { depth += 1; i += 1; continue }
            if c == "}" || c == "]" { depth -= 1; i += 1; continue }
            guard c == "\"" else { i += 1; continue }
            let start = i
            i += 1
            var escaped = false
            while i < chars.count {
                if escaped { escaped = false; i += 1; continue }
                if chars[i] == "\\" { escaped = true; i += 1; continue }
                if chars[i] == "\"" { break }
                i += 1
            }
            guard i < chars.count else { return nil }
            let token = String(chars[start...i])
            i += 1
            guard depth == 1, (try? JSONDecoder().decode(String.self, from: Data(token.utf8))) == key else { continue }
            while i < chars.count && chars[i].isWhitespace { i += 1 }
            guard i < chars.count, chars[i] == ":" else { continue }
            i += 1
            while i < chars.count && chars[i].isWhitespace { i += 1 }
            guard i < chars.count, chars[i] == "\"" else { return nil }
            let valueStart = i
            i += 1
            escaped = false
            while i < chars.count {
                if escaped { escaped = false; i += 1; continue }
                if chars[i] == "\\" { escaped = true; i += 1; continue }
                if chars[i] == "\"" {
                    return try? JSONDecoder().decode(String.self, from: Data(String(chars[valueStart...i]).utf8))
                }
                i += 1
            }
            // 等待未完成的 JSON 转义，避免显示损坏字符。
            var end = chars.count
            while end > valueStart {
                let candidate = String(chars[valueStart..<end]) + "\""
                if let value = try? JSONDecoder().decode(String.self, from: Data(candidate.utf8)) { return value }
                end -= 1
            }
            return ""
        }
        return nil
    }
}


struct MealMicrophoneTip: View {
    @AppStorage("meal.microphoneTipDismissed") private var isDismissed = false

    var body: some View {
        if !isDismissed {
            HStack(spacing: QiShiSpacing.xSmall) {
                Text("mealDetail.microphoneTip")
                    .accessibilityIdentifier("meal-microphone-tip")
                    .qiShiTypography(.detailStepNumber)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { isDismissed = true } label: {
                    QiShiIconView(icon: .close, size: QiShiIconSize.small, isDecorative: true)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("icon.close.label"))
                .accessibilityIdentifier("meal-microphone-tip-close")
            }
            .padding(.leading, QiShiSpacing.regular)
            .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: QiShiRadius.controlRegular))
            .overlay {
                RoundedRectangle(cornerRadius: QiShiRadius.controlRegular)
                    .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                    .allowsHitTesting(false)
            }
            .qiShiShadow(.imageSoft)
            .frame(width: 280)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
