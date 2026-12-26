/**
 * [INPUT]: 依赖食谱样本、计时器、灶单与详情展示格式。
 * [OUTPUT]: 验证详情、灶单快照、用量和分类展示。
 * [POS]: 食谱展示与灶单业务回归。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import SwiftData
@testable import Bita

struct RecipeV16DetailPresentationTests {
    private let chinese = Locale(identifier: "zh_Hans_CN")
    private let english = Locale(identifier: "en_US")

    @Test("通用时长格式按区间选择单位")
    func durationFormatting() {
        #expect(QiShiFormat.duration(minutes: 59, locale: chinese) == "59 分钟")
        #expect(QiShiFormat.duration(minutes: 60, locale: chinese) == "1 小时")
        #expect(QiShiFormat.duration(minutes: 1_435, locale: chinese) == "23.9 小时")
        #expect(QiShiFormat.duration(minutes: 1_440, locale: chinese) == "1 天")
        #expect(QiShiFormat.duration(minutes: 10_079, locale: chinese) == "7 天")
        #expect(QiShiFormat.duration(minutes: 10_080, locale: chinese) == "1 周")
        #expect(QiShiFormat.duration(minutes: 43_199, locale: chinese) == "4.3 周")
        #expect(QiShiFormat.duration(minutes: 43_200, locale: chinese) == "1 个月")
        #expect(QiShiFormat.duration(minutes: 525_599, locale: chinese) == "12.2 个月")
        #expect(QiShiFormat.duration(minutes: 525_600, locale: chinese) == "1 年")
        #expect(QiShiFormat.duration(minutes: 1_051_200, locale: english) == "2 yr")
    }

    @Test("总时长在小时以上时转换单位并保留约数提示")
    func totalTimeConvertsLongDurations() {
        #expect(RecipeDisplayFormat.totalTime(.init(stated: .init(minutes: 100, text: "约100分钟")), locale: chinese) == "约1.7 小时")
        #expect(RecipeDisplayFormat.totalTime(.init(stated: .init(minutes: 10_099, text: "10,099 分钟")), locale: chinese) == "1 周")
        #expect(RecipeDisplayFormat.totalTime(.init(stated: .init(minutes: 120, text: "about 120 minutes")), locale: english) == "About 2 hr")
    }

    @Test("详情食材用量仅在估算时增加约数提示")
    func ingredientAmountMarksEstimates() {
        let usages = [
            Recipe.Use(at: "备料", quantityValue: 2, unit: "勺", anchor: nil),
            Recipe.Use(at: "烹饪", quantityValue: 5, unit: "g", anchor: nil),
        ]
        let estimated = Recipe.Ingredient(name: "糖", isEstimated: true, uses: usages)
        let stated = Recipe.Ingredient(name: "糖", isEstimated: false, uses: usages)

        #expect(RecipeDisplayFormat.ingredientAmount(estimated, locale: chinese) == "约2 勺 + 5 g")
        #expect(RecipeDisplayFormat.ingredientAmount(estimated, locale: english) == "About 2 勺 + 5 g")
        #expect(RecipeDisplayFormat.ingredientAmount(stated, locale: chinese) == "2 勺 + 5 g")
    }

    @Test("可替代食材格式化支持中英文并去重清洗空白")
    func ingredientSubstitutesFormatting() {
        #expect(RecipeDisplayFormat.ingredientSubstitutes([" 牛肋条 ", "", "牛腩", "牛肋条"], locale: chinese) == "可替代：牛肋条、牛腩")
        #expect(RecipeDisplayFormat.ingredientSubstitutes(["Short rib", "brisket", "Brisket", "  "], locale: english) == "Substitute: Short rib, brisket")
        #expect(RecipeDisplayFormat.ingredientSubstitutes([" ", ""], locale: chinese) == nil)
    }

    @Test("原文时长不重复插入，未写入正文的计时保持只读展示")
    func timersDoNotRepeatBody() {
        let inBody = Recipe.Timer(label: "腌制", seconds: 600, text: "10分钟")
        let separate = Recipe.Timer(label: "等待", seconds: 5, text: "5秒")
        let missingText = Recipe.Timer(label: "静置", seconds: 90, text: "")
        let projection = RecipeStepPresentation(details: "腌制10分钟。",  usages: [],
            timers: [inBody, separate, missingText], locale: chinese)
        #expect(projection.segments.map(\.text).joined() == "腌制10分钟。")
        #expect(projection.additionalTimers == [separate, missingText])
        #expect(RecipeDisplayFormat.timer(separate, locale: chinese) == "5秒")
        #expect(RecipeDisplayFormat.timer(missingText, locale: english) == "90 sec")
    }

    @Test("倒计时入口紧跟包含计时文本的句子")
    func timerSentencePlacement() {
        let timers = [
            Recipe.Timer(label: "腌制", seconds: 600, text: "10分钟"),
            Recipe.Timer(label: "等待", seconds: 300, text: "5分钟"),
            Recipe.Timer(label: "备用", seconds: 60, text: "")
        ]
        let sentences = CookingTimerSentence.make(details: "拌匀后腌制10分钟。随后等待5分钟。", timers: timers)
        #expect(sentences.map(\.text) == ["拌匀后腌制10分钟。", "随后等待5分钟。"])
        #expect(sentences.map(\.timerIndices) == [[0], [1, 2]])

        let sentencesWithBlankLines = CookingTimerSentence.make(
            details: "加入调料，抓匀。\n\n腌制5分钟。",
            timers: [timers[1]]
        )
        #expect(sentencesWithBlankLines.map(\.text) == ["加入调料，抓匀。", "腌制5分钟。"])
        #expect(sentencesWithBlankLines.map(\.timerIndices) == [[], [0]])

        let repeatedTimers = [
            Recipe.Timer(label: "煮配菜", seconds: 180, text: "3分钟"),
            Recipe.Timer(label: "煮豆腐", seconds: 180, text: "3分钟")
        ]
        let repeatedSentences = CookingTimerSentence.make(
            details: "水开后继续煮3分钟。\n\n放入豆腐和黄瓜，转最大火煮3分钟。",
            timers: repeatedTimers
        )
        #expect(repeatedSentences.map(\.timerIndices) == [[0], [1]])

        let boundaryTimers = [
            Recipe.Timer(label: "慢炖", seconds: 21_600, text: "6小时"),
            Recipe.Timer(label: "腌制", seconds: 604_800, text: "1周")
        ]
        let boundarySentences = CookingTimerSentence.make(
            details: "小火慢炖6小时。冷藏腌制1周。",
            timers: boundaryTimers
        )
        #expect(boundarySentences.map(\.timerIndices) == [[0], []])
    }

    @Test("倒计时正文分片保留内容并避免拆开英文单词")
    func timerFlowTokensPreserveText() {
        let text = "腌制 10 minutes，就可以。"
        let tokens = CookingTimerFlowLayout.tokens(for: text)
        #expect(tokens.joined() == text)
        #expect(tokens.contains("minutes，"))
        #expect(tokens.last == "以。")
    }

    @Test("灶单步骤高亮精确匹配全部重复片段并合并重叠范围")
    func cookingStepHighlightsMatchSavedText() {
        let text = "开大火煮至沸腾，再用大火收汁。"
        let offsets = RecipeStepPresentation.highlightedCharacterOffsets(
            in: text,
            highlights: ["大火", "火煮至", "不存在", ""]
        )

        #expect(offsets == Set([1, 2, 3, 4, 10, 11]))

        let tokens = CookingTimerFlowLayout.tokens(for: text)
        let attributedTokens = RecipeStepPresentation.highlightedTokens(
            tokens,
            sourceText: text,
            highlights: ["大火"]
        )
        #expect(attributedTokens.map { String($0.characters) }.joined() == text)
    }

    @Test("倒计时暂停后可从剩余时间继续")
    @MainActor
    func countdownPauseAndResume() {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)
        store.toggle("step", duration: 600, at: start)
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(90)) == 510)
        store.toggle("step", duration: 600, at: start.addingTimeInterval(90))
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(200)) == 510)
        store.toggle("step", duration: 600, at: start.addingTimeInterval(200))
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(210)) == 500)
        store.toggle("step", duration: 600, at: start.addingTimeInterval(800))
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(800)) == 600)
        store.restart("step", duration: 600, at: start.addingTimeInterval(900))
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(900)) == 600)
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(910)) == 590)
        store.cancel("step")
        #expect(store.entries["step"] == nil)
    }

    @Test("清空全部倒计时")
    @MainActor
    func cancelAllClearsCountdowns() {
        let store = CookingCountdownStore()
        store.toggle("first", duration: 60)
        store.toggle("second", duration: 120)
        store.cancelAll()
        #expect(store.entries.isEmpty)
        #expect(store.nextRunningTimer(at: .now) == nil)
    }

    @Test("底栏显示最先到时的运行中倒计时")
    @MainActor
    func nearestRunningCountdown() {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)
        store.toggle("marinate", duration: 300, label: "腌制", at: start)
        store.toggle("boil", duration: 180, label: "煮制", at: start)
        #expect(store.nextRunningTimer(at: start)?.label == "煮制")
        #expect(store.nextRunningTimer(at: start)?.remainingSeconds == 180)
        #expect(store.nextRunningTimer(at: start)?.totalSeconds == 180)
        #expect(store.nextRunningTimer(at: start)?.remainingProgress == 1)
        #expect(store.nextRunningTimer(at: start)?.queueCount == 2)

        store.toggle("boil", duration: 180, label: "煮制", at: start.addingTimeInterval(30))
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(30))?.label == "腌制")
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(30))?.totalSeconds == 300)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(30))?.remainingProgress == 0.9)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(30))?.queueCount == 1)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(300))?.remainingSeconds == 0)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(300))?.remainingProgress == 0)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(305)) == nil)

        store.toggle("week-cure", duration: 604_800, label: "腌制一周", at: start)
        #expect(store.entries["week-cure"] == nil)
    }

    @Test("到点计时器显示五秒后再切换队列")
    @MainActor
    func completedCountdownRemainsVisibleBriefly() {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)
        let preparation = CookingCountdownStore.Destination(
            dishID: UUID(), stepID: UUID(), phase: .preparation
        )
        let cooking = CookingCountdownStore.Destination(
            dishID: UUID(), stepID: UUID(), phase: .cooking
        )
        store.toggle("first", duration: 10, label: "第一项", destination: preparation, at: start)
        store.toggle("second", duration: 30, label: "第二项", destination: cooking, at: start)

        #expect(store.nextRunningTimer(at: start.addingTimeInterval(10))?.label == "第一项")
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(10))?.remainingSeconds == 0)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(10))?.destination == preparation)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(14))?.queueCount == 2)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(15))?.label == "第二项")
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(15))?.destination == cooking)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(15))?.queueCount == 1)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(35)) == nil)
    }

    @Test("移除菜谱时只清理其计时器")
    @MainActor
    func removingDishCancelsItsTimers() async {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)
        let removedDishID = UUID()
        let otherDishID = UUID()
        store.toggle("removed-1", duration: 60, destination: .init(
            dishID: removedDishID, stepID: UUID(), phase: .preparation
        ), at: start)
        store.toggle("removed-2", duration: 90, destination: .init(
            dishID: removedDishID, stepID: UUID(), phase: .cooking
        ), at: start)
        store.toggle("other", duration: 120, destination: .init(
            dishID: otherDishID, stepID: UUID(), phase: .cooking
        ), at: start)

        await store.cancelAlarms(forDishID: removedDishID)

        #expect(store.entries["removed-1"] == nil)
        #expect(store.entries["removed-2"] == nil)
        #expect(store.entries["other"] != nil)
        #expect(store.nextRunningTimer(at: start)?.queueCount == 1)
    }
}

struct RecipeV16CookingListTests {
    @Test("灶单快照的步骤用量和数据与原菜谱一致")
    func snapshotPresentation() throws {
        let recipe = try Recipe(confirmedDraft: JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data()))
        let dish = CookingList.DishSnapshot(recipe: recipe)
        #expect(dish.prepActiveMinutes == recipe.time.prepActiveMinutes)
        #expect(dish.prepWaitMinutes == recipe.time.prepWaitMinutes)
        #expect(dish.stepsActiveMinutes == recipe.time.stepsActiveMinutes)
        #expect(dish.stepsWaitMinutes == recipe.time.stepsWaitMinutes)
        #expect(dish.preparationMinutes == recipe.time.preparationMinutes)
        #expect(dish.cookingMinutes == recipe.time.stepsMinutes)
        #expect(dish.equipment == recipe.equipment)
        #expect(dish.tools == recipe.tools)
        #expect(dish.preparation == recipe.preparation)
        #expect(dish.cookingSteps == recipe.steps)
        #expect(dish.tips == recipe.tips)
        for name in recipe.preparation.map(\.step) + recipe.steps.map(\.step) {
            #expect(dish.ingredientUsages(forStep: name) == recipe.ingredientUsages(forStep: name))
        }
        let restored = try JSONDecoder().decode(CookingList.DishSnapshot.self, from: JSONEncoder().encode(dish))
        #expect(restored == dish)

    }

}

struct RecipeV18ContractTests {
    @Test("灶单采购按来源分类；同名分类冲突归其他")
    func shoppingCategoriesFromRecipeSnapshots() throws {
        #expect(Recipe.Ingredient.categoryOrder == ["肉类", "水产类", "蔬菜", "谷薯类", "豆类", "菌菇藻类", "蛋类", "乳制品", "油脂类", "调味品", "坚果类", "水果", "饮品类", "其他"])
        var list = CookingList()
        let beef = Recipe(name: "牛肉菜", ingredients: [
            .init(name: "牛肉", category: "肉类"),
            .init(name: "盐", category: "调味品"),
        ])
        let seafood = Recipe(name: "鱼汤", ingredients: [
            .init(name: "鱼", category: "水产类"),
            .init(name: "盐", category: "其他"),
        ])
        let addedBeef = list.add(recipe: beef)
        let addedSeafood = list.add(recipe: seafood)
        #expect(addedBeef)
        #expect(addedSeafood)
        #expect(list.shoppingItems.first { $0.name == "牛肉" }?.category == "肉类")
        #expect(list.shoppingItems.first { $0.name == "鱼" }?.category == "水产类")
        let salt = try #require(list.shoppingItems.first { $0.name == "盐" })
        #expect(salt.category == "其他")
        #expect(salt.sourceRecipeIDs.count == 2)
        #expect(Recipe.Ingredient.normalizedCategory("未知类别") == "其他")
    }

    @Test("灶单采购项汇总并去重食谱中的可替代食材")
    func shoppingItemsAggregateSubstitutes() throws {
        var list = CookingList()
        let stew = Recipe(name: "法式炖牛肉", ingredients: [
            .init(name: "牛肩肉", category: "肉类", substitutes: ["牛肋条", "牛腩"]),
            .init(name: "新鲜百里香", category: "调味品", substitutes: [" 干百里香 ", ""]),
            .init(name: "白洋葱", category: "蔬菜"),
        ])
        let curry = Recipe(name: "咖喱牛肉", ingredients: [
            .init(name: "牛肩肉", category: "肉类", substitutes: ["牛腩", "牛腱"]),
        ])
        let addedStew = list.add(recipe: stew)
        let addedCurry = list.add(recipe: curry)
        #expect(addedStew)
        #expect(addedCurry)

        let beef = try #require(list.shoppingItems.first { $0.name == "牛肩肉" })
        // 后加入的食谱位于 dishes 首位，保留按来源出现顺序去重后的可替代食材。
        #expect(beef.substitutes == ["牛腩", "牛腱", "牛肋条"])

        let thyme = try #require(list.shoppingItems.first { $0.name == "新鲜百里香" })
        #expect(thyme.substitutes == ["干百里香"])

        let onion = try #require(list.shoppingItems.first { $0.name == "白洋葱" })
        #expect(onion.substitutes.isEmpty)
    }

    @Test("食谱样本可解码并保存食材 emoji")
    @MainActor
    func recipeSampleRoundTrip() throws {
        let data = try CurrentRecipeFixture.data()
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: data)
        let stepTips = draft.preparation.flatMap(\.tips) + draft.steps.flatMap(\.tips)
        #expect(stepTips.count == 3)
        #expect(stepTips.allSatisfy { draft.tips.contains($0) })
        #expect(draft.tips.count == 3)
        #expect(draft.category == "staples")
        #expect(draft.emoji == "🥣")
        #expect(draft.ingredients.allSatisfy { !$0.category.isEmpty && !($0.emoji ?? "").isEmpty })
        let recipe = try Recipe(confirmedDraft: draft)
        let restored = try JSONDecoder().decode(RecipePersistencePayload.self,
            from: JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))).recipe()
        #expect(restored.category == recipe.category)
        #expect(restored.emoji == "🥣")
        #expect(restored.tips == draft.tips)
        #expect(restored.preparation.flatMap(\.tips) == draft.preparation.flatMap(\.tips))
        #expect(restored.steps.flatMap(\.tips) == draft.steps.flatMap(\.tips))
        let schema = Schema(versionedSchema: RecipeSchemaV5.self)
        let configuration = ModelConfiguration(
            "V24Tips", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
        )
        let container = try ModelContainer(
            for: schema, migrationPlan: RecipeMigrationPlan.self, configurations: [configuration]
        )
        let repository = try SwiftDataRecipeRepository(container: container)
        try repository.save(recipe)
        let storedRecipe = try repository.recipe(id: recipe.id)
        let saved = try #require(storedRecipe)
        #expect(saved.tips == draft.tips)
        #expect(saved.preparation.flatMap(\.tips) == draft.preparation.flatMap(\.tips))
        #expect(saved.steps.flatMap(\.tips) == draft.steps.flatMap(\.tips))
        #expect(restored.ingredients.map(\.category) == recipe.ingredients.map(\.category))
        #expect(saved.ingredients.map(\.emoji) == draft.ingredients.map(\.emoji))
        #expect(restored.ingredients.map(\.emoji) == draft.ingredients.map(\.emoji))
        #expect(draft.equipment.first?.uses.first?.at == "炒虾油")
        #expect(draft.tools.first?.uses.first?.at == "处理虾")
        #expect(restored.equipment.first?.uses == recipe.equipment.first?.uses)
        #expect(restored.tools.first?.uses == recipe.tools.first?.uses)
        #expect(restored.preparation.map(\.highlights) == draft.preparation.map(\.highlights))
        #expect(restored.steps.map(\.highlights) == draft.steps.map(\.highlights))
        #expect(restored.ingredients.flatMap(\.uses).map(\.quantityModifier) == draft.ingredients.flatMap(\.uses).map(\.quantityModifier))
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any])
        #expect(json["category"] as? String == "staples")
        #expect(json["dish_categories"] == nil)
        #expect(json["scenario_tags"] == nil)
        let preparation = try #require(json["preparation"] as? [[String: Any]])
        #expect(preparation.allSatisfy { $0["highlights"] is [String] })
        #expect(draft.steps.contains { !$0.highlights.isEmpty })
    }

    @Test("V23 用量限定词和高亮经过草稿、菜谱与持久化往返")
    func v23AddedFieldsRoundTrip() throws {
        let use = try JSONDecoder().decode(RecipeDraft.Use.self, from: Data(#"{"at":"备菜","quantity_value":1,"unit":"颗","quantity_modifier":"小","anchor":"洋葱"}"#.utf8))
        #expect(use.quantityModifier == "小")
        let domainUse = Recipe.Use(at: use.at, quantityValue: use.quantityValue, unit: use.unit,
                                   anchor: use.anchor, quantityModifier: use.quantityModifier)
        let savedUse = try JSONDecoder().decode(Recipe.Use.self, from: JSONEncoder().encode(domainUse))
        #expect(savedUse.quantityModifier == "小")
        let step = Recipe.CookingStep(details: "开大火煮至沸腾。", highlights: ["大火", "沸腾"])
        let savedStep = try JSONDecoder().decode(Recipe.CookingStep.self, from: JSONEncoder().encode(step))
        #expect(savedStep.highlights == ["大火", "沸腾"])
    }

}

struct RecipeV28CategoryTests {
    @Test("V28 分类显示中文并按编码筛选")
    @MainActor
    func categoryTabsUseV28Codes() throws {
        let labels = ["肉类", "海鲜", "蔬菜", "蛋豆", "主食", "汤羹", "沙拉凉菜", "小吃", "甜品", "饮品", "基础配方", "其他"]
        #expect(RecipeCategory.options.map(RecipeCategory.label) == labels)
        let recipes = RecipeCategory.options.map { Recipe(name: $0, category: $0) }
        let repository = InMemoryRecipeRepository(recipes: recipes)
        let model = RecipeLibraryViewModel(repository: repository)
        model.load()
        #expect(model.categories == RecipeCategory.options)
        for recipe in recipes {
            model.selectCategory(recipe.category)
            #expect(model.recipes.map(\.category) == [recipe.category])
            #expect(try repository.recipe(id: recipe.id)?.category == recipe.category)
        }
    }
}
