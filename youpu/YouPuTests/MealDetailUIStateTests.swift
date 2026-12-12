/**
 * [INPUT]: 依赖食记展示投影、营养界面状态和本地化目录。
 * [OUTPUT]: 验证四种营养状态、远端重试与营养说明。
 * [POS]: 单元测试覆盖列表贴纸和详情卡片共用的分支规则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import UIKit
@testable import YouPu

@MainActor
struct MealDetailUIStateTests {
    @Test func localAndRemoteMealsUseSamePresentationRules() {
        for remote in [false, true] {
            var photo = MealPhoto(id: UUID(), savedAt: .now, image: UIImage(), isSyncedFromRemote: remote)

            photo.imageRecognitionStatus = "analyzing"
            #expect(MealNutritionPresentation(photo: photo, analysis: nil, hasNutrition: false) == .analyzing)
            #expect(MealCardLabel(photo: photo, analysis: nil) == .analyzing)

            photo.imageRecognitionStatus = "failed"
            #expect(MealNutritionPresentation(photo: photo, analysis: nil, hasNutrition: false) == .retry)
            #expect(MealCardLabel(photo: photo, analysis: nil) == .retry)

            photo.edible = false
            photo.name = "瓷盘"
            photo.initialSummary = "这是一个瓷盘。"
            #expect(MealNutritionPresentation(photo: photo, analysis: nil, hasNutrition: false) == .inedible)
            #expect(MealCardLabel(photo: photo, analysis: nil) == .name("瓷盘"))

            photo.edible = true
            photo.imageRecognitionStatus = "succeeded"
            photo.revisedName = "番茄"
            #expect(MealNutritionPresentation(photo: photo, analysis: nil, hasNutrition: true) == .completed)
            #expect(MealCardLabel(photo: photo, analysis: nil) == .name("番茄"))
        }
    }

    @Test func activeLocalRetryTakesPrecedenceOverPreviousFailure() {
        let photo = MealPhoto(id: UUID(), savedAt: .now, image: UIImage(),
                             isSyncedFromRemote: true, imageRecognitionStatus: "failed")
        let retry = MealAnalysisDisplay(isAnalyzing: true)
        #expect(MealNutritionPresentation(photo: photo, analysis: retry, hasNutrition: false) == .analyzing)
        #expect(MealCardLabel(photo: photo, analysis: retry) == .analyzing)
    }

    @Test(arguments: [true, false], [true, false])
    func ingredientKeepsPreparedWeightSeparateFromIntake(foodEaten: Bool, ingredientEaten: Bool) {
        let ingredient = MealNutritionSnapshot.Ingredient(
            id: UUID(), name: "鸡蛋", category: "eggs", emoji: nil,
            estimatedRetainedGrams: 100, estimatedEatenGrams: ingredientEaten ? 60 : 0,
            eaten: ingredientEaten, isDeleted: false, nutrition: .unknown, assumption: nil
        )
        let row = MealFoodIngredient(ingredient, foodEaten: foodEaten)
        #expect(row.name == "鸡蛋")
        #expect(row.isUneaten == !(foodEaten && ingredientEaten))
        #expect(row.intakeGrams == (foodEaten && ingredientEaten ? 60 : nil))
        #expect(row.preparedGrams == 100)
    }

    @Test func uneatenCopyUsesStatusAndApproximateWeight() throws {
        let path = try #require(Bundle.main.path(forResource: "zh-Hans", ofType: "lproj"))
        let chinese = try #require(Bundle(path: path))
        #expect(chinese.localizedString(forKey: "mealEdit.notEaten", value: nil, table: nil) == "未食用")
        let weight = chinese.localizedString(forKey: "mealDetail.preparedWeight %@", value: nil, table: nil)
        #expect(String(format: weight, "100") == "≈100 g")
    }

    @Test func estimateDisclaimerUsesStableIdentifierAndChineseCopy() throws {
        let path = try #require(Bundle.main.path(forResource: "zh-Hans", ofType: "lproj"))
        let chinese = try #require(Bundle(path: path))
        let copy = chinese.localizedString(forKey: "mealDetail.nutritionEstimateDisclaimer", value: nil, table: nil)
        #expect(copy == "营养数据为 AI 估算，仅供参考；可在下方对话微调实际食量")
        #expect(MealDetailView.nutritionDisclaimerAccessibilityIdentifier == "meal-detail-nutrition-disclaimer")
    }
}
