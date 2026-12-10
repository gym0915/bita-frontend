/**
 * [INPUT]: 依赖 XCTest、食记编辑解析器与营养快照。
 * [OUTPUT]: 验证食记编辑请求、响应校验与反馈。
 * [POS]: 食记编辑 AI 边界的回归测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import XCTest
@testable import YouPu

final class MealEditAITests: XCTestCase {
    func testTitleOnlyEditAndMisreportedFoodChange() throws {
        let original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        var updated = original
        updated.name = "蟹钳"
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        for changes in [[], [MealEditChange(foodID: original.foods[0].id, ingredientID: nil,
                                           before: original.name, after: updated.name,
                                           displayText: "菜名改为蟹钳")]] {
            let result = MealEditResult(snapshot: updated, changes: changes, unresolved: [], summary: "已改名")
            let parsed = try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original)
            XCTAssertEqual(parsed.snapshot, updated)
            XCTAssertTrue(parsed.changes.isEmpty)
            XCTAssertEqual(MealEditChatItem.verifiedFeedback(before: original, after: updated, unresolved: []).map(\.text),
                           ["\(original.name) → 蟹钳"])
        }
    }

    func testCapturedShumaiCorrectionCascadesAndAcceptsNullBefore() throws {
        let originalJSON = #"{"name":"馒头鸡蛋配咖啡","summary":"白胖的馒头、一颗蛋，再加三只水晶饺，杯子里深色的咖啡还浮着细沫呢！主食和蛋白质都齐了，蔬菜倒没露面，下一餐配点青菜正好。","foods":[{"ingredients":[{"assumption":"图片识别估算","estimated_retained_grams":60,"eaten":true,"is_deleted":false,"id":"9F7A38F2-B7D8-4515-99C0-556C70C79CD0","emoji":"🌾","name":"面粉","estimated_eaten_grams":60,"nutrition":{},"category":"grains_tubers","role":"main"}],"id":"3A38FA4C-7B73-430E-A85C-6A6DA3A5AB55","eaten":true,"category":"noodles_dough","nutrition":{"fiber_g":2,"energy_kcal":221,"fat_g":1,"carbs_g":46,"protein_g":7},"name":"馒头","quantity_text":"1个","emoji":"🍞","estimated_grams":100,"estimated_eaten_grams":100,"is_deleted":false},{"category":"eggs","emoji":"🥚","estimated_eaten_grams":55,"eaten":true,"ingredients":[{"assumption":"图片识别估算","is_deleted":false,"eaten":true,"id":"04B37B3F-8B2D-4B9C-B85E-BFA381F1D4E9","nutrition":{},"estimated_retained_grams":55,"category":"eggs","role":"main","estimated_eaten_grams":55,"name":"鸡蛋","emoji":"🥚"}],"is_deleted":false,"nutrition":{"fiber_g":0,"energy_kcal":77,"fat_g":5,"carbs_g":1,"protein_g":7},"estimated_grams":55,"id":"B23A3CA8-4910-49B2-A593-9FD8B20ACE62","quantity_text":"1个","name":"水煮蛋"},{"category":"beverages","emoji":"☕","estimated_eaten_grams":250,"eaten":true,"ingredients":[{"nutrition":{},"id":"4917C975-4A74-4A87-9CA0-0FE3650F51D1","eaten":true,"category":"tea_coffee_cocoa","role":"main","name":"咖啡","emoji":"☕","is_deleted":false},{"estimated_retained_grams":245,"nutrition":{},"id":"9ED76C9D-AD5E-4338-83FE-A8EAFDB29699","eaten":true,"category":"water","role":"seasoning","assumption":"图片识别估算","name":"水","emoji":"💧","estimated_eaten_grams":245,"is_deleted":false}],"is_deleted":false,"nutrition":{"protein_g":0,"fat_g":0,"fiber_g":0,"carbs_g":2,"energy_kcal":8},"estimated_grams":250,"id":"70840570-7858-42D2-AE3A-38D86EB363AE","quantity_text":"1杯","name":"咖啡"},{"emoji":"🥟","estimated_grams":130,"estimated_eaten_grams":130,"is_deleted":false,"ingredients":[{"name":"淀粉","category":"grains_tubers","role":"main","estimated_retained_grams":50,"emoji":"🌾","eaten":true,"assumption":"图片识别估算","is_deleted":false,"estimated_eaten_grams":50,"id":"1D6F79F8-C16E-4256-AD7D-4E62084174C5","nutrition":{}}],"nutrition":{"fat_g":2,"protein_g":4,"energy_kcal":154,"carbs_g":30,"fiber_g":1},"category":"noodles_dough","name":"水晶蒸饺","quantity_text":"3个","eaten":true,"id":"1A6F34FB-91B0-4FBD-ACA8-E5C9BFF2A9C9"}]}"#
        let responseJSON = #"{"snapshot":{"name":"馒头鸡蛋配咖啡","foods":[{"estimated_grams":100,"quantity_text":"1个","eaten":true,"is_deleted":false,"ingredients":[{"category":"grains_tubers","role":"main","id":"9F7A38F2-B7D8-4515-99C0-556C70C79CD0","eaten":true,"nutrition":{},"assumption":"图片识别估算","name":"面粉","is_deleted":false,"emoji":"🌾","estimated_retained_grams":60,"estimated_eaten_grams":60}],"id":"3A38FA4C-7B73-430E-A85C-6A6DA3A5AB55","nutrition":{"fat_g":1,"fiber_g":2,"carbs_g":46,"protein_g":7,"energy_kcal":221},"category":"noodles_dough","estimated_eaten_grams":100,"name":"馒头","emoji":"🍞"},{"estimated_grams":55,"quantity_text":"1个","eaten":true,"is_deleted":false,"ingredients":[{"assumption":"图片识别估算","eaten":true,"is_deleted":false,"name":"鸡蛋","id":"04B37B3F-8B2D-4B9C-B85E-BFA381F1D4E9","estimated_retained_grams":55,"nutrition":{},"category":"eggs","role":"main","emoji":"🥚","estimated_eaten_grams":55}],"id":"B23A3CA8-4910-49B2-A593-9FD8B20ACE62","nutrition":{"fat_g":5,"fiber_g":0,"carbs_g":1,"protein_g":7,"energy_kcal":77},"category":"eggs","estimated_eaten_grams":55,"name":"水煮蛋","emoji":"🥚"},{"estimated_grams":250,"quantity_text":"1杯","eaten":true,"is_deleted":false,"ingredients":[{"is_deleted":false,"eaten":true,"name":"咖啡","id":"4917C975-4A74-4A87-9CA0-0FE3650F51D1","nutrition":{},"category":"tea_coffee_cocoa","role":"main","emoji":"☕"},{"assumption":"图片识别估算","eaten":true,"is_deleted":false,"name":"水","id":"9ED76C9D-AD5E-4338-83FE-A8EAFDB29699","estimated_retained_grams":245,"nutrition":{},"category":"water","role":"seasoning","emoji":"💧","estimated_eaten_grams":245}],"id":"70840570-7858-42D2-AE3A-38D86EB363AE","nutrition":{"fiber_g":0,"energy_kcal":8,"protein_g":0,"carbs_g":2,"fat_g":0},"category":"beverages","estimated_eaten_grams":250,"name":"咖啡","emoji":"☕"},{"estimated_eaten_grams":130,"ingredients":[{"category":"grains_tubers","role":"main","eaten":true,"nutrition":{},"estimated_eaten_grams":50,"emoji":"🌾","name":"淀粉","is_deleted":false,"assumption":"图片识别估算","estimated_retained_grams":50,"id":"1D6F79F8-C16E-4256-AD7D-4E62084174C5"}],"nutrition":{"fiber_g":1,"energy_kcal":154,"protein_g":4,"carbs_g":30,"fat_g":2},"is_deleted":true,"eaten":true,"id":"1A6F34FB-91B0-4FBD-ACA8-E5C9BFF2A9C9","emoji":"🥟","estimated_grams":130,"quantity_text":"3个","name":"水晶蒸饺","category":"noodles_dough"},{"id":"C4E1A7D2-5B3F-4A8E-9C61-2D7F0B8A3E15","name":"烧麦","category":"noodles_dough","emoji":"🥟","quantity_text":"3个","estimated_grams":130,"estimated_eaten_grams":130,"eaten":true,"is_deleted":false,"ingredients":[{"id":"8B2D6F41-7C9A-4E53-B1D8-3A5E9C0F7B24","name":"大米","category":"grains_tubers","role":"main","emoji":"🌾","estimated_retained_grams":50,"estimated_eaten_grams":50,"eaten":true,"is_deleted":false,"nutrition":{"energy_kcal":58,"protein_g":1,"fat_g":0,"carbs_g":13,"fiber_g":0},"assumption":"按3个烧麦中大米约50g估算"},{"id":"F6A3C9E8-1D4B-4F72-8E05-9B7C2A6D4E31","name":"面皮","category":"grains_tubers","role":"main","emoji":"🌾","estimated_retained_grams":60,"estimated_eaten_grams":60,"eaten":true,"is_deleted":false,"nutrition":{"energy_kcal":160,"protein_g":5,"fat_g":1,"carbs_g":34,"fiber_g":1},"assumption":"按烧麦面皮约60g估算"}],"nutrition":{"energy_kcal":218,"protein_g":6,"fat_g":1,"carbs_g":47,"fiber_g":1}}],"summary":"馒头、水煮蛋配咖啡，还有三只大米馅的烧麦，主食和蛋白质都齐啦，蔬菜没露面，下一餐配点青菜正好。"},"changes":[{"food_id":"1A6F34FB-91B0-4FBD-ACA8-E5C9BFF2A9C9","ingredient_id":null,"before":"水晶蒸饺3个","after":"移除水晶蒸饺","display_text":"移除水晶蒸饺","status":"delete"},{"food_id":"C4E1A7D2-5B3F-4A8E-9C61-2D7F0B8A3E15","ingredient_id":null,"before":null,"after":"烧麦3个","display_text":"新增烧麦3个","status":"add"},{"food_id":"C4E1A7D2-5B3F-4A8E-9C61-2D7F0B8A3E15","ingredient_id":"8B2D6F41-7C9A-4E53-B1D8-3A5E9C0F7B24","before":null,"after":"大米50g","display_text":"新增大米50g","status":"add"},{"food_id":"C4E1A7D2-5B3F-4A8E-9C61-2D7F0B8A3E15","ingredient_id":"F6A3C9E8-1D4B-4F72-8E05-9B7C2A6D4E31","before":null,"after":"面皮60g","display_text":"新增面皮60g","status":"add"}],"unresolved":[],"summary":"把水晶蒸饺换成了三只大米馅的烧麦，其他照旧。"}"#
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let original = try decoder.decode(MealNutritionSnapshot.self, from: Data(originalJSON.utf8))
        let result = try MealEditParser.parse(responseJSON, original: original)
        let snapshot = try XCTUnwrap(result.snapshot)
        XCTAssertTrue(snapshot.foods[3].isDeleted)
        XCTAssertTrue(snapshot.foods[3].ingredients.allSatisfy(\.isDeleted))
        XCTAssertEqual(snapshot.foods.last?.name, "烧麦")
        XCTAssertEqual(snapshot.foods.last?.ingredients.map(\.name), ["大米", "面皮"])
        XCTAssertEqual(result.changes[1].status, "add")
    }

    func testAddingFoodPreservesOriginalAndUpdatesFeedbackAndNutrition() throws {
        var original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        original.foods[0].nutrition = .init(energyKcal: 69, proteinG: 12, fatG: 3.4, carbsG: 0.6, fiberG: 0)
        var updated = original
        var milk = original.foods[0]
        milk.id = UUID(); milk.name = "牛奶"; milk.quantityText = "1杯"
        milk.ingredients[0].id = UUID(); milk.ingredients[0].name = "牛奶"
        milk.nutrition = .init(energyKcal: 135, proteinG: 7.5, fatG: 5, carbsG: 12, fiberG: 0)
        updated.foods.append(milk)
        let change = MealEditChange(foodID: milk.id, ingredientID: nil, before: "无", after: "牛奶1杯", displayText: "新增牛奶1杯", status: "add")
        let result = MealEditResult(snapshot: updated, changes: [change], unresolved: [], summary: "已添加牛奶")
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let parsed = try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original)
        let saved = try XCTUnwrap(parsed.snapshot)
        XCTAssertEqual(saved.foods, updated.foods)
        XCTAssertEqual(parsed.changes.first?.status, "add")
        XCTAssertEqual(MealEditChatItem.verifiedFeedback(before: original, after: saved, unresolved: []).map(\.text), ["新增1杯牛奶"])
        XCTAssertEqual(MealNutritionUpdate(before: original, after: saved)?.totals.protein, 19.5)
        XCTAssertEqual(try JSONDecoder().decode(MealNutritionSnapshot.self, from: JSONEncoder().encode(saved)), saved)

        var unreported = result
        unreported.changes = [.init(foodID: original.foods[0].id, ingredientID: nil, before: "菜", after: "菜", displayText: "更新")]
        XCTAssertThrowsError(try MealEditParser.parse(String(decoding: encoder.encode(unreported), as: UTF8.self), original: original))
        var removed = result
        removed.snapshot?.foods.removeFirst()
        XCTAssertThrowsError(try MealEditParser.parse(String(decoding: encoder.encode(removed), as: UTF8.self), original: original))
    }

    func testFeedbackShowsFoodAndIngredientChangesFromSnapshots() throws {
        let original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        var before = original
        before.foods[0].name = "水煮蛋"
        before.foods[0].quantityText = "1个"
        before.foods[0].ingredients[0].name = "鸡蛋"
        before.foods[0].ingredients[0].estimatedEatenGrams = 52
        var after = before
        after.foods[0].name = "蛋黄"
        after.foods[0].quantityText = "1颗"
        after.foods[0].ingredients[0].name = "蛋黄"
        after.foods[0].ingredients[0].estimatedEatenGrams = 17
        let rows = MealEditChatItem.verifiedFeedback(before: before, after: after, unresolved: [])
        XCTAssertEqual(rows.map(\.text), ["1个水煮蛋 → 1颗蛋黄", "鸡蛋 52 g → 蛋黄 17 g"])
    }

    func testFoodQuantityDoesNotRepeatName() throws {
        let original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        var updated = original
        updated.foods[0].name = "蛋黄"
        updated.foods[0].quantityText = "1个蛋黄"
        let change = MealEditChange(foodID: original.foods[0].id, ingredientID: nil,
                                    before: "水煮蛋", after: "1个蛋黄", displayText: "水煮蛋 → 1个蛋黄")
        let result = MealEditResult(snapshot: updated, changes: [change], unresolved: [], summary: "已更新")
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let parsed = try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original)
        let saved = try XCTUnwrap(parsed.snapshot)
        XCTAssertEqual(saved.foods[0].quantityText, "1个")
        XCTAssertEqual(saved.foods[0].name, "蛋黄")
        XCTAssertEqual(MealEditChatItem.verifiedFeedback(before: original, after: saved, unresolved: []).first?.text, "菜 → 1个蛋黄")
    }

    func testUneatenFoodClearsIngredientsAndShowsOneFeedback() throws {
        let original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        var updated = original
        updated.foods[0].eaten = false
        updated.foods[0].estimatedEatenGrams = 0
        let change = MealEditChange(foodID: original.foods[0].id, ingredientID: nil,
                                    before: "菜", after: "未食用", displayText: "菜未食用")
        let result = MealEditResult(snapshot: updated, changes: [change], unresolved: [], summary: "已记录")
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let parsed = try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original)
        let saved = try XCTUnwrap(parsed.snapshot)
        XCTAssertFalse(saved.foods[0].ingredients[0].eaten)
        XCTAssertEqual(saved.foods[0].ingredients[0].estimatedEatenGrams, 0)
        XCTAssertEqual(saved.foods[0].ingredients[0].estimatedRetainedGrams, 10)
        XCTAssertEqual(saved.foods[0].ingredients[0].nutrition.energyKcal, 0)
        XCTAssertEqual(saved.foods[0].nutrition.energyKcal, 0)
        XCTAssertEqual(MealEditChatItem.verifiedFeedback(before: original, after: saved, unresolved: []).map(\.text), ["菜未食用"])
    }

    func testMissingNameDoesNotRetry() async throws {
        let original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        var updated = original
        updated.name = "新名称"
        updated.foods[0].estimatedEatenGrams = 50
        let result = MealEditResult(snapshot: updated, changes: [.init(foodID: original.foods[0].id, ingredientID: nil,
            before: "100g", after: "50g", displayText: "更新用量")], unresolved: [], summary: "已修改")
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let valid = try encoder.encode(result)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
        var snapshot = try XCTUnwrap(json["snapshot"] as? [String: Any])
        snapshot.removeValue(forKey: "name"); json["snapshot"] = snapshot
        let invalid = try JSONSerialization.data(withJSONObject: json)
        let replies = MealEditReplySequence(outputs: [String(decoding: invalid, as: UTF8.self), String(decoding: valid, as: UTF8.self)])
        let transport = MealEditStubTransport(replies: replies)
        let client = MealEditClient(transport: transport, promptBundle: Bundle(for: Self.self))
        do {
            _ = try await client.editMeal(snapshot: original, message: "修改用量")
            XCTFail("Expected decoding failure")
        } catch is DecodingError { } catch {
            XCTFail("Unexpected error: \(error)")
        }
        let calls = await replies.count
        XCTAssertEqual(calls, 1)
    }

    func testUneatenIngredientHasNoConsumedNutrition() throws {
        let foodID = UUID(), ingredientID = UUID()
        let original = makeSnapshot(foodID: foodID, ingredientID: ingredientID)
        var updated = original
        updated.foods[0].ingredients[0].eaten = false
        updated.foods[0].ingredients[0].estimatedEatenGrams = 0
        updated.foods[0].ingredients[0].nutrition = .init(energyKcal: 28, proteinG: 1, fatG: 0, carbsG: 7, fiberG: 1)
        let change = MealEditChange(foodID: foodID, ingredientID: ingredientID,
            before: "70 g", after: "未吃", displayText: "洋葱未食用")
        let result = MealEditResult(snapshot: updated, changes: [change], unresolved: [], summary: "已修改")
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let parsed = try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original)
        XCTAssertEqual(parsed.snapshot?.foods[0].ingredients[0].nutrition.energyKcal, 0)
        XCTAssertEqual(parsed.snapshot?.foods[0].ingredients[0].nutrition.carbsG, 0)
    }

    func testNutritionUpdateUsesChangedSnapshotAndPreservesUnknowns() {
        var before = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        before.foods[0].nutrition = .init(energyKcal: 100, proteinG: 10, fatG: 5, carbsG: nil, fiberG: 2)
        var after = before
        after.foods[0].nutrition.proteinG = 7
        after.summary = "更新后的总结"
        let update = MealNutritionUpdate(before: before, after: after)
        XCTAssertEqual(update?.totals.protein, 7)
        XCTAssertNil(update?.totals.carbs)
        XCTAssertEqual(update?.totals.isPartial, true)
        XCTAssertEqual(update?.summary, "更新后的总结")
        XCTAssertNil(MealNutritionUpdate(before: before, after: before))
        var consumptionChanged = before
        consumptionChanged.foods[0].ingredients[0].estimatedEatenGrams = 5
        consumptionChanged.summary = "食用量已更新"
        XCTAssertEqual(MealNutritionUpdate(before: before, after: consumptionChanged)?.summary, "食用量已更新")
    }

    func testIngredientEditKeepsOriginalDishWeightWhenModelReturnsNull() throws {
        let foodID = UUID(), tomatoID = UUID()
        let original = makeSnapshot(foodID: foodID, ingredientID: tomatoID)
        var updated = original
        updated.foods[0].estimatedGrams = nil
        updated.foods[0].estimatedEatenGrams = 5
        updated.foods[0].ingredients[0].estimatedEatenGrams = 5
        let change = MealEditChange(foodID: foodID, ingredientID: tomatoID,
                                    before: "10 g", after: "5 g", displayText: "番茄10g → 5g")
        let result = MealEditResult(snapshot: updated, changes: [change, .init(foodID: foodID, ingredientID: nil, before: "100g", after: "5g", displayText: "更新摄入")], unresolved: [], summary: "已修改")
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let parsed = try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original)
        XCTAssertEqual(parsed.snapshot?.foods[0].estimatedGrams, 100)
        XCTAssertEqual(parsed.snapshot?.foods[0].estimatedEatenGrams, 5)
        XCTAssertEqual(parsed.snapshot?.foods[0].ingredients[0].estimatedEatenGrams, 5)
        updated.foods[0].estimatedGrams = 80
        let conflicting = MealEditResult(snapshot: updated, changes: [change], unresolved: [], summary: "已修改")
        XCTAssertThrowsError(try MealEditParser.parse(String(decoding: encoder.encode(conflicting), as: UTF8.self), original: original))
    }

    func testOnlyTomatoUpdatesOtherIngredientsAndSeasoning() throws {
        let foodID = UUID(), tomatoID = UUID(), eggID = UUID(), oilID = UUID()
        var original = makeSnapshot(foodID: foodID, ingredientID: tomatoID)
        original.foods[0].ingredients[0].name = "番茄"
        var egg = original.foods[0].ingredients[0]
        egg.id = eggID; egg.name = "鸡蛋"; egg.estimatedRetainedGrams = 150; egg.estimatedEatenGrams = 150
        var oil = egg
        oil.id = oilID; oil.name = "食用油"; oil.estimatedRetainedGrams = 18; oil.estimatedEatenGrams = 18
        original.foods[0].ingredients += [egg, oil]
        var updated = original
        updated.foods[0].ingredients[0].estimatedEatenGrams = 5
        updated.foods[0].ingredients[1].eaten = false
        updated.foods[0].ingredients[1].estimatedEatenGrams = 0
        updated.foods[0].ingredients[2].estimatedEatenGrams = 3
        updated.foods[0].nutrition = .init(energyKcal: 45, proteinG: 1, fatG: 3, carbsG: 3, fiberG: 1)
        let changes = [
            MealEditChange(foodID: foodID, ingredientID: nil, before: "原营养", after: "新营养", displayText: "更新营养"),
            MealEditChange(foodID: foodID, ingredientID: tomatoID, before: "10g", after: "5g", displayText: "番茄约5g"),
            MealEditChange(foodID: foodID, ingredientID: eggID, before: "已吃", after: "未吃", displayText: "鸡蛋未食用"),
            MealEditChange(foodID: foodID, ingredientID: oilID, before: "18g", after: "约3g", displayText: "食用油约3g")
        ]
        let result = MealEditResult(snapshot: updated, changes: changes, unresolved: [], summary: "已更新")
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let parsed = try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original)
        XCTAssertEqual(parsed.snapshot?.foods[0].ingredients[1].estimatedEatenGrams, 0)
        XCTAssertEqual(parsed.snapshot?.foods[0].ingredients[2].estimatedEatenGrams, 3)
        XCTAssertEqual(parsed.snapshot?.foods[0].ingredients[2].estimatedRetainedGrams, 18)
    }

    func testReplacementDeletesOldFoodAndAddsNewFood() throws {
        let original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        var updated = original
        updated.foods[0].isDeleted = true
        updated.foods[0].ingredients[0].isDeleted = true
        var replacement = original.foods[0]
        replacement.id = UUID(); replacement.name = "豆腐皮包肉"
        replacement.ingredients[0].id = UUID(); replacement.ingredients[0].name = "豆腐皮"
        updated.foods.append(replacement); updated.name = "豆腐皮包肉"
        let changes: [MealEditChange] = [
            .init(foodID: original.foods[0].id, ingredientID: nil, before: "菜", after: "无", displayText: "移除菜", status: "delete"),
            .init(foodID: replacement.id, ingredientID: nil, before: "无", after: replacement.name, displayText: "新增豆腐皮包肉", status: "add")
        ]
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        func parse(_ snapshot: MealNutritionSnapshot) throws -> MealEditResult {
            let result = MealEditResult(snapshot: snapshot, changes: changes, unresolved: [], summary: "已修改")
            return try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original)
        }
        XCTAssertEqual(try parse(updated).snapshot?.name, "豆腐皮包肉")
        updated.foods[0].ingredients[0].isDeleted = false
        let cascaded = try XCTUnwrap(parse(updated).snapshot)
        XCTAssertTrue(cascaded.foods[0].ingredients[0].isDeleted)
        updated.foods[0].ingredients[0].name = "不相关的修改"
        XCTAssertThrowsError(try parse(updated))
    }

    func testNullBeforeIsRejectedForNonAddStatuses() throws {
        let original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        for status in ["keep", "modify", "delete"] {
            var updated = original
            if status == "modify" { updated.foods[0].estimatedEatenGrams = 50 }
            if status == "delete" { updated.foods[0].isDeleted = true }
            let change = MealEditChange(foodID: original.foods[0].id, ingredientID: nil, before: nil,
                                        after: "结果", displayText: "更新", status: status)
            let result = MealEditResult(snapshot: status == "keep" ? nil : updated, changes: [change], unresolved: [], summary: "已处理")
            XCTAssertThrowsError(try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original), status)
        }
    }

    func testKeepOnlyDoesNotCreateSnapshotAndRejectsInvalidStatus() throws {
        let original = makeSnapshot(foodID: UUID(), ingredientID: UUID())
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        var result = MealEditResult(snapshot: nil, changes: [.init(foodID: original.foods[0].id, ingredientID: nil,
            before: "菜", after: "菜", displayText: "保持", status: "keep")], unresolved: [], summary: "不变")
        XCTAssertNil(try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original).snapshot)
        result.changes[0].status = "added"
        XCTAssertThrowsError(try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original))
    }

    func testIdenticalFeedbackIsShownOnceWithoutDroppingChanges() {
        let foodID = UUID(), ingredientID = UUID()
        let ingredient = MealEditChange(foodID: foodID, ingredientID: ingredientID,
            before: "卤豆干", after: "豆腐皮包肉", displayText: "名字改为豆腐皮包肉")
        let food = MealEditChange(foodID: foodID, ingredientID: nil,
            before: "卤豆干", after: "豆腐皮包肉", displayText: "名字改为豆腐皮包肉")
        let other = MealEditChange(foodID: foodID, ingredientID: ingredientID,
            before: "肉馅", after: "猪肉馅", displayText: "肉馅改为猪肉馅")
        let result = MealEditResult(snapshot: nil, changes: [ingredient, food, other],
                                    unresolved: ["用量未知，未改动"], summary: "已修改")
        let rows = MealEditChatItem.Feedback.rows(from: result)
        XCTAssertEqual(result.changes.count, 3)
        XCTAssertEqual(rows.map(\.text), ["名字改为豆腐皮包肉", "肉馅改为猪肉馅", "用量未知，未改动"])
        XCTAssertEqual(rows.map(\.isWarning), [false, false, true])
    }

    func testSnakeCaseResponsePreservesIDsAndZeroIntake() throws {
        let foodID = UUID(), ingredientID = UUID()
        let input = makeSnapshot(foodID: foodID, ingredientID: ingredientID)
        let output = """
        {"snapshot":{"name":"菜","summary":"完成","foods":[{"id":"\(foodID.uuidString)","name":"菜","category":null,"emoji":null,"quantity_text":null,"estimated_grams":100,"estimated_eaten_grams":100,"eaten":true,"is_deleted":false,"assumption":null,"nutrition":{"energy_kcal":0,"protein_g":0,"fat_g":0,"carbs_g":0,"fiber_g":0},"ingredients":[{"id":"\(ingredientID.uuidString)","name":"蘑菇","category":null,"role":"main","emoji":null,"estimated_retained_grams":10,"estimated_eaten_grams":0,"eaten":false,"is_deleted":false,"assumption":null,"nutrition":{"energy_kcal":0,"protein_g":0,"fat_g":0,"carbs_g":0,"fiber_g":0}}]}]},"changes":[{"food_id":"\(foodID.uuidString)","ingredient_id":null,"before":"未知","after":"0","display_text":"更新营养","status":"modify"},{"food_id":"\(foodID.uuidString)","ingredient_id":"\(ingredientID.uuidString)","before":"10 g","after":"未吃","display_text":"蘑菇未食用","status":"modify"}],"unresolved":[],"summary":"已记录蘑菇未吃"}
        """
        let parsed = try MealEditParser.parse(output, original: input)
        XCTAssertEqual(parsed.changes.first?.foodID, foodID)
        XCTAssertEqual(parsed.changes.last?.ingredientID, ingredientID)
        XCTAssertEqual(parsed.snapshot?.foods.first?.ingredients.first?.estimatedRetainedGrams, 10)
        XCTAssertEqual(parsed.snapshot?.foods.first?.ingredients.first?.estimatedEatenGrams, 0)
    }

    func testRejectsUnrelatedFoodChanges() throws {
        let foodID = UUID(), ingredientID = UUID()
        let input = makeSnapshot(foodID: foodID, ingredientID: ingredientID)
        var other = input.foods[0]
        other.id = UUID()
        let original = MealNutritionSnapshot(name: input.name, foods: input.foods + [other], summary: input.summary)
        var updated = original
        updated.foods[1].name = "不相关的修改"
        let result = MealEditResult(snapshot: updated, changes: [.init(foodID: foodID, ingredientID: ingredientID, before: "有", after: "无", displayText: "已移除")], unresolved: [], summary: "已修改")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        XCTAssertThrowsError(try MealEditParser.parse(String(decoding: encoder.encode(result), as: UTF8.self), original: original))
    }

    func testIngredientEditCanUpdateFoodIntakeButNotFoodIdentity() throws {
        let foodID = UUID(), ingredientID = UUID()
        let original = makeSnapshot(foodID: foodID, ingredientID: ingredientID)
        var updated = original
        updated.foods[0].ingredients[0].eaten = false
        updated.foods[0].ingredients[0].estimatedEatenGrams = 0
        updated.foods[0].estimatedEatenGrams = 90
        updated.foods[0].nutrition = .init(energyKcal: 12, proteinG: nil, fatG: nil, carbsG: nil, fiberG: nil)
        let change = MealEditChange(foodID: foodID, ingredientID: ingredientID, before: "10 g", after: "未吃", displayText: "蘑菇未食用")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        func response(_ snapshot: MealNutritionSnapshot) throws -> String {
            let result = MealEditResult(snapshot: snapshot, changes: [change], unresolved: [], summary: "已修改")
            return String(decoding: try encoder.encode(result), as: UTF8.self)
        }
        XCTAssertThrowsError(try MealEditParser.parse(response(updated), original: original))
    }

    func testImageRecognitionPreservesEstimatedAndUnknownIngredientWeights() throws {
        let json = """
        {"name":"炒饭","category":"grains_tubers","emoji":"🍚","quantity":{"value":1,"unit":"bowl","size":null},"serving_g":300,"ingredients":[{"name":"米饭","category":"grains_tubers","role":"main","emoji":"🍚","estimated_grams":200},{"name":"鸡蛋","category":"eggs","role":"main","emoji":"🥚","estimated_grams":null}],"nutrition":{"energy_kcal":350,"carbs_g":50,"protein_g":10,"fat_g":8,"fiber_g":2},"cooking_method":"saute"}
        """
        let food = try JSONDecoder().decode(ObjectRecognition.Food.self, from: Data(json.utf8))
        var recognition = ObjectRecognition(name: "炒饭", edible: true)
        recognition.foods = [food]
        let snapshot = MealNutritionSnapshot.fromRecognition(recognition)
        XCTAssertEqual(snapshot.foods[0].ingredients[0].estimatedRetainedGrams, 200)
        XCTAssertEqual(snapshot.foods[0].ingredients[0].estimatedEatenGrams, 200)
        XCTAssertNil(snapshot.foods[0].ingredients[1].estimatedRetainedGrams)
        XCTAssertNil(snapshot.foods[0].ingredients[1].estimatedEatenGrams)
    }

    private func makeSnapshot(foodID: UUID, ingredientID: UUID) -> MealNutritionSnapshot {
        let ingredient = MealNutritionSnapshot.Ingredient(id: ingredientID, name: "蘑菇", category: nil, emoji: nil,
            estimatedRetainedGrams: 10, estimatedEatenGrams: 10, eaten: true, isDeleted: false, nutrition: .unknown, assumption: nil)
        let food = MealNutritionSnapshot.Food(id: foodID, name: "菜", category: nil, emoji: nil, quantityText: nil,
            estimatedGrams: 100, estimatedEatenGrams: 100, eaten: true, isDeleted: false, ingredients: [ingredient], nutrition: .unknown, assumption: nil)
        return .init(name: "菜", foods: [food], summary: "")
    }
}

private struct MealEditStubTransport: AIModelTransporting {
    let replies: MealEditReplySequence

    func metadata(for scene: AITaskScene) -> AIModelMetadata {
        AIModelMetadata(provider: "Stub", modelName: "stub")
    }

    func generateText(instructions: String, input: String, schema: JSONValue?, scene: AITaskScene) async throws -> AITextGenerationResponse {
        AITextGenerationResponse(text: try await replies.next(), metadata: metadata(for: scene))
    }
}

private actor MealEditReplySequence {
    private var outputs: [String]
    private(set) var count = 0
    init(outputs: [String]) { self.outputs = outputs }
    func next() throws -> String {
        count += 1
        guard !outputs.isEmpty else { throw CocoaError(.coderReadCorrupt) }
        return outputs.removeFirst()
    }
}
