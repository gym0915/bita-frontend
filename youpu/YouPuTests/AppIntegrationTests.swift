/**
 * [INPUT]: 依赖 YouPu 应用模块、入谱校验、本地化资源和系统框架。
 * [OUTPUT]: 验证应用流程、旧任务存储、通知与食记瓷盘降级。
 * [POS]: 应用集成测试用本文件替身隔离外部服务。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
import SwiftData
import SwiftUI
import UIKit
import UserNotifications
import Vision
import SAMKit
@testable import YouPu

struct YouPuTests {
    @Test("食物图片尺寸随可用空间变化并遵守上限")
    func foodImageSizes() {
        let compact = CGSize(width: 375, height: 812)
        let large = CGSize(width: 440, height: 956)
        #expect(FoodImageSize.small.dimensions(in: CGSize(width: 150, height: 0), aspectRatio: 0.75)
                == CGSize(width: 150, height: 200))
        #expect(FoodImageSize.medium.dimensions(in: compact) == CGSize(width: 225, height: 225))
        #expect(FoodImageSize.medium.dimensions(in: large) == CGSize(width: 240, height: 240))
        let capture = FoodImageSize.large.dimensions(in: large)
        #expect(capture == CGSize(width: 255, height: 340))
        let shortCapture = FoodImageSize.large.dimensions(in: CGSize(width: 440, height: 400))
        #expect(abs(shortCapture.height - 152) < 0.001)
        let hero = FoodImageSize.xLarge.dimensions(in: CGSize(width: 440, height: 400))
        #expect(hero == CGSize(width: 204, height: 204))
    }

    @Test("食谱食记首次营养分析及修改持久化")
    @MainActor
    func recipeMealFixtureAnalysisEditAndReopen() async throws {
        let name = "RecipeEditIntegration-\(UUID().uuidString).store"
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        defer {
            try? FileManager.default.removeItem(at: base.appending(path: "MealRecords-" + name))
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(at: base.appending(path: name + suffix))
            }
        }
        let mealID: UUID
        let ingredientID = UUID()
        do {
            let store = try SwiftDataMealPhotoStore(storeName: name)
            let initial = MealSnapshot(name: "蘑菇汤", source: .recipe,
                ingredients: [.init(id: ingredientID, name: "蘑菇", category: "菌菇藻类",
                                    amounts: [.init(value: 10, unit: "g", modifier: nil)],
                                    sourceRecipeIngredientID: UUID())],
                recipeServingsText: nil, recipeEstimatedPeople: nil, consumedAmountText: nil,
                consumedMultiplier: nil, sourceRecipeID: UUID(), sourceRecipeName: "蘑菇汤", sourceRecipeUpdatedAt: nil)
            mealID = try await store.createRecipe(snapshot: initial, images: [:], on: .now)
            let viewModel = MealArchiveViewModel(store: store, recognizer: FixtureObjectRecognizer())
            viewModel.startRecipeAnalysis(id: mealID)
            for _ in 0..<200 {
                if try store.currentRevision(for: mealID) != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let first = try #require(try store.currentRevision(for: mealID))
            let firstSnapshot = try JSONDecoder().decode(MealNutritionSnapshot.self, from: first.payload)
            #expect(first.version == 1)
            #expect(firstSnapshot.foods.count == 1)
            #expect(firstSnapshot.foods.first?.ingredients.first?.id == ingredientID)
            #expect(firstSnapshot.foods.first?.ingredients.first?.eaten == true)
            #expect(viewModel.submitMealEdit(id: mealID, text: "我没吃蘑菇"))
            for _ in 0..<200 {
                if try store.currentRevision(for: mealID)?.version == 2 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let second = try #require(try store.currentRevision(for: mealID))
            #expect(second.version == 2)
            let modified = try JSONDecoder().decode(MealNutritionSnapshot.self, from: second.payload)
            #expect(modified.foods.first?.ingredients.first?.id == ingredientID)
            #expect(modified.foods.first?.ingredients.first?.eaten == false)
            #expect(modified.foods.first?.ingredients.first?.estimatedEatenGrams == 0)
            let edit = try #require(try store.edits(for: mealID).first)
            #expect(edit.text == "我没吃蘑菇")
            #expect(edit.status == "succeeded")
            #expect(edit.baseSnapshotID == first.id && edit.resultSnapshotID == second.id)
        }
        let reopened = try SwiftDataMealPhotoStore(storeName: name)
        let restored = try #require(try reopened.currentRevision(for: mealID))
        #expect(restored.version == 2)
        let result = try JSONDecoder().decode(MealNutritionSnapshot.self, from: restored.payload)
        #expect(result.foods.first?.ingredients.first?.eaten == false)
        #expect(result.foods.first?.ingredients.first?.estimatedEatenGrams == 0)
        #expect(try reopened.edits(for: mealID).first?.text == "我没吃蘑菇")
    }

    @Test("初始总结和每次修改总结分别显示")
    @MainActor
    func mealSummaryRemainsIndependentForEachRevision() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let input = MealSnapshot(name: "汉堡", source: .recipe, ingredients: [], recipeServingsText: nil,
            recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: UUID(), sourceRecipeName: "汉堡", sourceRecipeUpdatedAt: nil)
        let id = try await store.createRecipe(snapshot: input, images: [:], on: .now)
        var snapshot = MealNutritionSnapshot(name: "汉堡", foods: [], summary: "初始总结")
        #expect(try store.saveInitialRevision(mealID: id, payload: JSONEncoder().encode(snapshot), provider: nil, model: nil, promptVersion: nil))
        for message in ["第一次", "第二次"] {
            let request = try store.beginEdit(mealID: id, text: message)
            snapshot.summary = message + "总结"
            let result = MealEditResult(snapshot: snapshot, changes: [], unresolved: [], summary: message)
            #expect(try store.finishEdit(mealID: id, editID: request.editID, requestID: request.requestID,
                baseSnapshotID: request.base.id, response: JSONEncoder().encode(result), snapshot: JSONEncoder().encode(snapshot),
                provider: nil, model: nil, promptVersion: nil))
        }
        let viewModel = MealArchiveViewModel(store: store, recognizer: FixtureObjectRecognizer())
        viewModel.refreshMealRevision(id: id)
        #expect(viewModel.initialMealSummaries[id] == "初始总结")
        #expect(viewModel.nutritionSnapshots[id]?.summary == "第二次总结")
        #expect(viewModel.editChats[id]?.compactMap(\.summary) == ["第一次总结", "第二次总结"])
    }

    @Test("食记快照版本、失败覆盖和迟到请求")
    @MainActor
    func unifiedMealRevisionLifecycle() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let input = MealSnapshot(name: "菜", source: .recipe, ingredients: [], recipeServingsText: nil,
                                 recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
                                 sourceRecipeID: UUID(), sourceRecipeName: "菜", sourceRecipeUpdatedAt: nil)
        let id = try await store.createRecipe(snapshot: input, images: [:], on: .now)
        #expect(try store.currentRevision(for: id) == nil)
        #expect(throws: (any Error).self) { try store.beginEdit(mealID: id, text: "没吃") }
        let first = MealNutritionSnapshot(name: "菜", foods: [], summary: "初始")
        #expect(try store.saveInitialRevision(mealID: id, payload: JSONEncoder().encode(first), provider: nil, model: nil, promptVersion: nil))
        let original = try #require(try store.currentRevision(for: id))
        #expect(original.version == 1)
        let failed = try store.beginEdit(mealID: id, text: "没吃蘑菇")
        #expect(throws: (any Error).self) { try store.beginEdit(mealID: id, text: "其他") }
        #expect(try store.failEdit(mealID: id, editID: failed.editID, requestID: failed.requestID,
                                   baseSnapshotID: failed.base.id, errorCode: "network"))
        let second = try store.beginEdit(mealID: id, text: "没有香菇")
        #expect(try store.edits(for: id).map(\.text) == ["没有香菇"])
        #expect(try !store.finishEdit(mealID: id, editID: failed.editID, requestID: failed.requestID,
                                      baseSnapshotID: failed.base.id, response: Data(), snapshot: nil,
                                      provider: nil, model: nil, promptVersion: nil))
        var next = first; next.summary = "修改后"
        #expect(try store.finishEdit(mealID: id, editID: second.editID, requestID: second.requestID,
                                     baseSnapshotID: second.base.id, response: Data("{}".utf8),
                                     snapshot: JSONEncoder().encode(next), provider: "test", model: "test", promptVersion: "1"))
        let current = try #require(try store.currentRevision(for: id))
        #expect(current.version == 2 && current.id != original.id)
        let firstRevision = try #require(try store.initialRevision(for: id))
        #expect(firstRevision.id == original.id)
        #expect(try JSONDecoder().decode(MealNutritionSnapshot.self, from: firstRevision.payload).summary == "初始")
        #expect(try JSONDecoder().decode(MealNutritionSnapshot.self, from: current.payload).summary == "修改后")
        let saved = try #require(try store.mealRecord(for: id))
        #expect(saved.nutritionAnalyses.count == 2)
        #expect(saved.nutritionAnalyses.first(where: { $0.id == current.id })?.previousSnapshotID == original.id)
        #expect(try JSONDecoder().decode(MealNutritionSnapshot.self, from: original.payload) == first)
        let unchanged = try store.beginEdit(mealID: id, text: "那个少吃了")
        #expect(try store.finishEdit(mealID: id, editID: unchanged.editID, requestID: unchanged.requestID,
                                     baseSnapshotID: unchanged.base.id, response: Data("{}".utf8), snapshot: nil,
                                     provider: nil, model: nil, promptVersion: nil))
        #expect(try store.currentRevision(for: id)?.id == current.id)
        #expect(try store.edits(for: id).last?.status == "unchanged")
        let pending = try store.beginEdit(mealID: id, text: "删除后迟到")
        try store.delete(id: id)
        #expect(try !store.finishEdit(mealID: id, editID: pending.editID, requestID: pending.requestID,
                                      baseSnapshotID: pending.base.id, response: Data(), snapshot: nil,
                                      provider: nil, model: nil, promptVersion: nil))
    }

    @Test("重置食记保留首次分析并清除修改，保存失败时回滚")
    @MainActor
    func resetMealRevisions() async throws {
        var failNextSave = false
        let store = try SwiftDataMealPhotoStore(inMemory: true, saveContext: { context in
            if failNextSave { failNextSave = false; throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let input = MealSnapshot(name: "菜", source: .recipe, ingredients: [], recipeServingsText: nil,
            recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: UUID(), sourceRecipeName: "菜", sourceRecipeUpdatedAt: nil)
        let id = try await store.createRecipe(snapshot: input, images: [:], on: .now)
        #expect(try !store.resetMeal(mealID: id))
        let first = MealNutritionSnapshot(name: "菜", foods: [], summary: "初始")
        #expect(try store.saveInitialRevision(mealID: id, payload: JSONEncoder().encode(first), provider: nil, model: nil, promptVersion: nil))
        let original = try #require(try store.currentRevision(for: id))
        let pending = try store.beginEdit(mealID: id, text: "修改")
        #expect(try !store.resetMeal(mealID: id))
        var modified = first; modified.summary = "修改后"
        #expect(try store.finishEdit(mealID: id, editID: pending.editID, requestID: pending.requestID,
            baseSnapshotID: pending.base.id, response: Data("{}".utf8), snapshot: JSONEncoder().encode(modified),
            provider: nil, model: nil, promptVersion: nil))
        let second = try #require(try store.currentRevision(for: id))
        let failed = try store.beginEdit(mealID: id, text: "失败的修改")
        #expect(try store.failEdit(mealID: id, editID: failed.editID, requestID: failed.requestID,
            baseSnapshotID: failed.base.id, errorCode: "network"))
        failNextSave = true
        #expect(throws: (any Error).self) { try store.resetMeal(mealID: id) }
        #expect(try store.currentRevision(for: id)?.id == second.id)
        #expect(try store.edits(for: id).count == 2)
        #expect(try store.resetMeal(mealID: id))
        #expect(try store.currentRevision(for: id) == original)
        #expect(try store.revision(for: id, id: second.id) == nil)
        #expect(try store.edits(for: id).isEmpty)
        #expect(try store.mealRecord(for: id)?.initialInputs.count == 1)
        #expect(try !store.resetMeal(mealID: id))
        #expect(try !store.finishEdit(mealID: id, editID: pending.editID, requestID: pending.requestID,
            baseSnapshotID: pending.base.id, response: Data(), snapshot: nil, provider: nil, model: nil, promptVersion: nil))
    }

    @Test("图片识别输入及首个统一快照")
    @MainActor
    func imageRecognitionCreatesFirstRevision() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let photo = makeTransparentPhotoResult()
        try await store.save(photo, on: .now)
        let before = try #require(try store.mealRecord(for: photo.id))
        #expect(before.initialInputs.count == 1)
        #expect(before.initialInputs.first?.imageID != nil)
        let recognition = ObjectRecognition(name: "面", edible: true, language: "zh-CN", foods: [], summary: "识别")
        let input = MealSnapshot(name: "面", source: .image, recognition: recognition, ingredients: [],
            recipeServingsText: nil, recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: nil, sourceRecipeName: nil, sourceRecipeUpdatedAt: nil)
        try store.saveSnapshot(input, for: photo.id)
        let first = try #require(try store.currentRevision(for: photo.id))
        #expect(first.version == 1)
        #expect(try JSONDecoder().decode(MealNutritionSnapshot.self, from: first.payload).name == "面")
        #expect(try store.mealRecord(for: photo.id)?.initialInputs.count == 1)
        #expect(try store.snapshot(for: photo.id)?.recognition?.name == "面")
    }

    @Test("修改中重启后失败并保留重试")
    @MainActor
    func interruptedEditCanRetry() async throws {
        let name = "MealEditTest-\(UUID().uuidString).store"
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        defer {
            try? FileManager.default.removeItem(at: base.appending(path: "MealRecords-" + name))
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: base.appending(path: name + suffix)) }
        }
        let mealID: UUID, editID: UUID
        do {
            let store = try SwiftDataMealPhotoStore(storeName: name)
            let input = MealSnapshot(name: "菜", source: .recipe, ingredients: [], recipeServingsText: nil,
                recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
                sourceRecipeID: UUID(), sourceRecipeName: "菜", sourceRecipeUpdatedAt: nil)
            mealID = try await store.createRecipe(snapshot: input, images: [:], on: .now)
            let first = MealNutritionSnapshot(name: "菜", foods: [], summary: "初始")
            #expect(try store.saveInitialRevision(mealID: mealID, payload: JSONEncoder().encode(first), provider: nil, model: nil, promptVersion: nil))
            editID = try store.beginEdit(mealID: mealID, text: "吃了一半").editID
        }
        let reopened = try SwiftDataMealPhotoStore(storeName: name)
        #expect(try reopened.edits(for: mealID).first?.status == "failed")
        let retry = try reopened.retryEdit(mealID: mealID, editID: editID)
        #expect(retry.text == "吃了一半")
        #expect(try reopened.edits(for: mealID).first?.status == "running")
    }


    @Test("食谱营养启动保存失败后可重试")
    @MainActor
    func recipeNutritionStartFailureCanRetry() async throws {
        var failNextSave = false
        let store = try SwiftDataMealPhotoStore(inMemory: true, saveContext: { context in
            if failNextSave { failNextSave = false; throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let snapshot = MealSnapshot(name: "菜", source: .recipe, ingredients: [], recipeServingsText: nil,
            recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: UUID(), sourceRecipeName: "菜", sourceRecipeUpdatedAt: nil)
        let id = try await store.createRecipe(snapshot: snapshot, images: [:], on: .now, platingPayload: nil, promptVersion: nil)
        failNextSave = true
        #expect(throws: (any Error).self) { try store.startRecipeNutritionAnalysis(for: id, requestID: UUID()) }
        #expect(try store.recipeNutritionAnalysis(for: id)?.status == "failed")
        let retry = try #require(try store.startRecipeNutritionAnalysis(for: id, requestID: UUID()))
        #expect(retry.status == "analyzing")
        #expect(retry.inputJSON == (try store.snapshot(for: id)?.recipeNutritionInputJSON()))
    }

    @Test("未完成的食谱营养分析在重启后可重试")
    @MainActor
    func recipeNutritionInterruptedOnReopen() async throws {
        let name = "MealNutritionTest-\(UUID().uuidString).store"
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        defer {
            try? FileManager.default.removeItem(at: base.appending(path: "MealRecords-" + name))
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: base.appending(path: name + suffix)) }
        }
        let snapshot = MealSnapshot(name: "菜", source: .recipe, ingredients: [], recipeServingsText: nil,
            recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: UUID(), sourceRecipeName: "菜", sourceRecipeUpdatedAt: nil)
        var store: SwiftDataMealPhotoStore? = try SwiftDataMealPhotoStore(storeName: name)
        let active = try #require(store)
        let id = try await active.createRecipe(snapshot: snapshot, images: [:], on: .now, platingPayload: nil, promptVersion: nil)
        let input = try #require(try active.startRecipeNutritionAnalysis(for: id, requestID: UUID())).inputJSON
        let pendingID = try await active.createRecipe(snapshot: snapshot, images: [:], on: .now, platingPayload: nil, promptVersion: nil)
        #expect(try active.recipeNutritionAnalysis(for: pendingID)?.status == "pending")
        store = nil
        let reopened = try SwiftDataMealPhotoStore(storeName: name)
        let recovered = try #require(try reopened.recipeNutritionAnalysis(for: id))
        #expect(recovered.status == "failed")
        #expect(recovered.inputJSON == input)
        #expect(try reopened.startRecipeNutritionAnalysis(for: id, requestID: UUID()) != nil)
        let pendingRecovered = try #require(try reopened.recipeNutritionAnalysis(for: pendingID))
        #expect(pendingRecovered.status == "pending")
        #expect(!pendingRecovered.inputJSON.isEmpty)
        let retried = try #require(try reopened.startRecipeNutritionAnalysis(for: pendingID, requestID: UUID()))
        let persistedSnapshot = try #require(try reopened.snapshot(for: pendingID))
        #expect(retried.inputJSON == (try persistedSnapshot.recipeNutritionInputJSON()))
    }
    @Test("文件删除受阻后重启清理孤立文件并保留其他食记")
    @MainActor
    func mealFileDeletionFailureRecoversOnReopen() async throws {
        let name = "MealDeleteFailure-\(UUID().uuidString).store"
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let directory = base.appending(path: "MealRecords-" + name)
        var store: SwiftDataMealPhotoStore? = try SwiftDataMealPhotoStore(storeName: name)
        weak var releasedStore = store
        let removedPhoto = makeTransparentPhotoResult()
        let keptPhoto = makeTransparentPhotoResult()
        var removedNames: [String] = []
        var keptNames: [String] = []
        do {
            let current = try #require(store)
            try await current.save(removedPhoto, on: .now)
            try await current.save(keptPhoto, on: .now)
            removedNames = try #require(try current.mealRecord(for: removedPhoto.id)).images.map(\.fileName)
            keptNames = try #require(try current.mealRecord(for: keptPhoto.id)).images.map(\.fileName)
            try #require(!removedNames.isEmpty && !keptNames.isEmpty)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
            try #require(!FileManager.default.isWritableFile(atPath: directory.path), "当前环境无法阻止目录写入")
            try current.delete(id: removedPhoto.id)
            #expect(try current.mealRecord(for: removedPhoto.id) == nil)
            #expect(removedNames.allSatisfy { FileManager.default.fileExists(atPath: directory.appending(path: $0).path) })
            #expect(keptNames.allSatisfy { FileManager.default.fileExists(atPath: directory.appending(path: $0).path) })
        }
        store = nil
        try #require(releasedStore == nil)
        weak var reopenedStore: SwiftDataMealPhotoStore?
        try autoreleasepool {
            let reopened = try SwiftDataMealPhotoStore(storeName: name)
            reopenedStore = reopened
            #expect(try reopened.mealRecord(for: removedPhoto.id) == nil)
            #expect(try reopened.mealRecord(for: keptPhoto.id) != nil)
            #expect(removedNames.allSatisfy { !FileManager.default.fileExists(atPath: directory.appending(path: $0).path) })
            #expect(keptNames.allSatisfy { FileManager.default.fileExists(atPath: directory.appending(path: $0).path) })
        }
        try #require(reopenedStore == nil)
        try FileManager.default.removeItem(at: directory)
        for suffix in ["", "-wal", "-shm"] {
            let file = base.appending(path: name + suffix)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }

    @Test("数据库提交失败清理新图片并保留旧食记")
    @MainActor
    func mealDatabaseCommitFailurePreservesExistingRecord() async throws {
        var failSave = false
        let store = try SwiftDataMealPhotoStore(inMemory: true, saveContext: { context in
            if failSave { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let existing = makeTransparentPhotoResult()
        try await store.save(existing, on: .now)
        let directory = try mealTestImageDirectory(store)
        let originalFiles = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        let oldImageData = try await store.foregroundData(for: existing.id)
        let added = makeTransparentPhotoResult()
        failSave = true
        await #expect(throws: (any Error).self) { try await store.save(added, on: .now) }
        #expect(try store.mealRecord(for: added.id) == nil)
        #expect(try await store.photos(on: .now, calendar: .current).map(\.id) == [existing.id])
        #expect(try await store.foregroundData(for: existing.id) == oldImageData)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)) == originalFiles)
        #expect(throws: (any Error).self) { try store.delete(id: existing.id) }
        #expect(try store.mealRecord(for: existing.id) != nil)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)) == originalFiles)
        failSave = false
        try await store.save(added, on: .now)
        #expect(try await store.photos(on: .now, calendar: .current).count == 2)
    }

    @Test("食记更换图片保留原食记与分析来源")
    @MainActor
    func mealReplaceDisplayPhotoPreservesRecord() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let photo = makeTransparentPhotoResult()
        let date = Date()
        try await store.save(photo, on: date)
        let originalForeground = try await store.foregroundData(for: photo.id)
        let previous = try #require(try store.mealRecord(for: photo.id)?.images.first { $0.role == "display" }?.fileName)
        let replacement = try #require(UIImage(systemName: "star.fill")?.pngData())
        try await store.replaceDisplayPhoto(replacement, for: photo.id)
        let record = try #require(try store.mealRecord(for: photo.id))
        #expect(record.images.first { $0.role == "display" }?.fileName != previous)
        #expect(record.pendingStickerBounds == nil)
        #expect(try await store.foregroundData(for: photo.id) == originalForeground)
        #expect(try await store.photos(on: date, calendar: .current).count == 1)
    }

    @Test("待生成高清贴纸时保存确认的预览图")
    @MainActor
    func mealSavesConfirmedStickerPreview() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        var photo = makeTransparentPhotoResult()
        photo.visionSticker = nil
        photo.selectedOriginalSticker = nil
        let preview = try #require(UIImage(systemName: "star.fill")?.pngData())
        photo.confirmedSubjectSticker = preview
        try await store.save(photo, on: .now)
        let record = try #require(try store.mealRecord(for: photo.id))
        #expect(record.pendingStickerBounds != nil)
        let name = try #require(record.images.first { $0.role == "display" }?.fileName)
        let directory = try mealTestImageDirectory(store)
        #expect(try Data(contentsOf: directory.appending(path: name)) == preview)
    }

    @Test("贴纸写入失败保留旧图和待处理状态，并可重试")
    @MainActor
    func mealStickerWriteFailurePreservesOldImage() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        var photo = makeTransparentPhotoResult()
        photo.visionSticker = nil
        photo.selectedOriginalSticker = nil
        try await store.save(photo, on: .now)
        let meal = try #require(try store.mealRecord(for: photo.id))
        let oldName = try #require(meal.images.first { $0.role == "display" }?.fileName)
        let directory = try mealTestImageDirectory(store)
        let savedDirectory = directory.deletingLastPathComponent().appending(path: UUID().uuidString)
        try FileManager.default.moveItem(at: directory, to: savedDirectory)
        defer {
            if FileManager.default.fileExists(atPath: savedDirectory.path) {
                try? FileManager.default.removeItem(at: directory)
                try? FileManager.default.moveItem(at: savedDirectory, to: directory)
            }
        }
        try Data("阻止写入".utf8).write(to: directory)
        let sticker = try #require(photo.subject?.image)
        await #expect(throws: (any Error).self) { try await store.saveSticker(sticker, for: photo.id) }
        #expect(try store.mealRecord(for: photo.id)?.pendingStickerBounds != nil)
        #expect(try store.mealRecord(for: photo.id)?.images.first { $0.role == "display" }?.fileName == oldName)
        #expect(FileManager.default.fileExists(atPath: savedDirectory.appending(path: oldName).path))
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.moveItem(at: savedDirectory, to: directory)
        try await store.saveSticker(sticker, for: photo.id)
        #expect(try store.mealRecord(for: photo.id)?.pendingStickerBounds == nil)
        let replacement = try #require(try store.mealRecord(for: photo.id)?.images.first { $0.role == "display" }?.fileName)
        #expect(replacement != oldName)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: oldName).path))
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: replacement).path))
    }

    @Test("识别结果编码失败回滚食记并清除已写图片")
    @MainActor
    func mealRecognitionEncodingFailureRollsBackFiles() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        var photo = makeTransparentPhotoResult()
        photo.recognition = ObjectRecognition(name: "测试", confidence: .nan)
        await #expect(throws: EncodingError.self) { try await store.save(photo, on: .now) }
        #expect(try store.mealRecord(for: photo.id) == nil)
        #expect(try await store.photos(on: .now, calendar: .current).isEmpty)
        let directory = try mealTestImageDirectory(store)
        #expect(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).isEmpty)
    }

    @Test("重试图片缺失后保存失败状态，重新加载仍可见")
    @MainActor
    func mealRetryMissingInputPersistsFailedStatus() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        var photo = makeTransparentPhotoResult()
        photo.selectedOriginalSticker = photo.subject?.image
        try await store.save(photo, on: .now)
        let meal = try #require(try store.mealRecord(for: photo.id))
        let input = try #require(meal.images.first { $0.role == "foreground" })
        let directory = try mealTestImageDirectory(store)
        try FileManager.default.removeItem(at: directory.appending(path: input.fileName))
        let model = MealArchiveViewModel(store: store, recognizer: ControlledMealAnalysisRecognizer())
        await model.retryAnalysis(id: photo.id)
        #expect(model.analyses[photo.id]?.failed == true)
        #expect(try store.recognitionStatus(for: photo.id) == "failed")
        let reloaded = MealArchiveViewModel(store: store, recognizer: ControlledMealAnalysisRecognizer())
        await reloaded.load(date: .now)
        #expect(reloaded.photos.contains { $0.id == photo.id })
        #expect(reloaded.analyses[photo.id]?.failed == true)
        #expect(try store.recognitionStatus(for: photo.id) == "failed")
    }


    @Test("新食记库不会覆盖同目录中的旧数据")
    @MainActor
    func mealNewStorePreservesLegacyFile() throws {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let suffix = UUID().uuidString
        let legacy = base.appending(path: "MealPhotos-\(suffix).store")
        let name = "MealRecords-isolation-\(suffix).store"
        let directory = base.appending(path: "MealRecords-" + name)
        let original = Data("旧食记数据".utf8)
        try original.write(to: legacy)
        weak var releasedStore: SwiftDataMealPhotoStore?
        try autoreleasepool {
            let store = try SwiftDataMealPhotoStore(storeName: name)
            releasedStore = store
            #expect(try store.recordedDates().isEmpty)
            #expect(try Data(contentsOf: legacy) == original)
        }
        try #require(releasedStore == nil)
        #expect(try Data(contentsOf: legacy) == original)
        try FileManager.default.removeItem(at: legacy)
        try FileManager.default.removeItem(at: directory)
        for suffix in ["", "-wal", "-shm"] {
            let file = base.appending(path: name + suffix)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }




    @Test("启动时重试待清理文件并保留无关文件")
    @MainActor
    func mealStartupRetriesPendingCleanup() throws {
        let name = "MealCleanup-\(UUID().uuidString).store"
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let directory = base.appending(path: "MealRecords-" + name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let pending = directory.appending(path: "pending-file")
        let orphan = directory.appending(path: "\(UUID().uuidString)-\(UUID().uuidString).display")
        let unrelated = directory.appending(path: "unrelated.txt")
        for file in [pending, orphan, unrelated] { try Data("测试".utf8).write(to: file) }
        try JSONEncoder().encode([pending.lastPathComponent]).write(to: directory.appending(path: "pending-cleanup.json"))
        weak var releasedStore: SwiftDataMealPhotoStore?
        try autoreleasepool {
            let store = try SwiftDataMealPhotoStore(storeName: name)
            releasedStore = store
            #expect(!FileManager.default.fileExists(atPath: pending.path))
            #expect(!FileManager.default.fileExists(atPath: orphan.path))
            #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "pending-cleanup.json").path))
            #expect(FileManager.default.fileExists(atPath: unrelated.path))
            #expect(try store.recordedDates().isEmpty)
        }
        try #require(releasedStore == nil)
        try FileManager.default.removeItem(at: directory)
        for suffix in ["", "-wal", "-shm"] {
            let file = base.appending(path: name + suffix)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }


    @MainActor
    private func mealTestImageDirectory(_ store: SwiftDataMealPhotoStore) throws -> URL {
        try #require(Mirror(reflecting: store).children.first { $0.label == "imageDirectory" }?.value as? URL)
    }

    @Test("图片写入失败不创建食记，恢复目录后可重试")
    @MainActor
    func mealImageWriteFailureCanRetry() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let directory = try mealTestImageDirectory(store)
        try FileManager.default.removeItem(at: directory)
        try Data("阻止目录写入".utf8).write(to: directory)
        let photo = makeTransparentPhotoResult()
        await #expect(throws: (any Error).self) { try await store.save(photo, on: .now) }
        #expect(try await store.photos(on: .now, calendar: .current).isEmpty)
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try await store.save(photo, on: .now)
        #expect(try await store.photos(on: .now, calendar: .current).map(\.id) == [photo.id])
    }

    @Test("并发保存同一张照片只创建一条食记和一组文件")
    @MainActor
    func concurrentMealPhotoSaveKeepsOneRecord() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let photo = makeTransparentPhotoResult()
        async let first: Void = store.save(photo, on: .now)
        async let second: Void = store.save(photo, on: .now)
        _ = try await (first, second)
        #expect(try await store.photos(on: .now, calendar: .current).map(\.id) == [photo.id])
        let directory = try mealTestImageDirectory(store)
        #expect(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).count == 3)
        try store.delete(id: photo.id)
        #expect(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).isEmpty)
    }

    @MainActor
    private func persistedObjectRecognition(store: SwiftDataMealPhotoStore, mealID: UUID) throws -> ObjectRecognition? {
        guard let payload = try store.mealRecord(for: mealID)?.recognitions.first(where: { $0.kind == "objectPlating" })?.payload else { return nil }
        return try JSONDecoder().decode(ObjectRecognition.self, from: payload)
    }

    @Test("食记摆盘保存和换图保护")
    @MainActor
    func mealPlatingPersistenceAndReplacement() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let photo = makeTransparentPhotoResult()
        try await store.save(photo, on: .now)
        let (imageID, image) = try await store.platingForeground(for: photo.id)
        var recognition = ObjectRecognition(name: "食物", edible: true, language: "zh-CN", isPlatable: true,
            subjectPoints: [[100, 100], [900, 100], [900, 900], [100, 900]], negativePoints: [])
        recognition.foregroundCoordinates = .init(imageWidth: 128, imageHeight: 128,
            subjectPoints: [[12, 12], [116, 12], [116, 116], [12, 116]])
        #expect(try store.savePlatingRecognition(recognition, foregroundID: imageID, for: photo.id))
        let previewPath = try store.platingForegroundPath(for: photo.id)
        #expect(try Data(contentsOf: URL(fileURLWithPath: previewPath)) == image)
        let (display, food) = try await store.platingAssets(for: photo.id)
        #expect(food == nil)
        var plated = photo
        plated.editableFoodImage = image
        plated.compositedImage = image
        plated.vesselID = "plate"
        plated.platePlacement = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: 45)
        try await store.savePlating(plated, expectedDisplay: display, for: photo.id)
        let state = try #require(try store.platingRecord(for: photo.id))
        #expect(state.recognition?.name == "食物")
        #expect(state.placement?.plateAngle == 45)
        let (newDisplay, savedFood) = try await store.platingAssets(for: photo.id)
        #expect(newDisplay != display && savedFood == image)
        #expect(try store.mealRecord(for: photo.id)?.images.contains(where: { $0.role == "sticker" }) == false)
        await #expect(throws: (any Error).self) { try await store.savePlating(plated, expectedDisplay: display, for: photo.id) }
        try await store.replaceDisplayPhoto(image, for: photo.id)
        #expect(try store.platingRecord(for: photo.id)?.disabled == true)
        #expect(try !store.savePlatingRecognition(recognition, foregroundID: imageID, for: photo.id))
    }

    @Test("食记详情换图后使用新前景识别并保留营养输入")
    @MainActor
    func mealReplacementStartsPlatingRecognition() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let initial = makeTransparentPhotoResult()
        try await store.save(initial, on: .now)
        let (oldID, oldImage) = try await store.platingForeground(for: initial.id)
        let oldNutritionInput = try await store.recognitionData(for: initial.id)
        let recognizer = MealReplacementRecognizer()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer)
        var replacement = makeTransparentPhotoResult()
        let newImage = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { _ in
            UIColor.blue.setFill()
            UIBezierPath(rect: CGRect(x: 0, y: 0, width: 32, height: 32)).fill()
        }.pngData()!
        replacement.subject = PhotoSubject(image: newImage, mask: Data(), bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        try await model.replaceDisplayPhoto(id: initial.id, result: replacement)
        for _ in 0..<200 {
            if try store.platingRecord(for: initial.id)?.recognition != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let (newID, storedImage) = try await store.platingForeground(for: initial.id)
        #expect(newID != oldID)
        #expect(storedImage == newImage && storedImage != oldImage)
        #expect(try await store.recognitionData(for: initial.id) == oldNutritionInput)
        let expectedUpload = try PhotoSubjectExtractor.prepareImage(newImage, maxPixelSize: 1536).data
        #expect(await recognizer.receivedImage == expectedUpload)
        #expect(try store.platingRecord(for: initial.id)?.recognition?.isPlatable == true)
        let previewPath = try store.platingForegroundPath(for: initial.id)
        #expect(try Data(contentsOf: URL(fileURLWithPath: previewPath)) == newImage)
        let stale = ObjectRecognition(name: "旧图", edible: true, isPlatable: false)
        #expect(try !store.savePlatingRecognition(stale, foregroundID: oldID, for: initial.id))
    }

    @Test("食谱食记换图后也识别新前景")
    @MainActor
    func recipeMealReplacementStartsPlatingRecognition() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let initial = makeTransparentPhotoResult()
        let snapshot = MealSnapshot(name: "菜", source: .recipe, ingredients: [], recipeServingsText: nil,
            recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: UUID(), sourceRecipeName: "菜", sourceRecipeUpdatedAt: nil)
        let mealID = try await store.createRecipe(snapshot: snapshot, images: ["display": initial.workingImage], on: .now)
        let recognizer = MealReplacementRecognizer()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer)
        let replacement = makeTransparentPhotoResult()
        try await model.replaceDisplayPhoto(id: mealID, result: replacement)
        for _ in 0..<200 {
            if try store.platingRecord(for: mealID)?.recognition != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try store.platingRecord(for: mealID)?.recognition?.isPlatable == true)
        #expect(try await store.platingForeground(for: mealID).1 == replacement.subject?.image)
        #expect(try store.snapshot(for: mealID)?.name == "菜")
    }

    @Test("食谱详情加入食记后反馈并允许再次加入")
    @MainActor
    func recipeDetailAddsMealAndReportsFailure() async throws {
        var recipe = Recipe.fixtureLibrary[0]
        recipe.ingredients = [.init(name: "盐", uses: [
            .init(at: "调味", quantityValue: 2, unit: "克", anchor: nil, quantityModifier: "约"),
            .init(at: "调味", quantityValue: 1, unit: "勺", anchor: nil)
        ])]
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), mealStore: store)
        model.load()
        #expect(await model.addToMealRecord())
        #expect(model.lastAddedMealID != nil)
        #expect(await model.addToMealRecord())
        let photos = try await store.photos(on: .now, calendar: .current)
        #expect(photos.count == 2)
        let firstPhoto = try #require(photos.first)
        let snapshot = try #require(try store.snapshot(for: firstPhoto.id))
        #expect(snapshot.sourceRecipeID == recipe.id)
        #expect(snapshot.ingredients.first?.amounts.map(\.unit) == ["克", "勺"])
        #expect(snapshot.ingredients.first?.amounts.first?.modifier == "约")
        #expect(snapshot.consumedMultiplier == nil)
        let unavailable = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository())
        unavailable.load()
        #expect(await !unavailable.addToMealRecord())
        #expect(unavailable.feedback == .mealRecordUnavailable)
    }

    @Test("食谱重复加入生成独立食记并保留快照")
    @MainActor
    func mealRecipeCreatesIndependentSnapshots() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recipeID = UUID()
        let ingredientID = UUID()
        var source = MealSnapshot(name: "番茄面", source: .recipe, ingredients: [
            .init(id: ingredientID, name: "番茄", category: "蔬菜", amounts: [
                .init(value: 2, unit: "个", modifier: "约"),
                .init(value: 100, unit: "克", modifier: nil)
            ], sourceRecipeIngredientID: ingredientID)
        ], recipeServingsText: "两人份", recipeEstimatedPeople: 2, consumedAmountText: nil,
           consumedMultiplier: nil, sourceRecipeID: recipeID, sourceRecipeName: "番茄面", sourceRecipeUpdatedAt: nil, category: "noodles_dough")
        try await store.saveRecipe(snapshot: source, images: [:], on: .now, platingPayload: nil, promptVersion: nil)
        try await store.saveRecipe(snapshot: source, images: [:], on: .now, platingPayload: nil, promptVersion: nil)
        source.name = "修改后的菜谱"
        source.ingredients[0].name = "修改后的食材"
        let photos = try await store.photos(on: .now, calendar: .current)
        #expect(photos.count == 2)
        #expect(Set(photos.map(\.id)).count == 2)
        for photo in photos {
            let snapshot = try #require(try store.snapshot(for: photo.id))
            #expect(snapshot.name == "番茄面")
            #expect(snapshot.category == "noodles_dough")
            #expect(snapshot.sourceRecipeID == recipeID)
            #expect(snapshot.recipeServingsText == "两人份")
            #expect(snapshot.consumedMultiplier == nil)
            #expect(snapshot.ingredients.first?.name == "番茄")
            #expect(snapshot.ingredients.first?.sourceRecipeIngredientID == ingredientID)
            #expect(snapshot.ingredients.first?.amounts.map(\.unit) == ["个", "克"])
        }
        try store.delete(id: photos[0].id)
        #expect(try await store.photos(on: .now, calendar: .current).map(\.id) == [photos[1].id])
        #expect(try store.snapshot(for: photos[1].id)?.name == "番茄面")
    }

    @Test("图片识别初始化食材且重试不覆盖原内容")
    @MainActor
    func mealRecognitionInitializesIngredientsOnce() async throws {
        let json = #"{"name":"一餐","edible":true,"foods":[{"name":"面","emoji":"🍜","category":"staples","quantity":{"value":1,"unit":"bowl","size":null},"serving_g":200,"ingredients":[{"name":"番茄","category":"蔬菜","role":"main","emoji":"🍅"},{"name":"面条","category":"谷薯类","role":"main","emoji":"🍜"}],"nutrition":{"energy_kcal":200,"carbs_g":40,"protein_g":5,"fat_g":2,"fiber_g":3},"cooking_method":"steamed_boiled"}]}"#
        let recognition = try JSONDecoder().decode(ObjectRecognition.self, from: Data(json.utf8))
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let photo = makeTransparentPhotoResult()
        try await store.save(photo, on: .now)
        let first = MealSnapshot(name: recognition.name, source: .image, recognition: recognition, ingredients: [],
            recipeServingsText: nil, recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: nil, sourceRecipeName: nil, sourceRecipeUpdatedAt: nil)
        try store.saveSnapshot(first, for: photo.id)
        let saved = try #require(try store.snapshot(for: photo.id))
        #expect(saved.ingredients.map(\.name) == ["番茄", "面条"])
        #expect(saved.ingredients.allSatisfy { $0.amounts.isEmpty })
        #expect(saved.recognition == recognition)
        var retry = first
        retry.recognition = try JSONDecoder().decode(ObjectRecognition.self, from: Data(json.replacingOccurrences(of: "番茄", with: "土豆").utf8))
        try store.saveSnapshot(retry, for: photo.id)
        #expect(try store.snapshot(for: photo.id)?.ingredients.map(\.name) == ["番茄", "面条"])
        #expect(try store.snapshot(for: photo.id)?.recognition == recognition)
        try store.delete(id: photo.id)
        #expect(throws: (any Error).self) { try store.saveSnapshot(first, for: photo.id) }
        #expect(try store.snapshot(for: photo.id) == nil)
    }


    @Test("提取包装中的完整 JSON 对象")
    func extractsJSONObjects() throws {
        let json = #"{"name":"面 {汤} \\\"好\\\"","nested":{"count":1}}"#
        for raw in [json, "```json\n\(json)\n```", "说明 {无效} 后：\(json) 结束"] {
            let data = try AIJSONResponse.extract(raw)
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["name"] as? String == "面 {汤} \\\"好\\\"")
        }
        #expect(throws: AIJSONExtractionError.empty) { try AIJSONResponse.extract(" \n ") }
        #expect(throws: AIJSONExtractionError.invalid) { try AIJSONResponse.extract(#"{"nested":{"count":1}"#) }
    }

    @Test("菜谱返回无效 JSON 后重试并清除预览")
    func recipeRetriesInvalidJSON() async throws {
        let draft = RecipeDraft(name: "蛋炒饭", ingredients: [.init(name: "米饭")],
                                steps: [.init(order: 1, details: "炒匀")])
        let valid = String(decoding: try JSONEncoder().encode(draft), as: UTF8.self)
        let responses = RetryJSONResponses(["无效", "```json\n\(valid)\n```"])
        let promptURL = try Self.makeCurrentDraftPromptResource()
        defer { try? FileManager.default.removeItem(at: promptURL) }
        let client = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: "test-key"),
            configuration: DeepSeekConfiguration(promptResourceURL: promptURL),
            streamOperation: { _, _, _, _, _ in Self.stream([await responses.next()]) })
        let stream = try await client.streamDraft(from: "测试")
        var events: [RecipeDraftStreamEvent] = []
        for try await event in stream { events.append(event) }
        #expect(await responses.count == 2)
        #expect(events.contains(.reset))
        #expect(events.last == .completed(draft))
    }

    @Test("无效响应最多请求三次，网络错误不重试")
    func recipeRetriesOnlyInvalidResponses() async throws {
        let promptURL = try Self.makeCurrentDraftPromptResource()
        defer { try? FileManager.default.removeItem(at: promptURL) }
        let invalid = RetryJSONResponses([" "])
        let client = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: "test-key"),
            configuration: DeepSeekConfiguration(promptResourceURL: promptURL),
            streamOperation: { _, _, _, _, _ in Self.stream([await invalid.next()]) })
        await #expect(throws: QiShiAIError.emptyResponse) { try await client.generateDraft(from: "测试") }
        #expect(await invalid.count == 3)
        #expect(!AIJSONResponse.shouldRetry(QiShiAIError.offline))
        #expect(!AIJSONResponse.shouldRetry(CancellationError()))
    }

    @Test("流式预览只读取顶层字段并处理不完整转义")
    func mealAnalysisPreviewReadsTopLevelStrings() {
        let input = #"{"name":"苹果","foods":[{"name":"香蕉","summary":"忽略"}],"summary":"第一行\n第二"#
        #expect(MealAnalysisJSONPreview.value("name", in: input) == "苹果")
        #expect(MealAnalysisJSONPreview.value("summary", in: input) == "第一行\n第二")
        #expect(MealAnalysisJSONPreview.value("summary", in: #"{"foods":[{"summary":"忽略"}]}"#) == nil)
        #expect(MealAnalysisJSONPreview.value("summary", in: #"{"summary":"字\u4"#) == "字")
    }

    @Test("食记识别请求启用图片流式输出和思考")
    func mealAnalysisRequestStreamsImage() throws {
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let transport = DeepSeekTransport(configuration: DeepSeekConfiguration(), urlSession: .shared)
        let request = try transport.makeDishRegionRequest(apiKey: "test-key", instructions: "test", image: data,
            schema: nil, scene: .mealImage, streaming: true)
        let bodyData = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(body["stream"] as? Bool == true)
        #expect((body["reasoning"] as? [String: String])?["effort"] == "high")
        #expect(body["model"] as? String == "deepseek-flash")
        #expect(body["tools"] == nil)
        #expect(body["max_output_tokens"] as? Int == 32_768)
        let text = try #require(body["text"] as? [String: Any])
        let format = try #require(text["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_object")
        #expect(format.count == 1)
        #expect(String(decoding: try #require(request.httpBody), as: UTF8.self).contains(data.base64EncodedString()))
        for bundle in [Bundle.main, Bundle(for: YouPuTestsBundleMarker.self)] {
            #expect(bundle.url(forResource: "food-image-nutrition-prompt-v1.2.0", withExtension: "md") != nil)
        }
        #expect(PromptDescriptor.meal.version == "1.2.0")
    }

    @Test("食记识别使用确认时选择的图片")
    @MainActor
    func mealAnalysisUsesSelectedImage() async throws {
        for useOriginal in [false, true] {
            let recognizer = ControlledMealAnalysisRecognizer()
            let store = try SwiftDataMealPhotoStore(inMemory: true)
            let model = MealArchiveViewModel(store: store, recognizer: recognizer)
            let fixture = makeTransparentPhotoResult()
            var photo = PhotoCaptureResult(id: fixture.id, originalData: Data("原图".utf8),
                                           workingImage: fixture.workingImage, subject: fixture.subject)
            photo.useOriginalForRecognition = useOriginal
            model.startAnalysis(photo)
            await recognizer.waitUntilReady()
            let sent = await recognizer.receivedImage
            #expect(sent == (useOriginal ? photo.originalData : photo.subject?.image))
            await recognizer.finish(with: ObjectRecognition(name: "苹果"))
        }
    }

    @Test("食记详情重试使用保存时选择的图片")
    @MainActor
    func mealRetryUsesSavedImageSelection() async throws {
        for useOriginal in [false, true] {
            let store = try SwiftDataMealPhotoStore(inMemory: true)
            let recognizer = ControlledMealAnalysisRecognizer()
            let model = MealArchiveViewModel(store: store, recognizer: recognizer)
            var photo = makeTransparentPhotoResult()
            photo.useOriginalForRecognition = useOriginal
            try await store.save(photo, on: .now)
            await model.retryAnalysis(id: photo.id)
            await recognizer.waitUntilReady()
            let sent = await recognizer.receivedImage
            #expect(sent == (useOriginal ? photo.originalData : photo.subject?.image))
            await recognizer.finish(with: ObjectRecognition(name: "苹果"))
        }
    }

    @Test("确认后先保存照片，分析完成后保存结果")
    @MainActor
    func mealAnalysisContinuesAfterPhotoSave() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recognizer = ControlledMealAnalysisRecognizer()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer)
        let photo = makeTransparentPhotoResult()
        let date = Date()
        await model.load(date: date)
        model.startAnalysis(photo)
        await recognizer.waitUntilReady()
        try await model.saveImmediately(photo, date: date)
        #expect(model.photos.contains { $0.id == photo.id })
        #expect(model.analyses[photo.id]?.isAnalyzing == true)
        #expect(try store.snapshot(for: photo.id) == nil)
        await recognizer.finish(with: ObjectRecognition(name: "苹果", edible: true, summary: "看着想来一口。"))
        for _ in 0..<100 where model.analyses[photo.id]?.isAnalyzing == true {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.analyses[photo.id]?.isAnalyzing == false)
        #expect(try store.snapshot(for: photo.id)?.recognition?.summary == "看着想来一口。")
    }

    @Test("食记分析结束后关闭系统任务")
    @MainActor
    func mealAnalysisFinishesBackgroundActivity() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recognizer = ControlledMealAnalysisRecognizer()
        let background = DeferredRecipeBackgroundActivityManager()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer, backgroundActivity: background)
        let photo = makeTransparentPhotoResult()
        model.startAnalysis(photo)
        background.start()
        await recognizer.waitUntilReady()
        #expect(background.execution?.progress.completedUnitCount == 1)
        await recognizer.finish(with: ObjectRecognition(name: "苹果"))
        for _ in 0..<100 where background.completionResult == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(background.completionResult == true)
        #expect(model.analyses[photo.id]?.isAnalyzing == false)
    }

    @Test("系统中断食记分析后保留失败状态")
    @MainActor
    func mealAnalysisBackgroundExpirationShowsFailure() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recognizer = ControlledMealAnalysisRecognizer()
        let background = DeferredRecipeBackgroundActivityManager()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer, backgroundActivity: background)
        let photo = makeTransparentPhotoResult()
        model.startAnalysis(photo)
        background.start()
        await recognizer.waitUntilReady()
        background.expire()
        #expect(background.completionResult == true)
        #expect(model.analyses[photo.id]?.failed == true)
        #expect(model.analyses[photo.id]?.isAnalyzing == false)
        await recognizer.finish(with: ObjectRecognition(name: "苹果"))
    }

    @Test("分析中删除食记会取消分析并删除已保存的数据")
    @MainActor
    func deletingMealDuringAnalysisRemovesSavedPhoto() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recognizer = ControlledMealAnalysisRecognizer()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer)
        let photo = makeTransparentPhotoResult()
        let other = makeTransparentPhotoResult()
        let date = Date()
        await model.load(date: date)
        try await model.saveImmediately(photo, date: date)
        try await model.saveImmediately(other, date: date)
        model.startAnalysis(photo)
        await recognizer.waitUntilReady()
        try model.deleteAnalysis(photo.id)
        #expect(model.analyses[photo.id] == nil)
        #expect(!model.photos.contains { $0.id == photo.id })
        let saved = try await store.photos(on: date, calendar: .autoupdatingCurrent)
        #expect(!saved.contains { $0.id == photo.id })
        #expect(saved.contains { $0.id == other.id })
        await recognizer.finish(with: ObjectRecognition(name: "苹果", edible: true, summary: "完成"))
        #expect(try store.snapshot(for: photo.id) == nil)
    }

    @Test("选择原图贴纸后，食记展示并保存该贴纸")
    @MainActor
    func mealPhotoSavesSelectedOriginalSticker() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        var photo = makeTransparentPhotoResult()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let selected = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40), format: format).image { _ in
            UIColor.systemBlue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 30, height: 40))
        }
        photo.useOriginalForRecognition = true
        photo.selectedOriginalSticker = try #require(selected.pngData())
        photo.visionSticker = nil
        let date = Date()
        try await store.save(photo, on: date)
        let saved = try #require(try await store.photos(on: date, calendar: .autoupdatingCurrent).first)
        #expect(saved.image.size == CGSize(width: 30, height: 40))
        #expect(try await store.pendingSticker(for: photo.id) == nil)
        let landing = try #require(PhotoLanding(photo))
        #expect(landing.subject.size == CGSize(width: 30, height: 40))
        #expect(landing.subjectBounds == nil)
        #expect(landing.sticker?.size == CGSize(width: 30, height: 40))
    }

    @Test("菜谱保存所选原图贴纸，并保留前景贴纸")
    @MainActor
    func recipePhotoSavesSelectedOriginalSticker() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalRecipeImageStore(directory: directory)
        var photo = makeTransparentPhotoResult()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let selectedImage = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40), format: format).image { _ in
            UIColor.systemBlue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 30, height: 40))
        }
        let selected = try #require(selectedImage.pngData())
        photo.selectedOriginalSticker = selected
        let paths = try await store.savePhoto(photo)
        #expect(try await store.read(paths.sticker) == selected)
        let foregroundSticker = try #require(paths.visionSticker)
        #expect(try await store.read(foregroundSticker) != selected)
        #expect(try await store.read(try #require(paths.foreground)) == photo.subject?.image)
    }

    @Test("食记确认先保存原图和主体，重启后可继续贴纸生成")
    @MainActor
    func confirmedMealSurvivesRestartBeforeSticker() async throws {
        let name = "MealPhotoConfirm-" + UUID().uuidString + ".store"
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: base.appendingPathComponent(name + suffix)) }
            try? FileManager.default.removeItem(at: base.appendingPathComponent("MealRecords-" + name))
        }
        let photo: PhotoCaptureResult = {
            var result = makeTransparentPhotoResult()
            result.visionSticker = nil
            result.isPlatable = false
            return result
        }()
        let subject = try #require(photo.subject)
        let first = try SwiftDataMealPhotoStore(storeName: name, resetsStore: true)
        async let firstSave: Void = first.save(photo, on: .now)
        async let duplicateSave: Void = first.save(photo, on: .now)
        _ = try await (firstSave, duplicateSave)
        let reopened = try SwiftDataMealPhotoStore(storeName: name)
        let pending = try #require(await reopened.pendingSticker(for: photo.id))
        #expect(pending.0 == subject.image)
        #expect(pending.1 == subject.bounds)
        #expect(try await reopened.photos(on: .now, calendar: .current).filter { $0.id == photo.id }.count == 1)
        try await reopened.saveSticker(subject.image, for: photo.id)
        #expect(try await reopened.pendingSticker(for: photo.id) == nil)
        #expect(try await reopened.foregroundData(for: photo.id) == subject.image)
    }

    @Test("食谱可先保存透明主体并记录待生成贴纸")
    @MainActor
    func recipeStoresForegroundBeforeSticker() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalRecipeImageStore(directory: directory)
        var photo = makeTransparentPhotoResult()
        photo.visionSticker = nil
        photo.isPlatable = false
        let paths = try await store.savePhoto(photo)
        let subject = try #require(photo.subject)
        #expect(paths.visionSticker == nil)
        #expect(paths.sticker == paths.foreground)
        #expect(try await store.read(paths.sticker) == subject.image)
        var recipe = Recipe.fixtureLibrary[0]
        recipe.pendingStickerBounds = photo.subject?.bounds
        let payload = try JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))
        #expect(try JSONDecoder().decode(RecipePersistencePayload.self, from: payload).recipe().pendingStickerBounds == photo.subject?.bounds)
    }

    @Test("旧贴纸任务不能覆盖新确认的食谱照片")
    @MainActor
    func recipeOldStickerCannotReplaceNewPhoto() async throws {
        let recipe = Recipe.fixtureLibrary[0]
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        let images = ControlledRecipeImageStore()
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
                                          cookingListRepository: InMemoryCookingListRepository(), imageStore: images)
        model.load()
        var first = makeTransparentPhotoResult()
        first.isPlatable = false
        first.visionSticker = nil
        try await model.savePhoto(first)
        #expect(model.recipe?.pendingStickerBounds != nil)
        model.processPendingSticker()
        for _ in 0..<100 where await images.startedCount < 1 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await images.startedCount == 1)

        var second = makeTransparentPhotoResult()
        second.isPlatable = false
        second.visionSticker = nil
        try await model.savePhoto(second)
        model.processPendingSticker()
        for _ in 0..<100 where await images.startedCount < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await images.startedCount == 2)
        await images.finish(1)
        await images.finish(2)
        for _ in 0..<100 {
            if model.recipe?.pendingStickerBounds == nil, await images.removed.contains("sticker-1") { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.recipe?.imagePath == "sticker-2")
        #expect(model.recipe?.pendingStickerBounds == nil)
        #expect(await images.removed.contains("sticker-1"))
    }

    @Test("食谱列表和详情共享贴纸生成结果")
    @MainActor
    func recipeStickerUpdatesLibraryAndDetail() async throws {
        var recipe = Recipe.fixtureLibrary[0]
        recipe.foregroundImagePath = "foreground"
        recipe.imagePath = "foreground"
        recipe.pendingStickerBounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        let images = ControlledRecipeImageStore()
        let coordinator = RecipeStickerCoordinator(repository: repository, imageStore: images)
        let library = RecipeLibraryViewModel(repository: repository, stickerCoordinator: coordinator)
        let detail = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
                                          cookingListRepository: InMemoryCookingListRepository(),
                                          imageStore: images, stickerCoordinator: coordinator)
        library.load()
        detail.load()
        for _ in 0..<100 where await images.startedCount < 1 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await images.startedCount == 1)
        #expect(coordinator.states[recipe.id] == .generating)
        await images.finish(1)
        for _ in 0..<100 where coordinator.revision == 0 { try await Task.sleep(for: .milliseconds(10)) }
        library.load()
        detail.refreshSticker()
        #expect(coordinator.states[recipe.id] == .completed)
        #expect(library.recipes.first?.imagePath == "sticker-1")
        #expect(detail.recipe?.imagePath == "sticker-1")
    }

    @Test("食记分析文案按时间切换")
    func mealAnalysisProgressStages() {
        #expect([0.0, 2.9, 3, 8, 15, 25, 60].map(MealAnalysisProgressView.stage) == [0, 0, 1, 2, 3, 4, 5])
    }

    @Test("食物分类对应指定的表情")
    func mealFoodCategoryEmoji() {
        let codes = ["sauces_seasonings", "basics", "baking_desserts", "noodles_dough", "grains_tubers",
                     "red_meat", "poultry", "seafood", "eggs", "legumes_soy", "vegetables", "soups",
                     "fruits", "snacks", "beverages", "dairy", "water", "supplements", "other"]
        #expect(codes.map { MealFoodCategory.emoji(for: $0) } ==
                ["🥣", "🥣", "🍰", "🍜", "🍚", "🥩", "🍗", "🐟", "🥚", "🫘", "🥬", "🥣",
                 "🥝", "🍿", "🥤", "🥛", "💧", "💊", "🍽️"])
        #expect(MealFoodCategory.emoji(for: "unknown") == nil)
    }

    @Test("食材角色在图片识别、食谱与食记详情展示中完整保留")
    func ingredientRolePersistenceAndDisplay() throws {
        let json = #"{"name":"番茄鸡蛋面","summary":"一碗面。","edible":true,"negative_points":[],"foods":[{"name":"番茄鸡蛋面","category":"noodles_dough","emoji":"🍜","quantity":{"value":1,"unit":"bowl","size":null},"serving_g":450,"ingredients":[{"name":"面条","category":"grains_tubers","role":"main","emoji":"🍜","estimated_grams":180},{"name":"葱花","category":"vegetables","role":"seasoning","emoji":"🌿","estimated_grams":3}],"nutrition":{"energy_kcal":450,"carbs_g":70,"protein_g":20,"fat_g":10,"fiber_g":5},"cooking_method":"boil"}]}"#
        let recognition = try JSONDecoder().decode(ObjectRecognition.self, from: Data(json.utf8))
        let food = try #require(recognition.foods?.first)
        #expect(food.ingredients.map(\.role) == ["main", "seasoning"])

        let snapshot = MealNutritionSnapshot.fromRecognition(recognition)
        let encoded = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(MealNutritionSnapshot.self, from: encoded)
        #expect(decoded.foods.first?.ingredients.map(\.role) == ["main", "seasoning"])

        let recipeDraftJSON = #"{"id":"","name":"番茄炒蛋","servings":{"stated":null,"estimated_people":2},"ingredients":[{"name":"番茄","category":"vegetables","role":"main","emoji":"🍅","is_estimated":false,"substitutes":[],"uses":[{"at":"炒蛋","quantity_value":2,"unit":"个","quantity_modifier":null,"anchor":"番茄"}]},{"name":"葱花","category":"vegetables","role":"seasoning","emoji":"🌿","is_estimated":true,"substitutes":[],"uses":[{"at":"炒蛋","quantity_value":5,"unit":"g","quantity_modifier":null,"anchor":"葱花"}]}],"preparation":[],"steps":[{"order":1,"step":"炒蛋","details":"炒熟番茄和葱花。","highlights":[],"timers":[],"tips":[]}],"tips":[],"review":[],"time":{"stated":null,"prep_active_minutes":2,"prep_wait_minutes":0,"steps_active_minutes":5,"steps_wait_minutes":0,"basis":"全部估算"},"equipment":[],"tools":[],"cuisine_tags":["家常菜"],"category":"eggs_legumes","emoji":"🍳","season":["四季"],"cooking_methods":["saute"],"difficulty":"简单","flavor":{"taste":"酸甜","mouthfeel":"嫩滑"}}"#
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: Data(recipeDraftJSON.utf8))
        let recipe = try Recipe(confirmedDraft: draft)
        let persistedRecipe = try JSONDecoder().decode(RecipePersistencePayload.self, from: JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))).recipe()
        #expect(persistedRecipe.ingredients.map(\.role) == ["main", "seasoning"])

        #expect(MealFoodIngredient(name: "螺管面", category: "grains_tubers", role: "main").displayName == "螺管面（main）")
        #expect(MealFoodIngredient(name: "紫洋葱", category: "vegetables", role: "supporting").displayName == "紫洋葱（supporting）")
        #expect(MealFoodIngredient(name: "葱花", category: "vegetables", role: "seasoning").displayName == "葱花（seasoning）")
    }

    @Test("食材分类对应指定的表情")
    func mealIngredientCategoryEmoji() {
        let codes = ["grains_tubers", "legumes_soy", "vegetables", "mushrooms_algae", "fruits", "nuts_seeds",
                     "red_meat", "poultry", "seafood", "eggs", "dairy", "oils_fats", "sugars_sweeteners",
                     "seasonings_spices", "tea_coffee_cocoa", "alcohol", "water", "other"]
        #expect(codes.map { MealIngredientCategory.emoji(for: $0) } ==
                ["🌾", "🫘", "🥬", "🍄", "🥝", "🥜", "🥩", "🍗", "🐟", "🥚", "🥛", "🧀",
                 "🍯", "🧂", "☕", "🍷", "💧", "📦"])
        #expect(MealIngredientCategory.emoji(for: "unknown") == nil)
    }

    @Test("食记支持全部 V3.12 烹饪方式")
    func mealCookingMethodCodes() {
        let codes = ["deep_fry", "saute", "pan_fry", "flash_fry", "steam", "boil", "stew", "braise", "master_stock", "hot_pot_dip", "simmer_covered", "thick_stew", "blanch", "long_simmer", "griddle", "roast", "smoke", "cold_mix", "raw", "pickle_cure", "ferment", "chill_set", "blend_brew", "other"]
        #expect(codes.count == MealCookingMethod.allCases.count)
        #expect(codes.allSatisfy { MealCookingMethod(rawValue: $0) != nil })
        #expect(MealCookingMethod(rawValue: "unknown") == nil)
    }

    @Test("食记 V3.12 数量解析和保存")
    @MainActor
    func mealAnalysisV312QuantityRoundTrip() async throws {
        let json = #"{"name":"一餐","summary":"一餐。","edible":true,"foods":[{"name":"面","emoji":"🍜","category":"noodles_dough","quantity":{"value":2,"unit":"bowl","size":"large"},"serving_g":400,"ingredients":[{"name":"面条","category":"grains_tubers","role":"main","emoji":"🍜"},{"name":"番茄","category":"vegetables","role":"main","emoji":"🍅"}],"nutrition":{"energy_kcal":200,"carbs_g":40,"protein_g":5,"fat_g":2,"fiber_g":3},"cooking_method":"boil"}]}"#
        let recognition = try JSONDecoder().decode(ObjectRecognition.self, from: Data(json.utf8))
        let food = try #require(recognition.foods?.first)
        #expect(food.quantity == "2大碗")
        #expect(food.emoji == "🍜")
        #expect(food.structuredQuantity.unit == "bowl")
        #expect(food.ingredients.map(\.name) == ["面条", "番茄"])
        #expect(food.ingredients.map(\.category) == ["grains_tubers", "vegetables"])
        let encoded = try JSONEncoder().encode(recognition)
        #expect(try JSONDecoder().decode(ObjectRecognition.self, from: encoded) == recognition)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("sub_category"))
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let photo = makeTransparentPhotoResult()
        try await store.save(photo, on: .now)
        let snapshot = MealSnapshot(name: recognition.name, source: .image, recognition: recognition,
                                    ingredients: [], recipeServingsText: nil, recipeEstimatedPeople: nil,
                                    consumedAmountText: nil, consumedMultiplier: nil)
        try store.saveSnapshot(snapshot, for: photo.id)
        #expect(try store.snapshot(for: photo.id)?.recognition?.foods == recognition.foods)
        let prompt = try DeepSeekConfiguration().mealAnalysisPrompt()
        #expect(prompt.contains("V3.12"))
        #expect(!prompt.contains("{{language}}"))
    }

    @Test("食记保存每种食物用量")
    @MainActor
    func mealAnalysisPreservesFoodQuantities() async throws {
        let json = #"{"name":"一餐","summary":"一餐。","edible":true,"foods":[{"name":"米饭","emoji":"🍚","category":"staples","quantity":{"value":1,"unit":"bowl","size":null},"serving_g":200,"ingredients":[],"nutrition":{"energy_kcal":249,"carbs_g":55,"protein_g":5,"fat_g":1,"fiber_g":1},"cooking_method":"steamed_boiled"},{"name":"包子","emoji":"🥟","category":"staples","quantity":{"value":3,"unit":"ge","size":null},"serving_g":180,"ingredients":[],"nutrition":{"energy_kcal":219,"carbs_g":40,"protein_g":8,"fat_g":3,"fiber_g":2},"cooking_method":"fried"}]}"#
        let recognition = try JSONDecoder().decode(ObjectRecognition.self, from: Data(json.utf8))
        #expect(recognition.foods?.map(\.quantity) == ["1碗", "3个"])
        #expect(recognition.foods?.map(\.servingG) == [200, 180])
        #expect(recognition.foods?.map(\.nutrition.energyKcal) == [249, 219])
        #expect(recognition.foods?.last?.nutrition.proteinG == 8)
        #expect(recognition.foods?.map(\.cookingMethod) == ["steamed_boiled", "fried"])
        let response = try JSONDecoder().decode(MealAnalysisResponse.self, from: Data(json.utf8))
        #expect(response.foods == recognition.foods)
        #expect(response.edible)
        let nonFood = try JSONDecoder().decode(MealAnalysisResponse.self, from: Data(#"{"name":"人偶","summary":"人偶。","edible":false,"foods":[]}"#.utf8))
        #expect(!nonFood.edible && nonFood.foods.isEmpty)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(MealAnalysisResponse.self, from: Data(#"{"name":"人偶","summary":"人偶。","foods":[]}"#.utf8))
        }
        let missingEnergy = json.replacingOccurrences(of: "\"energy_kcal\":249,", with: "")
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(MealAnalysisResponse.self, from: Data(missingEnergy.utf8))
        }
        let missingQuantity = #"{"name":"面","foods":[{"name":"面","category":"staples","ingredients":[]}]}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ObjectRecognition.self, from: Data(missingQuantity.utf8))
        }

        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recognizer = ControlledMealAnalysisRecognizer()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer)
        let photo = makeTransparentPhotoResult()
        model.startAnalysis(photo)
        await recognizer.waitUntilReady()
        try await model.saveImmediately(photo, date: .now)
        await recognizer.finish(with: recognition)
        for _ in 0..<100 where model.analyses[photo.id]?.isAnalyzing == true {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.analyses[photo.id]?.isAnalyzing == false)
        #expect(model.analyses[photo.id]?.recognition?.foods == recognition.foods)
        #expect(try store.snapshot(for: photo.id)?.recognition?.foods == recognition.foods)
        #expect(try store.snapshot(for: photo.id)?.recognition?.edible == true)
        #expect(try store.snapshot(for: photo.id)?.source == .image)
    }

    @Test("分析结果完整后才提供摘要和营养数据")
    @MainActor
    func mealAnalysisWaitsForCompleteResult() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recognizer = ControlledMealAnalysisRecognizer()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer)
        let photo = makeTransparentPhotoResult()
        let summary = "一碗热汤里有番茄和面条。"
        model.startAnalysis(photo)
        await recognizer.waitUntilReady()
        await recognizer.send(content: "{\"name\":\"面汤\",\"summary\":\"\(summary)\"")
        #expect(model.analyses[photo.id]?.recognition == nil)
        await recognizer.finish(with: ObjectRecognition(name: "面汤", edible: true, summary: summary))
        for _ in 0..<100 where model.analyses[photo.id]?.isAnalyzing == true {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.analyses[photo.id]?.recognition?.summary == summary)
    }

    @Test("提示词记录持久保存并区分每次返回")
    func promptInvocationPersistsEachResponse() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "records.store")
        let store = try SwiftDataPromptInvocationStore(storeURL: url)
        let client = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: "test-key"), invocationStore: store,
            streamOperation: { _, _, _, _, _ in Self.stream([]) },
            objectOperation: { _, _, _, _, _ in Data(#"{"name":"苹果","edible":true,"is_platable":false,"subject_points":null,"negative_points":[]}"#.utf8) })
        let id = UUID()
        for _ in 0..<2 {
            _ = try await PromptInvocationContext.$entity.withValue(.init(type: "recipe", id: id)) {
                try await client.recognizeObject(in: Data([1]), language: "zh-CN")
            }
        }
        let recipeClient = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: "test-key"), invocationStore: store,
            streamOperation: { _, _, _, _, _ in Self.stream(["{} "]) })
        await #expect(throws: QiShiAIError.self) {
            try await PromptInvocationContext.$entity.withValue(.init(type: "recipe", id: id)) {
                _ = try await recipeClient.generateDraft(from: "番茄炒蛋")
            }
        }
        let schema = Schema([PromptInvocationRecord.self])
        let config = ModelConfiguration("PromptInvocations", schema: schema, url: url, cloudKitDatabase: .none)
        let reopened = try ModelContainer(for: schema, configurations: config)
        let records = try ModelContext(reopened).fetch(FetchDescriptor<PromptInvocationRecord>())
        #expect(records.count == 3)
        #expect(Set(records.map(\.id)).count == 3)
        let objectRecords = records.filter { $0.purpose == "object_recognition" }
        #expect(objectRecords.count == 2)
        #expect(objectRecords.allSatisfy { $0.reasoningEffort == "none" })
        #expect(objectRecords.allSatisfy { $0.promptName == "object-recognition-and-plating-prompt" && $0.promptVersion == "1.1.0" })
        let recipeRecord = try #require(records.first { $0.purpose == "recipe_generation" })
        #expect(recipeRecord.promptName == "recipe-structuring-prompt" && recipeRecord.promptVersion == "1.2.0")
        #expect(recipeRecord.reasoningEffort == "high")
        #expect(objectRecords.allSatisfy { $0.modelName == "deepseek-flash" && $0.temperature == 0.2 })
        #expect(recipeRecord.modelName == "deepseek-flash")
        #expect(records.allSatisfy { $0.entityID == id && $0.entityType == "recipe" })
    }

    @Test("识别和摆盘数据必须包含负提示点字段")
    func recognitionDataRequiresNegativePoints() throws {
        let decoder = JSONDecoder()
        let missingRecognition = Data(#"{"name":"食物"}"#.utf8)
        #expect(throws: DecodingError.self) {
            try decoder.decode(ObjectRecognition.self, from: missingRecognition)
        }
        let missingAnalysis = Data(#"{"isPlatable":true,"imageWidth":10,"imageHeight":10,"promptVersion":"1.1.0","edible":true}"#.utf8)
        #expect(throws: DecodingError.self) {
            try decoder.decode(Recipe.PlatableAnalysis.self, from: missingAnalysis)
        }
        let recognition = ObjectRecognition(name: "食物", negativePoints: [])
        #expect(try decoder.decode(ObjectRecognition.self, from: JSONEncoder().encode(recognition)) == recognition)
    }

    @Test("主体识别读取提示词并解析完整 JSON")
    func objectRecognitionParsesJSON() async throws {
        let recorder = DishRegionOperationRecorder()
        let image = Data([1, 2, 3])
        let client = DeepSeekAIClient(
            keyStore: InMemoryAPIKeyStore(key: "test-key"),
            streamOperation: { _, _, _, _, _ in Self.stream([]) },
            objectOperation: { key, prompt, input, schema, scene in
                await recorder.record(key: key, prompt: prompt, image: input, schema: schema, scene: scene)
                if prompt.contains("本次取值为 en-US") {
                    return Data(#"{"name":"apple","edible":true,"is_platable":true,"subject_points":[120,180,620,580],"negative_points":[[0,999],[500,250]]}"#.utf8)
                }
                return Data(#"{"name":"苹果","edible":true,"is_platable":false,"subject_points":null,"negative_points":[]}"#.utf8)
            }
        )
        let result = try await client.recognizeObject(in: image, language: "zh-CN")
        #expect(result == ObjectRecognition(name: "苹果", edible: true, language: "zh-CN", isPlatable: false, negativePoints: []))
        let call = try #require(await recorder.call)
        #expect(call.image == image)
        #expect(call.prompt.contains("你是一个图像识别助手"))
        #expect(call.prompt.contains("本次取值为 zh-CN"))
        #expect(!call.prompt.contains("{{language}}"))
        let english = try await client.recognizeObject(in: image, language: "en-US")
        #expect(english == ObjectRecognition(name: "apple", edible: true, language: "en-US", isPlatable: true, subjectPoints: [[120,180],[620,180],[620,580],[120,580]], negativePoints: [[0,999],[500,250]]))
        let englishCall = try #require(await recorder.call)
        #expect(englishCall.prompt.contains("本次取值为 en-US"))
        #expect(!englishCall.prompt.contains("{{language}}"))
    }

    @Test("统一识别严格校验归一化坐标和输出字段")
    func objectRecognitionRejectsInvalidV2Responses() async throws {
        let invalid = [
            #"{"name":"食物","edible":true,"is_platable":true,"subject_points":[[120,180],[1000,180],[1000,580],[120,580]]}"#,
            #"{"name":"食物","edible":true,"is_platable":false,"subject_points":[[1,2],[3,2],[3,4],[1,4]]}"#,
            #"{"is_platable":false,"subject_points":null}"#,
            #"{"name":"食物","edible":true,"is_platable":false,"subject_points":null,"extra":1}"#,
            #"{"name":"食物","is_platable":false,"subject_points":null}"#,
            #"{"name":"食物","edible":false,"is_platable":true,"subject_points":[1,2,3,4]}"#,
            #"{"name":"食物","edible":true,"category":"水果","is_platable":false,"subject_points":null}"#
        ]
        for (index, response) in invalid.enumerated() {
            let client = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: "test-key"),
                streamOperation: { _, _, _, _, _ in Self.stream([]) },
                objectOperation: { _, _, _, _, _ in Data(response.utf8) })
            if index < 2 {
                await #expect(throws: ObjectRecognitionCoordinateError.self) {
                    try await client.recognizeObject(in: Data([1]), language: "zh-CN")
                }
            } else {
                await #expect(throws: QiShiAIError.invalidResponse) {
                    try await client.recognizeObject(in: Data([1]), language: "zh-CN")
                }
            }
        }
    }

    @Test("新版坐标拒绝越界、倒序、零面积和错误类型")
    func objectRecognitionRejectsInvalidBoxes() async throws {
        let boxes = ["[0,0,1000,999]", "[10,50,20,40]", "[10,10,10,20]", "[1,2,3]", "[1,2.5,3,4]", "[[1,2],[3,4]]"]
        for box in boxes {
            let response = Data("{\"name\":\"食物\",\"edible\":true,\"is_platable\":true,\"subject_points\":\(box),\"negative_points\":[]}".utf8)
            let client = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: "test-key"),
                streamOperation: { _, _, _, _, _ in Self.stream([]) },
                objectOperation: { _, _, _, _, _ in response })
            await #expect(throws: ObjectRecognitionCoordinateError.self) {
                try await client.recognizeObject(in: Data([1]), language: "zh-CN")
            }
        }
    }

    @Test("前景坐标无效时最多请求三次")
    func foregroundRecognitionRetriesInvalidCoordinates() async throws {
        let recorder = CoordinateRetryRecorder()
        let client = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: "test-key"),
            streamOperation: { _, _, _, _, _ in Self.stream([]) },
            objectOperation: { _, _, _, _, _ in await recorder.response() })
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let recognition = try await client.recognizeForeground(data, language: "zh-CN")
        #expect(await recorder.count == 3)
        #expect(recognition.subjectPoints == [[120, 180], [620, 180], [620, 580], [120, 580]])
        #expect(recognition.foregroundCoordinates != nil)
    }

    @Test("前景坐标三次无效后返回错误")
    func foregroundRecognitionStopsAfterThreeInvalidCoordinates() async throws {
        let recorder = CoordinateRetryRecorder(alwaysInvalid: true)
        let client = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: "test-key"),
            streamOperation: { _, _, _, _, _ in Self.stream([]) },
            objectOperation: { _, _, _, _, _ in await recorder.response() })
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        await #expect(throws: ObjectRecognitionCoordinateError.self) {
            try await client.recognizeForeground(data, language: "zh-CN")
        }
        #expect(await recorder.count == 3)
    }

    @Test("App 与测试 Bundle 使用五个新命名提示词")
    func currentPromptBundlesContainOnlyActivePrompts() throws {
        for bundle in [Bundle.main, Bundle(for: TestResourceLocator.self)] {
            #expect(bundle.url(forResource: "recipe-structuring-prompt-v1.2.0", withExtension: "md") != nil)
            #expect(bundle.url(forResource: "object-recognition-and-plating-prompt-v1.1.0", withExtension: "md") != nil)
            for name in ["food-image-nutrition-prompt-v1.2.0", "food-edit-prompt-v1.0.1", "recipe-data-nutrition-prompt-v1.0.0"] {
                #expect(bundle.url(forResource: name, withExtension: "md") != nil)
            }
            for name in ["ImageAndFoodAnalysisPromptV4", "MealEditPromptV1", "ObjectRecognitionAndPlatingPromptV2.5", "RecipeMealNutritionPromptV0.7", "RecipePromptV28", "ObjectRecognitionAndPlatingPromptV2.3", "ObjectRecognitionPromptV1", "PlatableObjectPromptV7", "DishRegionPromptV5"] {
                #expect(bundle.url(forResource: name, withExtension: "md") == nil)
            }
        }
    }

    @Test("主体识别请求使用前景图片与对应提示")
    func objectRecognitionRequestIncludesImage() throws {
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let transport = DeepSeekTransport(configuration: DeepSeekConfiguration(), urlSession: .shared)
        let request = try transport.makeDishRegionRequest(apiKey: "test-key", instructions: "识别主体", image: data,
                                                          schema: ["type": "object"], inputText: "请识别图片中的主体物体。",
                                                          schemaName: "object_recognition_and_plating_v2")
        let body = try #require(request.httpBody)
        let text = try #require(String(data: body, encoding: .utf8))
        #expect(text.contains("object_recognition_and_plating_v2"))
        #expect(text.contains(data.base64EncodedString()))
        #expect(text.contains("请识别图片中的主体物体。"))
    }

    @Test("识别失败后再次确认才保存食记")
    @MainActor
    func mealRecognitionRetriesBeforeSaving() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recognizer = RetryObjectRecognizer()
        let model = MealArchiveViewModel(store: store, recognizer: recognizer)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let data = try #require(image.pngData())
        var photo = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: data)
        photo.subject = PhotoSubject(image: data, mask: data, bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        photo.visionSticker = try await VisionStickerStore.shared.save(data, bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        await #expect(throws: MealRecognitionError.self) { try await model.save(photo, date: .now, language: "zh-CN") }
        #expect(try await store.photos(on: .now, calendar: .current).isEmpty)
        try await model.save(photo, date: .now, language: "zh-CN")
        #expect(try store.snapshot(for: photo.id) == nil)
        #expect(try store.recognitionStatus(for: photo.id) == "pending")
        #expect(try persistedObjectRecognition(store: store, mealID: photo.id) == ObjectRecognition(name: "苹果", edible: true, category: "食品饮料", confidence: 0.95, categoryCode: "food_drink", language: "zh-CN"))
    }

    @Test("食记保存前景像素坐标及原始归一化结果")
    @MainActor
    func mealRecognitionSavesForegroundCoordinates() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let model = MealArchiveViewModel(store: store, recognizer: FixedMealPlatableRecognizer())
        let photo = makeTransparentPhotoResult()
        try await model.save(photo, date: .now, language: "en-US")
        #expect(try store.recognitionStatus(for: photo.id) == "pending")
        let recognition = try #require(try persistedObjectRecognition(store: store, mealID: photo.id))
        #expect(recognition.name == "Food")
        #expect(recognition.edible == true && recognition.category == nil)
        #expect(recognition.subjectPoints == [[120, 180], [620, 180], [620, 580], [120, 580]])
        let foreground = try #require(recognition.foregroundCoordinates)
        #expect(foreground.imageWidth == 128 && foreground.imageHeight == 128)
        #expect(foreground.subjectPoints == [[15, 23], [80, 23], [80, 75], [15, 75]])

        let notPlatable = MealArchiveViewModel(store: store, recognizer: FixedNotPlatableAnalyzer())
        let otherPhoto = makeTransparentPhotoResult()
        try await notPlatable.save(otherPhoto, date: .now, language: "zh-CN")
        #expect(try store.recognitionStatus(for: otherPhoto.id) == "pending")
        let other = try #require(try persistedObjectRecognition(store: store, mealID: otherPhoto.id))
        #expect(other.isPlatable == false)
        #expect(other.edible == false && other.category == nil)
        #expect(other.subjectPoints == nil)
        #expect(other.foregroundCoordinates?.subjectPoints == nil)
        #expect(other.foregroundCoordinates?.imageWidth == 128)
    }

    @Test("食记照片记录保存日期并按自然日读取")
    @MainActor
    func mealPhotoSavesDateAndFiltersByDay() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let data = try #require(image.pngData())
        var photo = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: data)
        photo.subject = PhotoSubject(image: data, mask: data, bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        photo.recognition = ObjectRecognition(name: "pasta", edible: true, category: "食品饮料", confidence: 0.91)
        photo.visionSticker = try await VisionStickerStore.shared.save(data, bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        let date = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2001, month: 1, day: 2, hour: 15)))
        let beforeSave = Date()
        try await store.save(photo, on: date)
        let calendar = Calendar(identifier: .gregorian)
        let saved = try await store.photos(on: date, calendar: calendar)
        #expect(saved.count == 1)
        #expect(saved.first?.name == nil)
        #expect(try store.snapshot(for: photo.id) == nil)
        #expect(try store.recognitionStatus(for: photo.id) == "pending")
        #expect(try persistedObjectRecognition(store: store, mealID: photo.id) == photo.recognition)
        let savedAt = try #require(saved.first?.savedAt)
        #expect(savedAt >= beforeSave && savedAt <= Date())
        let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: date))
        #expect(try await store.photos(on: nextDay, calendar: calendar).isEmpty)
        #expect(try await store.photos(on: .now, calendar: calendar).isEmpty)
    }

    @Test("零点保存的食记只显示在当天")
    @MainActor
    func mealPhotoMidnightBelongsOnlyToSelectedDay() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 28)))
        let previous = try #require(calendar.date(byAdding: .day, value: -1, to: day))
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let data = try #require(image.pngData())
        var photo = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: data)
        photo.subject = PhotoSubject(image: data, mask: data, bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        photo.recognition = ObjectRecognition(name: "苹果", edible: true, category: "食品饮料", confidence: 0.95)
        photo.visionSticker = try await VisionStickerStore.shared.save(data, bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        try await store.save(photo, on: day)
        #expect(try await store.photos(on: day, calendar: calendar).map(\.id) == [photo.id])
        #expect(try await store.photos(on: previous, calendar: calendar).isEmpty)
    }

    @Test("食记分页只读取所选日期，并按页连续返回")
    @MainActor
    func mealPhotosFetchInPages() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let calendar = Calendar(identifier: .gregorian)
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 28)))
        let otherDay = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        var ids = Set<UUID>()
        for _ in 0..<5 {
            let photo = makeTransparentPhotoResult()
            ids.insert(photo.id)
            try await store.save(photo, on: day)
        }
        try await store.save(makeTransparentPhotoResult(), on: otherDay)
        let first = try await store.photoPage(on: day, calendar: calendar, offset: 0, limit: 2)
        #expect(first.photos.count == 2)
        let secondOffset = try #require(first.nextOffset)
        let second = try await store.photoPage(on: day, calendar: calendar, offset: secondOffset, limit: 2)
        #expect(second.photos.count == 2)
        let thirdOffset = try #require(second.nextOffset)
        let third = try await store.photoPage(on: day, calendar: calendar, offset: thirdOffset, limit: 2)
        #expect(third.photos.count == 1 && third.nextOffset == nil)
        #expect(Set((first.photos + second.photos + third.photos).map(\.id)) == ids)
    }

    @Test("食记列表在滚动到末尾时读取下一页")
    @MainActor
    func mealArchiveLoadsNextPageOnDemand() async throws {
        let store = PagedMealPhotoTestStore(count: 25)
        let model = MealArchiveViewModel(store: store)
        await model.load(date: .now)
        #expect(store.offsets == [0])
        #expect(model.photos.count == 12)
        await model.loadMore(after: UUID())
        #expect(store.offsets == [0])
        await model.loadMore(after: try #require(model.photos.last?.id))
        #expect(store.offsets == [0, 12])
        #expect(model.photos.count == 24)
        await model.loadMore(after: try #require(model.photos.last?.id))
        #expect(store.offsets == [0, 12, 24])
        #expect(model.photos.count == 25)
        await model.loadMore(after: try #require(model.photos.last?.id))
        #expect(store.offsets == [0, 12, 24])
    }

    @Test("删除食记后分页不会跳过下一张照片")
    @MainActor
    func mealArchivePaginationAfterDelete() async throws {
        let store = PagedMealPhotoTestStore(count: 13)
        let expected = Set(store.values.map(\.id))
        let model = MealArchiveViewModel(store: store)
        await model.load(date: .now)
        let deleted = try #require(model.photos.first?.id)
        try model.deleteAnalysis(deleted)
        await model.loadMore(after: try #require(model.photos.last?.id))
        #expect(store.offsets == [0, 11])
        #expect(Set(model.photos.map(\.id)) == expected.subtracting([deleted]))
    }

    @Test("食记切换日期后忽略旧日期的迟到照片")
    @MainActor
    func mealPhotoIgnoresStaleDateLoad() async throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 27)))
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let store = DelayedMealPhotoStore(slowDate: today)
        let model = MealArchiveViewModel(store: store)
        let first = Task { await model.load(date: today, calendar: calendar) }
        try await Task.sleep(for: .milliseconds(20))
        await model.load(date: yesterday, calendar: calendar)
        await first.value
        #expect(model.photos.map(\.id) == [store.yesterdayID])
    }

    @Test("瀑布流元数据比例与照片实际显示方向一致")
    @MainActor
    func masonryMetadataMatchesDisplayedAspectRatio() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 180), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 90, height: 180))
        }
        let pixels = try #require(image.cgImage)
        for orientation in 1...8 {
            let data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, pixels, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            #expect(CGImageDestinationFinalize(destination))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            defer { try? FileManager.default.removeItem(at: url) }
            try (data as Data).write(to: url)
            let ratio = try #require(RecipeImageMetadata.aspectRatios(paths: [url.path])[url.path])
            #expect(ratio == LocalImageView.aspectRatio(imageData: data as Data,
                                                        placeholderImageName: "RecipeOrganizingPlateKoi"))
        }
    }

    @Test("长瀑布流只保留视口附近卡片，往返滚动不改变布局")
    func masonryViewportIsLazyAndStable() {
        let recipes = (0..<100).map { index in
            Recipe(name: "菜谱 \(index)", imagePath: "image-\(index)")
        }
        let ratios = Dictionary(uniqueKeysWithValues: (0..<100).map { ("image-\($0)", CGFloat($0 % 2 == 0 ? 0.5 : 2)) })
        for columns in [1, 2] {
            let layout = RecipeMasonryLayout(recipes: recipes, width: 342, columns: columns,
                                             aspectRatios: ratios, titleHeight: 28, metadataHeight: 18)
            let frames = layout.items.map(\.frame)
            let first = layout.visibleItems(top: 0, height: 700)
            #expect(first.count < 20)
            #expect(first.first?.id == recipes[0].id)
            #expect(!first.contains { $0.id == recipes[99].id })
            let last = layout.visibleItems(top: layout.height - 700, height: 700)
            #expect(last.contains { $0.id == layout.items.max(by: { $0.frame.maxY < $1.frame.maxY })?.id })
            #expect(!last.contains { $0.id == recipes[0].id })
            #expect(layout.visibleItems(top: 0, height: 700).map(\.id) == first.map(\.id))
            #expect(layout.items.map(\.frame) == frames)
            #expect(layout.items.map(\.frame.maxY).max() == layout.height)
            for column in 0..<columns {
                let items = layout.items.filter { $0.index % columns == column }
                for (a, b) in zip(items, items.dropFirst()) {
                    #expect(a.frame.maxY < b.frame.minY)
                }
            }
        }
        #expect(RecipeImageMetadata.aspectRatios(paths: ["/missing.png"]).isEmpty)
        let empty = RecipeMasonryLayout(recipes: [], width: 342, columns: 2,
                                        aspectRatios: [:], titleHeight: 28, metadataHeight: 18)
        #expect(empty.height == 0)
        #expect(empty.visibleItems(top: 0, height: 700).isEmpty)
    }

    @Test("瀑布流图片异步载入前后保持预留高度")
    @MainActor
    func masonryArtworkHeightRemainsStable() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 180), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 90, height: 180))
        }
        try #require(image.pngData()).write(to: url)
        let host = UIHostingController(rootView: LocalImageView(
            imagePath: url.path, placeholderImageName: "RecipeOrganizingPlateKoi",
            preservesImageAspectRatio: true,
            layoutAspectRatio: RecipeImageMetadata.aspectRatios(paths: [url.path])[url.path]
        ))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 180, height: 800)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let proposal = CGSize(width: 180, height: CGFloat.greatestFiniteMagnitude)
        let before = host.sizeThatFits(in: proposal).height
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(20))
            host.view.layoutIfNeeded()
        }
        let after = host.sizeThatFits(in: proposal).height
        #expect(abs(before - after) < 1, "异步读取使图片高度从 \(before) 变为 \(after)")
    }

    @Test("变焦配置失败保留已生效倍率，下次手势可重试")
    @MainActor
    func photoCaptureZoomFailureCanRetry() async {
        let service = PhotoCaptureTestService()
        service.zoomError = .unavailable
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service, extractor: FixtureFoodSubjectExtractor())
        await model.start()
        model.updateZoom(magnification: 3)
        model.endZoomGesture()
        await model.capture()
        #expect(model.cameraZoom.factor == 1)
        #expect(service.zoomAtCapture == 1)
        await model.retake()
        service.zoomError = nil
        model.updateZoom(magnification: 2)
        model.endZoomGesture()
        await model.capture()
        #expect(model.cameraZoom.factor == 2)
        #expect(service.zoomAtCapture == 2)
        await model.stop()
    }

    @Test("快捷倍率在拍照前生效")
    @MainActor
    func photoCaptureZoomPreset() async {
        let service = PhotoCaptureTestService()
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service, extractor: FixtureFoodSubjectExtractor())
        await model.start()
        model.selectZoom(2)
        await model.capture()
        #expect(service.zoomAtCapture == 2)
        await model.stop()
    }

    @Test("双指变焦从上次倍率继续，限制设备范围并在快门前应用最终倍率")
    @MainActor
    func photoCapturePinchZoom() async throws {
        let service = PhotoCaptureTestService()
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service, extractor: FixtureFoodSubjectExtractor())
        model.updateZoom(magnification: 2)
        #expect(service.zoomRequests.isEmpty)
        await model.start()
        model.updateZoom(magnification: 2)
        model.endZoomGesture()
        model.updateZoom(magnification: 2)
        model.endZoomGesture()
        await model.capture()
        #expect(service.zoom.factor == 4)
        #expect(model.cameraZoom.factor == 4)
        #expect(service.zoomAtCapture == 4)
        model.updateZoom(magnification: 3)
        #expect(service.zoom.factor == 4)
        await model.retake()
        model.updateZoom(magnification: 100)
        model.endZoomGesture()
        await model.capture()
        #expect(service.zoomAtCapture == 6)
        await model.retake()
        model.updateZoom(magnification: .nan)
        model.updateZoom(magnification: -1)
        model.updateZoom(magnification: 0.01)
        model.endZoomGesture()
        await model.capture()
        #expect(service.zoomAtCapture == 1)
        await model.stop()
        let requests = service.zoomRequests.count
        model.updateZoom(magnification: 2)
        #expect(service.zoomRequests.count == requests)
    }

    @Test("图片比例跟随实际显示内容：占位与读取失败为 1:1，照片使用自身比例")
    @MainActor
    func localImageAspectRatioUsesDisplayedImage() throws {
        let placeholder = "RecipeOrganizingPlateKoi"
        #expect(LocalImageView.aspectRatio(imageData: nil, placeholderImageName: placeholder) == 1)
        #expect(LocalImageView.aspectRatio(imageData: Data([0]), placeholderImageName: placeholder) == 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        for size in [CGSize(width: 90, height: 120), CGSize(width: 120, height: 90)] {
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                UIColor.red.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            #expect(LocalImageView.aspectRatio(imageData: try #require(image.pngData()), placeholderImageName: placeholder)
                    == size.width / size.height)
        }
    }

    @Test("拍摄上限、移除重拍及停止镜头")
    @MainActor
    func photoCaptureLimitAndRetake() async {
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: FixturePhotoCaptureService(), extractor: FixtureFoodSubjectExtractor())
        #expect(!model.canCapture)
        await model.start()
        #expect(model.phase == .ready)
        await model.capture()
        #expect(model.previewFillsViewport)
        #expect(model.photos.count == 1)
        #expect(!model.canCapture)
        await model.capture()
        #expect(model.photos.count == 1)
        await model.removeLastPhoto()
        #expect(model.canCapture)
        await model.capture()
        await model.stop()
        #expect(!model.canCapture)
        #expect(model.photos.count == 1)
    }

    @Test("相册确认直接进入提取，相机拒绝仍可选图且共用单张上限")
    @MainActor
    func photoLibrarySelectionEntersExtraction() async throws {
        let service = PhotoCaptureTestService()
        service.startError = .denied
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service, extractor: FixtureFoodSubjectExtractor())
        await model.start()
        #expect(model.canSelectPhoto)
        let data = try await FixturePhotoCaptureService().capture()
        await model.selectPhoto { data }
        #expect(!model.previewFillsViewport)
        #expect(model.reviewPhase == .extracting)
        #expect(model.result?.originalData == data)
        #expect(model.photos.count == 1)
        #expect(!model.canSelectPhoto)
        await model.selectPhoto { Issue.record("单张上限内不应再次读取相册"); return data }
        #expect(model.photos.count == 1)
        model.previewPresented()
        try await waitForPhotoPhase(model, .review)
        #expect(model.confirm()?.subject != nil)
        #expect(service.captureCount == 0)
    }

    @Test("相册读取失败可重试，离开后不接收旧图片")
    @MainActor
    func photoLibraryFailureAndCancellation() async throws {
        let service = PhotoCaptureTestService()
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service, extractor: FixtureFoodSubjectExtractor())
        await model.start()
        await model.selectPhoto { nil }
        #expect(model.captureFailed)
        #expect(model.canSelectPhoto)
        #expect(model.result == nil)
        service.suspendCapture = true
        let task = Task { await model.selectPhoto { try await service.capture() } }
        while service.continuation == nil { await Task.yield() }
        #expect(!model.canCapture)
        #expect(!model.canSelectPhoto)
        await model.close()
        service.continuation?.resume(returning: try await FixturePhotoCaptureService().capture())
        service.continuation = nil
        await task.value
        #expect(model.result == nil)
        #expect(model.photos.isEmpty)
    }

    @Test("首帧显示后才能拍照，停止后忽略迟到的预览通知")
    @MainActor
    func photoCaptureWaitsForVisiblePreview() async {
        let service = PhotoCaptureTestService()
        service.usesLivePreview = true
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service)
        await model.start()
        #expect(model.phase == .ready)
        #expect(!model.canCapture)
        model.previewStateChanged(true)
        #expect(model.canCapture)
        model.previewStateChanged(false)
        #expect(!model.canCapture)
        await model.stop()
        model.previewStateChanged(true)
        #expect(!model.isPreviewReady)
        #expect(!model.canCapture)
    }

    @Test("前一次启动迟到时不停止刚恢复的相机")
    @MainActor
    func photoCaptureStaleStartDoesNotStopNewSession() async {
        let service = PhotoCaptureTestService()
        service.suspendsNextStart = true
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service)
        let oldStart = Task { await model.start() }
        while service.startContinuation == nil { await Task.yield() }
        await model.stop()
        await model.start()
        #expect(model.canCapture)
        service.startContinuation?.resume()
        service.startContinuation = nil
        await oldStart.value
        #expect(service.stopCount == 1)
        #expect(model.canCapture)
        await model.close()
    }

    @Test("关闭后才完成的启动会关闭镜头")
    @MainActor
    func photoCaptureLateStartAfterCloseStopsCamera() async {
        let service = PhotoCaptureTestService()
        service.suspendsNextStart = true
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service)
        let start = Task { await model.start() }
        while service.startContinuation == nil { await Task.yield() }
        await model.close()
        service.startContinuation?.resume()
        service.startContinuation = nil
        await start.value
        #expect(model.phase == .idle)
        #expect(!model.canCapture)
        #expect(service.stopCount == 2)
    }

    @Test("取消启动后退出 loading，允许再次打开相机")
    @MainActor
    func photoCaptureCancelledStartCanRetry() async {
        let service = PhotoCaptureTestService()
        service.suspendsNextStart = true
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service)
        let start = Task { await model.start() }
        while service.startContinuation == nil { await Task.yield() }
        start.cancel()
        service.startContinuation?.resume()
        service.startContinuation = nil
        await start.value
        #expect(model.phase == .idle)
        #expect(!model.canCapture)
        await model.start()
        #expect(model.canCapture)
        await model.close()
    }

    @Test("打开相机不读取未展示的相册缩略图")
    @MainActor
    func photoCaptureStartupDoesNotReadLibrary() async {
        let service = PhotoCaptureTestService()
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service)
        await model.start()
        #expect(model.canCapture)
        #expect(service.recentPhotosRequests == 0)
        await model.close()
    }

    @Test("相机拒绝与不可用不影响相册选择")
    @MainActor
    func photoCapturePermissionFailures() async {
        for error in [PhotoCaptureError.denied, .unavailable] {
            let stub = PhotoCaptureTestService()
            stub.startError = error
            let model = PhotoCaptureViewModel(selectionLimit: 1, service: stub)
            await model.start()
            #expect(model.phase == (error == .denied ? .denied : .unavailable))
            #expect(!model.canCapture)
        }
    }

    @Test("拍摄失败可重试、重复触发及离开后旧结果不追加照片")
    @MainActor
    func photoCaptureFailureAndCancellation() async {
        let stub = PhotoCaptureTestService()
        let model = PhotoCaptureViewModel(selectionLimit: 2, service: stub)
        await model.start()
        stub.captureError = .failed
        await model.capture()
        #expect(model.captureFailed)
        #expect(model.photos.isEmpty)
        #expect(model.canCapture)
        stub.captureError = nil
        stub.suspendCapture = true
        let task = Task { await model.capture() }
        while stub.continuation == nil { await Task.yield() }
        #expect(!model.canCapture)
        await model.capture()
        #expect(stub.captureCount == 2)
        await model.stop()
        let data = try! await FixturePhotoCaptureService().capture()
        stub.continuation?.resume(returning: data)
        stub.continuation = nil
        await task.value
        #expect(model.photos.isEmpty)
    }

    @Test("快门冻结帧覆盖拍摄等待，照片就绪后接替，关闭拒绝迟到照片")
    @MainActor
    func photoCaptureFrozenFrameLifecycle() async throws {
        let data = try await FixturePhotoCaptureService().capture()
        let service = PhotoCaptureTestService()
        service.previewData = data
        service.suspendCapture = true
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service,
                                          extractor: FixtureFoodSubjectExtractor())
        await model.start()
        let capture = Task { await model.capture() }
        while service.continuation == nil { await Task.yield() }
        #expect(model.reviewPhase == .capturing)
        #expect(model.frozenPreviewImage != nil)
        #expect(model.workingPreviewImage == nil)
        #expect(!model.canCapture)
        service.continuation?.resume(returning: data)
        service.continuation = nil
        await capture.value
        #expect(model.reviewPhase == .extracting)
        #expect(model.frozenPreviewImage == nil)
        #expect(model.workingPreviewImage != nil)
        #expect(model.result?.originalData == data)
        await model.retake()
        #expect(model.workingPreviewImage == nil)
        let pending = Task { await model.capture() }
        while service.continuation == nil { await Task.yield() }
        await model.close()
        service.continuation?.resume(returning: data)
        service.continuation = nil
        await pending.value
        #expect(model.result == nil)
        #expect(model.frozenPreviewImage == nil)
        #expect(model.workingPreviewImage == nil)
    }

    @Test("主体提取完成前禁止确认、完成后仅交付一次并保留原图")
    @MainActor
    func photoSubjectSuccessAndConfirmation() async throws {
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: FixturePhotoCaptureService(), extractor: FixtureFoodSubjectExtractor())
        await model.start()
        await model.capture()
        #expect(model.reviewPhase == .extracting)
        #expect(model.confirm() == nil)
        let original = try #require(model.result?.originalData)
        model.previewPresented()
        try await waitForPhotoPhase(model, .review)
        #expect(model.visionSubjectImage != nil)
        #expect(model.result?.subject != nil)
        #expect(model.result?.visionSticker == nil)
        #expect(model.result?.isPlatable == false)
        #expect(model.foodPreviewImage == nil)
        #expect(model.coordinateDiagnostics == nil)
        let result = try #require(model.confirm())
        #expect(result.originalData == original)
        #expect(result.subject != nil)
        #expect(model.coordinateDiagnostics == nil)
        #expect(model.foodPreviewImage == nil)
        #expect(model.confirm() == nil)
    }

    @Test("提取失败不能确认，重拍后仍可拍摄")
    @MainActor
    func photoSubjectFailureUsesOriginal() async throws {
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: FixturePhotoCaptureService(), extractor: FixtureFoodSubjectExtractor(fails: true))
        await model.start()
        await model.capture()
        model.previewPresented()
        try await waitForPhotoPhase(model, .extractionFailed)
        #expect(model.confirm() == nil)
        #expect(model.confirm(useOriginal: true) == nil)
        try await model.applyCrop(CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
        #expect(model.reviewPhase == .extracting)
        model.previewPresented()
        try await waitForPhotoPhase(model, .extractionFailed)
        #expect(model.confirm() == nil)
        await model.retake()
        #expect(model.result == nil)
        #expect(model.canCapture)
    }

    @Test("重拍和关闭隔离旧提取结果")
    @MainActor
    func photoSubjectRetakeAndCloseRejectOldResults() async throws {
        let extractor = DelayedPhotoSubjectExtractor()
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: FixturePhotoCaptureService(), extractor: extractor)
        await model.start()
        await model.capture()
        model.previewPresented()
        while !(await extractor.isPending) { await Task.yield() }
        await model.retake()
        await extractor.complete()
        #expect(model.result == nil)
        #expect(model.canCapture)
        await model.capture()
        model.previewPresented()
        while !(await extractor.isPending) { await Task.yield() }
        await model.close()
        await extractor.complete()
        #expect(model.result == nil)
        #expect(model.photos.isEmpty)
        #expect(!model.canCapture)
    }

    @Test("后台保留已提取贴纸，恢复不启动镜头")
    @MainActor
    func photoSubjectBackgroundPreservesReview() async throws {
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: FixturePhotoCaptureService(), extractor: FixtureFoodSubjectExtractor())
        await model.start()
        await model.capture()
        model.previewPresented()
        try await waitForPhotoPhase(model, .review)
        let id = model.result?.id
        await model.stop()
        #expect(model.reviewPhase == .review)
        await model.start()
        #expect(model.result?.id == id)
        #expect(model.phase == .idle)
        #expect(!model.canCapture)
    }

    @Test("拖动裁切角时对角保持不动并限制最小尺寸")
    func photoCropResizeKeepsOppositeCorner() {
        let canvas = CGSize(width: 400, height: 800)
        let crop = CGRect(x: 100, y: 250, width: 200, height: 200)
        let moved = PhotoCropLayout.resizedRect(crop, corner: 0, translation: CGSize(width: 30, height: 40), canvas: canvas)
        #expect(moved == CGRect(x: 130, y: 290, width: 170, height: 160))
        let clamped = PhotoCropLayout.resizedRect(crop, corner: 3, translation: CGSize(width: -500, height: -500), canvas: canvas)
        #expect(clamped == CGRect(x: 100, y: 250, width: 44, height: 44))
    }

    @Test("裁切框映射到移动和缩放后的原图")
    func photoCropMapsDisplayedPhoto() {
        let photo = CGRect(x: -100, y: -200, width: 600, height: 1200)
        let crop = CGRect(x: 100, y: 300, width: 200, height: 400)
        let rect = PhotoCropLayout.normalizedRect(crop: crop, photo: photo)
        #expect(abs(rect.minX - 1.0 / 3.0) < 0.000001)
        #expect(abs(rect.minY - 5.0 / 12.0) < 0.000001)
        #expect(abs(rect.width - 1.0 / 3.0) < 0.000001)
        #expect(abs(rect.height - 1.0 / 3.0) < 0.000001)
    }

    @Test("裁切页照片按画布宽度等比显示")
    func photoCropFitsImageWidth() {
        let canvas = CGSize(width: 300, height: 600)
        #expect(PhotoCropLayout.widthFitRect(imageSize: CGSize(width: 400, height: 200), in: canvas)
                == CGRect(x: 0, y: 225, width: 300, height: 150))
        #expect(PhotoCropLayout.widthFitRect(imageSize: CGSize(width: 200, height: 800), in: canvas)
                == CGRect(x: 0, y: -300, width: 300, height: 1200))
        #expect(PhotoCropLayout.photoRect(imageSize: CGSize(width: 300, height: 400), in: canvas, fillsViewport: true)
                == CGRect(x: -75, y: 0, width: 450, height: 600))
        #expect(PhotoCropLayout.photoRect(imageSize: CGSize(width: 300, height: 400), in: canvas, fillsViewport: false)
                == CGRect(x: 0, y: 100, width: 300, height: 400))
    }

    @Test("重复裁切始终使用完整原图，保存和提取使用最后一次裁切")
    @MainActor
    func photoCropUsesOriginalSource() async throws {
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: FixturePhotoCaptureService(), extractor: FixtureFoodSubjectExtractor())
        let image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }
        let data = try #require(image.pngData())
        await model.start()
        await model.selectPhoto { data }
        model.previewPresented()
        try await waitForPhotoPhase(model, .dissolving)
        model.dissolveCompleted(id: try #require(model.result?.id))
        let source = try #require(model.cropSourceImage?.cgImage)
        let first = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        try await model.applyCrop(first)
        #expect(model.cropRect == first)
        let firstImage = try #require(model.result.flatMap { UIImage(data: $0.originalData)?.cgImage })
        #expect(firstImage.width == source.width / 2)
        #expect(firstImage.height == source.height / 2)
        model.previewPresented()
        try await waitForPhotoPhase(model, .dissolving)
        model.dissolveCompleted(id: try #require(model.result?.id))
        let second = CGRect(x: 0, y: 0, width: 1, height: 1)
        try await model.applyCrop(second)
        let final = try #require(model.result)
        let finalImage = try #require(UIImage(data: final.originalData)?.cgImage)
        #expect(finalImage.width == source.width)
        #expect(finalImage.height == source.height)
        #expect(model.cropRect == second)
        #expect(final.subject?.image == nil)
        #expect(model.reviewPhase == .extracting)
        #expect(model.cropSourceImage?.cgImage?.width == source.width)
        await model.retake()
        #expect(model.cropRect == nil)
        #expect(model.cropPreviewRect == nil)
        await model.close()
    }

    @Test("重新进入裁切时恢复已确认的原图选区与画面位置")
    func photoCropRestoresConfirmedSelection() throws {
        let canvas = CGSize(width: 393, height: 852)
        let samples: [(CGSize, Bool, CGFloat, CGSize, CGRect)] = [
            (CGSize(width: 4032, height: 3024), true, 1, CGSize(width: 180, height: 0), CGRect(x: 12, y: 180, width: 260, height: 360)),
            (CGSize(width: 3024, height: 4032), true, 2.3, CGSize(width: -90, height: 110), CGRect(x: 55, y: 220, width: 230, height: 320)),
            (CGSize(width: 400, height: 200), false, 1.5, CGSize(width: 0, height: 35), CGRect(x: 50, y: 310, width: 240, height: 180))
        ]
        for (imageSize, fillsViewport, scale, offset, crop) in samples {
            let base = PhotoCropLayout.photoRect(imageSize: imageSize, in: canvas, fillsViewport: fillsViewport)
            let photo = CGRect(x: (canvas.width - base.width * scale) / 2 + offset.width,
                               y: (canvas.height - base.height * scale) / 2 + offset.height,
                               width: base.width * scale, height: base.height * scale)
            let selected = PhotoCropLayout.normalizedRect(crop: crop, photo: photo)
            let visible = CGRect(x: photo.minX + selected.minX * photo.width,
                                 y: photo.minY + selected.minY * photo.height,
                                 width: selected.width * photo.width, height: selected.height * photo.height)
            let preview = CGRect(x: visible.minX / canvas.width, y: visible.minY / canvas.height,
                                 width: visible.width / canvas.width, height: visible.height / canvas.height)
            let restored = try #require(PhotoCropLayout.restoredSelection(selected, preview: preview,
                                                                          imageSize: imageSize, canvas: canvas,
                                                                          fillsViewport: fillsViewport))
            let restoredPhoto = CGRect(x: (canvas.width - base.width * restored.scale) / 2 + restored.offset.width,
                                       y: (canvas.height - base.height * restored.scale) / 2 + restored.offset.height,
                                       width: base.width * restored.scale, height: base.height * restored.scale)
            let actual = PhotoCropLayout.normalizedRect(crop: restored.crop, photo: restoredPhoto)
            #expect(abs(actual.minX - selected.minX) < 0.000001)
            #expect(abs(actual.minY - selected.minY) < 0.000001)
            #expect(abs(actual.width - selected.width) < 0.000001)
            #expect(abs(actual.height - selected.height) < 0.000001)
            #expect(abs(restored.crop.minX - visible.minX) < 0.000001)
            #expect(abs(restored.crop.minY - visible.minY) < 0.000001)
        }
    }

    @Test("实例点选使用相同归一化画布，背景和越界点不改变选择")
    func photoSubjectInstanceCoordinates() {
        let subject = PhotoSubject(image: Data(), mask: Data(), bounds: .zero, selectedInstance: 2,
                                   instances: [2, 7], labels: Data([0, 2, 7, 0]), labelWidth: 2, labelHeight: 2)
        #expect(subject.instance(at: CGPoint(x: 0.75, y: 0.25)) == 2)
        #expect(subject.instance(at: CGPoint(x: 0.25, y: 0.75)) == 7)
        #expect(subject.instance(at: CGPoint(x: 0.25, y: 0.25)) == nil)
        #expect(subject.instance(at: CGPoint(x: 1, y: 0.25)) == nil)
    }

    @MainActor
    private func waitForPhotoPhase(_ model: PhotoCaptureViewModel, _ phase: PhotoCaptureViewModel.ReviewPhase) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while model.reviewPhase != phase, ContinuousClock.now < deadline {
            if phase == .review, model.reviewPhase == .dissolving, let id = model.result?.id {
                model.dissolveCompleted(id: id)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.reviewPhase == phase)
    }

    @Test("选盘按器皿类型分组，不包含贴纸分类，支持切换与旋转")
    @MainActor
    func platePickerSelectionAndRotation() async {
        let model = PlatePickerViewModel(photo: makeTransparentPhotoResult())
        #expect(model.selection == PlateSelection())
        #expect(model.selection.template == .defaultOption())
        #expect(PlatePickerCategory.options == [.vessel("plate")])
        #expect(model.category == .vessel("plate"))
        model.selectCategory(.vessel("plate"))
        #expect(model.selection.template == .defaultOption())
        #expect(PlateTemplate.options.count == 4)
        #expect(PlateTemplate.options[0].id == "vessel_builtin_000001")
        #expect(PlateTemplate.options[1].id == "vessel_builtin_000002")
        #expect(PlateTemplate.options[1].name == "金葵映青盘")
        #expect(UIImage(named: "vessel_builtin_000002") != nil)
        #expect(PlateTemplate.options[2].id == "vessel_builtin_000003")
        #expect(PlateTemplate.options[2].name == "浅霞流金盘")
        #expect(UIImage(named: "vessel_builtin_000003") != nil)
        #expect(PlateTemplate.options[3].id == "vessel_builtin_000004")
        #expect(PlateTemplate.options[3].name == "听潮游鱼盘")
        #expect(UIImage(named: "vessel_builtin_000004") != nil)
        #expect(PlateTemplate.options[0].vesselType == "plate")
        #expect(PlateTemplate.options[0].innerShape == "circle")
        #expect(PlateTemplate.options[0].secondaryColors == [
            .init(name: "light_blue", light: "#C1DBEF", dark: "#46607A"),
            .init(name: "golden_yellow", light: "#F1E0B3", dark: "#67542E")
        ])
        #expect(PlateTemplate.defaultOption(in: []) == .defaultOption())
        #expect(model.canConfirm && model.canRotate)
        model.select(PlateTemplate.options[1])
        for _ in 0..<9 { model.rotate() }
        #expect(model.selection.angle == 405)
        model.select(.defaultOption())
        #expect(model.selection.angle == 405)
        #expect(model.canRotate)
        #expect(model.paperSilhouette(for: .defaultOption()) != nil)
        await model.warmUpPlatePaperSilhouettes()
        for option in PlateTemplate.options {
            #expect(model.platePaperSilhouettes[option.id] != nil)
        }
        let empty = PlatePickerViewModel(photo: PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data()))
        #expect(!empty.canConfirm)
    }

    @Test("选盘切换同类器皿保持选中与角度，支持首尾循环相邻切换与方向判定")
    @MainActor
    func platePickerRestoresPreviousPlate() async {
        let plate = PlateTemplate.options[1]
        let model = PlatePickerViewModel(photo: makeTransparentPhotoResult())
        model.select(plate)
        model.rotate()
        model.setFoodScale(1.12)
        model.setFoodOffset(CGSize(width: 0.05, height: -0.04))
        model.selectCategory(.vessel(plate.vesselType))
        #expect(model.selection.template == plate)
        #expect(model.selection.angle == 45)
        #expect(model.swapDirection(to: PlateTemplate.options[2]) == 1)
        #expect(model.swapDirection(to: PlateTemplate.options[0]) == -1)

        // 首尾循环切盘，并保留角度、缩放与偏移。
        #expect(model.selectAdjacentTemplate(step: 1) == 1)
        #expect(model.selection.template == PlateTemplate.options[2])
        #expect(model.selectAdjacentTemplate(step: 1) == 1)
        #expect(model.selection.template == PlateTemplate.options[3])
        #expect(model.selectAdjacentTemplate(step: 1) == 1)
        #expect(model.selection.template == PlateTemplate.options[0])
        #expect(model.selectAdjacentTemplate(step: -1) == -1)
        #expect(model.selection.template == PlateTemplate.options[3])
        #expect(model.selection.angle == 45)
        #expect(model.selection.foodScale == 1.12)
        #expect(model.selection.foodOffset == CGSize(width: 0.05, height: -0.04))

        // 确认完成后拒绝继续切换相邻盘子。
        let confirmed = await model.confirm { _ in }
        #expect(confirmed)
        #expect(model.selectAdjacentTemplate(step: 1) == 0)
        #expect(model.selection.template == PlateTemplate.options[3])

        let restored = PlatePickerViewModel(photo: makeTransparentPhotoResult(), initialSelection: PlateSelection(template: plate))
        restored.selectCategory(.vessel(plate.vesselType))
        #expect(restored.selection.template == plate)
    }

    @Test("不可摆盘照片无法选盘，永久保存原图和 Vision 贴纸图")
    @MainActor
    func nonPlatablePhotoSavesTwoImages() async throws {
        var photo = makeTransparentPhotoResult()
        photo.isPlatable = false
        photo.subject = nil
        let model = PlatePickerViewModel(photo: photo)
        #expect(!model.canConfirm)
        #expect(!model.canRotate)
        model.select(PlateTemplate.options[1])
        #expect(model.selection.template == .defaultOption())

        let composer = PlateImageComposer()
        await #expect(throws: PlateCompositionError.invalidImage) {
            try await composer.compose(photo, selection: PlateSelection())
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = try await LocalRecipeImageStore(directory: directory).savePhoto(photo)
        #expect(paths.visionSticker == paths.sticker)
        #expect(paths.cropped == nil)
        #expect(paths.food == nil)
        #expect(paths.all.count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 2)
        #expect(try Data(contentsOf: directory.appendingPathComponent(paths.original)) == photo.originalData)
    }

    @Test("选盘食物缩放限制范围并保留盘子切换后的比例")
    @MainActor
    func platePickerFoodScale() {
        let model = PlatePickerViewModel(photo: makeTransparentPhotoResult())
        #expect(PlateCompositionLayout.foodScale(base: 1, magnification: 1.2) < 1.14)
        #expect(PlateCompositionLayout.foodScale(base: 1, magnification: 10) == 1.20)
        #expect(PlateCompositionLayout.foodScale(base: 1, magnification: 0.01) == 0.70)
        model.setFoodScale(1.15)
        model.select(PlateTemplate.options[1])
        #expect(model.selection.foodScale == 1.15)
    }

    @Test("选盘食物移动受盘面边界限制")
    @MainActor
    func platePickerFoodOffset() {
        let foodSize = CGSize(width: 78, height: 78)
        let offset = PlateCompositionLayout.foodOffset(
            CGSize(width: 0.5, height: -0.5), foodSize: foodSize, plateSide: 100
        )
        #expect(offset.width == 0.11)
        #expect(offset.height == -0.11)

        let model = PlatePickerViewModel(photo: makeTransparentPhotoResult())
        model.setFoodOffset(CGSize(width: 1, height: 1))
        let saved = model.selection.foodOffset
        model.select(PlateTemplate.options[1])
        #expect(model.selection.foodOffset == saved)
        model.setFoodScale(1.20)
        #expect(model.selection.foodOffset.width <= saved.width)
    }

    @Test("确认装盘后保存食物图片与盘具并清理旧无盘贴纸，重拍后完整重置")
    @MainActor
    func platingConfirmationPersistsFoodAndVessel() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try makeSwiftDataRecipeRepository()
        var recipe = Recipe.fixtureLibrary[0]
        let originalSticker = UUID().uuidString + ".png"
        let stickerURL = directory.appendingPathComponent(originalSticker)
        try #require(makeTransparentPhotoResult().subject?.image).write(to: stickerURL)
        recipe.imagePath = originalSticker
        recipe.visionStickerImagePath = originalSticker
        try repository.save(recipe)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), imageStore: LocalRecipeImageStore(directory: directory))
        var photo = makeTransparentPhotoResult()
        photo.editableFoodImage = photo.subject?.image
        photo.compositedImage = photo.subject?.image
        photo.vesselID = PlateTemplate.options[0].id
        photo.platePlacement = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: 0)
        try await model.savePlating(photo, expectedImagePath: recipe.imagePath)
        let loaded = try repository.recipe(id: recipe.id)
        let saved = try #require(loaded)
        #expect(saved.vesselID == photo.vesselID)
        #expect(saved.platePlacement == photo.platePlacement)
        let path = try #require(saved.foodImagePath)
        #expect(try Data(contentsOf: RecipeImageReference.url(for: path, directory: directory)) == photo.editableFoodImage)
        #expect(saved.imagePath != recipe.imagePath)
        #expect(saved.visionStickerImagePath == nil)
        #expect(!FileManager.default.fileExists(atPath: stickerURL.path))

        // 重新给食谱拍照后完整重置摆盘状态并清理旧盘子贴纸。
        let oldPlatedPath = try #require(saved.imagePath)
        try await model.savePhoto(makeTransparentPhotoResult())
        let retaken = try #require(try repository.recipe(id: recipe.id))
        #expect(retaken.vesselID == nil)
        #expect(retaken.platePlacement == nil)
        #expect(retaken.foodImagePath == nil)
        #expect(retaken.platableAnalysis == nil)
        #expect(retaken.imagePath != oldPlatedPath)
        #expect(!FileManager.default.fileExists(atPath: RecipeImageReference.url(for: oldPlatedPath, directory: directory).path))
    }

    @Test("再次选盘仅依赖已保存食物图即可秒开并换盘")
    @MainActor
    func savedForegroundRestoresStickerForPlating() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try #require(makeTransparentPhotoResult().subject?.image)
        let foregroundURL = directory.appendingPathComponent("foreground.png")
        let foodURL = directory.appendingPathComponent("food.png")
        try source.write(to: foregroundURL)
        try source.write(to: foodURL)
        let repository = try makeSwiftDataRecipeRepository()
        var recipe = Recipe.fixtureLibrary[0]
        recipe.foregroundImagePath = foregroundURL.path
        recipe.foodImagePath = foodURL.path
        recipe.visionStickerImagePath = nil
        recipe.vesselID = PlateTemplate.options[1].id
        recipe.platePlacement = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: 0)
        recipe.platableAnalysis = .init(isPlatable: true, subjectPoints: nil, imageWidth: 128,
                                        imageHeight: 128, promptVersion: "test", edible: true, negativePoints: [])
        try repository.save(recipe)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), imageStore: LocalRecipeImageStore(directory: directory))
        model.load()
        let cached = try #require(try await model.loadSavedPlating())
        #expect(cached.editableFoodImage == source)
        try FileManager.default.removeItem(at: foodURL)
        #expect(try await model.loadSavedPlating()?.editableFoodImage == nil)
        try source.write(to: foodURL)
        let photo = try await model.preparePlating()
        #expect(photo.editableFoodImage == source)
        let picker = PlatePickerViewModel(photo: photo, initialSelection: model.savedPlateSelection)
        picker.select(PlateTemplate.options[2])
        await picker.preparePreview()
        #expect(picker.previewImage != nil)
        #expect(picker.canConfirm)
        let saved = await picker.confirm { result in
            try await model.savePlating(result, expectedImagePath: recipe.imagePath)
        }
        #expect(saved)
        #expect(model.recipe?.vesselID == PlateTemplate.options[2].id)
        #expect(model.recipe?.platePlacement != nil)
        #expect(model.savedPlateSelection.template == PlateTemplate.options[2])
        #expect(model.recipe?.foregroundImagePath == foregroundURL.path)
        #expect(model.recipe?.visionStickerImagePath == nil)
    }

    @Test("不可摆盘结果也完整保存")
    @MainActor
    func notPlatableAnalysisIsSaved() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try makeSwiftDataRecipeRepository()
        let recipe = Recipe.fixtureLibrary[0]
        try repository.save(recipe)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), imageStore: LocalRecipeImageStore(directory: directory),
            objectRecognizer: FixedNotPlatableAnalyzer())
        try await model.savePhoto(makeTransparentPhotoResult())
        for _ in 0..<200 {
            if try repository.recipe(id: recipe.id)?.platableAnalysis != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let saved = try #require(repository.recipe(id: recipe.id)?.platableAnalysis)
        #expect(!saved.isPlatable)
        #expect(saved.edible == false)
        let fetchedRecipe = try repository.recipe(id: recipe.id)
        let updatedRecipe = try #require(fetchedRecipe)
        #expect(updatedRecipe.name == recipe.name)
        #expect(updatedRecipe.ingredients == recipe.ingredients)
        #expect(saved.subjectPoints == nil)
        #expect(saved.imageWidth == 128 && saved.imageHeight == 128)
    }

    @Test("重拍后只保存最新照片的可摆盘结果")
    @MainActor
    func platableAnalysisKeepsLatestPhoto() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try makeSwiftDataRecipeRepository()
        let recipe = Recipe.fixtureLibrary[0]
        try repository.save(recipe)
        let analyzer = DeferredPlatableAnalyzer()
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), imageStore: LocalRecipeImageStore(directory: directory),
            objectRecognizer: analyzer)
        try await model.savePhoto(makeTransparentPhotoResult())
        for _ in 0..<200 {
            if await analyzer.count == 1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(await analyzer.count == 1)
        let latestPhoto = makeTransparentPhotoResult()
        try await model.savePhoto(latestPhoto, language: "en-US")
        let loadedRecipe = try repository.recipe(id: recipe.id)
        let savedRecipe = try #require(loadedRecipe)
        let foregroundPath = try #require(savedRecipe.foregroundImagePath)
        let foreground = try Data(contentsOf: RecipeImageReference.url(for: foregroundPath, directory: directory))
        #expect(foreground == latestPhoto.subject?.image)
        #expect(try repository.recipe(id: recipe.id)?.platableAnalysis == nil)
        for _ in 0..<200 {
            if await analyzer.count == 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(await analyzer.count == 2)
        await analyzer.finish(index: 1, decision: .platable(.init(minX: 120, minY: 180, maxX: 620, maxY: 580)))
        for _ in 0..<200 {
            if try repository.recipe(id: recipe.id)?.platableAnalysis != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let saved = try #require(repository.recipe(id: recipe.id)?.platableAnalysis)
        #expect(saved.isPlatable)
        #expect(saved.subjectPoints == [[15, 23], [80, 23], [80, 75], [15, 75]])
        #expect(saved.normalizedSubjectPoints == [[120, 180], [620, 180], [620, 580], [120, 580]])
        #expect(saved.coordinateSpace == "foreground_pixels_v1")
        #expect(saved.imageWidth == 128 && saved.imageHeight == 128)
        #expect(saved.promptVersion == "object-recognition-and-plating-prompt-v1.1.0")
        #expect(saved.language == "en-US")
        #expect(saved.name == "Food")
        #expect(saved.edible == true)
        #expect(await analyzer.languages == ["zh-CN", "en-US"])
        let reopened = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository())
        reopened.load()
        #expect(reopened.recipe?.platableAnalysis == saved)
        let json = try #require(reopened.platableResponseJSON)
        let output = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(output["name"] as? String == "Food")
        #expect(output["edible"] as? Bool == true)
        #expect(output["category"] == nil)
        #expect(output["is_platable"] as? Bool == true)
        #expect(output["subject_points"] as? [Int] == [120, 180, 620, 580])
        await analyzer.finish(index: 0, decision: .notPlatable)
        await Task.yield()
        #expect(try repository.recipe(id: recipe.id)?.platableAnalysis == saved)
    }

    @Test("选盘保存独立食物图与摆放参数，并复原画面")
    @MainActor
    func platePlacementPersistsForEditing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try makeSwiftDataRecipeRepository()
        let recipe = Recipe.fixtureLibrary[0]
        try repository.save(recipe)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), imageStore: LocalRecipeImageStore(directory: directory))
        let composer = PlateImageComposer()
        let selection = PlateSelection(template: PlateTemplate.options[1], angle: 45,
                                       foodScale: 1.1, foodOffset: CGSize(width: 0.03, height: -0.02))
        var photo = makeTransparentPhotoResult()
        photo.compositedImage = try await composer.compose(photo, selection: selection)
        photo.vesselID = selection.template.id
        photo.platePlacement = selection.placement
        try await model.savePhoto(photo)

        let savedRecipe = try repository.recipe(id: recipe.id)
        let saved = try #require(savedRecipe)
        let foodPath = try #require(saved.foodImagePath)
        #expect(saved.vesselID == selection.template.id)
        #expect(saved.platePlacement == selection.placement)
        model.load()
        #expect(model.savedPlateSelection == selection)
        let foodData = try Data(contentsOf: RecipeImageReference.url(for: foodPath, directory: directory))
        var editPhoto = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        editPhoto.editableFoodImage = foodData
        let restored = PlateSelection(template: PlateTemplate.options[1], placement: try #require(saved.platePlacement))
        #expect(try await composer.compose(editPhoto, selection: restored) == photo.compositedImage)

    }

    @Test("提取页将方形 SAM 主体映射回竖幅原图位置")
    func photoSubjectFrameMapsSquareCanvas() {
        let frame = PhotoCaptureImageLayout.subjectFrame(
            bounds: CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.2),
            sourceSize: CGSize(width: 200, height: 400),
            containerSize: CGSize(width: 300, height: 500),
            containerCenter: CGPoint(x: 150, y: 300)
        )
        #expect(frame.width == 200 && frame.height == 200)
        #expect(abs(frame.midX - 150) < 0.000001 && abs(frame.midY - 200) < 0.000001)
    }

    @Test("全屏裁切后的主体沿用照片缩放与位置")
    func photoSubjectFrameMapsAspectFillCanvas() {
        let container = CGSize(width: 300, height: 600)
        let source = CGSize(width: 300, height: 400)
        let photo = PhotoCaptureImageLayout.aspectFillRect(imageSize: source, in: container)
        #expect(photo == CGRect(x: -75, y: 0, width: 450, height: 600))
        let subject = PhotoCaptureImageLayout.subjectFrame(
            bounds: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            sourceSize: source, containerSize: container,
            containerCenter: CGPoint(x: 150, y: 300), fillsContainer: true
        )
        #expect(subject == CGRect(x: 0, y: 150, width: 300, height: 300))
        #expect(PhotoCaptureImageLayout.aspectFillRect(imageSize: .zero, in: container) == .zero)
    }

    @Test("照片在画布内等比完整显示")
    func photoPreviewFitsLandscapeAndTallImages() {
        let container = CGSize(width: 300, height: 600)
        #expect(PhotoCaptureImageLayout.aspectFitRect(imageSize: CGSize(width: 400, height: 200), in: container)
                == CGRect(x: 0, y: 225, width: 300, height: 150))
        #expect(PhotoCaptureImageLayout.aspectFitRect(imageSize: CGSize(width: 200, height: 800), in: container)
                == CGRect(x: 75, y: 0, width: 150, height: 600))
    }

    @Test("点按对焦仅在拍摄就绪时转发有效坐标")
    @MainActor
    func photoCaptureFocusLifecycle() async throws {
        let service = PhotoCaptureTestService()
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service)
        #expect(!(await model.focus(at: CGPoint(x: 0.2, y: 0.8))))
        #expect(service.focusPoints.isEmpty)
        await model.start()
        #expect(await model.focus(at: CGPoint(x: 0.2, y: 0.8)))
        #expect(!(await model.focus(at: CGPoint(x: -0.1, y: 0.5))))
        #expect(!(await model.focus(at: CGPoint(x: CGFloat.nan, y: 0.5))))
        #expect(service.focusPoints == [CGPoint(x: 0.2, y: 0.8)])
        await model.stop()
        #expect(!(await model.focus(at: CGPoint(x: 0.5, y: 0.5))))
        #expect(service.focusPoints.count == 1)
    }

    @Test("竖幅可食主体按长边适配盘心，保持比例与方向")
    @MainActor
    func platePhotoWidthFit() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let data = try #require(UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
            UIColor.red.setFill()
            context.fill(CGRect(x: 120, y: 0, width: 60, height: 400))
        }.pngData())
        let photo = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: data,
            subject: PhotoSubject(image: data, mask: Data(), bounds: CGRect(x: 0, y: 0, width: 1, height: 1)))
        for template in PlateTemplate.options {
            for angle in stride(from: 0.0, through: 360.0, by: 45.0) {
                let output = try await PlateImageComposer().compose(photo, selection: PlateSelection(template: template, angle: angle))
                let image = try #require(UIImage(data: output)?.cgImage)
                // 新布局按可见主体长边适配盘心，不使用原图画布撑满盘子。
                let center = colorPixel(image, x: image.width / 2, y: image.height / 2)
                let outside = colorPixel(image, x: image.width / 2 + 150, y: image.height / 2)
                #expect(center.red > center.blue)
                #expect(outside.blue > outside.red)
            }
        }
    }

    @Test("保存后的盘子显示保持相同面积，旋转画布不能使 45 度盘面缩小")
    @MainActor
    func rotatedPlateDisplayKeepsSize() async throws {
        let composer = PlateImageComposer()
        let photo = makeTransparentPhotoResult()
        for template in PlateTemplate.options {
            var baseline: Double?
            for angle in [0.0, 45, 90, 135, 180, 225, 270, 315, 360, 405] {
                let data = try await composer.compose(photo, selection: PlateSelection(template: template, angle: angle))
                let image = try #require(UIImage(data: data))
                let size = LocalImageView.transparentImageSize(image: image, imageData: data,
                                                               fitting: CGSize(width: 300, height: 300))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let rendered = UIGraphicsImageRenderer(size: CGSize(width: 440, height: 440), format: format).image { _ in
                    image.draw(in: CGRect(x: (440 - size.width) / 2, y: (440 - size.height) / 2,
                                          width: size.width, height: size.height))
                }
                let cgImage = try #require(rendered.cgImage)
                var pixels = [UInt8](repeating: 0, count: 440 * 440 * 4)
                let context = try #require(CGContext(data: &pixels, width: 440, height: 440, bitsPerComponent: 8,
                    bytesPerRow: 440 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 440, height: 440))
                let area = stride(from: 3, to: pixels.count, by: 4).reduce(0.0) { $0 + Double(pixels[$1]) / 255 }
                if let baseline {
                    #expect(abs(area / baseline - 1) < 0.05, "\(template) \(angle)° 显示面积相对 0°：\(area / baseline)")
                } else {
                    baseline = area
                }
            }
        }
    }

    @Test("盘子贴纸输出标准透明 PNG，直接按等比透明容器适配")
    @MainActor
    func plateDisplayMetadataAndLegacy() async throws {
        let composer = PlateImageComposer()
        let photo = makeTransparentPhotoResult()
        let data = try await composer.compose(photo, selection: PlateSelection(template: .defaultOption(), angle: 45))
        let image = try #require(UIImage(data: data))
        let cg = try #require(image.cgImage)
        // 四角和四边外缘保持完全透明（零裁切）
        #expect(alpha(cg, x: 0, y: 0) == 0)
        #expect(alpha(cg, x: cg.width - 1, y: 0) == 0)
        #expect(alpha(cg, x: 0, y: cg.height - 1) == 0)
        #expect(alpha(cg, x: cg.width - 1, y: cg.height - 1) == 0)
        #expect(LocalImageView.transparentImageSize(image: image, imageData: data,
            fitting: CGSize(width: 300, height: 300)).width <= 300.5)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        for size in [CGSize(width: 400, height: 600), CGSize(width: 1774, height: 1774)] {
            let ordinary = UIGraphicsImageRenderer(size: size, format: format).image { context in
                UIColor.red.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            let ordinaryData = try #require(ordinary.pngData())
            let fitting = LocalImageView.transparentImageSize(image: ordinary, imageData: ordinaryData,
                fitting: CGSize(width: 300, height: 300))
            #expect(fitting == CGSize(width: size.width / size.height * 300, height: 300))
        }
    }

    @Test("盘面模切合成保持食物方向、45 与 405 度等价，输出安全透明边距与 .dieCut 纸边")
    @MainActor
    func plateCompositionGeometryAndPersistence() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let food = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 128))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 128, width: 256, height: 128))
        }.pngData()!
        let sourceImage = try #require(UIImage(data: food)?.cgImage)
        let sourceTop = colorPixel(sourceImage, x: 128, y: 100)
        let sourceBottom = colorPixel(sourceImage, x: 128, y: 150)
        var photo = PhotoCaptureResult(id: UUID(), originalData: food, workingImage: food,
            subject: PhotoSubject(image: food, mask: Data(), bounds: CGRect(x: 0, y: 0, width: 1, height: 1)))
        let composer = PlateImageComposer()
        for plate in PlateTemplate.options {
            let zeroData = try await composer.compose(photo, selection: PlateSelection(template: plate, angle: 0))
            let zeroImage = try #require(UIImage(data: zeroData)?.cgImage)
            for angle in [0.0, 45, 90, 405] {
                let data = try await composer.compose(photo, selection: PlateSelection(template: plate, angle: angle))
                let image = try #require(UIImage(data: data)?.cgImage)
                // 四边紧致裁切 + 统一安全留白后，0° 与 45° 宽度偏差控制在 ±5% 内。
                let widthRatio = Double(image.width) / Double(zeroImage.width)
                #expect(abs(widthRatio - 1) <= 0.05, "\(plate) \(angle)° 宽比=\(widthRatio)")
                #expect(alpha(image, x: 0, y: 0) == 0)
                #expect(alpha(image, x: image.width - 1, y: image.height - 1) == 0)
                #expect(alpha(image, x: image.width / 2, y: image.height / 2) >= 250)
                let top = colorPixel(image, x: image.width / 2, y: image.height / 2 - 100)
                let bottom = colorPixel(image, x: image.width / 2, y: image.height / 2 + 100)
                // 比对源图两侧颜色，验证食物方向不会随盘子旋转或被上下翻转。
                #expect((top.red > top.blue) == (sourceTop.red > sourceTop.blue))
                #expect((bottom.red > bottom.blue) == (sourceBottom.red > sourceBottom.blue))
                let normalized = try await composer.compose(photo, selection: PlateSelection(template: plate, angle: angle.truncatingRemainder(dividingBy: 360)))
                #expect(data == normalized)
                if plate == .defaultOption() && angle == 45 { photo.compositedImage = data }
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try makeSwiftDataRecipeRepository()
        let recipe = Recipe.fixtureLibrary[0]
        try repository.save(recipe)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), imageStore: LocalRecipeImageStore(directory: directory))
        model.load()
        try await model.savePhoto(photo)
        let persistedRecipe = try repository.recipe(id: recipe.id)
        let saved = try #require(persistedRecipe)
        let path = try #require(saved.imagePath)
        #expect(try Data(contentsOf: RecipeImageReference.url(for: path, directory: directory)) == photo.compositedImage)
        #expect(saved.name == recipe.name)
        let original = try #require(saved.originalImagePath)
        #expect(try Data(contentsOf: RecipeImageReference.url(for: original, directory: directory)) == food)
        var invalid = photo
        invalid.compositedImage = Data([0, 1, 2])
        let before = try #require(model.recipe?.imagePath)
        do { try await model.savePhoto(invalid); Issue.record("不能保存损坏的合成图") }
        catch { #expect(error as? RecipeImageError == .invalidSubject) }
        #expect(model.recipe?.imagePath == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 4)
    }

    @Test("Vision 贴纸提取时落盘，跨页面持有，释放后清理")
    @MainActor
    func visionStickerFileLifetimeAndBacking() async throws {
        let photo = makeTransparentPhotoResult()
        let subject = try #require(photo.subject)
        var sticker: VisionStickerFile? = try await VisionStickerStore.shared.save(subject.image, bounds: subject.bounds)
        let url = try #require(sticker?.url)
        #expect(FileManager.default.fileExists(atPath: url.path))
        let data = try Data(contentsOf: url)
        let image = try #require(UIImage(data: data)?.cgImage)
        #expect(alpha(image, x: 0, y: 0) == 0)
        #expect(alpha(image, x: image.width / 2, y: image.height / 2) == 255)
        #expect(data != subject.image)
        var handedOff = photo
        handedOff.visionSticker = sticker
        sticker = nil
        #expect(FileManager.default.fileExists(atPath: url.path))
        handedOff.visionSticker = nil
        let deadline = ContinuousClock.now + .seconds(2)
        while FileManager.default.fileExists(atPath: url.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("生成贴纸时收紧透明上下边距并保留完整主体")
    @MainActor
    func mealArchiveTrimsTransparentVerticalSpace() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 20, y: 40, width: 60, height: 30))
        }
        let result = StickerImageGeometry.trimmingVerticalTransparency(try #require(image.cgImage))
        #expect(result.width == 100)
        #expect(result.height < 50)
        #expect(alpha(result, x: 50, y: result.height / 2) > 0)
    }

    @Test("贴纸预览与成品共用主体范围和画布")
    func stickerPreviewUsesSavedCanvasGeometry() throws {
        let layout = try #require(StickerSubjectLayout(imageSize: CGSize(width: 400, height: 600),
                                                       bounds: CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)))
        #expect(layout.crop == CGRect(x: 98, y: 118, width: 204, height: 364))
        #expect(layout.canvas.width < layout.canvas.height)
        #expect(layout.canvas.width - layout.crop.width == 2 * ceil(layout.crop.height * StickerStyle.paddingFraction))
        #expect(layout.canvas.height - layout.crop.height == 2 * ceil(layout.crop.height * StickerStyle.paddingFraction))
        let wide = try #require(StickerSubjectLayout(imageSize: CGSize(width: 600, height: 400),
                                                     bounds: CGRect(x: 0.2, y: 0.25, width: 0.6, height: 0.5)))
        #expect(wide.canvas.width > wide.canvas.height)
        #expect(wide.canvas.width - wide.crop.width == 2 * ceil(wide.crop.width * StickerStyle.paddingFraction))
        #expect(wide.canvas.height - wide.crop.height == 2 * ceil(wide.crop.width * StickerStyle.paddingFraction))
    }

    @Test("主体接触图片边缘时可生成贴纸画布")
    @MainActor
    func stickerSubjectAtImageEdgeRenders() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1536, height: 2048), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 201, y: 432, width: 1335, height: 1616))
        }
        let bounds = CGRect(x: 0.130859375, y: 0.2109375, width: 0.869140625, height: 0.7890625)
        let data = try LocalRecipeImageStore.renderSubject(#require(image.pngData()), bounds: bounds)
        let rendered = try #require(UIImage(data: data)?.cgImage)
        let layout = try #require(StickerSubjectLayout(imageSize: CGSize(width: 1536, height: 2048), bounds: bounds))
        #expect(rendered.width == Int(layout.canvas.width))
        #expect(rendered.height == Int(layout.canvas.height))
        #expect(alpha(rendered, x: rendered.width / 2, y: rendered.height / 2) > 0)
        #expect(alpha(rendered, x: 0, y: 0) == 0)
    }

    @Test("贴纸保留足够大的封闭孔洞")
    @MainActor
    func stickerKeepsEnclosedHoles() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 16, y: 16, width: 96, height: 96))
            context.cgContext.clear(CGRect(x: 40, y: 40, width: 48, height: 48))
        }
        let sticker = try StickerImageRenderer.render(#require(image.cgImage))
        #expect(alpha(sticker, x: 64, y: 64) < 10)
        #expect(alpha(sticker, x: 24, y: 24) == 255)
    }

    @Test("贴纸默认白边按宽度归一化，等宽排版下竖图与方图视觉白边一致且扁图限幅")
    func stickerRingWidthNormalizesByDisplayWidth() {
        let columnWidth: CGFloat = 170
        let square = CGSize(width: 1000, height: 1000)
        let tall = CGSize(width: 500, height: 1300)
        let ultraWide = CGSize(width: 1200, height: 400)

        let squareScreenRing = StickerStyle.defaultRingWidth(for: square) * (columnWidth / square.width)
        let tallScreenRing = StickerStyle.defaultRingWidth(for: tall) * (columnWidth / tall.width)
        let wideScreenRing = StickerStyle.defaultRingWidth(for: ultraWide) * (columnWidth / ultraWide.width)

        #expect(abs(squareScreenRing - tallScreenRing) < 0.001)
        #expect(wideScreenRing < squareScreenRing)
        #expect(StickerStyle.defaultRingWidth(for: ultraWide) == ultraWide.height * StickerStyle.maxAspectRatioForRing * StickerStyle.ringFraction)
        #expect(StickerStyle.defaultRingWidth(for: .zero) == 0)
    }

    @Test("贴纸渲染在主体外生成实心白边并过滤极弱边缘噪点")
    @MainActor
    func stickerRendersCleanWhiteBorderAndFiltersWeakNoise() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 60, y: 60, width: 120, height: 120))
            // 模拟 Vision 前景边缘残留的极弱半透明噪点（alpha ≈ 0.02）
            UIColor(white: 1, alpha: 0.02).setFill()
            context.fill(CGRect(x: 10, y: 10, width: 12, height: 12))
        }
        let sticker = try StickerImageRenderer.render(#require(image.cgImage))
        // 主体左侧 3px 处应被实心白边覆盖
        #expect(alpha(sticker, x: 57, y: 120) >= 240)
        // 远处极弱噪点不应被放大成实心白块
        #expect(alpha(sticker, x: 16, y: 16) < 30)
    }

    @Test("模切贴纸在粗块与细吸管处外扩厚度一致且外角圆润")
    @MainActor
    func dieCutBorderIsUniformOnThickAndThinShapes() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300), format: format).image { context in
            UIColor.orange.setFill()
            // 粗块（杯身）与细条（吸管）位于同一画布
            context.fill(CGRect(x: 60, y: 120, width: 100, height: 100))
            context.fill(CGRect(x: 220, y: 80, width: 6, height: 100))
        }
        let sticker = try StickerImageRenderer.render(#require(image.cgImage))
        // 测量粗块左侧与细条左侧实心纸边（alpha >= 240）外扩像素宽度
        func measureLeftBorder(startX: Int, y: Int) -> Int {
            var width = 0
            var x = startX - 1
            while x >= 0, alpha(sticker, x: x, y: y) >= 240 {
                width += 1
                x -= 1
            }
            return width
        }
        let thickBorder = measureLeftBorder(startX: 60, y: 170)
        let thinBorder = measureLeftBorder(startX: 220, y: 130)
        let expectedBorder = Int(floor(300 * DieCutOptions.default.borderFraction))
        #expect(thickBorder >= expectedBorder)
        #expect(abs(thickBorder - thinBorder) <= 2)
        // 验证粗块左上角 (60, 120) 外扩为圆弧：对角偏移等于纸边宽度时距离为 sqrt(2) * border > border，应已衰减透明
        #expect(alpha(sticker, x: 60 - expectedBorder, y: 120 - expectedBorder) < 60)
    }

    @Test("模切贴纸阴影偏向正下方且四边画布外缘无裁切")
    @MainActor
    func dieCutShadowIsDownwardAndUnclippedAtCanvasEdge() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let source = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240), format: format).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 40, y: 40, width: 160, height: 160))
        }
        let bounds = CGRect(x: 40.0 / 240.0, y: 40.0 / 240.0, width: 160.0 / 240.0, height: 160.0 / 240.0)
        let raw = try LocalRecipeImageStore.renderSubject(#require(source.pngData()), bounds: bounds)
        let rawImage = try #require(UIImage(data: raw)?.cgImage)
        let sticker = try StickerImageRenderer.render(rawImage)

        // 四条最外边缘像素均应保持完全透明（零阴影裁切）
        #expect(alpha(sticker, x: sticker.width / 2, y: 0) == 0)
        #expect(alpha(sticker, x: sticker.width / 2, y: sticker.height - 1) == 0)
        #expect(alpha(sticker, x: 0, y: sticker.height / 2) == 0)
        #expect(alpha(sticker, x: sticker.width - 1, y: sticker.height / 2) == 0)

        // 寻找纸边顶沿与底沿（alpha >= 240），对比纸边外侧 3px 处的上方与下方阴影浓度
        let midX = sticker.width / 2
        var topPaper = sticker.height
        var bottomPaper = 0
        for y in 0..<sticker.height where alpha(sticker, x: midX, y: y) >= 240 {
            topPaper = min(topPaper, y)
            bottomPaper = max(bottomPaper, y)
        }
        let aboveShadow = alpha(sticker, x: midX, y: max(0, topPaper - 3))
        let belowShadow = alpha(sticker, x: midX, y: min(sticker.height - 1, bottomPaper + 3))
        #expect(aboveShadow <= 2)
        #expect(belowShadow > aboveShadow)
        #expect(belowShadow >= 30)
    }

    @Test("文字模切闭运算自动桥接字间窄缝")
    @MainActor
    func dieCutClosingBridgesNarrowTextGap() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 60), format: format).image { context in
            UIColor.black.setFill()
            // 模拟相邻汉字竖笔，中间留 6px 窄缝
            context.fill(CGRect(x: 30, y: 18, width: 12, height: 24))
            context.fill(CGRect(x: 48, y: 18, width: 12, height: 24))
        }
        let sticker = try StickerImageRenderer.render(#require(image.cgImage), appearance: .labelDieCut)
        // 两个笔画之间的窄缝中点 (45, 30) 应被实心暖白纸边桥接闭合
        #expect(alpha(sticker, x: 45, y: 30) >= 240)
    }

    @Test("选盘预览和保存共用同一张 .dieCut 盘子贴纸 PNG")
    @MainActor
    func stickerPreviewAndSaveUseVisionImage() async throws {
        let photo = makeTransparentPhotoResult()
        let model = PlatePickerViewModel(photo: photo)
        await model.preparePreview()
        #expect(model.selection.template == .defaultOption())
        #expect(model.previewImage != nil)
        var saved: Data?
        var savedVesselID: String?
        var savedPlacement: PlatePlacement?
        #expect(await model.confirm {
            saved = $0.compositedImage
            savedVesselID = $0.vesselID
            savedPlacement = $0.platePlacement
        })
        let expected = try await PlateImageComposer().compose(photo, selection: model.selection)
        #expect(saved == expected)
        #expect(savedVesselID == PlateTemplate.defaultOption().id)
        #expect(savedPlacement != nil)
    }

    @Test("贴纸落位先使用未装饰主体")
    @MainActor
    func photoLandingUsesRawSubjectBeforeSticker() async throws {
        var photo = makeTransparentPhotoResult()
        let subject = try #require(photo.subject)
        photo.visionSticker = try await VisionStickerStore.shared.save(subject.image, bounds: subject.bounds)
        let raw = try LocalRecipeImageStore.renderSubject(subject.image, bounds: subject.bounds)
        let styled = try Data(contentsOf: #require(photo.visionSticker).url)
        #expect(UIImage(data: raw)?.size == UIImage(data: styled)?.size)
        #expect(raw != styled)
        let landing = try #require(PhotoLanding(photo))
        #expect(!landing.styled)
        #expect(landing.id == photo.id)
        #expect(landing.subject.pngData() != (try #require(landing.sticker)).pngData())
    }

    @Test("实心盘面露在食物间隙，盘沿外侧生成 .dieCut 暖白纸边")
    @MainActor
    func plateUsesSAMAndStickerUsesVision() async throws {
        for source in [CGSize(width: 400, height: 100), CGSize(width: 100, height: 400), CGSize(width: 200, height: 200)] {
            let fitted = PlateCompositionLayout.subjectSize(source: source, plateSide: 1254)
            #expect(fitted.width <= 1254)
            #expect(abs(fitted.width / fitted.height - source.width / source.height) < 0.000001)
        }
        var photo = makeTransparentPhotoResult()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let ring = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
            UIColor.red.setFill()
            UIBezierPath(ovalIn: CGRect(x: 32, y: 32, width: 64, height: 64)).fill()
            context.cgContext.setBlendMode(.clear)
            context.cgContext.fillEllipse(in: CGRect(x: 48, y: 48, width: 32, height: 32))
        }
        let ringData = try #require(ring.pngData())
        photo.subject = PhotoSubject(image: ringData, mask: Data(), bounds: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        let composer = PlateImageComposer()
        let plateData = try await composer.compose(photo, selection: PlateSelection(template: .defaultOption()))
        let output = try #require(UIImage(data: plateData)?.cgImage)
        let plateAsset = try #require(PlateTemplate.defaultOption().assetName)
        let plate = try #require(UIImage(named: plateAsset)?.cgImage)
        let centerOut = rgba(output, x: output.width / 2, y: output.height / 2)
        let centerPlate = rgba(plate, x: plate.width / 2, y: plate.height / 2)
        #expect(abs(Int(centerOut[0]) - Int(centerPlate[0])) <= 12)
        #expect(abs(Int(centerOut[1]) - Int(centerPlate[1])) <= 12)
        #expect(abs(Int(centerOut[2]) - Int(centerPlate[2])) <= 12)
        #expect(alpha(output, x: output.width / 2, y: output.height / 2) >= 250)
        #expect(alpha(output, x: 0, y: 0) == 0)
        // 验证盘沿外侧已烘焙 .dieCut 暖白纸边像素（扫描顶边中心向内找到首个不透明像素，应接近暖白纸面）
        var topBorderPixel: [UInt8]?
        for y in 0..<(output.height / 2) {
            if alpha(output, x: output.width / 2, y: y) >= 245 {
                topBorderPixel = rgba(output, x: output.width / 2, y: min(y + 8, output.height - 1))
                break
            }
        }
        let paperPixel = try #require(topBorderPixel)
        #expect(paperPixel[0] >= 245 && paperPixel[1] >= 245 && paperPixel[2] >= 240)
        let model = PlatePickerViewModel(photo: photo)
        #expect(model.selection.template == .defaultOption())
        await model.preparePreview()
        #expect(model.previewImage != nil)
        model.select(.defaultOption())
        await model.preparePreview()
        #expect(model.previewImage != nil)
        var saved: Data?
        #expect(await model.confirm { saved = $0.compositedImage })
        #expect(saved == plateData)
        var missing = photo
        missing.subject = nil
        await #expect(throws: (any Error).self) {
            try await composer.compose(missing, selection: PlateSelection(template: .defaultOption()))
        }
    }

    @Test("放盘前将偏心食物裁出并原像素居中补成正方形")
    @MainActor
    func plateFoodCropCentersSquareCanvas() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        for rect in [CGRect(x: 16, y: 32, width: 64, height: 32),
                     CGRect(x: 32, y: 16, width: 32, height: 64)] {
            let source = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
                UIColor.red.setFill()
                context.fill(rect)
            }
            let subject = PhotoSubject(image: try #require(source.pngData()), mask: Data(),
                bounds: CGRect(x: rect.minX / 128, y: rect.minY / 128,
                               width: rect.width / 128, height: rect.height / 128))
            let output = try #require(PlateImageComposer.croppedFood(subject)?.cgImage)
            #expect(output.width == 64 && output.height == 64)
            var minX = 64, minY = 64, maxX = -1, maxY = -1
            for y in 0..<64 {
                for x in 0..<64 where alpha(output, x: x, y: y) > 128 {
                    minX = min(minX, x); minY = min(minY, y)
                    maxX = max(maxX, x); maxY = max(maxY, y)
                }
            }
            #expect(maxX - minX + 1 == Int(rect.width))
            #expect(maxY - minY + 1 == Int(rect.height))
            #expect(minX + maxX == 63 && minY + maxY == 63)
        }
    }

    @Test("选盘确认阻止重复与编辑，失败可重试，取消不提交")
    @MainActor
    func platePickerConfirmationFailureAndCancellation() async throws {
        let photo = makeTransparentPhotoResult()
        let composer = PlateComposerTestStub(data: photo.workingImage)
        let model = PlatePickerViewModel(photo: photo, composer: composer)
        model.select(.defaultOption())
        var saves = 0
        let first = Task { await model.confirm { _ in saves += 1; throw RecipeRepositoryError.saveFailed } }
        while !model.isConfirming { await Task.yield() }
        model.select(.defaultOption())
        model.rotate()
        #expect(model.selection == PlateSelection(template: .defaultOption()))
        #expect(await model.confirm { _ in Issue.record("不能重复确认") } == false)
        #expect(await first.value == false)
        #expect(model.confirmationFailed && !model.isConfirming)
        var submittedPhoto: PhotoCaptureResult?
        let confirmed = await model.confirm { result in
            submittedPhoto = result
            saves += 1
        }
        #expect(confirmed)
        #expect(submittedPhoto?.vesselID == "vessel_builtin_000001")
        #expect(submittedPhoto?.compositedImage == photo.workingImage)
        #expect(model.didConfirm && !model.canConfirm)
        #expect(await model.confirm { _ in Issue.record("成功后不能重复保存") } == false)
        #expect(saves == 2)
        let cancelled = PlatePickerViewModel(photo: photo, composer: composer)
        let task = Task { await cancelled.confirm { _ in Issue.record("取消不能调用保存") } }
        while !cancelled.isConfirming { await Task.yield() }
        task.cancel()
        #expect(await task.value == false)
        #expect(!cancelled.isConfirming && !cancelled.didConfirm && !cancelled.confirmationFailed)
        let invalid = PlatePickerViewModel(photo: photo, composer: PlateComposerTestStub(data: Data(), fails: true))
        #expect(await invalid.confirm { _ in Issue.record("合成失败不能提交") } == false)
        #expect(invalid.confirmationFailed)
        invalid.select(PlateTemplate.options[1])
        #expect(!invalid.confirmationFailed)
    }

    private func colorPixel(_ image: CGImage, x: Int, y: Int) -> (red: UInt8, blue: UInt8) {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let index = (y * image.width + x) * 4
        return (pixels[index], pixels[index + 2])
    }

    @Test("已保存的 Vision 贴纸不重复加工并持久化到当前菜品")
    @MainActor
    func recipePhotoPersistsTransparentPNG() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalRecipeImageStore(directory: directory)
        let repository = try makeSwiftDataRecipeRepository()
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        var recipe = try Recipe(confirmedDraft: draft)
        try repository.save(recipe)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
                                          cookingListRepository: InMemoryCookingListRepository(), imageStore: store)
        model.load()
        let result = makeTransparentPhotoResult()
        try await model.savePhoto(result)
        let path = try #require(model.recipe?.imagePath)
        #expect(path.hasSuffix(".png"))
        #expect(try repository.recipe(id: recipe.id)?.imagePath == path)
        let savedV16Recipe = try repository.recipe(id: recipe.id)
        let saved = try #require(savedV16Recipe)
        recipe.imagePath = saved.imagePath
        recipe.originalImagePath = saved.originalImagePath
        recipe.croppedImagePath = saved.croppedImagePath
        recipe.updatedAt = saved.updatedAt
        #expect(saved == recipe)
        let data = try Data(contentsOf: RecipeImageReference.url(for: path, directory: directory))
        let image = try #require(UIImage(data: data)?.cgImage)
        #expect(data == (try Data(contentsOf: #require(result.visionSticker).url)))
        #expect(alpha(image, x: 0, y: 0) == 0)
        #expect(alpha(image, x: image.width / 2, y: image.height / 2) == 255)
        #expect(model.recipe?.name == recipe.name)
        let savedRecipe = try repository.recipe(id: recipe.id)
        let reloaded = try #require(savedRecipe)
        let original = try #require(reloaded.originalImagePath)
        let cropped = try #require(reloaded.croppedImagePath)
        #expect(Set([path, original, cropped]).count == 3)
        #expect(try Data(contentsOf: RecipeImageReference.url(for: original, directory: directory)) == result.originalData)
        #expect(try Data(contentsOf: RecipeImageReference.url(for: cropped, directory: directory)) == result.workingImage)
        try await model.savePhoto(result)
        #expect(!FileManager.default.fileExists(atPath: RecipeImageReference.url(for: path, directory: directory).path))
        #expect(!FileManager.default.fileExists(atPath: RecipeImageReference.url(for: original, directory: directory).path))
        #expect(!FileManager.default.fileExists(atPath: RecipeImageReference.url(for: cropped, directory: directory).path))
        #expect(FileManager.default.fileExists(atPath: RecipeImageReference.url(for: try #require(model.recipe?.imagePath), directory: directory).path))
    }

    @Test("旧菜谱快照兼容缺失原图和裁切图，部分保存失败不遗留文件")
    @MainActor
    func recipePhotoLegacyPayloadAndPartialFailure() async throws {
        let payload = RecipePersistencePayload(recipe: Recipe.fixtureLibrary[0])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        json.removeValue(forKey: "vesselID")
        json.removeValue(forKey: "originalImagePath")
        json.removeValue(forKey: "croppedImagePath")
        let decoded = try JSONDecoder().decode(RecipePersistencePayload.self, from: JSONSerialization.data(withJSONObject: json)).recipe()
        #expect(decoded.originalImagePath == nil)
        #expect(decoded.croppedImagePath == nil)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = makeTransparentPhotoResult()
        let invalid = PhotoCaptureResult(id: result.id, originalData: result.originalData, workingImage: Data(), subject: result.subject)
        do {
            _ = try await LocalRecipeImageStore(directory: directory).savePhoto(invalid)
            Issue.record("裁切图无效时应失败")
        } catch { #expect(error as? RecipeImageError == .invalidSubject) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test("图片引用不包含会随安装变化的沙盒绝对路径")
    @MainActor
    func recipePhotoReferenceSurvivesContainerChange() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalRecipeImageStore(directory: directory)
        let subject = try #require(makeTransparentPhotoResult().subject)
        let path = try await store.saveSubject(subject.image, bounds: subject.bounds)
        #expect(!path.hasPrefix("/"))
        let moved = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: moved) }
        try FileManager.default.moveItem(at: directory, to: moved)
        #expect(UIImage(contentsOfFile: RecipeImageReference.url(for: path, directory: moved).path) != nil)
        let legacy = "/old-container/Library/Application Support/RecipeImages/" + path
        #expect(RecipeImageReference.url(for: legacy, directory: moved) == RecipeImageReference.url(for: path, directory: moved))
    }

    @Test("完整白底托住半透明主体，贴近源图边缘仍保留透明外缘")
    @MainActor
    func recipeStickerBackingAndEdgePadding() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80), format: format).image { context in
            UIColor.red.withAlphaComponent(0.6).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }
        let store = LocalRecipeImageStore(directory: directory)
        let path = try await store.saveSubject(#require(source.pngData()), bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        let image = try #require(UIImage(contentsOfFile: RecipeImageReference.url(for: path, directory: directory).path)?.cgImage)
        #expect(image.width * 4 == image.height * 3)
        #expect(alpha(image, x: image.width / 2, y: image.height / 2) == 255)
        #expect(alpha(image, x: 0, y: image.height / 2) == 0)
        #expect(alpha(image, x: image.width - 1, y: image.height / 2) == 0)
        #expect(alpha(image, x: image.width / 2, y: 0) == 0)
        #expect(alpha(image, x: image.width / 2, y: image.height - 1) == 0)
    }

    @Test("数据库保存失败清理新文件，保留旧图片和审核输入以便重试")
    @MainActor
    func recipePhotoSaveFailurePreservesPreviousImage() async throws {
        var recipe = Recipe.fixtureLibrary[0]
        recipe.imagePath = "/previous.png"
        let repository = InMemoryRecipeRepository(recipes: [recipe], saveError: .saveFailed)
        let store = RecipeImageTestStore()
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
                                          cookingListRepository: InMemoryCookingListRepository(), imageStore: store)
        model.load()
        do { try await model.savePhoto(makeTransparentPhotoResult()); Issue.record("应该保存失败") }
        catch { #expect(error as? RecipeRepositoryError == .saveFailed) }
        #expect(model.recipe?.imagePath == "/previous.png")
        #expect(try repository.recipe(id: recipe.id)?.imagePath == "/previous.png")
        #expect(await store.removed == ["/original.jpg", "/cropped.png", "/new.png"])
        #expect(!model.isSavingPhoto)
    }

    @Test("透明主体流程拒绝未提取的原图与已删除的菜品")
    @MainActor
    func recipePhotoRejectsOriginalAndMissingRecipe() async throws {
        let repository = InMemoryRecipeRepository()
        let store = RecipeImageTestStore()
        let model = RecipeDetailViewModel(recipeID: UUID(), repository: repository,
                                          cookingListRepository: InMemoryCookingListRepository(), imageStore: store)
        var result = makeTransparentPhotoResult()
        do { try await model.savePhoto(result); Issue.record("应该找不到菜品") }
        catch { #expect(error as? RecipeImageError == .sourceMissing) }
        result.subject = nil
        result.visionSticker = nil
        do { try await model.savePhoto(result); Issue.record("应该拒绝原图") }
        catch { #expect(error as? RecipeImageError == .invalidSubject) }
        #expect(await store.saves == 0)
    }

    @Test("贴纸底图填满主体并沿外轮廓扩边，外围背景保持透明")
    @MainActor
    func photoSubjectOutlineMatchesBoundary() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let mask = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
            UIColor.white.setFill()
            context.fill(CGRect(x: 128, y: 128, width: 256, height: 256))
        }
        let data = try PhotoSubjectOutline.make(maskData: #require(mask.pngData()))
        let image = try #require(UIImage(data: data)?.cgImage)
        #expect(alpha(image, x: 256, y: 256) == 255)
        #expect(alpha(image, x: 0, y: 0) == 0)
        #expect(alpha(image, x: 120, y: 256) == 255)
        let border = rgba(image, x: 116, y: 256)
        #expect(border[0] > 245 && border[1] > 245 && border[2] > 245)
        #expect(border[3] > 240)
        #expect(alpha(image, x: 100, y: 256) == 0)
    }

    @MainActor
    private func makeTransparentPhotoResult() -> PhotoCaptureResult {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { _ in
            UIColor.systemRed.setFill()
            UIBezierPath(ovalIn: CGRect(x: 32, y: 32, width: 64, height: 64)).fill()
        }.pngData()!
        let path = UUID().uuidString + ".png"
        let directory = FileManager.default.temporaryDirectory
        try! image.write(to: directory.appendingPathComponent(path))
        return PhotoCaptureResult(id: UUID(), originalData: image, workingImage: image,
                                  subject: PhotoSubject(image: image, mask: Data(), bounds: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                                                        selectedInstance: 1, instances: [1], labels: Data([1]), labelWidth: 1, labelHeight: 1),
                                  visionSticker: VisionStickerFile(url: directory.appendingPathComponent(path),
                                      store: LocalRecipeImageStore(directory: directory), path: path))
    }

    private func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        rgba(image, x: x, y: y)[3]
    }

    private func rgba(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let offset = (y * image.width + x) * 4
        return Array(pixels[offset..<(offset + 4)])
    }

    @Test("完整照片进入提取器，保留定位框外内容")
    @MainActor
    func photoCaptureUsesFullImageForExtraction() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 125, y: 150, width: 150, height: 300))
        }.pngData()!
        let service = PhotoCaptureTestService()
        service.captureData = source
        let extractor = RecordingPhotoSubjectExtractor()
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: service, extractor: extractor)
        await model.start()
        await model.capture()
        #expect(model.result?.originalData == source)
        let working = try #require(model.result?.workingImage)
        let image = try #require(UIImage(data: working)?.cgImage)
        #expect(image.width == 400)
        #expect(image.height == 600)
        model.previewPresented()
        try await waitForPhotoPhase(model, .review)
        #expect(await extractor.input == working)
    }

    @Test("完整照片统一 EXIF 方向且不裁剪")
    @MainActor
    func photoCaptureNormalizesEXIFWithoutCropping() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600), format: format).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }.cgImage!
        let jpeg = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let prepared = try await PhotoSubjectExtractor().preparePhoto(jpeg as Data)
        let cropped = try #require(UIImage(data: prepared.data)?.cgImage)
        #expect(cropped.width == 600)
        #expect(cropped.height == 400)
        #expect(prepared.pixelWidth == 600)
        #expect(prepared.pixelHeight == 400)
    }

    @Test("小尺寸工作图保留分辨率，上传图独立限制长边")
    @MainActor
    func photoPreparationLimitsLongEdge() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 1000), format: format).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2000, height: 1000))
        }
        let prepared = try await PhotoSubjectExtractor().preparePhoto(try #require(image.pngData()))
        let decoded = try #require(UIImage(data: prepared.data)?.cgImage)
        #expect(prepared.pixelWidth == 2000)
        #expect(prepared.pixelHeight == 1000)
        #expect(decoded.width == prepared.pixelWidth)
        #expect(decoded.height == prepared.pixelHeight)
        let upload = try PhotoSubjectExtractor.prepareImage(prepared.data, maxPixelSize: 1536)
        #expect(upload.pixelWidth == 1536)
        #expect(upload.pixelHeight == 768)
    }

    @Test("大尺寸工作图限制长边并保持比例")
    @MainActor
    func photoPreparationDownsamplesLargeImage() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 2000), format: format).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4000, height: 2000))
        }
        let prepared = try await PhotoSubjectExtractor().preparePhoto(try #require(image.pngData()))
        let decoded = try #require(UIImage(data: prepared.data)?.cgImage)
        #expect(prepared.pixelWidth == 2048)
        #expect(prepared.pixelHeight == 1024)
        #expect(decoded.width == prepared.pixelWidth)
        #expect(decoded.height == prepared.pixelHeight)
    }

    @Test("Vision 候选保持工作画布并保留真实透明边缘")
    @MainActor
    func visionCandidatePreservesCanvasAndTransparency() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let source = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
        }
        let mask = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8), format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
            UIColor.white.setFill()
            context.fill(CGRect(x: 3, y: 2, width: 6, height: 4))
        }
        let bounds = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let candidate = try ForegroundCandidateRenderer.render(
            source: #require(source.cgImage),
            mask: CIImage(cgImage: #require(mask.cgImage)),
            bounds: bounds
        )
        let subject = try #require(UIImage(data: candidate.visionSubjectImage)?.cgImage)
        let maskImage = try #require(UIImage(data: candidate.mask)?.cgImage)
        #expect(subject.width == 12)
        #expect(subject.height == 8)
        #expect(maskImage.width == 12)
        #expect(maskImage.height == 8)
        #expect(candidate.bounds == bounds)
        #expect(alpha(subject, x: 0, y: 0) == 0)
        #expect(alpha(subject, x: 11, y: 7) == 0)
        let center = rgba(subject, x: 6, y: 4)
        #expect(center[0] > 250)
        #expect(center[1] < 5)
        #expect(center[2] < 5)
        #expect(center[3] == 255)
    }

    @Test("Vision 候选拒绝画布尺寸不一致")
    @MainActor
    func visionCandidateRejectsMismatchedCanvas() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8), format: format).image { _ in }
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 10, height: 8))
        #expect(throws: PhotoSubjectError.invalidImage) {
            try ForegroundCandidateRenderer.render(
                source: #require(source.cgImage),
                mask: mask,
                bounds: .zero
            )
        }
    }

    @Test("Vision fixture 支持换图、清缓存与无前景")
    func foregroundCandidateFixtureLifecycle() async throws {
        let candidate = ForegroundCandidate(
            visionSubjectImage: Data([1]),
            fullForegroundImage: Data([1]),
            mask: Data([2]),
            bounds: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        )
        let fixture = FixtureForegroundCandidateGenerator(candidate: candidate)
        let photo = PreparedPhoto(data: Data([3]), pixelWidth: 12, pixelHeight: 8)
        let firstID = UUID()
        let secondID = UUID()
        #expect(try await fixture.generate(from: photo, id: firstID) == candidate)
        #expect(try await fixture.generate(from: photo, id: secondID) == candidate)
        #expect(await fixture.requestedIDs == [firstID, secondID])
        await fixture.discard()
        #expect(await fixture.requestedIDs.isEmpty)
        #expect(await fixture.discardCount == 1)

        let empty = FixtureForegroundCandidateGenerator(error: .noSubject)
        await #expect(throws: PhotoSubjectError.noSubject) {
            try await empty.generate(from: photo, id: UUID())
        }
    }

    @Test("Vision 候选在进入图片解码前响应取消")
    func foregroundCandidateHonorsCancellation() async {
        let error = await Task<Error?, Never> {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await PhotoSubjectExtractor().generate(
                    from: PreparedPhoto(data: Data(), pixelWidth: 1, pixelHeight: 1),
                    id: UUID()
                )
                return nil
            } catch {
                return error
            }
        }.value
        #expect(error is CancellationError)
    }

    @Test("Vision 无前景时返回明确错误")
    @MainActor
    func foregroundCandidateRejectsEmptyCanvas() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
        }
        let extractor = PhotoSubjectExtractor(makeRequest: { EmptyForegroundRequest() })
        let prepared = try await extractor.preparePhoto(try #require(image.pngData()))
        await #expect(throws: PhotoSubjectError.noSubject) {
            try await extractor.generate(from: prepared, id: UUID())
        }
    }

    @Test("测试 Target 可以加载 App 模块")
    func appModuleLoads() {
        #expect(true)
    }

    @Test("主页面参数与情境操作映射稳定")
    func appSectionMappingsAreStable() {
        #expect(AppSection(launchArgument: "home") == .home)
        #expect(AppSection(launchArgument: "cooking-list") == .cookingList)
        #expect(AppSection(launchArgument: "calendar") == .calendar)
        #expect(AppSection(launchArgument: "meal-archive") == .mealArchive)
        #expect(AppSection(launchArgument: "unknown") == nil)
        #expect(AppSection.home.contextualSheet == .recipeEntry)
        #expect(AppSection.cookingList.contextualSheet == .recipeEntry)
        #expect(AppSection.calendar.contextualSheet == .mealCapture)
        #expect(AppSection.mealArchive.contextualSheet == .mealCapture)
    }

    @Test("启动参数选择 fixture、初始页面与重置存储")
    @MainActor
    func launchArgumentsAreParsed() {
        let configuration = AppLaunchConfiguration.parse(arguments: [
            "YouPu",
            "--ui-testing",
            "--fixtures", "error",
            "--reset-store",
            "--reset-preferences",
            "--section", "meal-archive",
        ])

        #expect(configuration.fixture == .error)
        #expect(configuration.resetsStore)
        #expect(configuration.resetsPreferences)
        #expect(configuration.initialSection == .mealArchive)

        let dependencies = AppDependencies.resolve(arguments: ["YouPu", "--ui-testing"])
        #expect(dependencies.environment == .uiTest)
        #expect(dependencies.launchConfiguration.initialSection == .calendar)
        #expect(AppDependencies.preview.environment == .preview)
        #expect(AppDependencies.test.environment == .test)
        #expect(AppDependencies.live().environment == .live)
        #expect(AppFixture(rawValue: "success") == .success)
        #expect(AppFixture(rawValue: "failure") == .failure)
        #expect(AppFixture(rawValue: "slow") == .slow)
        #expect(AppFixture(rawValue: "invalid") == .invalid)
    }

    @Test("偏好默认值、写入和重新创建会话后读取一致")
    @MainActor
    func appPreferencesPersistAndUseDefaults() {
        let memoryStore = InMemoryAppPreferencesStore()
        let session = AppSession(preferencesStore: memoryStore)

        #expect(session.keepScreenAwake)
        #expect(session.hapticsEnabled)

        session.keepScreenAwake = false
        session.hapticsEnabled = false
        #expect(!AppSession(preferencesStore: memoryStore).keepScreenAwake)
        #expect(!AppSession(preferencesStore: memoryStore).hapticsEnabled)

        let suiteName = "YouPuPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let defaultsStore = UserDefaultsAppPreferencesStore(defaults: defaults)
        #expect(defaultsStore.load() == AppPreferences())

        let persistedSession = AppSession(preferencesStore: defaultsStore)
        persistedSession.keepScreenAwake = false
        persistedSession.hapticsEnabled = false
        let relaunchedSession = AppSession(
            preferencesStore: UserDefaultsAppPreferencesStore(defaults: defaults)
        )
        #expect(!relaunchedSession.keepScreenAwake)
        #expect(!relaunchedSession.hapticsEnabled)
    }

    @Test("关闭触感偏好后不再产生反馈事件")
    @MainActor
    func hapticFeedbackFollowsPreference() {
        let session = AppSession(preferencesStore: InMemoryAppPreferencesStore())
        session.emitFeedback(.success)
        let successEvent = session.feedbackEvent
        #expect(successEvent?.style == .success)

        session.hapticsEnabled = false
        session.emitFeedback(.warning)
        #expect(session.feedbackEvent == successEvent)
    }

    @Test("设置页只通过仓储读取本地存储摘要")
    @MainActor
    func settingsViewModelLoadsStorageSummaryAndFailure() {
        let viewModel = SettingsViewModel(
            recipeRepository: InMemoryRecipeRepository(recipes: Recipe.fixtureLibrary)
        )
        viewModel.loadStorageSummary()
        #expect(viewModel.storageState == .loaded(.init(
            recipeCount: Recipe.fixtureLibrary.count,
            databaseBytes: nil
        )))

        let failedViewModel = SettingsViewModel(
            recipeRepository: InMemoryRecipeRepository(readError: .readFailed)
        )
        failedViewModel.loadStorageSummary()
        #expect(failedViewModel.storageState == .unavailable)
    }

    @Test("持久化仓储摘要包含实际数据库文件大小")
    @MainActor
    func persistentSettingsSummaryIncludesDiskFootprint() throws {
        let dependencies = AppDependencies.uiTest(configuration: .init(
            fixture: .standard,
            resetsStore: true,
            initialSection: .home,
            showsDesignSystemGallery: false
        ))
        #expect(dependencies.recipeRepository is SwiftDataRecipeRepository)
        let repository = dependencies.recipeRepository as! SwiftDataRecipeRepository
        let summary = try dependencies.recipeRepository.storageSummary()
        let supportURL = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        #expect(repository.container.configurations.first?.url == supportURL.appending(path: "YouPuMobileSAMUITests.store"))
        let storeURL = supportURL.appending(path: "YouPuMobileSAMUITests.store")
        #expect(FileManager.default.fileExists(atPath: storeURL.path))
        #expect(try Data(contentsOf: storeURL).count > 0)

        #expect(summary.recipeCount == Recipe.fixtureLibrary.count)
        #expect((summary.databaseBytes ?? 0) > 0)
    }

    @Test("每个主页面保留独立类型安全路径")
    @MainActor
    func routerKeepsIndependentPaths() {
        let router = AppRouter()
        let recipeID = UUID()
        router.navigate(to: .detail(id: recipeID), in: .home)
        router.navigate(to: .settings, in: .cookingList)

        #expect(router.path(for: .home) == [.detail(id: recipeID)])
        #expect(router.path(for: .cookingList) == [.settings])
        #expect(router.path(for: .mealArchive).isEmpty)

        router.pop(in: .home)
        #expect(router.path(for: .home).isEmpty)
    }

    @Test("布局 Token 保持唯一且有序")
    func layoutTokensAreDistinctAndOrdered() {
        let spacing = [
            QiShiSpacing.xxSmall,
            QiShiSpacing.xSmall,
            QiShiSpacing.small,
            QiShiSpacing.regular,
            QiShiSpacing.medium,
            QiShiSpacing.large,
            QiShiSpacing.xLarge,
            QiShiSpacing.xxLarge,
            QiShiSpacing.section,
            QiShiSpacing.screen,
        ]
        let radii = [
            QiShiRadius.controlSmall,
            QiShiRadius.controlRegular,
            QiShiRadius.card,
            QiShiRadius.sheet,
            QiShiRadius.pill,
        ]

        #expect(spacing == spacing.sorted())
        #expect(Set(spacing).count == spacing.count)
        #expect(radii == radii.sorted())
        #expect(Set(radii).count == radii.count)
    }

    @Test("Reduce Motion 会关闭设计系统动画")
    func reduceMotionDisablesAnimations() {
        #expect(QiShiMotion.feedback(reduceMotion: true) == nil)
        #expect(QiShiMotion.transition(reduceMotion: true) == nil)
        #expect(QiShiMotion.navigationEntrance(reduceMotion: true) == nil)
        #expect(QiShiMotion.navigationEntrance(reduceMotion: false) != nil)
        #expect(QiShiMotion.emphasis(reduceMotion: true) == nil)
        #expect(QiShiMotion.emphasis(reduceMotion: false) != nil)
    }

    @Test("深色阴影使用黑色语义色并保留完整参数")
    func darkShadowParametersAreExplicit() {
        let parameters = QiShiShadow.navigationFloating.parameters(for: .dark)

        #expect(parameters == QiShiShadowParameters(opacity: 0.24, radius: 18, x: 0, y: 6))
    }

    @Test("画布颜色使用日间色值")
    func semanticColorsResolveInLightAppearance() {
        let light = resolvedComponents(QiShiColor.surfaceCanvas, style: .light)
        #expect(light.red > 0.99)
        #expect(light.green > 0.99)
    }

    @Test("字体资源已注册且语义样式完整")
    func fontsAndTypographyStylesAreAvailable() {
        for name in QiShiTypography.registeredFontNames {
            #expect(UIFont(name: name, size: 17) != nil, "\(name) 应已注册")
        }

        #expect(QiShiTypographyStyle.allCases.count == 20)
        #expect(QiShiTypographyStyle.allCases.contains(.homeNavigationTitle))
        #expect(QiShiTypographyStyle.allCases.contains(.homeCategoryLabel))
        #expect(QiShiTypographyStyle.allCases.contains(.detailMetricNumber))
        #expect(QiShiTypographyStyle.allCases.contains(.detailStepNumber))
        for style in QiShiTypographyStyle.allCases {
            _ = QiShiTypography.font(style, locale: Locale(identifier: "en"))
            _ = QiShiTypography.font(style, locale: Locale(identifier: "zh-Hans"))
        }
    }

    @Test("首批语义图标映射完整")
    func semanticIconMappingIsComplete() {
        for icon in QiShiIcon.allCases {
            #expect(!icon.pikaName.isEmpty)
        }
    }

    @Test("中英文日期与数值格式使用 Locale")
    func localizedFormattingUsesLocale() {
        let date = Date(timeIntervalSince1970: 1_790_121_600)
        let english = Locale(identifier: "en_US")
        let chinese = Locale(identifier: "zh_CN")

        let englishDate = QiShiFormat.date(date, locale: english)
        let chineseDate = QiShiFormat.date(date, locale: chinese)
        #expect(englishDate != chineseDate)
        #expect(englishDate.contains("2026"))
        #expect(chineseDate.contains("2026"))

        #expect(!QiShiFormat.decimal(1_234.5, locale: english).isEmpty)
        #expect(!QiShiFormat.decimal(1_234.5, locale: chinese).isEmpty)
        #expect(!QiShiFormat.calories(420, locale: english).isEmpty)
        #expect(!QiShiFormat.calories(420, locale: chinese).isEmpty)
        #expect(!QiShiFormat.massInGrams(150, locale: english).isEmpty)
        #expect(!QiShiFormat.massInGrams(150, locale: chinese).isEmpty)
        #expect(QiShiFormat.portion(2, locale: english).contains("servings"))
        #expect(QiShiFormat.portion(2, locale: chinese).contains("份"))
    }

    @Test("本阶段本地化 key 均提供中英文")
    func localizationKeysHaveEnglishAndChineseValues() throws {
        let keys = [
            "gallery.section.typography",
            "gallery.section.icons",
            "gallery.section.formatting",
            "gallery.typography.sample",
            "gallery.format.date",
            "gallery.format.number",
            "gallery.format.calories",
            "gallery.format.portion",
            "gallery.format.mass",
            "unit.serving",
            "common.loading",
            "gallery.section.components",
            "gallery.components.action.primary",
            "gallery.components.filter.all",
            "gallery.components.settings.account",
            "gallery.components.state.error.title",
            "gallery.components.state.retry",
            "action.recipeEntry",
            "action.mealCapture",
            "section.home.title",
            "section.cookingList.title",
            "section.mealArchive.title",
            "home.more.layout",
            "home.more.settings",
            "settings.title",
            "settings.preferences.title",
            "settings.appearance.title",
            "settings.appearance.hint",
            "settings.appearance.system",
            "settings.appearance.light",
            "settings.appearance.dark",
            "settings.language.title",
            "settings.language.hint",
            "settings.language.simplifiedChinese",
            "settings.language.english",
            "settings.keepScreenAwake.title",
            "settings.haptics.title",
            "settings.haptics.hint",
            "settings.storage.title",
            "settings.storage.loading",
            "settings.storage.recipeCount",
            "settings.storage.recipeUnit",
            "settings.storage.databaseSize",
            "settings.storage.sizeUnavailable",
            "settings.storage.scope",
            "settings.storage.unavailable",
            "settings.information.title",
            "settings.information.unavailable",
            "settings.information.message",
            "settings.support.title",
            "settings.privacy.title",
            "settings.legal.title",
            "settings.deepseek.title",
            "settings.deepseek.summary.notConfigured",
            "settings.deepseek.summary.configured",
            "settings.deepseek.screen.title",
            "settings.deepseek.key.label",
            "settings.deepseek.key.placeholder",
            "settings.deepseek.key.preview.accessibility",
            "settings.deepseek.key.preview.hint",
            "settings.deepseek.save",
            "settings.deepseek.replace",
            "settings.deepseek.delete",
            "settings.deepseek.test",
            "settings.deepseek.status.notConfigured",
            "settings.deepseek.status.testing",
            "settings.deepseek.status.connected",
            "settings.deepseek.error.notConfigured",
            "settings.deepseek.error.offline",
            "settings.deepseek.error.unauthorized",
            "settings.deepseek.error.rateLimited",
            "settings.deepseek.error.serverUnavailable",
            "settings.deepseek.error.timeout",
            "settings.deepseek.error.cancelled",
            "settings.deepseek.error.emptyResponse",
            "settings.deepseek.error.invalidResponse",
            "settings.deepseek.error.validationFailed",
            "settings.deepseek.error.storageFailure",
            "settings.deepseek.error.unknown",
            "sheet.recipeEntry.title",
            "sheet.mealCapture.title",
            "detail.title",
            "common.cancel",
            "recipeEntry.cancelGeneration",
            "recipeEntry.confirm",
            "recipeEntry.error.cancelled",
            "recipeEntry.error.emptyResponse",
            "recipeEntry.error.invalidResponse",
            "recipeEntry.error.notConfigured",
            "recipeEntry.error.offline",
            "recipeEntry.error.rateLimited",
            "recipeEntry.error.serverUnavailable",
            "recipeEntry.error.storageFailure",
            "recipeEntry.error.timeout",
            "recipeEntry.error.unauthorized",
            "recipeEntry.error.unknown",
            "recipeEntry.error.validationFailed",
            "recipeEntry.field.category",
            "recipeEntry.field.name",
            "recipeEntry.field.servings",
            "recipeEntry.field.summary",
            "recipeEntry.generate",
            "recipeEntry.input.error.empty",
            "recipeEntry.input.error.tooShort",
            "recipeEntry.input.hint",
            "recipeEntry.input.label",
            "recipeEntry.input.title",
            "recipeEntry.item.amount",
            "recipeEntry.item.name",
            "recipeEntry.list.add",
            "recipeEntry.list.value",
            "recipeEntry.regenerate",
            "recipeEntry.regenerate.alert.confirm",
            "recipeEntry.regenerate.alert.message",
            "recipeEntry.regenerate.alert.title",
            "recipeEntry.retry",
            "recipeEntry.save.error",
            "recipeEntry.section.basics",
            "recipeEntry.section.cookingSteps",
            "recipeEntry.section.ingredients",
            "recipeEntry.section.preparation",
            "recipeEntry.section.sauces",
            "recipeEntry.section.seasonings",
            "recipeEntry.section.tips",
            "recipeEntry.section.tools",
            "recipeEntry.status.generating",
            "recipeEntry.title",
            "recipeGeneration.background.subtitle",
            "recipeGeneration.background.title",
            "recipeGeneration.background.titleWithCount",
            "recipeGeneration.background.generating",
            "recipeGeneration.background.saving",
            "recipeGeneration.notification.body",
            "recipeGeneration.notification.title",
            "recipeGeneration.notification.unfinished.title",
            "recipeGeneration.notification.unfinished.body",
            "recipeGeneration.home.active",
            "recipeGeneration.home.unfinished",
            "recipeGeneration.home.continue",
            "recipeGeneration.home.inProgress",
            "recipeGeneration.home.interrupted",
            "recipeGeneration.home.pending",
            "recipeGeneration.home.error.generic",
            "recipeGeneration.home.error.offline",
            "recipeGeneration.home.error.rateLimited",
            "recipeGeneration.home.error.timeout",
            "recipeGeneration.recovery.continue",
            "recipeGeneration.recovery.later",
            "recipeGeneration.recovery.message",
            "recipeGeneration.recovery.title",
            "recipeGeneration.status.preparing",
            "recipeGeneration.status.saving",
            "recipeLibrary.title",
            "recipeLibrary.subtitle",
            "recipeLibrary.category.all",
            "recipeLibrary.layout.masonry",
            "recipeLibrary.layout.carousel",
            "recipeLibrary.empty.title",
            "recipeLibrary.error.title",
            "recipeDetail.navigationTitle",
            "recipeDetail.action.addToCookingList",
            "recipeDetail.action.ate",
            "recipeDetail.action.delete",
            "recipeDetail.delete.confirm.title",
            "recipeDetail.delete.action",
            "recipeDetail.unavailable.title",
        ] + QiShiIcon.allCases.map { "icon.\($0.rawValue).label" }

        let englishBundle = try #require(localizationBundle(named: "en"))
        let chineseBundle = try #require(localizationBundle(named: "zh-Hans"))

        for key in keys {
            #expect(englishBundle.localizedString(forKey: key, value: nil, table: nil) != key)
            #expect(chineseBundle.localizedString(forKey: key, value: nil, table: nil) != key)
        }
    }

    @Test("共享 UI 的语义角色映射稳定")
    func sharedUIRoleMappingsAreStable() {
        #expect(QiShiButtonRole.primary.systemRole == nil)
        #expect(QiShiButtonRole.secondary.systemRole == nil)
        #expect(QiShiButtonRole.destructive.systemRole == .destructive)
        #expect(QiShiStateKind.empty.icon == .recipes)
        #expect(QiShiStateKind.error.icon == .error)
    }

    @Test("设置行区分跳转与开关行为")
    @MainActor
    func settingsRowsExposeSemanticKinds() {
        let navigation = QiShiSettingsRow(icon: .settings, title: "app.title", action: {})
        let toggle = QiShiSettingsRow(
            icon: .settings,
            title: "app.title",
            isOn: .constant(true)
        )

        #expect(navigation.kind == .navigation)
        #expect(toggle.kind == .toggle)
    }

    @Test("RecipeDraft 只检查核心内容，不改写原文")
    func recipeDraftValidation() throws {
        let draft = RecipeDraft(name: "  番茄炒蛋  ", servings: .init(estimatedPeople: 2),
                                ingredients: [.init(name: " 鸡蛋 ", uses: [.init(at: "炒蛋", quantityValue: 2, unit: "个")])],
                                steps: [.init(step: "炒蛋", details: " 炒熟鸡蛋 ")])
        #expect(try draft.validated() == draft)
        #expect(throws: RecipeDraftValidationError.missingName) {
            try RecipeDraft(name: " ", ingredients: [.init(name: "蛋")], steps: [.init(details: "炒")]).validated()
        }
        #expect(throws: RecipeDraftValidationError.missingIngredients) {
            try RecipeDraft(name: "菜", steps: [.init(details: "炒")]).validated()
        }
        #expect(throws: RecipeDraftValidationError.missingCookingSteps) {
            try RecipeDraft(name: "菜", ingredients: [.init(name: "蛋")], steps: []).validated()
        }
    }

    @Test("V27 JSON 可解码并往返")
    func recipeDraftDecodesAndEncodesV16() throws {
        let data = try CurrentRecipeFixture.data()
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: data)
        #expect(draft.emoji == "🥣")
        #expect(try JSONDecoder().decode(RecipeDraft.self, from: JSONEncoder().encode(draft)) == draft)
    }

    @Test("菜谱映射不采用模型 ID，并忽略额外响应键")
    func recipeDraftContractUsesAppIdentifierAndKnownFields() throws {
        let data = try CurrentRecipeResponseCase.extraKey.data()
        var draft = try JSONDecoder().decode(RecipeDraft.self, from: data)
        draft.id = "ai-id"
        let id = UUID()
        #expect(try Recipe(confirmedDraft: draft, id: id).id == id)
        #expect(draft.name == (try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())).name)
    }

    @Test("内存密钥存储覆盖无值、保存、替换和删除")
    func memoryKeyStoreLifecycle() async throws {
        let store: any APIKeyStoring = InMemoryAPIKeyStore()
        #expect(try await store.loadAPIKey() == nil)
        try await store.saveAPIKey("first-secret")
        #expect(try await store.loadAPIKey() == "first-secret")
        try await store.saveAPIKey("replacement-secret")
        #expect(try await store.loadAPIKey() == "replacement-secret")
        try await store.deleteAPIKey()
        #expect(try await store.loadAPIKey() == nil)
    }

    @Test("模拟器 Keychain 支持密钥首次保存和读取")
    func keychainAPIKeyStorePersistsKey() async throws {
        let account = "simulator-test-\(UUID().uuidString.lowercased())"
        let store = KeychainAPIKeyStore(account: account)
        let key = "simulator-keychain-test-value"

        do {
            try await store.saveAPIKey(key)
            #expect(try await store.loadAPIKey() == key)
            try await store.deleteAPIKey()
        } catch {
            try? await store.deleteAPIKey()
            throw error
        }
    }

    @Test("DeepSeek adapter 只把密钥传给内部请求且错误文本不泄密")
    func deepSeekClientUsesStoredKeyWithoutLeakingIt() async throws {
        let secret = "sensitive-value-that-must-not-leak"
        let store = InMemoryAPIKeyStore(key: secret)
        let recorder = KeyRecorder()
        let expected = RecipeDraft(
            name: "蛋炒饭",
            ingredients: [.init(name: "米饭")],
            steps: [.init(order: 1, details: "炒匀")]
        )
        let promptURL = try Self.makeCurrentDraftPromptResource()
        defer { try? FileManager.default.removeItem(at: promptURL) }
        let client = DeepSeekAIClient(
            keyStore: store,
            configuration: DeepSeekConfiguration(promptResourceURL: promptURL),
            streamOperation: { key, _, input, _, _ in
                await recorder.record(key)
                let output = input == "原文"
                    ? String(decoding: try JSONEncoder().encode(expected), as: UTF8.self)
                    : #"{"status":"OK"}"#
                return Self.stream([output])
            }
        )

        #expect(try await client.generateDraft(from: "原文") == expected)
        try await client.testConnection()
        #expect(await recorder.values == [secret, secret])
        #expect(!QiShiAIError.unauthorized.description.contains(secret))
    }

    @Test("DeepSeek 错误映射覆盖验收矩阵")
    func deepSeekErrorMapping() {
        #expect(DeepSeekAIClient.map(DeepSeekTransportError.httpStatus(401)) == .unauthorized)
        #expect(DeepSeekAIClient.map(DeepSeekTransportError.httpStatus(429)) == .rateLimited)
        #expect(DeepSeekAIClient.map(DeepSeekTransportError.httpStatus(503)) == .serverUnavailable)
        #expect(DeepSeekAIClient.map(URLError(.notConnectedToInternet)) == .offline)
        #expect(DeepSeekAIClient.map(URLError(.timedOut)) == .timeout)
        #expect(DeepSeekAIClient.map(CancellationError()) == .cancelled)
        #expect(DeepSeekAIClient.map(DeepSeekTransportError.emptyResponse) == .emptyResponse)
        #expect(DeepSeekAIClient.map(DeepSeekTransportError.invalidResponse) == .invalidResponse)
    }

    @Test("项目 mock 可编程模拟成功、错误、延迟和取消")
    func programmableRecipeMock() async throws {
        let draft = RecipeDraft(
            name: "汤",
            ingredients: [.init(name: "水")],
            steps: [.init(order: 1, details: "煮沸")]
        )
        let success = MockRecipeDraftGenerator(responses: [.init(outcome: .draft(draft))])
        #expect(try await success.generateDraft(from: "原文") == draft)

        for error in [
            QiShiAIError.unauthorized,
            .rateLimited,
            .serverUnavailable,
            .timeout,
            .emptyResponse,
            .invalidResponse,
            .validationFailed,
        ] {
            let mock = MockRecipeDraftGenerator(responses: [.init(outcome: .failure(error))])
            do {
                _ = try await mock.generateDraft(from: "原文")
                Issue.record("应抛出 \(error)")
            } catch let received as QiShiAIError {
                #expect(received == error)
            }
        }

        let delayed = MockRecipeDraftGenerator(responses: [
            .init(delay: .seconds(2), outcome: .draft(draft)),
        ])
        let task = Task { try await delayed.generateDraft(from: "原文") }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("取消请求不应返回草稿")
        } catch let error as QiShiAIError {
            #expect(error == .cancelled)
        }
    }

    @Test("DeepSeek SSE 解析增量、完成和失败事件")
    func deepSeekSSEParsing() throws {
        #expect(try DeepSeekSSEParser.parse(line: "event: response.output_text.delta") == nil)
        #expect(try DeepSeekSSEParser.parse(
            line: #"data: {"type":"response.output_text.delta","delta":"粥"}"#
        ) == .outputDelta("粥"))
        #expect(try DeepSeekSSEParser.parse(line: #"data: {"type":"response.completed"}"#) == .completed)
        #expect(try DeepSeekSSEParser.parse(line: #"data: {"type":"response.incomplete"}"#) == .incomplete)
        #expect(try DeepSeekSSEParser.parse(line: #"data: {"type":"response.failed"}"#) == .failed)
    }

    @Test("DeepSeek 流式终态和非流式响应解析 Token 用量")
    func deepSeekTokenUsageParsing() throws {
        let payload = #"{"input_tokens":100,"output_tokens":40,"output_tokens_details":{"reasoning_tokens":25},"total_tokens":140}"#
        let expected = try #require(JSONDecoder().decode(DeepSeekUsageEnvelope.self, from: Data("{\"usage\":\(payload)}".utf8)).usage)
        #expect(expected.inputTokens == 100)
        #expect(expected.outputTokens == 40)
        #expect(expected.outputTokensDetails?.reasoningTokens == 25)
        #expect(expected.totalTokens == 140)
        for terminal in ["completed", "incomplete", "failed"] {
            var usage: DeepSeekTokenUsage?
            _ = try DeepSeekSSEParser.parse(line: "data: {\"type\":\"response.\(terminal)\",\"response\":{\"usage\":\(payload)}}") { usage = $0 }
            #expect(usage == expected)
        }
        let missing = try JSONDecoder().decode(DeepSeekUsageEnvelope.self, from: Data(#"{"usage":null}"#.utf8))
        #expect(missing.usage == nil)
    }

    @Test("DeepSeek 菜谱请求流式输出并启用 JSON 模式")
    func deepSeekRequestUsesStreamingWithoutSchema() throws {
        let configuration = DeepSeekConfiguration()
        let prompt = try configuration.recipePrompt()
        let transport = DeepSeekTransport(configuration: configuration, urlSession: .shared)
        let request = try transport.makeRequest(
            apiKey: "request-only-secret", instructions: prompt.instructions, input: "fixture", schema: nil
        )
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(request.url == URL(string: "https://api.deepseek.com/responses"))
        #expect(json["stream"] as? Bool == true)
        #expect(json["max_output_tokens"] as? Int == 32_768)
        let text = try #require(json["text"] as? [String: Any])
        let format = try #require(text["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_object")
        #expect(format.count == 1)
        #expect(json["instructions"] as? String == prompt.instructions)
    }

    @Test("App 与测试 Bundle 加载 V27 完整示范，排除输入占位区")
    func recipeDraftPromptLoadsVersionedResource() throws {
        let configuration = DeepSeekConfiguration()
        #expect(configuration.promptVersion == "recipe-structuring-prompt-v1.2.0")
        let testBundle = Bundle(for: YouPuTestsBundleMarker.self)
        for bundle in [Bundle.main, testBundle] {
            let url = try #require(bundle.url(forResource: "recipe-structuring-prompt-v1.2.0", withExtension: "md"))
            #expect(bundle.url(forResource: "RecipePromptV3", withExtension: "md") == nil)
            #expect(bundle.url(forResource: "RecipePromptV14", withExtension: "md") == nil)
            #expect(bundle.url(forResource: "RecipePromptV16", withExtension: "md") == nil)
            #expect(bundle.url(forResource: "RecipePromptV19", withExtension: "md") == nil)
            #expect(bundle.url(forResource: "RecipePromptV18", withExtension: "md") == nil)
            #expect(bundle.url(forResource: "RecipePromptV20", withExtension: "md") == nil)
            #expect(bundle.url(forResource: "RecipePromptV23", withExtension: "md") == nil)
            let markdown = try String(contentsOf: url, encoding: .utf8)
            let expected = try #require(markdown.range(of: "## 六、待处理的美食文案"))
            let prompt = try DeepSeekConfiguration(bundle: bundle).recipePrompt()
            #expect(prompt.instructions == String(markdown[..<expected.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
            #expect(prompt.instructions.contains("## 五、示范"))
            #expect(prompt.instructions.contains("示范要点："))
            #expect(prompt.instructions.contains("`seconds >= 300`"))
            #expect(prompt.instructions.contains("煮1分钟不生成"))
            #expect(!prompt.instructions.contains("待处理的美食文案"))
            #expect(!prompt.instructions.contains("在这里粘贴新的美食文案"))
        }
    }

    @Test("菜谱提示词资源缺失及章节损坏时返回明确配置错误")
    func recipePromptResourceErrorsDoNotFallback() async throws {
        do {
            _ = try DeepSeekConfiguration(promptResourceURL: nil).recipePrompt()
            Issue.record("缺失资源必须失败")
        } catch let error as RecipePromptResourceError {
            #expect(error == .missingResource)
        }

        let url = FileManager.default.temporaryDirectory
            .appending(path: "RecipePromptInvalid-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: url) }
        try "## 四、完整 JSON Schema\n```json\nnot-json\n```\n## 五、枚举多语言对照表\n## 七、待处理的美食文案".write(
            to: url,
            atomically: true,
            encoding: .utf8
        )
        do {
            _ = try DeepSeekConfiguration(promptResourceURL: url).recipePrompt()
            Issue.record("错误章节必须失败")
        } catch let error as RecipePromptResourceError {
            #expect(error == .invalidPrompt)
        }

        let store = InMemoryAPIKeyStore(key: "runtime-only-secret")
        let client = DeepSeekAIClient(
            keyStore: store,
            configuration: DeepSeekConfiguration(promptResourceURL: nil)
        ) { _, _, _, _, _ in
            Issue.record("配置失败时不能调用网络")
            return Self.stream([])
        }
        do {
            _ = try await client.streamDraft(from: "fixture")
            Issue.record("无提示词资源时不能回退")
        } catch let error as QiShiAIError {
            #expect(error == .configurationFailure)
        }
    }

    @Test("DeepSeek adapter 逐段输出并在末尾交付校验后草稿")
    func deepSeekClientStreamsAndCompletesDraft() async throws {
        let store = InMemoryAPIKeyStore(key: "runtime-only-secret")
        let promptURL = try Self.makeCurrentDraftPromptResource()
        defer { try? FileManager.default.removeItem(at: promptURL) }
        let expected = RecipeDraft(name: "粥", ingredients: [.init(name: "米")], steps: [.init(order: 1, details: "熬煮")])
        let json = String(decoding: try JSONEncoder().encode(expected), as: UTF8.self)
        let midpoint = json.index(json.startIndex, offsetBy: json.count / 2)
        let chunks = [String(json[..<midpoint]), String(json[midpoint...])]
        let client = DeepSeekAIClient(
            keyStore: store,
            configuration: DeepSeekConfiguration(promptResourceURL: promptURL)
        ) { _, _, _, _, _ in Self.stream(chunks) }
        let stream = try await client.streamDraft(from: "fixture")
        var events: [RecipeDraftStreamEvent] = []
        for try await event in stream { events.append(event) }

        #expect(events.dropLast() == chunks.map(RecipeDraftStreamEvent.contentDelta)[...])
        #expect(events.last == .completed(expected))
    }

    @Test("连接设置忽略取消后晚到的旧响应")
    @MainActor
    func connectionViewModelDropsStaleResponses() async throws {
        let store = InMemoryAPIKeyStore(key: "runtime-only-secret")
        let tester = StaleResponseConnectionTester()
        let viewModel = DeepSeekConnectionViewModel(keyStore: store, connectionTester: tester)
        await viewModel.loadConfiguration()

        viewModel.testConnection()
        await Task.yield()
        viewModel.testConnection()
        await viewModel.waitForCurrentOperation()
        #expect(viewModel.status == .connected)

        try await Task.sleep(for: .milliseconds(120))
        #expect(viewModel.status == .connected)
    }

    @Test("连接设置支持保存、替换、验证和删除")
    @MainActor
    func connectionViewModelManagesKeyLifecycle() async throws {
        let memoryStore = InMemoryAPIKeyStore()
        let store: any APIKeyStoring = memoryStore
        let tester = MockRecipeDraftGenerator(responses: [.init(outcome: .connectionSuccess)])
        let viewModel = DeepSeekConnectionViewModel(keyStore: store, connectionTester: tester)

        await viewModel.loadConfiguration()
        #expect(viewModel.status == .notConfigured)

        viewModel.apiKeyInput = " first-runtime-value "
        await viewModel.saveKey()
        #expect(viewModel.status == .configured)
        #expect(viewModel.apiKeyInput.isEmpty)
        #expect(try await store.loadAPIKey() == "first-runtime-value")

        viewModel.apiKeyInput = "replacement-runtime-value"
        await viewModel.saveKey()
        #expect(try await store.loadAPIKey() == "replacement-runtime-value")

        viewModel.testConnection()
        await viewModel.waitForCurrentOperation()
        #expect(viewModel.status == .connected)

        await viewModel.deleteKey()
        #expect(viewModel.status == .notConfigured)
        #expect(try await store.loadAPIKey() == nil)
    }

    @Test("入谱校验空内容和最小长度且不发起请求")
    @MainActor
    func recipeEntryRejectsInvalidInput() async {
        let generator = RecipeEntryTestGenerator(responses: [.success(.fixture)])
        let viewModel = RecipeEntryViewModel(generator: generator)

        #expect(viewModel.state == .idle)
        viewModel.sourceText = "  \n "
        #expect(!viewModel.generate())
        #expect(viewModel.inputError == .empty)

        viewModel.sourceText = "太短"
        #expect(!viewModel.generate())
        #expect(viewModel.inputError == .tooShort)
        #expect(await generator.numberOfRequests == 0)
    }

    @Test("入谱覆盖生成成功、失败与重试")
    @MainActor
    func recipeEntryGenerationStates() async {
        let generator = RecipeEntryTestGenerator(responses: [
            .failure(.rateLimited),
            .success(.fixture),
        ])
        let viewModel = RecipeEntryViewModel(generator: generator)
        viewModel.sourceText = "番茄两个，鸡蛋三个，分别炒熟后混合。"

        #expect(viewModel.generate())
        #expect(viewModel.state.isGenerating)
        await viewModel.waitForCurrentOperation()
        #expect(viewModel.state == .failed(error: .rateLimited, previousDraft: nil))

        #expect(viewModel.generate())
        await viewModel.waitForCurrentOperation()
        #expect(viewModel.state == .draft(.fixture))
    }

    @Test("取消后晚到结果不会改变入谱页面")
    @MainActor
    func recipeEntryDropsResultAfterCancellation() async throws {
        let generator = ControlledQueueRecipeGenerator()
        let viewModel = RecipeEntryViewModel(generator: generator)
        viewModel.sourceText = "番茄两个，鸡蛋三个，分别炒熟后混合。"

        // 明确控制返回时机，避免并发测试阻塞主 actor 后错过取消窗口。
        let operation = Task {
            viewModel.generate()
            await viewModel.waitForCurrentOperation()
        }
        await generator.waitForStarts(1)
        viewModel.cancelGeneration()
        #expect(viewModel.state == .idle)

        await generator.resolve(viewModel.sourceText)
        await operation.value
        #expect(viewModel.state == .idle)
    }

    @Test("第二次入谱结果不会被第一次晚到结果覆盖")
    @MainActor
    func recipeEntryDropsStaleGeneration() async throws {
        let oldDraft = RecipeDraft(
            name: "旧菜谱",
            ingredients: [.init(name: "旧食材")],
            steps: [.init(order: 1, details: "旧步骤")]
        )
        let newDraft = RecipeDraft(
            name: "新菜谱",
            ingredients: [.init(name: "新食材")],
            steps: [.init(order: 1, details: "新步骤")]
        )
        let generator = RecipeEntryTestGenerator(
            responses: [.success(oldDraft), .success(newDraft)],
            delays: [.milliseconds(100), .zero]
        )
        let viewModel = RecipeEntryViewModel(generator: generator)
        viewModel.sourceText = "这是第一份足够长度的菜谱整理原文。"

        viewModel.generate()
        await waitForRequest(toStartIn: generator)
        viewModel.sourceText = "这是第二份足够长度的菜谱整理原文。"
        viewModel.generate()
        await viewModel.waitForCurrentOperation()
        #expect(viewModel.currentDraft == newDraft)

        try await Task.sleep(for: .milliseconds(140))
        #expect(viewModel.currentDraft == newDraft)
    }

    @Test("编辑草稿需确认替换且确认返回编辑后的数据")
    @MainActor
    func recipeEntryProtectsAndConfirmsEditedDraft() async {
        let generator = RecipeEntryTestGenerator(responses: [.success(.fixture), .success(.fixture)])
        let viewModel = RecipeEntryViewModel(generator: generator)
        viewModel.sourceText = "番茄两个，鸡蛋三个，分别炒熟后混合。"
        viewModel.generate()
        await viewModel.waitForCurrentOperation()

        var edited = RecipeDraft.fixture
        edited.name = "我编辑过的番茄炒蛋"
        edited.ingredients[0].uses = [.init(at: "炒牛肉", quantityValue: 3, unit: "个")]
        edited.steps[0].details = "先把鸡蛋快速炒熟"
        viewModel.updateDraft(edited)

        #expect(viewModel.isDraftEdited)
        #expect(viewModel.requiresRegenerationConfirmation)
        #expect(!viewModel.generate())
        #expect(await generator.numberOfRequests == 1)
        let confirmed = viewModel.confirmDraft()
        #expect(confirmed?.name == edited.name)
        #expect(confirmed?.ingredients[0].quantities == [.init(value: 3, unit: "个")])
        #expect(confirmed?.steps[0].details == "先把鸡蛋快速炒熟")
        #expect(confirmed?.servings.estimatedPeople == 2)
        #expect(viewModel.confirmDraft() == nil)
    }

    @Test("重新生成失败时保留编辑后的原草稿")
    @MainActor
    func recipeEntryKeepsDraftWhenRegenerationFails() async {
        let generator = RecipeEntryTestGenerator(responses: [
            .success(.fixture),
            .failure(.timeout),
        ])
        let viewModel = RecipeEntryViewModel(generator: generator)
        viewModel.sourceText = "番茄两个，鸡蛋三个，分别炒熟后混合。"
        viewModel.generate()
        await viewModel.waitForCurrentOperation()

        var edited = RecipeDraft.fixture
        edited.name = "保留这份草稿"
        viewModel.updateDraft(edited)
        #expect(viewModel.generate(replacingEditedDraft: true))
        await viewModel.waitForCurrentOperation()

        #expect(viewModel.state == .failed(error: .timeout, previousDraft: edited))
        #expect(viewModel.currentDraft == edited)
    }

    @Test("确认草稿映射字段，不改写正文")
    func confirmedDraftMapsToRecipe() throws {
        let id = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        let recipe = try Recipe(confirmedDraft: draft, id: id, timestamp: timestamp)
        #expect(recipe.id == id)
        #expect(recipe.name == draft.name)
        #expect(recipe.ingredients.count == draft.ingredients.count)
        #expect(recipe.ingredients.first?.name == draft.ingredients.first?.name)
        #expect(recipe.emoji == draft.emoji)
        #expect(recipe.steps.map(\.details) == draft.steps.map(\.details))
        #expect(recipe.flavor.taste == draft.flavor.taste)
        #expect(recipe.flavor.mouthfeel == draft.flavor.mouthfeel)
        #expect(recipe.createdAt == timestamp)
        #expect(recipe.updatedAt == timestamp)
    }

    @Test("SwiftData 仓储覆盖新增、读取、更新、删除与显式顺序")
    @MainActor
    func swiftDataRecipeRepositoryLifecycle() throws {
        let repository = try makeSwiftDataRecipeRepository()
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000088")!
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        var recipe = Recipe(
            id: id,
            name: "顺序测试",
            ingredients: [
                .init(name: "第一种食材"),
                .init(name: "第二种食材"),
                .init(name: "第三种食材"),
            ],
            tools: [.init(name: "刀"), .init(name: "锅")],
            preparation: [.init(details: "先切"), .init(details: "再洗")],
            steps: [.init(order: 1, details: "第一步"), .init(order: 2, details: "第二步")],
            tips: ["提示一", "提示二"],
            createdAt: timestamp,
            updatedAt: timestamp
        )

        try repository.save(recipe)
        let storedRecipe = try repository.recipe(id: id)
        let stored = try #require(storedRecipe)
        #expect(stored == recipe)
        #expect(try repository.recipes().count == 1)
        #expect(try repository.storageSummary() == .init(recipeCount: 1, databaseBytes: nil))
        recipe.name = "已更新"
        recipe.ingredients.reverse()
        recipe.tools.reverse()
        recipe.preparation.reverse()
        recipe.steps.reverse()
        recipe.updatedAt = timestamp.addingTimeInterval(60)
        try repository.save(recipe)

        let updatedRecipe = try repository.recipe(id: id)
        let updated = try #require(updatedRecipe)
        #expect(updated == recipe)
        #expect(try repository.recipes().count == 1)
        #expect(updated.ingredients.map(\.name) == ["第三种食材", "第二种食材", "第一种食材"])
        #expect(updated.tools.map(\.name) == ["锅", "刀"])
        #expect(updated.preparation.map(\.details) == ["再洗", "先切"])
        #expect(updated.steps.map(\.details) == ["第二步", "第一步"])

        try repository.delete(id: id)
        #expect(try repository.recipe(id: id) == nil)
        #expect(try repository.recipes().isEmpty)
        #expect(try repository.storageSummary().recipeCount == 0)
    }

    @Test("器皿关联随照片保存，重载后恢复主题，无器皿替换清除关联")
    @MainActor
    func recipeVesselAssociationPersistsAndClears() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try makeSwiftDataRecipeRepository()
        let recipe = Recipe.fixtureLibrary[0]
        try repository.save(recipe)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), imageStore: LocalRecipeImageStore(directory: directory))
        var photo = makeTransparentPhotoResult()
        photo.vesselID = "vessel_builtin_000001"
        try await model.savePhoto(photo)
        #expect(try repository.recipe(id: recipe.id)?.vesselID == photo.vesselID)
        model.load()
        #expect(model.vesselTheme?.light == "#DCE8F3")
        #expect(model.vesselTheme?.dark == "#303A50")
        #expect(model.vesselSecondaryColor?.name == "light_blue")
        #expect(model.vesselSecondaryColor?.light == "#C1DBEF")
        #expect(model.vesselSecondaryColor?.dark == "#46607A")
        photo.vesselID = "vessel_builtin_000002"
        try await model.savePhoto(photo)
        model.load()
        #expect(model.recipe?.vesselID == "vessel_builtin_000002")
        #expect(model.vesselTheme?.light == "#EDF4E8")
        #expect(model.vesselTheme?.dark == "#26392E")
        #expect(model.vesselSecondaryColor?.light == "#F2DEA7")
        #expect(model.vesselSecondaryColor?.dark == "#715C35")
        photo.vesselID = "vessel_builtin_000003"
        try await model.savePhoto(photo)
        model.load()
        #expect(model.recipe?.vesselID == "vessel_builtin_000003")
        #expect(model.vesselTheme?.light == "#E7D4D9")
        #expect(model.vesselTheme?.dark == "#332A2D")
        #expect(model.vesselSecondaryColor?.light == "#F1CFCB")
        #expect(model.vesselSecondaryColor?.dark == "#70464C")
        photo.vesselID = "vessel_builtin_000004"
        try await model.savePhoto(photo)
        model.load()
        #expect(model.recipe?.vesselID == "vessel_builtin_000004")
        #expect(model.vesselTheme?.light == "#EDF5FA")
        #expect(model.vesselTheme?.dark == "#1D354B")
        #expect(model.vesselSecondaryColor?.light == "#C8DFEC")
        #expect(model.vesselSecondaryColor?.dark == "#4D6880")
        photo.vesselID = nil
        try await model.savePhoto(photo)
        model.load()
        #expect(model.recipe?.vesselID == nil)
        #expect(model.vesselTheme == nil)
        #expect(model.vesselSecondaryColor == nil)
    }

    @Test("无照片使用瓷盘插图与详情主题，默认插图不进入选盘列表")
    @MainActor
    func defaultArtworkThemeIsDisplayOnly() throws {
        let repository = try makeSwiftDataRecipeRepository()
        var recipe = Recipe.fixtureLibrary[0]
        recipe.imagePath = nil
        recipe.vesselID = nil
        try repository.save(recipe)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository())
        model.load()
        #expect(model.vesselTheme?.light == "#FFF1E8")
        #expect(model.vesselTheme?.dark == "#30221B")
        #expect(model.vesselSecondaryColor?.light == "#F3E0C7")
        #expect(model.vesselSecondaryColor?.dark == "#73513A")
        #expect(model.recipe?.vesselID == nil)
        #expect(VesselTemplate.defaultArtwork.innerShape == nil)
        #expect(VesselTemplate.defaultArtwork.innerColor == nil)
        #expect(!VesselTemplate.options.contains { $0.id == VesselTemplate.defaultArtwork.id })
        #expect(VesselTemplate.options.count == 4)
        #expect(UIImage(named: RecipeOrganizingPlateCatalog.assetName(for: recipe.id)) != nil)
        #expect(VesselTemplate.defaultArtwork.imageUrl == "asset://RecipeOrganizingPlateKoi")
        recipe.imagePath = "user-photo.png"
        try repository.save(recipe)
        model.load()
        #expect(model.vesselTheme == nil)
        #expect(model.vesselSecondaryColor == nil)
    }

    @Test("灶单随来源菜谱更新最终图片并保留删除前的图片")
    @MainActor
    func cookingListRefreshesSavedRecipeImage() throws {
        let recipes = try makeSwiftDataRecipeRepository()
        let lists = InMemoryCookingListRepository()
        var recipe = Recipe.fixtureLibrary[0]
        recipe.imagePath = nil
        try recipes.save(recipe)
        var list = CookingList()
        let didAdd = list.add(recipe: recipe)
        #expect(didAdd)
        try lists.save(list)
        let model = CookingListViewModel(recipeRepository: recipes, cookingListRepository: lists)
        model.load()
        #expect(model.cookingList.dishes[0].imagePath == nil)

        recipe.imagePath = "final-plate.png"
        try recipes.save(recipe)
        model.load()
        #expect(model.cookingList.dishes[0].imagePath == "final-plate.png")
        let storedList = try lists.load()
        #expect(storedList.dishes[0].imagePath == "final-plate.png")

        recipe.imagePath = "updated-plate.png"
        try recipes.save(recipe)
        model.load()
        #expect(model.cookingList.dishes[0].imagePath == "updated-plate.png")
        try recipes.delete(id: recipe.id)
        model.load()
        #expect(model.cookingList.dishes[0].imagePath == "updated-plate.png")
    }

    @Test("当前快照完整往返菜谱字段")
    @MainActor
    func swiftDataRecipeSnapshotRoundTripsV16Fields() throws {
        let repository = try makeSwiftDataRecipeRepository()
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        var recipe = try Recipe(confirmedDraft: draft)
        recipe.vesselID = "vessel_builtin_000001"
        try repository.save(recipe)
        #expect(try repository.recipe(id: recipe.id) == recipe)
        #expect(try repository.recipes().count == 1)
        let data = try JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["ingredientGroups"] == nil)
        #expect(object["shortDescription"] == nil)
        #expect(object["nutrition"] == nil)
        #expect(object["ingredients"] is [[String: Any]])
    }

    @Test("历史 V1 物理 Schema 仍可读取原始字段")
    @MainActor
    func legacyRecipeSchemaRemainsReadable() throws {
        let schema = Schema(versionedSchema: RecipeSchemaV1.self)
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration("LegacyPhysicalSchema", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let context = ModelContext(container)
        let legacy = RecipePersistentModel(recipe: Recipe.fixtureLibrary[0])
        legacy.summary = "旧版原始简介"
        legacy.items[0].amount = "一碗左右"
        context.insert(legacy)
        try context.save()
        let stored = try #require(context.fetch(FetchDescriptor<RecipePersistentModel>()).first)
        #expect(stored.summary == "旧版原始简介")
        #expect(stored.items.contains { $0.amount == "一碗左右" })
    }

    @Test("保存失败保留可编辑草稿且重试不会重复创建")
    @MainActor
    func recipeEntryRetainsDraftAfterSaveFailure() async {
        let generator = RecipeEntryTestGenerator(responses: [.success(.fixture)])
        let repository = RecipeRepositoryTestDouble(failsFirstSave: true)
        let viewModel = RecipeEntryViewModel(generator: generator, repository: repository)
        viewModel.sourceText = "番茄两个，鸡蛋三个，分别炒熟后混合。"
        viewModel.generate()
        await viewModel.waitForCurrentOperation()

        var edited = RecipeDraft.fixture
        edited.name = "保留的编辑"
        viewModel.updateDraft(edited)

        #expect(viewModel.confirmDraft() == nil)
        #expect(viewModel.saveError == .saveFailed)
        #expect(viewModel.currentDraft == edited)
        #expect(repository.recipesByID.isEmpty)

        #expect(viewModel.confirmDraft()?.name == edited.name)
        #expect(viewModel.confirmDraft() == nil)
        #expect(repository.recipesByID.count == 1)
    }

    @Test("未确认、生成失败和无效草稿不会保存")
    @MainActor
    func unconfirmedAndInvalidDraftsDoNotPersist() async {
        let repository = RecipeRepositoryTestDouble()
        let generator = RecipeEntryTestGenerator(responses: [
            .success(.fixture),
            .failure(.timeout),
            .success(RecipeDraft(name: "", ingredients: .init(), steps: [])),
        ])
        let viewModel = RecipeEntryViewModel(generator: generator, repository: repository)
        viewModel.sourceText = "番茄两个，鸡蛋三个，分别炒熟后混合。"

        viewModel.generate()
        await viewModel.waitForCurrentOperation()
        #expect(repository.recipesByID.isEmpty)

        viewModel.generate(replacingEditedDraft: true)
        await viewModel.waitForCurrentOperation()
        #expect(repository.recipesByID.isEmpty)

        viewModel.generate(replacingEditedDraft: true)
        await viewModel.waitForCurrentOperation()
        #expect(viewModel.confirmDraft() == nil)
        #expect(repository.recipesByID.isEmpty)
    }

    @Test("菜谱库覆盖空、单条、多条和错误状态")
    @MainActor
    func recipeLibraryLoadStates() throws {
        let empty = RecipeLibraryViewModel(repository: InMemoryRecipeRepository())
        empty.load()
        #expect(empty.phase == .empty)
        #expect(empty.recipes.isEmpty)
        #expect(empty.categories.isEmpty)

        let single = RecipeLibraryViewModel(
            repository: InMemoryRecipeRepository(recipes: [Recipe.fixtureLibrary[0]])
        )
        single.load()
        #expect(single.phase == .content)
        #expect(single.recipes.count == 1)
        #expect(single.categories == ["meat"])

        let multiple = RecipeLibraryViewModel(
            repository: InMemoryRecipeRepository(recipes: Recipe.fixtureLibrary)
        )
        multiple.load()
        #expect(multiple.phase == .content)
        #expect(multiple.recipes.count == 3)
        #expect(multiple.categories == ["meat", "staples", "soups"])

        let failed = RecipeLibraryViewModel(
            repository: InMemoryRecipeRepository(readError: .readFailed)
        )
        failed.load()
        #expect(failed.phase == .empty)
        #expect(failed.recipes.isEmpty)

        let emptyAfterReadFailure = RecipeLibraryViewModel(
            repository: RecipeRepositoryTestDouble(failsListRead: true)
        )
        emptyAfterReadFailure.load()
        #expect(emptyAfterReadFailure.phase == .empty)
        #expect(emptyAfterReadFailure.totalRecipeCount == 0)

        let knownRepository = RecipeRepositoryTestDouble()
        try knownRepository.save(Recipe.fixtureLibrary[0])
        let knownRecipes = RecipeLibraryViewModel(repository: knownRepository)
        knownRecipes.load()
        knownRepository.failsListRead = true
        knownRecipes.load()
        #expect(knownRecipes.phase == .failure)
    }

    @Test("首页搜索按菜名和标签匹配")
    @MainActor
    func recipeLibrarySearchMatchesNamesAndTags() {
        var recipe = Recipe.fixtureLibrary[0]
        recipe.searchTags = ["搜索标签"]
        let viewModel = RecipeLibraryViewModel(repository: InMemoryRecipeRepository(recipes: [recipe]))
        viewModel.load()
        #expect(viewModel.searchResults(matching: "  ") == [recipe])
        #expect(viewModel.searchResults(matching: recipe.name) == [recipe])
        #expect(viewModel.searchResults(matching: "搜索标签") == [recipe])
        #expect(viewModel.searchResults(matching: "不存在的菜名").isEmpty)
        viewModel.searchText = "搜索标签"
        #expect(viewModel.visibleRecipes == [recipe])
        viewModel.selectCategory("不存在的分类")
        #expect(viewModel.visibleRecipes.isEmpty)
        viewModel.selectCategory(nil)
        #expect(viewModel.visibleRecipes == [recipe])
        viewModel.searchText = "无匹配"
        #expect(viewModel.visibleRecipes.isEmpty)
        viewModel.searchText = ""
        #expect(viewModel.visibleRecipes == [recipe])
    }

    @Test("仓储按创建时间排序并按菜谱分类筛选")
    @MainActor
    func recipeQuerySortsAndFilters() throws {
        let repository = InMemoryRecipeRepository(recipes: Recipe.fixtureLibrary)

        let newest = try repository.recipes(
            matching: RecipeQuery(sort: .newestFirst)
        )
        #expect(newest.map(\.id) == Recipe.fixtureLibrary.map(\.id))

        let oldest = try repository.recipes(
            matching: RecipeQuery(sort: .oldestFirst)
        )
        #expect(oldest.map(\.id) == Recipe.fixtureLibrary.reversed().map(\.id))

        let mainDishes = try repository.recipes(
            matching: RecipeQuery(category: "meat")
        )
        #expect(mainDishes.map(\.name) == ["黑椒香煎牛排"])

        let stapleDishes = try repository.recipes(
            matching: RecipeQuery(category: "staples")
        )
        #expect(stapleDishes.map(\.name) == ["鲜虾蒸饺"])

        let viewModel = RecipeLibraryViewModel(repository: repository)
        viewModel.load()
        viewModel.selectCategory("soups")
        #expect(viewModel.recipes.map(\.name) == ["南瓜浓汤"])
        #expect(viewModel.selectedCategory == "soups")
        #expect(viewModel.totalRecipeCount == 3)
        #expect(viewModel.categoryCounts["meat"] == 1)
        #expect(viewModel.categoryCounts["soups"] == 1)
        viewModel.selectCategory("beverages")
        #expect(viewModel.phase == .empty)
        #expect(viewModel.totalRecipeCount == 3)
        viewModel.selectCategory("soups")
        #expect(viewModel.recipes.map(\.name) == ["南瓜浓汤"])
        viewModel.selectCategory("staples")
        #expect(viewModel.recipes.map(\.name) == ["鲜虾蒸饺"])
    }

    @Test("详情字段完整映射且缺失可选字段时保持稳定")
    @MainActor
    func recipeDetailFieldsAndOptionalSections() {
        let repository = InMemoryRecipeRepository(recipes: Recipe.fixtureLibrary)
        let cookingListRepository = InMemoryCookingListRepository()
        let complete = RecipeDetailViewModel(
            recipeID: Recipe.fixtureLibrary[0].id,
            repository: repository,
            cookingListRepository: cookingListRepository
        )
        complete.load()

        #expect(complete.phase == .content)
        #expect(complete.recipe?.name == "黑椒香煎牛排")
        #expect(complete.visibleSections == [
            .ingredients,
            .tools, .preparation, .cooking, .tips, .album,
        ])
        #expect(complete.recipe?.equipment.map(\.name) == ["厚底煎锅"])
        #expect(complete.recipe?.tools.map(\.name) == ["食物夹"])

        let optional = RecipeDetailViewModel(
            recipeID: Recipe.fixtureLibrary[1].id,
            repository: repository,
            cookingListRepository: cookingListRepository
        )
        optional.load()
        #expect(optional.phase == .content)
        #expect(!optional.visibleSections.contains(.seasonings))
        #expect(!optional.visibleSections.contains(.sauces))
        #expect(!optional.visibleSections.contains(.tips))
    }

    @Test("V16 不再根据已删除的食材类别生成分类区块")
    @MainActor
    func recipeDetailDoesNotInferFoodGroups() {
        let recipe = Recipe.fixtureLibrary[0]
        let viewModel = RecipeDetailViewModel(recipeID: recipe.id,
            repository: InMemoryRecipeRepository(recipes: [recipe]), cookingListRepository: InMemoryCookingListRepository())
        viewModel.load()
        #expect(viewModel.recipe?.ingredients == recipe.ingredients)
        #expect(viewModel.visibleSections.contains(.ingredients))
    }

    @Test("详情食材按分类排序，同类保留原顺序")
    @MainActor
    func recipeDetailIngredientCategoryOrder() {
        let categories = ["肉类", "水产类", "蔬菜", "谷薯类", "豆类", "菌菇藻类", "蛋类", "乳制品", "油脂类", "调味品", "坚果类", "水果", "饮品类", "其他"]
        var recipe = Recipe.fixtureLibrary[0]
        recipe.ingredients = [.init(name: "未知", category: "未识别")]
            + categories.reversed().map { Recipe.Ingredient(name: $0, category: $0) }
            + [.init(name: "第二份肉", category: "肉类")]
        let originalNames = recipe.ingredients.map(\.name)
        let viewModel = RecipeDetailViewModel(recipeID: recipe.id,
            repository: InMemoryRecipeRepository(recipes: [recipe]), cookingListRepository: InMemoryCookingListRepository())
        viewModel.load()

        let sortedNames = viewModel.sortedIngredients.map(\.name)
        let expectedNames = ["肉类", "第二份肉"] + Array(categories.dropFirst().dropLast()) + ["未知", "其他"]
        #expect(sortedNames == expectedNames)
        #expect(viewModel.recipe?.ingredients.map(\.name) == originalNames)
    }

    @Test("食材总量由 uses 求和，不回退旧文本用量")
    func recipeIngredientDisplayAmountUsesV16Fields() {
        let ingredient = Recipe.Ingredient(name: "盐", uses: [
            .init(at: "腌制", quantityValue: 3, unit: "g", anchor: "盐"), .init(at: "调味", quantityValue: 7, unit: "g", anchor: nil),
        ])
        #expect(ingredient.quantities == [.init(value: 10, unit: "g")])
        #expect(ingredient.displayAmount == "10 g")
        #expect(Recipe.Ingredient(name: "水").displayAmount == nil)
    }

    @Test("删除成功、取消和失败都保持明确状态")
    @MainActor
    func recipeDetailDeletionPaths() throws {
        let recipe = Recipe.fixtureLibrary[0]
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        var list = CookingList()
        let didAdd = list.add(recipe: recipe)
        #expect(didAdd)
        let listRepository = InMemoryCookingListRepository(cookingList: list)
        let viewModel = RecipeDetailViewModel(
            recipeID: recipe.id,
            repository: repository,
            cookingListRepository: listRepository
        )
        viewModel.load()

        viewModel.requestDeletion()
        #expect(viewModel.isDeleteConfirmationPresented)
        viewModel.cancelDeletion()
        #expect(!viewModel.isDeleteConfirmationPresented)
        #expect(try repository.recipe(id: recipe.id) != nil)

        viewModel.requestDeletion()
        #expect(viewModel.confirmDeletion())
        #expect(try repository.recipe(id: recipe.id) == nil)
        #expect(try listRepository.load().dishes.isEmpty)

        let failingRepository = InMemoryRecipeRepository(
            recipes: [recipe],
            deleteError: .saveFailed
        )
        let failure = RecipeDetailViewModel(
            recipeID: recipe.id,
            repository: failingRepository,
            cookingListRepository: InMemoryCookingListRepository()
        )
        failure.load()
        failure.requestDeletion()
        #expect(!failure.confirmDeletion())
        #expect(failure.feedback == .deletionFailed)
        #expect(try failingRepository.recipe(id: recipe.id) != nil)
    }

    @Test("新加入的菜谱始终排在灶单首位")
    func cookingListNewDishFirst() {
        let recipes = Array(Recipe.fixtureLibrary.prefix(2))
        var list = CookingList()
        let didAddFirst = list.add(recipe: recipes[0])
        let didAddSecond = list.add(recipe: recipes[1])
        #expect(didAddFirst)
        #expect(didAddSecond)
        #expect(list.dishes.map(\.sourceRecipeID) == [recipes[1].id, recipes[0].id])
        let didAddAgain = list.add(recipe: recipes[0])
        #expect(!didAddAgain)
    }

    @Test("详情加入灶单幂等且保留菜谱来源")
    @MainActor
    func recipeDetailAddsCookingListWithoutChangingRecipe() throws {
        let recipe = Recipe.fixtureLibrary[0]
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        let cookingListRepository = InMemoryCookingListRepository()
        let viewModel = RecipeDetailViewModel(
            recipeID: recipe.id,
            repository: repository,
            cookingListRepository: cookingListRepository
        )
        viewModel.load()

        #expect(viewModel.addToCookingList() == .added)
        #expect(viewModel.feedback == .cookingListAdded)
        #expect(viewModel.isInCookingList)
        #expect(viewModel.addToCookingList() == .alreadyAdded)
        #expect(viewModel.feedback == .cookingListAlreadyAdded)
        #expect(try cookingListRepository.load().dishes.map(\.sourceRecipeID) == [recipe.id])
        #expect(try repository.recipe(id: recipe.id) == recipe)

        viewModel.showMealRecordUnavailable()
        #expect(viewModel.feedback == .mealRecordUnavailable)
        #expect(try repository.recipe(id: recipe.id) == recipe)
    }

    @Test("详情移除仅删除对应灶单条目，失败保留已加入状态")
    @MainActor
    func recipeDetailRemovesCookingListAndPreservesStateOnFailure() throws {
        let recipes = Array(Recipe.fixtureLibrary.prefix(2))
        let repository = InMemoryRecipeRepository(recipes: recipes)
        var list = CookingList()
        for recipe in recipes { _ = list.add(recipe: recipe) }
        let storage = InMemoryCookingListRepository(cookingList: list)
        let model = RecipeDetailViewModel(
            recipeID: recipes[0].id, repository: repository, cookingListRepository: storage
        )
        model.load()
        #expect(model.isInCookingList)
        #expect(model.removeFromCookingList())
        #expect(!model.isInCookingList)
        #expect(model.feedback == nil)
        #expect(try storage.load().dishes.map(\.sourceRecipeID) == [recipes[1].id])
        #expect(try repository.recipe(id: recipes[0].id) == recipes[0])
        #expect(model.removeFromCookingList())
        #expect(model.addToCookingList() == .added)
        #expect(model.isInCookingList)

        let failingStorage = InMemoryCookingListRepository(cookingList: list, saveError: .saveFailed)
        let failure = RecipeDetailViewModel(
            recipeID: recipes[0].id, repository: repository, cookingListRepository: failingStorage
        )
        failure.load()
        #expect(!failure.removeFromCookingList())
        #expect(failure.isInCookingList)
        #expect(failure.feedback == .cookingListRemoveFailed)
        #expect(try failingStorage.load() == list)
    }

    @Test("灶单沿用同名合并行，来源用量改为 uses 总和")
    func cookingListGroupsSameIngredientAcrossUnits() {
        let first = cookingRecipe(id: UUID(), name: "第一道菜", ingredients: [
            .init(name: "盐", uses: [.init(at: "腌制", quantityValue: 2, unit: "g", anchor: nil), .init(at: "调味", quantityValue: 1, unit: "g", anchor: nil)]),
            .init(name: "水", uses: [.init(at: "煮", quantityValue: 250, unit: "ml", anchor: nil)]),
        ])
        let second = cookingRecipe(id: UUID(), name: "第二道菜", ingredients: [
            .init(name: "盐", uses: [.init(at: "调味", quantityValue: 4, unit: "g", anchor: nil), .init(at: "调味", quantityValue: 2, unit: "tsp", anchor: nil)]),
        ])
        var list = CookingList()
        let addedFirst = list.add(recipe: first)
        let addedSecond = list.add(recipe: second)
        #expect(addedFirst)
        #expect(addedSecond)
        let salt = list.shoppingItems.first { $0.name == "盐" }
        #expect(list.shoppingItems.filter { $0.name == "盐" }.count == 1)
        #expect(salt?.sourceRecipeIDs == [first.id, second.id])
        #expect(salt?.sources.map(\.quantities) == [[.init(value: 3, unit: "g")], [.init(value: 4, unit: "g"), .init(value: 2, unit: "tsp")]])
        #expect(salt?.quantities == [.init(value: 7, unit: "g"), .init(value: 2, unit: "tsp")])
        #expect(salt?.sources.count == 2)
    }

    @Test("V16 备菜和烹饪快照保留顺序")
    func cookingListKeepsPreparationAndCookingOrder() throws {
        let prepIDs = [
            UUID(uuidString: "30000000-0000-0000-0000-000000000011")!,
            UUID(uuidString: "30000000-0000-0000-0000-000000000012")!,
        ]
        let stepIDs = [
            UUID(uuidString: "30000000-0000-0000-0000-000000000021")!,
            UUID(uuidString: "30000000-0000-0000-0000-000000000022")!,
            UUID(uuidString: "30000000-0000-0000-0000-000000000023")!,
        ]
        let recipe = cookingRecipe(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000003")!,
            name: "顺序菜谱",
            ingredients: [.init(name: "生抽", uses: [.init(at: "先切", quantityValue: 15, unit: "ml", anchor: nil)])],
            preparation: [
                .init(id: prepIDs[0], step: "先切", details: "切成小块"),
                .init(id: prepIDs[1], step: "再洗", details: "冲洗干净"),
            ],
            steps: [
                .init(id: stepIDs[0], order: 3, step: "收汁", details: "收至浓稠"),
                .init(id: stepIDs[1], order: 1, step: "下锅", details: "锅热后下料"),
                .init(id: stepIDs[2], order: 1, step: "翻炒", details: "快速翻炒"),
            ]
        )
        var cookingList = CookingList()
        let added = cookingList.add(recipe: recipe)
        #expect(added)
        #expect(cookingList.dishes[0].preparation.map(\.id) == prepIDs)
        #expect(cookingList.dishes[0].orderedCookingSteps.map(\.id) == [stepIDs[1], stepIDs[2], stepIDs[0]])

        let encoded = try JSONEncoder().encode(cookingList.dishes[0])
        let restored = try JSONDecoder().decode(CookingList.DishSnapshot.self, from: encoded)
        #expect(restored.orderedCookingSteps.map(\.id) == [stepIDs[1], stepIDs[2], stepIDs[0]])

        #expect(restored == cookingList.dishes[0])
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["sauce"] == nil)
        #expect(object["completedPreparationIDs"] == nil)
    }

    @Test("重复加入不重复，移除和来源菜谱删除都不丢失另一侧数据")
    @MainActor
    func cookingListAddRemoveAndMissingSourceRules() throws {
        let recipe = Recipe.fixtureLibrary[0]
        let recipes = InMemoryRecipeRepository(recipes: [recipe])
        let cookingListRepository = InMemoryCookingListRepository()
        let detail = RecipeDetailViewModel(
            recipeID: recipe.id,
            repository: recipes,
            cookingListRepository: cookingListRepository
        )
        detail.load()

        #expect(detail.addToCookingList() == .added)
        #expect(detail.addToCookingList() == .alreadyAdded)
        #expect(try cookingListRepository.load().dishes.count == 1)

        let cookingList = CookingListViewModel(
            recipeRepository: recipes,
            cookingListRepository: cookingListRepository
        )
        cookingList.load()
        #expect(cookingList.removeDish(id: recipe.id) == .changed)
        #expect(try recipes.recipe(id: recipe.id) == recipe)
        #expect(try cookingListRepository.load().dishes.isEmpty)

        var list = CookingList()
        let added = list.add(recipe: recipe)
        #expect(added)
        try cookingListRepository.save(list)
        try recipes.delete(id: recipe.id)
        cookingList.load()
        #expect(cookingList.phase == .content)
        #expect(cookingList.missingSourceRecipeIDs == [recipe.id])
        #expect(cookingList.cookingList.dishes.first?.name == recipe.name)
        #expect(!cookingList.cookingList.shoppingItems.isEmpty)
    }

    @Test("Schema v2 扩表后 V16 采购勾选和快照可重启恢复")
    @MainActor
    func cookingListSchemaMigrationAndPersistence() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "YouPu-M12-Migration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let storeURL = directory.appending(path: "RecipeV2.store")
        let recipe = Recipe.fixtureLibrary[0]
        try writeVersionTwoRecipeStore(at: storeURL, recipe: recipe)

        let schema = Schema(versionedSchema: RecipeSchemaV3.self)
        let configuration = ModelConfiguration(
            "CookingListV3MigrationFixture",
            schema: schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        do {
            let container = try ModelContainer(
                for: schema,
                migrationPlan: RecipeMigrationPlan.self,
                configurations: [configuration]
            )
            let recipeRepository = try SwiftDataRecipeRepository(container: container, storeURL: storeURL)
            let cookingListRepository = SwiftDataCookingListRepository(container: container)
            #expect(try recipeRepository.recipe(id: recipe.id) == recipe)
            var cookingList = try cookingListRepository.load()
            #expect(cookingList.dishes.isEmpty)
            let added = cookingList.add(recipe: recipe)
            #expect(added)
            let itemID = try #require(cookingList.shoppingItems.first?.id)
            cookingList.toggleShoppingItem(itemID)
            try cookingListRepository.save(cookingList)
        }

        let reopenedContainer = try ModelContainer(
            for: schema,
            migrationPlan: RecipeMigrationPlan.self,
            configurations: [configuration]
        )
        let reopened = try SwiftDataCookingListRepository(container: reopenedContainer).load()
        #expect(reopened.dishes.map(\.sourceRecipeID) == [recipe.id])
        #expect(reopened.completedShoppingItemIDs == Set([reopened.shoppingItems[0].id]))
    }

    private func cookingRecipe(
        id: UUID,
        name: String,
        ingredients: [Recipe.Ingredient] = [],
        preparation: [Recipe.Preparation] = [],
        steps: [Recipe.CookingStep] = [],
        tools: [Recipe.Tool] = []
    ) -> Recipe {
        Recipe(
            id: id,
            name: name,
            ingredients: ingredients,
            tools: tools,
            preparation: preparation,
            steps: steps
        )
    }

    @MainActor
    private func makeSwiftDataRecipeRepository() throws -> SwiftDataRecipeRepository {
        let schema = Schema(versionedSchema: RecipeSchemaV3.self)
        let configuration = ModelConfiguration(
            "RecipeRepositoryTests",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(
            for: schema,
            migrationPlan: RecipeMigrationPlan.self,
            configurations: [configuration]
        )
        return try SwiftDataRecipeRepository(container: container)
    }

    @MainActor
    private func writeVersionOneRecipeStore(at url: URL, recipe: Recipe) throws {
        let schema = Schema(versionedSchema: RecipeSchemaV1.self)
        let configuration = ModelConfiguration(
            "RecipeV1Fixture",
            schema: schema,
            url: url,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = ModelContext(container)
        context.insert(RecipePersistentModel(recipe: recipe))
        try context.save()
    }

    @MainActor
    private func writeVersionTwoRecipeStore(at url: URL, recipe: Recipe) throws {
        let schema = Schema(versionedSchema: RecipeSchemaV2.self)
        let configuration = ModelConfiguration(
            "RecipeV2Fixture",
            schema: schema,
            url: url,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = ModelContext(container)
        let payload = try JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))
        context.insert(RecipeV2PersistentModel(recipeID: recipe.id, payload: payload))
        try context.save()
    }

    @MainActor
    private func waitForRequest(toStartIn generator: RecipeEntryTestGenerator) async {
        for _ in 0..<100 {
            if await generator.numberOfRequests > 0 { return }
            await Task.yield()
        }
    }

    private func resolvedComponents(_ color: Color, style: UIUserInterfaceStyle) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (red, green, blue, alpha)
    }

    private func localizationBundle(named localization: String) -> Bundle? {
        guard let path = Bundle.main.path(forResource: localization, ofType: "lproj") else {
            return nil
        }
        return Bundle(path: path)
    }

    private static func stream(_ chunks: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            continuation.finish()
        }
    }

    private static func makeCurrentDraftPromptResource() throws -> URL {
        guard let sourceURL = Bundle.main.url(forResource: "recipe-structuring-prompt-v1.2.0", withExtension: "md") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let markdown = try String(contentsOf: sourceURL, encoding: .utf8)
        let url = FileManager.default.temporaryDirectory
            .appending(path: "CurrentDraftPrompt-\(UUID().uuidString).md")
        try markdown.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test("LLM 菜品矩形严格解析并映射到 1536 工作图")
    func dishRegionFixtureMapsToExpectedMobileSAMBox() throws {
        let json = Data(#"""
        {
          "is_platable": true,
          "subject_points": [[180, 1020], [2960, 1020], [2960, 3620], [180, 3620]]
        }
        """#.utf8)
        let decision = try DishRegionResponseValidator().decode(json, imageWidth: 3024, imageHeight: 4032)
        let rectangle = try #require(decision.rectangle)
        #expect(rectangle == DishRegionRectangle(minX: 180, minY: 1020, maxX: 2960, maxY: 3620))

        let box = try MobileSAMCoordinateMapper().map(
            rectangle.cgRect,
            from: PixelSize(width: 3024, height: 4032),
            to: PixelSize(width: 1152, height: 1536)
        )
        #expect(box == MobileSAMBox(x0: 68, y0: 388, x1: 1128, y1: 1380))
        #expect(box.samBox.x0 == 68)
        #expect(box.samBox.y1 == 1380)

        let diagnostics = FoodSubjectCoordinateDiagnostics(
            llmPoints: rectangle.orderedPoints,
            llmCanvasSize: PixelSize(width: 3024, height: 4032),
            mobileSAMPoints: box.orderedPoints,
            mobileSAMCanvasSize: PixelSize(width: 1152, height: 1536)
        )
        #expect(diagnostics.llmCopyText == #"{"canvas":[3024,4032],"points":[[180,1020],[2960,1020],[2960,3620],[180,3620]]}"#)
        #expect(diagnostics.mobileSAMCopyText == #"{"canvas":[1152,1536],"points":[[68,388],[1128,388],[1128,1380],[68,1380]]}"#)
    }

    @Test("验证线框使用图片实际适配区域转换两套坐标")
    func coordinateWireframeMapsIntoAspectFitImage() {
        let imageRect = PhotoCaptureImageLayout.aspectFitRect(
            imageSize: CGSize(width: 300, height: 400),
            in: CGSize(width: 600, height: 1000)
        )
        #expect(imageRect == CGRect(x: 0, y: 100, width: 600, height: 800))
        let points = PhotoCaptureImageLayout.displayPoints(
            [
                .init(x: 30, y: 40),
                .init(x: 270, y: 360),
            ],
            canvasSize: PixelSize(width: 300, height: 400),
            imageRect: imageRect
        )
        #expect(points == [CGPoint(x: 60, y: 180), CGPoint(x: 540, y: 820)])
    }

    @Test("相机预览居中裁切并铺满屏幕")
    func cameraPreviewFillsScreen() {
        #expect(CameraPreviewConfiguration.videoGravity == .resizeAspectFill)
    }

    @Test("无菜品结果不产生矩形")
    func dishRegionNotDishResult() throws {
        let json = Data(#"{"is_platable":false,"subject_points":null}"#.utf8)
        let decision = try DishRegionResponseValidator().decode(json, imageWidth: 3024, imageHeight: 4032)
        #expect(decision == .notPlatable)
    }

    @Test("LLM 结果拒绝额外字段和越界坐标")
    func dishRegionRejectsInvalidContracts() {
        let validator = DishRegionResponseValidator()
        let extra = Data(#"{"name":"食物","is_platable":false,"subject_points":null,"debug":true}"#.utf8)
        #expect(throws: DishRegionValidationError.unexpectedFields(["debug"])) {
            try validator.decode(extra, imageWidth: 100, imageHeight: 100)
        }

        let outOfBounds = Data(#"{"is_platable":true,"subject_points":[[1,1],[11,1],[11,9],[1,9]]}"#.utf8)
        #expect(throws: DishRegionValidationError.coordinateOutOfBounds) {
            try validator.decode(outOfBounds, imageWidth: 10, imageHeight: 10)
        }

        let pointsForNoDish = Data(#"{"is_platable":false,"subject_points":[[1,1],[9,1],[9,9],[1,9]]}"#.utf8)
        #expect(throws: DishRegionValidationError.coordinatesPresentForNonPlatable) {
            try validator.decode(pointsForNoDish, imageWidth: 10, imageHeight: 10)
        }
    }

    @Test("倾斜的四点不能作为前景矩形")
    func tiltedRecognitionPointsAreMappedIndividually() throws {
        let points = [[52, 276], [848, 287], [848, 815], [199, 818]]
        let json = Data(#"{"is_platable":true,"subject_points":[[52,276],[848,287],[848,815],[199,818]]}"#.utf8)
        let decision = try DishRegionResponseValidator().decode(json, imageWidth: 999, imageHeight: 999)
        #expect(decision.rectangle == DishRegionRectangle(minX: 52, minY: 276, maxX: 848, maxY: 815))
        let recognition = ObjectRecognition(name: "煎饺", isPlatable: true, subjectPoints: points)
        #expect(throws: MobileSAMCoordinateMappingError.invalidRectangle) {
            try MobileSAMCoordinateMapper().foregroundCoordinates(
                for: recognition, size: PixelSize(width: 999, height: 999))
        }
    }

    @Test("前景尺寸使用原始画布而非缩小后的上传尺寸")
    @MainActor
    func foregroundPixelSizeDoesNotUseUploadSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = try #require(UIGraphicsImageRenderer(size: CGSize(width: 1800, height: 2000), format: format)
            .image { _ in UIColor.red.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 1800, height: 2000)) }.pngData())
        let sourceSize = try PhotoSubjectExtractor.orientedPixelSize(of: data)
        let upload = try PhotoSubjectExtractor.prepareImage(data, maxPixelSize: 1536)
        #expect(sourceSize == PixelSize(width: 1800, height: 2000))
        #expect(upload.pixelHeight == 1536)
        #expect(upload.pixelSize != sourceSize)
    }

    @Test("归一化坐标按前景画布宽高分别换算")
    func normalizedCoordinatesMapToForegroundPixels() throws {
        let mapper = MobileSAMCoordinateMapper()
        let box = try mapper.map(CGRect(x: 120, y: 180, width: 500, height: 400),
                                 from: PixelSize(width: 999, height: 999),
                                 to: PixelSize(width: 3024, height: 4032))
        #expect(box == MobileSAMBox(x0: 363, y0: 726, x1: 1877, y1: 2341))
        let full = try mapper.map(CGRect(x: 0, y: 0, width: 999, height: 999),
                                  from: PixelSize(width: 999, height: 999),
                                  to: PixelSize(width: 3024, height: 4032))
        #expect(full == MobileSAMBox(x0: 0, y0: 0, x1: 3024, y1: 4032))
    }

    @Test("坐标映射向外取整、限制边界并拒绝空矩形")
    func mobileSAMCoordinateMappingBoundaries() throws {
        let mapper = MobileSAMCoordinateMapper()
        let clamped = try mapper.map(
            CGRect(x: -10, y: 20, width: 120, height: 90),
            from: PixelSize(width: 100, height: 100),
            to: PixelSize(width: 200, height: 300)
        )
        #expect(clamped == MobileSAMBox(x0: 0, y0: 60, x1: 200, y1: 300))

        #expect(throws: MobileSAMCoordinateMappingError.emptyMappedRectangle) {
            try mapper.map(
                CGRect(x: 110, y: 110, width: 10, height: 10),
                from: PixelSize(width: 100, height: 100),
                to: PixelSize(width: 200, height: 200)
            )
        }
        #expect(throws: MobileSAMCoordinateMappingError.invalidSourceSize) {
            try mapper.map(
                CGRect(x: 0, y: 0, width: 10, height: 10),
                from: PixelSize(width: 0, height: 100),
                to: PixelSize(width: 200, height: 200)
            )
        }
    }

    @Test("MobileSAM 主体不伪造 Vision 实例元数据")
    func photoSubjectAllowsMissingInstanceMetadata() {
        let subject = PhotoSubject(image: Data([1]), mask: Data([2]), bounds: CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6))
        #expect(subject.instanceMetadata == nil)
        #expect(subject.selectedInstance == nil)
        #expect(subject.instances.isEmpty)
        #expect(subject.instance(at: CGPoint(x: 0.5, y: 0.5)) == nil)
    }

    @Test("App Bundle 可离线创建 MobileSAM 会话")
    func bundledMobileSAMSessionLoads() throws {
        let model = try SamModelRef.bundled(.mobileSam)
        #expect(model.promptEncoderWeightsURL != nil)
        _ = try SamSession(model: model, config: RuntimeConfig(computeUnits: .cpuOnly))
    }

    @Test("统一提示词只需要语言，不需要图片尺寸")
    func dishRegionPromptRendersDimensions() throws {
        let template = try DeepSeekConfiguration().objectRecognitionPrompt()
        #expect(template.contains("{{language}}"))
        #expect(!template.contains("{{IMAGE_WIDTH}}"))
        #expect(!template.contains("{{IMAGE_HEIGHT}}"))
        #expect(template.contains("归一化坐标"))
    }

    @Test("菠萝饭样图进入统一识别请求")
    func platablePineappleFixtureBuildsV7Request() throws {
        let url = try #require(Bundle(for: TestResourceLocator.self).url(
            forResource: "platable-pineapple", withExtension: "webp"
        ))
        let original = try Data(contentsOf: url)
        let photo = try PhotoSubjectExtractor.prepareImage(original, maxPixelSize: 1536)
        #expect(photo.pixelWidth == 990)
        #expect(photo.pixelHeight == 1485)

        let configuration = DeepSeekConfiguration()
        let prompt = try configuration.objectRecognitionPrompt().replacingOccurrences(of: "{{language}}", with: "zh-CN")
        let request = try DeepSeekTransport(configuration: configuration, urlSession: .shared)
            .makeDishRegionRequest(
                apiKey: "fixture-only-key", instructions: prompt,
                image: photo.data, schema: DeepSeekAIClient.objectSchema
            )
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let input = try #require(json["input"] as? [[String: Any]])
        let content = try #require(input.first?["content"] as? [[String: Any]])
        let image = try #require(content.first(where: { $0["type"] as? String == "input_image" }))
        let imageURL = try #require(image["image_url"] as? String)
        #expect(prompt.contains("本次取值为 zh-CN"))
        #expect(!prompt.contains("{{IMAGE_WIDTH}}"))
        #expect(!prompt.contains("{{IMAGE_HEIGHT}}"))
        #expect(imageURL == "data:image/png;base64,\(photo.data.base64EncodedString())")
    }

    @Test("统一日志包含时间、类型、分类和内容")
    func youPuLoggerFormatsStructuredLine() {
        let line = QiShiLogger.formattedLine(
            level: .warning,
            category: .llm,
            message: "返回内容校验失败",
            date: Date(timeIntervalSince1970: 0),
            timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!
        )
        #expect(line == "[1970-01-01 08:00:00][WARNING][LLM] 返回内容校验失败")
        #expect(QiShiLogger.timestamp(Date(timeIntervalSince1970: 0), timeZone: TimeZone(secondsFromGMT: -3_600)!) == "1969-12-31 23:00:00")
    }

    @Test("菜品区域 wire request 携带图片和严格 Schema 且关闭搜索与思考")
    func dishRegionWireRequestIsStrictAndToolFree() throws {
        let configuration = DeepSeekConfiguration()
        let prompt = try configuration.objectRecognitionPrompt().replacingOccurrences(of: "{{language}}", with: "zh-CN")
        let transport = DeepSeekTransport(configuration: configuration, urlSession: .shared)
        let png = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let request = try transport.makeDishRegionRequest(
            apiKey: "request-only-secret",
            instructions: prompt,
            image: png,
            schema: DeepSeekAIClient.objectSchema
        )
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let reasoning = try #require(json["reasoning"] as? [String: Any])
        let text = try #require(json["text"] as? [String: Any])
        let format = try #require(text["format"] as? [String: Any])
        let input = try #require(json["input"] as? [[String: Any]])
        let content = try #require(input.first?["content"] as? [[String: Any]])
        let image = try #require(content.first(where: { $0["type"] as? String == "input_image" }))

        #expect(request.url == URL(string: "https://api.deepseek.com/responses"))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer request-only-secret")
        #expect(json["model"] as? String == "deepseek-flash")
        #expect(json["stream"] as? Bool == false)
        #expect(json["tools"] == nil)
        #expect(reasoning["effort"] as? String == "none")
        #expect(format["type"] as? String == "json_schema")
        #expect(format["name"] as? String == "object_recognition_and_plating_v2")
        #expect((image["image_url"] as? String)?.hasPrefix("data:image/png;base64,") == true)
        #expect(image["detail"] as? String == "original")

        #expect(throws: DeepSeekTransportError.unsupportedFeature) {
            try transport.makeDishRegionRequest(
                apiKey: "request-only-secret",
                instructions: prompt,
                image: png,
                schema: DeepSeekAIClient.objectSchema,
                scene: .init(search: .enabled, reasoningEffort: .none)
            )
        }
    }

    @Test("DeepSeek 菜品区域 adapter 复用密钥并严格校验结果")
    func dishRegionClientUsesExistingAdapter() async throws {
        let secret = "dish-region-test-secret"
        let recorder = DishRegionOperationRecorder()
        let response = Data(#"{"name":"食物","edible":true,"is_platable":true,"subject_points":[100,200,900,800],"negative_points":[]}"#.utf8)
        let client = DeepSeekAIClient(
            keyStore: InMemoryAPIKeyStore(key: secret),
            configuration: DeepSeekConfiguration(),
            streamOperation: { _, _, _, _, _ in Self.stream([]) },
            objectOperation: { key, prompt, image, schema, scene in
                await recorder.record(key: key, prompt: prompt, image: image, schema: schema, scene: scene)
                return response
            }
        )
        let png = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let decision = try await client.analyzeDishRegion(
            in: PreparedPhoto(data: png, pixelWidth: 10, pixelHeight: 10)
        )
        #expect(decision.rectangle == DishRegionRectangle(minX: 1, minY: 2, maxX: 9, maxY: 8))
        let call = try #require(await recorder.call)
        #expect(call.key == secret)
        #expect(call.prompt.contains("本次取值为 zh-CN"))
        #expect(call.image == png)
        #expect(call.schema == DeepSeekAIClient.objectSchema)
        #expect(call.scene == .dishRegion)

        let invalid = DeepSeekAIClient(
            keyStore: InMemoryAPIKeyStore(key: secret),
            configuration: DeepSeekConfiguration(),
            streamOperation: { _, _, _, _, _ in Self.stream([]) },
            objectOperation: { _, _, _, _, _ in Data(#"{"is_platable":false,"subject_points":null,"debug":true}"#.utf8) }
        )
        await #expect(throws: QiShiAIError.invalidResponse) {
            try await invalid.analyzeDishRegion(in: PreparedPhoto(data: png, pixelWidth: 10, pixelHeight: 10))
        }
    }

    @Test("菜品区域 transport 可由 URLProtocol 替身验证响应与错误")
    func dishRegionTransportUsesURLSessionStub() async throws {
        let output = #"{"is_platable":false,"subject_points":null}"#
        let responseObject: [String: Any] = [
            "output": [[
                "type": "message",
                "content": [["type": "output_text", "text": output]],
            ]],
        ]
        let responseData = try JSONSerialization.data(withJSONObject: responseObject)
        DishRegionURLProtocolStub.handler = { request in
            let response = HTTPURLResponse(
                url: try #require(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, responseData)
        }
        defer { DishRegionURLProtocolStub.handler = nil }
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [DishRegionURLProtocolStub.self]
        let transport = DeepSeekTransport(
            configuration: DeepSeekConfiguration(),
            urlSession: URLSession(configuration: sessionConfiguration)
        )
        let png = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let data = try await transport.analyzeDishRegion(
            apiKey: "stub-secret",
            instructions: "fixture",
            image: png,
            schema: DeepSeekAIClient.objectSchema,
            scene: .dishRegion
        )
        #expect(String(decoding: data, as: UTF8.self) == output)
    }

    @Test("菜品区域分析把取消映射为统一错误")
    func dishRegionClientMapsCancellation() async throws {
        let png = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let client = DeepSeekAIClient(
            keyStore: InMemoryAPIKeyStore(key: "runtime-only-secret"),
            configuration: DeepSeekConfiguration(),
            streamOperation: { _, _, _, _, _ in Self.stream([]) },
            objectOperation: { _, _, _, _, _ in
                try await Task.sleep(for: .seconds(5))
                return Data()
            }
        )
        let task = Task {
            try await client.analyzeDishRegion(in: PreparedPhoto(data: png, pixelWidth: 1, pixelHeight: 1))
        }
        task.cancel()
        await #expect(throws: QiShiAIError.cancelled) { try await task.value }
    }

    @Test("MobileSAM adapter 复用 embedding、只用框提示并返回第一候选")
    @MainActor
    func mobileSAMAdapterCachesEmbeddingAndUsesFirstMask() async throws {
        let session = RecordingMobileSAMSession()
        let segmenter = MobileSAMBoxSegmenter(sessionFactory: { session })
        let photo = try Self.makePreparedPhoto(width: 8, height: 6)
        let firstID = UUID()
        let box = MobileSAMBox(x0: 1, y0: 1, x1: 7, y1: 5)

        let first = try await segmenter.segment(photo, box: box, id: firstID, negativePoints: [])
        _ = try await segmenter.segment(photo, box: box, id: firstID, negativePoints: [])
        _ = try await segmenter.segment(photo, box: box, id: UUID(), negativePoints: [])
        await segmenter.discard()

        let snapshot = session.snapshot()
        #expect(snapshot.setImageCount == 2)
        #expect(snapshot.predictCount == 3)
        #expect(snapshot.allPointCounts == [0, 0, 0])
        #expect(snapshot.boxes.allSatisfy { $0 == box })
        #expect(first.selectedScore == 0.91)
        #expect(first.candidateScores == [0.91, 0.42, 0.18])
        #expect(first.pixelSize == photo.pixelSize)
        let mask = try #require(UIImage(data: first.mask)?.cgImage)
        #expect(mask.width == photo.pixelWidth)
        #expect(mask.height == photo.pixelHeight)
    }

    @Test("MobileSAM 将负提示点换算为图像像素")
    @MainActor
    func mobileSAMConvertsNegativePoints() async throws {
        let session = RecordingMobileSAMSession()
        let segmenter = MobileSAMBoxSegmenter(sessionFactory: { session })
        let photo = try Self.makePreparedPhoto(width: 8, height: 6)
        let box = MobileSAMBox(x0: 1, y0: 1, x1: 7, y1: 5)
        _ = try await segmenter.segment(photo, box: box, id: UUID(), negativePoints: [[0, 999], [999, 0], [500, 250]])
        let points = session.snapshot().points
        #expect(points.count == 3)
        #expect(points[0].x == 0 && points[0].y == 5)
        #expect(points[1].x == 7 && points[1].y == 0)
        #expect(abs(points[2].x - CGFloat(500) / 999 * 7) < 0.0001)
        #expect(abs(points[2].y - CGFloat(250) / 999 * 5) < 0.0001)
        #expect(points.allSatisfy { $0.label == SamPointLabel.negative.rawValue })
    }

    @Test("MobileSAM 启动预加载只创建一次 SAMKit 会话")
    @MainActor
    func mobileSAMWarmUpCreatesAndReusesSession() async throws {
        let recorder = MobileSAMSessionFactoryRecorder()
        let segmenter = MobileSAMBoxSegmenter(sessionFactory: { recorder.makeSession() })

        try await segmenter.warmUp()
        try await segmenter.warmUp()
        let photo = try Self.makePreparedPhoto(width: 8, height: 6)
        _ = try await segmenter.segment(
            photo,
            box: MobileSAMBox(x0: 1, y0: 1, x1: 7, y1: 5),
            id: UUID(), negativePoints: []
        )

        #expect(recorder.creationCount == 1)
    }

    @Test("MobileSAM actor 串行推理并拒绝较旧结果")
    @MainActor
    func mobileSAMAdapterSerializesAndRejectsLateResult() async throws {
        let session = RecordingMobileSAMSession(predictionDelay: 0.08)
        let segmenter = MobileSAMBoxSegmenter(sessionFactory: { session })
        let photo = try Self.makePreparedPhoto(width: 8, height: 6)
        let id = UUID()
        let box = MobileSAMBox(x0: 1, y0: 1, x1: 7, y1: 5)

        let first = Task { try await segmenter.segment(photo, box: box, id: id, negativePoints: []) }
        try await Task.sleep(for: .milliseconds(10))
        let second = Task { try await segmenter.segment(photo, box: box, id: id, negativePoints: []) }
        await #expect(throws: MobileSAMSegmentationError.staleResult) { try await first.value }
        _ = try await second.value
        #expect(session.snapshot().maximumConcurrentPredictions == 1)
    }

    @Test("MobileSAM adapter 拒绝无有效像素的第一候选")
    @MainActor
    func mobileSAMAdapterRejectsEmptyBestMask() async throws {
        let session = RecordingMobileSAMSession(bestAlpha: Data(repeating: 0, count: 12))
        let segmenter = MobileSAMBoxSegmenter(sessionFactory: { session })
        let photo = try Self.makePreparedPhoto(width: 8, height: 6)
        await #expect(throws: MobileSAMSegmentationError.emptyMask) {
            try await segmenter.segment(
                photo,
                box: MobileSAMBox(x0: 1, y0: 1, x1: 7, y1: 5),
                id: UUID(), negativePoints: []
            )
        }
    }

    @Test("蒙版清理只删远处小块，保留多主体、近邻、细丝和斜向连接")
    func foodMaskCleanerPreservesFoodDetails() throws {
        for scale in [1, 2] {
            let width = 400 * scale, height = 300 * scale
            var alpha = [UInt8](repeating: 0, count: width * height)
            func fill(_ x: Range<Int>, _ y: Range<Int>) {
                for row in (y.lowerBound * scale)..<(y.upperBound * scale) {
                    for col in (x.lowerBound * scale)..<(x.upperBound * scale) { alpha[row * width + col] = 255 }
                }
            }
            fill(100..<200, 80..<180)
            fill(280..<320, 100..<140)
            fill(20..<22, 20..<22)
            fill(95..<97, 100..<102)
            fill(40..<41, 150..<159)
            fill(99..<100, 79..<80)
            let result = try FoodMaskCleaner.clean(alpha: Data(alpha), width: width, height: height)
            #expect(result.removedComponents == 1)
            #expect(result.removedPixels == 4 * scale * scale)
            fill(20..<22, 20..<22)
            for y in (20 * scale)..<(22 * scale) {
                for x in (20 * scale)..<(22 * scale) { alpha[y * width + x] = 0 }
            }
            #expect(result.alpha == Data(alpha))
            let repeated = try FoodMaskCleaner.clean(alpha: result.alpha, width: width, height: height)
            #expect(repeated.removedComponents == 0)
            #expect(repeated.alpha == result.alpha)
        }
    }

    @Test("蒙版清理保留无主次碎块和空图，并响应取消")
    func foodMaskCleanerHandlesEmptyAndCancellation() async throws {
        for alpha in [Data(), Data(repeating: 0, count: 16), Data(repeating: 255, count: 16),
                      Data([255, 0, 255, 0, 0, 0, 0, 0, 255, 0, 255, 0, 0, 0, 0, 0])] {
            let result = try FoodMaskCleaner.clean(alpha: alpha, width: 4, height: 4)
            #expect(result.alpha == alpha)
            #expect(result.removedComponents == 0)
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try FoodMaskCleaner.clean(alpha: Data(repeating: 255, count: 16), width: 4, height: 4)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("清理输出同步透明图、消散蒙版与范围，关闭开关恢复原结果")
    @MainActor
    func foodMaskCleanupSynchronizesOutputsAndRollback() throws {
        let nativeSize = 128
        var alpha = [UInt8](repeating: 0, count: nativeSize * nativeSize)
        for y in 40..<100 { for x in 30..<90 { alpha[y * nativeSize + x] = 255 } }
        alpha[10 * nativeSize + 10] = 255
        let raw = MobileSAMRawMask(width: nativeSize, height: nativeSize, alpha: Data(alpha), score: 0.9)
        let provider = try #require(CGDataProvider(data: Data(alpha) as CFData))
        let gray = try #require(CGImage(width: nativeSize, height: nativeSize, bitsPerComponent: 8,
            bitsPerPixel: 8, bytesPerRow: nativeSize, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent))
        let maskData = try #require(UIImage(cgImage: gray).pngData())
        for native in [raw, nil] as [MobileSAMRawMask?] {
            let segmentation = MobileSAMSegmentation(mask: maskData,
                pixelSize: PixelSize(width: nativeSize, height: nativeSize), selectedScore: 0.9,
                candidateScores: [0.9], nativeMask: native)
            #expect(try FoodMaskCleanup.apply(to: segmentation, enabled: false) == segmentation)
            let photo = try Self.makePreparedPhoto(width: nativeSize, height: nativeSize)
            let original = try PhotoSubjectBuilder.build(photo: photo, segmentation: segmentation, cleanupEnabled: false)
            let cleaned = try PhotoSubjectBuilder.build(photo: photo, segmentation: segmentation)
            let image = try #require(UIImage(data: cleaned.image)?.cgImage)
            let originalImage = try #require(UIImage(data: original.image)?.cgImage)
            let mask = try #require(UIImage(data: cleaned.mask)?.cgImage)
            // 同时检查上下两侧，防止蒙版转码翻转后把错误位置清空。
            #expect(rgba(image, x: 10, y: 10)[3] == 0)
            #expect(rgba(image, x: 10, y: 117)[3] == 0)
            #expect(rgba(mask, x: 10, y: 10)[0] == 0)
            #expect(rgba(image, x: 60, y: 64)[3] == 255)
            #expect(rgba(mask, x: 60, y: 64)[0] == 255)
            #expect(originalImage.width == image.width)
            #expect(original.mask == segmentation.mask)
            #expect(cleaned.bounds.width < original.bounds.width)
            #expect(cleaned.bounds.height < original.bounds.height)
        }
    }

    @Test("PhotoSubject 复用 Demo 阈值导出，排除低置信度碗壁")
    @MainActor
    func foodSubjectBuilderPreservesSoftAlphaAndBounds() async throws {
        let photo = try Self.makePreparedPhoto(width: 4, height: 3)
        let session = RecordingMobileSAMSession()
        let segmenter = MobileSAMBoxSegmenter(sessionFactory: { session })
        let segmentation = try await segmenter.segment(
            photo,
            box: MobileSAMBox(x0: 0, y0: 0, x1: 4, y1: 3),
            id: UUID(), negativePoints: []
        )

        let subject = try PhotoSubjectBuilder.build(photo: photo, segmentation: segmentation)
        let image = try #require(UIImage(data: subject.image)?.cgImage)
        var alphaValues: [UInt8] = []
        for y in 0..<image.height {
            for x in 0..<image.width {
                alphaValues.append(rgba(image, x: x, y: y)[3])
            }
        }

        #expect(image.width == 4)
        #expect(image.height == 4)
        #expect(alphaValues.contains(0))
        #expect(alphaValues.allSatisfy { $0 == 0 || $0 == 255 })
        #expect((0..<4).allSatisfy { rgba(image, x: $0, y: 0)[3] == 0 })
        #expect(subject.bounds == CGRect(x: 0, y: 0.25, width: 0.75, height: 0.75))
        #expect(subject.outline == nil)
        #expect(subject.instanceMetadata == nil)
    }

    @Test("主体导出保留原生掩码，与 Demo 的缩放顺序一致")
    @MainActor
    func foodSubjectBuilderUsesNativeDemoMaskBeforeScaling() async throws {
        let photo = try Self.makePreparedPhoto(width: 8, height: 6)
        let session = RecordingMobileSAMSession()
        let segmenter = MobileSAMBoxSegmenter(sessionFactory: { session })
        let segmentation = try await segmenter.segment(
            photo,
            box: MobileSAMBox(x0: 0, y0: 0, x1: 8, y1: 6),
            id: UUID(), negativePoints: []
        )
        let nativeMask = try #require(segmentation.nativeMask)
        #expect(nativeMask.width == 4)
        #expect(nativeMask.height == 3)
        let source = try #require(UIImage(data: photo.data)?.cgImage)
        let maskImage = try #require(UIImage(data: segmentation.mask)?.cgImage)
        let reference = SamMask(
            width: nativeMask.width, height: nativeMask.height, logits: nil,
            alpha: nativeMask.alpha, score: nativeMask.score, cgImage: maskImage
        ).extractObject(from: source)
        let expected = try #require(reference)
        let subject = try PhotoSubjectBuilder.build(photo: photo, segmentation: segmentation)
        let actual = try #require(UIImage(data: subject.image)?.cgImage)
        #expect(actual.width == 8 && actual.height == 8)
        for y in 0..<6 {
            for x in 0..<8 {
                #expect(rgba(actual, x: x, y: y + 1) == rgba(expected, x: x, y: y))
            }
        }
    }

    @Test("T06 深模块串联 Vision、LLM、坐标和 MobileSAM")
    @MainActor
    func foodSubjectPipelineProducesCompleteExtraction() async throws {
        let photo = try Self.makePreparedPhoto(width: 4, height: 3)
        let foreground = try Self.makePreparedPhoto(width: 6, height: 3).data
        let candidateGenerator = PipelineForegroundGenerator(candidate: ForegroundCandidate(
            visionSubjectImage: photo.data,
            fullForegroundImage: foreground,
            mask: photo.data,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1)
        ))
        let analyzer = PipelineDishRegionAnalyzer(decision: .platable(DishRegionRectangle(minX: 0, minY: 0, maxX: 4, maxY: 3)))
        let session = RecordingMobileSAMSession()
        let segmenter = MobileSAMBoxSegmenter(sessionFactory: { session })
        let pipeline = FoodSubjectExtractor(
            preparer: StaticPhotoPreparer(photo: photo),
            foregroundGenerator: candidateGenerator,
            regionAnalyzer: analyzer,
            segmenter: segmenter
        )

        let prepared = try await pipeline.prepare(Data([1]))
        let output = try await pipeline.extractFood(from: prepared, id: UUID())

        let subject = try #require(output.subject)
        #expect(output.visionSubjectImage == foreground)
        #expect(output.visionSubjectImage != subject.image)
        #expect(subject.outline == nil)
        #expect(await pipeline.stage == .completed)
        #expect(await candidateGenerator.generateCount == 1)
        #expect(await analyzer.analyzeCount == 1)
        #expect(session.snapshot().boxes == [MobileSAMBox(x0: 0, y0: 0, x1: 4, y1: 3)])
        let diagnostics = try #require(await pipeline.currentCoordinateDiagnostics())
        #expect(diagnostics.llmPoints == [
            .init(x: 0, y: 0), .init(x: 4, y: 0),
            .init(x: 4, y: 3), .init(x: 0, y: 3),
        ])
        #expect(diagnostics.mobileSAMPoints == diagnostics.llmPoints)

        await pipeline.discard()
        #expect(await candidateGenerator.discardCount == 1)
        #expect(await pipeline.stage == .idle)
        #expect(await pipeline.currentCoordinateDiagnostics() == nil)
    }

    @Test("LLM 上传坐标映射回 Demo 原图画布")
    @MainActor
    func foodSubjectPipelineMapsUploadBoxToOriginalResolution() async throws {
        let photo = try Self.makePreparedPhoto(width: 2000, height: 1000)
        let candidateGenerator = PipelineForegroundGenerator(candidate: ForegroundCandidate(
            visionSubjectImage: photo.data,
            fullForegroundImage: photo.data,
            mask: photo.data,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1)
        ))
        let analyzer = PipelineDishRegionAnalyzer(decision: .platable(DishRegionRectangle(minX: 384, minY: 192, maxX: 1152, maxY: 576)))
        let session = RecordingMobileSAMSession()
        let pipeline = FoodSubjectExtractor(
            preparer: StaticPhotoPreparer(photo: photo),
            foregroundGenerator: candidateGenerator, regionAnalyzer: analyzer,
            segmenter: MobileSAMBoxSegmenter(sessionFactory: { session })
        )
        let output = try await pipeline.extractFood(from: photo, id: UUID())
        let diagnostics = try #require(await pipeline.currentCoordinateDiagnostics())
        #expect(diagnostics.llmCanvasSize == PixelSize(width: 1536, height: 768))
        #expect(diagnostics.mobileSAMCanvasSize == photo.pixelSize)
        #expect(session.snapshot().boxes == [MobileSAMBox(x0: 500, y0: 250, x1: 1500, y1: 750)])
        let subject = try #require(output.subject)
        let image = try #require(UIImage(data: subject.image)?.cgImage)
        #expect(image.width == 2000)
        #expect(image.height == 1000)
    }

    @Test("T06 无可摆盘对象或识别失败只交付 Vision 贴纸")
    @MainActor
    func foodSubjectPipelineStopsBeforeSegmentation() async throws {
        let photo = try Self.makePreparedPhoto(width: 4, height: 3)
        let candidate = ForegroundCandidate(
            visionSubjectImage: photo.data,
            fullForegroundImage: photo.data,
            mask: photo.data,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1)
        )

        let noObjectSegmenter = PipelineBoxSegmenter()
        let noObjectPipeline = FoodSubjectExtractor(
            preparer: StaticPhotoPreparer(photo: photo),
            foregroundGenerator: PipelineForegroundGenerator(candidate: candidate),
            regionAnalyzer: PipelineDishRegionAnalyzer(decision: .notPlatable),
            segmenter: noObjectSegmenter
        )
        let noObject = try await noObjectPipeline.extractFood(from: photo, id: UUID())
        #expect(noObject.subject == nil)
        #expect(noObject.visionSticker != nil)
        #expect(await noObjectSegmenter.segmentCount == 0)

        for error in [QiShiAIError.invalidResponse, .emptyResponse, .offline, .timeout, .apiKeyNotConfigured] {
            let segmenter = PipelineBoxSegmenter()
            let pipeline = FoodSubjectExtractor(
                preparer: StaticPhotoPreparer(photo: photo),
                foregroundGenerator: PipelineForegroundGenerator(candidate: candidate),
                regionAnalyzer: PipelineDishRegionAnalyzer(error: error),
                segmenter: segmenter
            )
            let result = try await pipeline.extractFood(from: photo, id: UUID())
            #expect(result.subject == nil)
            #expect(result.visionSticker != nil)
            #expect(await segmenter.segmentCount == 0)
        }

        let cancelledPipeline = FoodSubjectExtractor(
            preparer: StaticPhotoPreparer(photo: photo),
            foregroundGenerator: PipelineForegroundGenerator(candidate: candidate),
            regionAnalyzer: PipelineDishRegionAnalyzer(error: .cancelled),
            segmenter: PipelineBoxSegmenter()
        )
        await #expect(throws: FoodSubjectExtractionError.cancelled) {
            try await cancelledPipeline.extractFood(from: photo, id: UUID())
        }
    }

    @Test("T06 discard 使进行中的流水线失效且不调用下游")
    @MainActor
    func foodSubjectPipelineDiscardRejectsLateCandidate() async throws {
        let photo = try Self.makePreparedPhoto(width: 4, height: 3)
        let candidateGenerator = DelayedPipelineForegroundGenerator(candidate: ForegroundCandidate(
            visionSubjectImage: photo.data,
            fullForegroundImage: photo.data,
            mask: photo.data,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1)
        ))
        let analyzer = PipelineDishRegionAnalyzer(decision: .notPlatable)
        let segmenter = PipelineBoxSegmenter()
        let pipeline = FoodSubjectExtractor(
            preparer: StaticPhotoPreparer(photo: photo),
            foregroundGenerator: candidateGenerator,
            regionAnalyzer: analyzer,
            segmenter: segmenter
        )

        let extraction = Task {
            try await pipeline.extractFood(from: photo, id: UUID())
        }
        while await candidateGenerator.generateCount == 0 {
            await Task.yield()
        }
        await pipeline.discard()

        await #expect(throws: FoodSubjectExtractionError.cancelled) {
            try await extraction.value
        }
        #expect(await analyzer.analyzeCount == 0)
        #expect(await segmenter.segmentCount == 0)
        #expect(await pipeline.stage == .idle)
    }

    @Test("Vision 无主体时不能自动保存")
    @MainActor
    func photoCaptureMapsNotDishFailure() async throws {
        let extractor = FixtureFoodSubjectExtractor(isNotPlatable: true)
        let model = PhotoCaptureViewModel(
            selectionLimit: 1,
            service: FixturePhotoCaptureService(),
            extractor: extractor
        )
        await model.start()
        await model.capture()
        model.previewPresented()
        try await waitForPhotoPhase(model, .extractionFailed)

        #expect(model.extractionFailure != nil)
        #expect(model.result?.subject == nil)
        #expect(model.confirm() == nil)
        await model.close()
    }

    @Test("T07 ViewModel 区分 LLM、坐标、mask 和超时失败")
    @MainActor
    func photoCaptureMapsPipelineFailures() async throws {
        let cases: [(FoodSubjectExtractionError, PhotoCaptureViewModel.ExtractionFailure)] = [
            (.llmUnavailable, .llmUnavailable),
            (.invalidLLMResponse, .invalidLLMResponse),
            (.invalidCoordinates, .invalidCoordinates),
            (.noMask, .noMask),
            (.timeout, .timedOut),
        ]

        for (error, expected) in cases {
            let model = PhotoCaptureViewModel(
                selectionLimit: 1,
                service: FixturePhotoCaptureService(),
                extractor: FailingFoodSubjectExtractor(error: error)
            )
            await model.start()
            await model.capture()
            model.previewPresented()
            try await waitForPhotoPhase(model, .extractionFailed)

            #expect(model.extractionFailure == expected)
            #expect(model.result?.subject == nil)
            await model.close()
        }
    }

    @Test("真实样本可完成 MobileSAM 单框离线分割")
    func mobileSAMRealImageIntegration() async throws {
        let imageURL = try #require(Bundle(for: TestResourceLocator.self).url(forResource: "image", withExtension: "jpg"))
        let original = try Data(contentsOf: imageURL)
        let prepared = try await PhotoSubjectExtractor().preparePhoto(original)
        let box = try MobileSAMCoordinateMapper().map(
            CGRect(x: 300, y: 1100, width: 2500, height: 2300),
            from: PixelSize(width: 3024, height: 4032),
            to: prepared.pixelSize
        )
        let segmenter = MobileSAMBoxSegmenter()
        let result = try await segmenter.segment(prepared, box: box, id: UUID(), negativePoints: [])
        let mask = try #require(UIImage(data: result.mask)?.cgImage)
        #expect(mask.width == prepared.pixelWidth)
        #expect(mask.height == prepared.pixelHeight)
        #expect(result.candidateScores.count == 3)
        #expect(result.selectedScore == result.candidateScores[0])

        let documentsURL = try #require(
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        )
        try result.mask.write(
            to: documentsURL.appendingPathComponent("T05-MobileSAM-mask.png"),
            options: .atomic
        )
    }

    @Test("显式启用时真实 DeepSeek 视觉请求返回严格菜品矩形")
    func deepSeekDishRegionRealSmoke() async throws {
        guard ProcessInfo.processInfo.environment["YOUPU_DEEPSEEK_SMOKE_ENABLED"] == "1" else {
            return
        }
        guard let key = try await KeychainAPIKeyStore().loadAPIKey(), !key.isEmpty else {
            Issue.record("已显式启用 DeepSeek 冒烟测试，但模拟器 Keychain 中没有 API Key")
            return
        }
        let imageURL = try #require(Bundle(for: TestResourceLocator.self).url(forResource: "image", withExtension: "jpg"))
        let original = try Data(contentsOf: imageURL)
        let prepared = try await PhotoSubjectExtractor().preparePhoto(original)
        let visionSubject = try Self.makeForegroundCandidateFixture(from: prepared)
        let client = DeepSeekAIClient(keyStore: InMemoryAPIKeyStore(key: key))
        let decision = try await client.analyzeDishRegion(in: visionSubject)
        let rectangle = try #require(decision.rectangle)
        #expect(rectangle.minX >= 0)
        #expect(rectangle.minY >= 0)
        #expect(rectangle.maxX <= visionSubject.pixelWidth)
        #expect(rectangle.maxY <= visionSubject.pixelHeight)
    }

    private static func makeForegroundCandidateFixture(from photo: PreparedPhoto) throws -> PreparedPhoto {
        guard let source = CGImageSourceCreateWithData(photo.data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PhotoSubjectError.invalidImage
        }
        let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let subjectBounds = CGRect(
            x: extent.width * 0.03,
            y: extent.height * 0.05,
            width: extent.width * 0.94,
            height: extent.height * 0.75
        )
        guard let roundedRectangle = CIFilter(
            name: "CIRoundedRectangleGenerator",
            parameters: [
                "inputExtent": CIVector(cgRect: subjectBounds),
                "inputRadius": min(extent.width, extent.height) * 0.18,
                "inputColor": CIColor.white,
            ]
        )?.outputImage else {
            throw PhotoSubjectError.invalidImage
        }
        let mask = roundedRectangle
            .composited(over: CIImage(color: .black))
            .cropped(to: extent)
        let candidate = try ForegroundCandidateRenderer.render(
            source: image,
            mask: mask,
            bounds: CGRect(x: 0.03, y: 0.20, width: 0.94, height: 0.75)
        )
        return PreparedPhoto(
            data: candidate.visionSubjectImage,
            pixelWidth: photo.pixelWidth,
            pixelHeight: photo.pixelHeight
        )
    }

    @MainActor
    private static func makePreparedPhoto(width: Int, height: Int) throws -> PreparedPhoto {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: width, height: height),
            format: format
        ).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return PreparedPhoto(
            data: try #require(image.pngData()),
            pixelWidth: width,
            pixelHeight: height
        )
    }
}

private extension DishRegionDecision {
    var rectangle: DishRegionRectangle? {
        guard case let .platable(rectangle) = self else { return nil }
        return rectangle
    }
}

private struct StaticPhotoPreparer: PhotoPreparing {
    let photo: PreparedPhoto

    func preparePhoto(_ data: Data) async throws -> PreparedPhoto {
        photo
    }
}

private actor PipelineForegroundGenerator: ForegroundCandidateGenerating {
    let candidate: ForegroundCandidate
    private(set) var generateCount = 0
    private(set) var discardCount = 0

    init(candidate: ForegroundCandidate) {
        self.candidate = candidate
    }

    func generate(from photo: PreparedPhoto, id: UUID) async throws -> ForegroundCandidate {
        generateCount += 1
        return candidate
    }

    func discard() async {
        discardCount += 1
    }
}

private actor DelayedPipelineForegroundGenerator: ForegroundCandidateGenerating {
    private let candidate: ForegroundCandidate
    private(set) var generateCount = 0

    init(candidate: ForegroundCandidate) {
        self.candidate = candidate
    }

    func generate(from photo: PreparedPhoto, id: UUID) async throws -> ForegroundCandidate {
        generateCount += 1
        try? await Task.sleep(for: .milliseconds(50))
        return candidate
    }

    func discard() async {}
}

private actor PipelineDishRegionAnalyzer: DishRegionAnalyzing {
    private let result: Result<DishRegionDecision, QiShiAIError>
    private(set) var analyzeCount = 0

    init(decision: DishRegionDecision) {
        result = .success(decision)
    }

    init(error: QiShiAIError) {
        result = .failure(error)
    }

    func analyzeDishRegion(in photo: PreparedPhoto) async throws -> DishRegionDecision {
        analyzeCount += 1
        return try result.get()
    }
}

private actor PipelineBoxSegmenter: BoxPromptSegmenting {
    private(set) var segmentCount = 0
    private(set) var discardCount = 0

    func segment(
        _ photo: PreparedPhoto,
        box: MobileSAMBox,
        id: UUID, negativePoints: [[Int]]
    ) async throws -> MobileSAMSegmentation {
        segmentCount += 1
        throw MobileSAMSegmentationError.noMask
    }

    func discard() async {
        discardCount += 1
    }
}

private actor FailingFoodSubjectExtractor: FoodSubjectExtracting {
    private let preparer = PhotoSubjectExtractor()
    private let error: FoodSubjectExtractionError

    init(error: FoodSubjectExtractionError) {
        self.error = error
    }

    func prepare(_ originalData: Data) async throws -> PreparedPhoto {
        try await preparer.preparePhoto(originalData)
    }

    func extractFood(from photo: PreparedPhoto, id: UUID) async throws -> FoodSubjectExtraction {
        throw error
    }

    func discard() async {
        await preparer.discard()
    }
}

private actor KeyRecorder {
    private(set) var values: [String] = []
    func record(_ value: String) { values.append(value) }
}

private actor DishRegionOperationRecorder {
    struct Call: Sendable {
        let key: String
        let prompt: String
        let image: Data
        let schema: JSONValue
        let scene: DeepSeekSceneOptions
    }

    private(set) var call: Call?

    func record(
        key: String,
        prompt: String,
        image: Data,
        schema: JSONValue,
        scene: DeepSeekSceneOptions
    ) {
        call = Call(key: key, prompt: prompt, image: image, schema: schema, scene: scene)
    }
}

private final class DishRegionURLProtocolStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class RecordingMobileSAMSession: MobileSAMSessionOperating, @unchecked Sendable {
    struct Snapshot: Sendable {
        let setImageCount: Int
        let predictCount: Int
        let allPointCounts: [Int]
        let points: [(x: CGFloat, y: CGFloat, label: Int)]
        let boxes: [MobileSAMBox]
        let maximumConcurrentPredictions: Int
    }

    private let lock = NSLock()
    private let predictionDelay: TimeInterval
    private let bestAlpha: Data
    private var setImageCount = 0
    private var predictCount = 0
    private var allPointCounts: [Int] = []
    private var points: [(x: CGFloat, y: CGFloat, label: Int)] = []
    private var boxes: [MobileSAMBox] = []
    private var activePredictions = 0
    private var maximumConcurrentPredictions = 0

    init(
        predictionDelay: TimeInterval = 0,
        bestAlpha: Data = Data([0, 64, 255, 0, 128, 255, 0, 64, 255, 0, 0, 0])
    ) {
        self.predictionDelay = predictionDelay
        self.bestAlpha = bestAlpha
    }

    func setImage(_ image: CGImage) {
        lock.withLock { setImageCount += 1 }
    }

    func predict(points: [SamPoint], box: SamBox) -> [MobileSAMRawMask] {
        lock.withLock {
            predictCount += 1
            allPointCounts.append(points.count)
            self.points = points.map { ($0.x, $0.y, $0.label.rawValue) }
            boxes.append(MobileSAMBox(
                x0: Int(box.x0),
                y0: Int(box.y0),
                x1: Int(box.x1),
                y1: Int(box.y1)
            ))
            activePredictions += 1
            maximumConcurrentPredictions = max(maximumConcurrentPredictions, activePredictions)
        }
        if predictionDelay > 0 { Thread.sleep(forTimeInterval: predictionDelay) }
        lock.withLock { activePredictions -= 1 }
        return [
            MobileSAMRawMask(width: 4, height: 3, alpha: bestAlpha, score: 0.91),
            MobileSAMRawMask(width: 4, height: 3, alpha: Data(repeating: 200, count: 12), score: 0.42),
            MobileSAMRawMask(width: 4, height: 3, alpha: Data(repeating: 180, count: 12), score: 0.18),
        ]
    }

    func clear() {}

    func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(
                setImageCount: setImageCount,
                predictCount: predictCount,
                allPointCounts: allPointCounts,
                points: points,
                boxes: boxes,
                maximumConcurrentPredictions: maximumConcurrentPredictions
            )
        }
    }
}

private final class MobileSAMSessionFactoryRecorder: @unchecked Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var storedCreationCount = 0

    nonisolated var creationCount: Int {
        lock.withLock { storedCreationCount }
    }

    nonisolated func makeSession() -> any MobileSAMSessionOperating {
        lock.withLock { storedCreationCount += 1 }
        return RecordingMobileSAMSession()
    }
}

private final class TestResourceLocator: NSObject {}

private actor StaleResponseConnectionTester: AIConnectionTesting {
    private var callCount = 0

    func testConnection() async throws {
        callCount += 1
        let call = callCount
        if call == 1 {
            await Task.detached {
                try? await Task.sleep(for: .milliseconds(80))
            }.value
            throw QiShiAIError.rateLimited
        }
    }
}

private actor RecipeEntryTestGenerator: RecipeDraftGenerating {
    private let responses: [Result<RecipeDraft, QiShiAIError>]
    private let delays: [Duration]
    private(set) var numberOfRequests = 0

    init(
        responses: [Result<RecipeDraft, QiShiAIError>],
        delays: [Duration] = []
    ) {
        self.responses = responses
        self.delays = delays
    }

    func generateDraft(from sourceText: String) async throws -> RecipeDraft {
        let index = min(numberOfRequests, max(responses.count - 1, 0))
        numberOfRequests += 1
        let delay = index < delays.count ? delays[index] : .zero
        if delay > .zero {
            // 故意忽略父任务取消，用来验证 ViewModel 自身会拒绝晚到结果。
            await Task.detached {
                try? await Task.sleep(for: delay)
            }.value
        }
        guard !responses.isEmpty else { throw QiShiAIError.unknown }
        return try responses[index].get()
    }

    func streamDraft(from sourceText: String) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error> {
        let draft = try await generateDraft(from: sourceText)
        return AsyncThrowingStream { continuation in
            continuation.yield(.completed(draft))
            continuation.finish()
        }
    }
}

@MainActor
private final class RecipeRepositoryTestDouble: RecipeRepository {
    private(set) var recipesByID: [UUID: Recipe] = [:]
    private var failsNextSave: Bool
    var failsListRead: Bool

    init(failsFirstSave: Bool = false, failsListRead: Bool = false) {
        failsNextSave = failsFirstSave
        self.failsListRead = failsListRead
    }

    func save(_ recipe: Recipe) throws {
        if failsNextSave {
            failsNextSave = false
            throw RecipeRepositoryError.saveFailed
        }
        recipesByID[recipe.id] = recipe
    }

    func recipe(id: UUID) throws -> Recipe? {
        recipesByID[id]
    }

    func recipes(matching query: RecipeQuery) throws -> [Recipe] {
        if failsListRead { throw RecipeRepositoryError.readFailed }
        let filtered = recipesByID.values.filter { recipe in
            query.category.map { recipe.category == $0 } ?? true
        }
        return filtered.sorted {
            query.sort == .newestFirst ? $0.createdAt > $1.createdAt : $0.createdAt < $1.createdAt
        }
    }

    func storageSummary() throws -> RecipeStorageSummary {
        RecipeStorageSummary(recipeCount: recipesByID.count, databaseBytes: nil)
    }

    func delete(id: UUID) throws {
        recipesByID[id] = nil
    }

    func deleteAll() throws {
        recipesByID.removeAll()
    }
}


@MainActor
private final class PhotoCaptureTestService: PhotoCaptureService {
    var focusPoints: [CGPoint] = []
    func focus(at point: CGPoint) async -> Bool {
        focusPoints.append(point)
        return true
    }

    var usesLivePreview = false
    var startError: PhotoCaptureError?
    var captureError: PhotoCaptureError?
    var suspendCapture = false
    var captureCount = 0
    var captureData: Data?
    var previewData: Data?
    func previewFrame() async -> Data? { previewData }
    var continuation: CheckedContinuation<Data, Error>?
    var zoom = PhotoCameraZoom(factor: 1, range: 1...6)
    var zoomRequests: [CGFloat] = []
    var zoomAtCapture: CGFloat?
    var zoomError: PhotoCaptureError?
    func zoomConfiguration() async -> PhotoCameraZoom { zoom }
    func setZoom(_ factor: CGFloat) async throws -> CGFloat {
        zoomRequests.append(factor)
        if let zoomError { throw zoomError }
        zoom.factor = factor
        return factor
    }
    var suspendsNextStart = false
    var startContinuation: CheckedContinuation<Void, Never>?
    var stopCount = 0
    func start() async throws {
        if let startError { throw startError }
        if suspendsNextStart {
            suspendsNextStart = false
            await withCheckedContinuation { startContinuation = $0 }
        }
    }
    func stop() async { stopCount += 1 }
    var recentPhotosRequests = 0
    func recentPhotos() async -> [Data] {
        recentPhotosRequests += 1
        return await FixturePhotoCaptureService().recentPhotos()
    }
    func capture() async throws -> Data {
        captureCount += 1
        zoomAtCapture = zoom.factor
        if let captureError { throw captureError }
        if suspendCapture {
            return try await withCheckedThrowingContinuation { continuation = $0 }
        }
        if let captureData { return captureData }
        return try await FixturePhotoCaptureService().capture()
    }
}

private actor DelayedPhotoSubjectExtractor: FoodSubjectExtracting {
    private var pending: CheckedContinuation<Void, Never>?
    var isPending: Bool { pending != nil }
    func prepare(_ data: Data) async throws -> PreparedPhoto {
        try await PhotoSubjectExtractor().preparePhoto(data)
    }
    func extractFood(from photo: PreparedPhoto, id: UUID) async throws -> FoodSubjectExtraction {
        await withCheckedContinuation { pending = $0 }
        return try await FixtureFoodSubjectExtractor().extractFood(from: photo, id: id)
    }
    func complete() { pending?.resume(); pending = nil }
    func discard() {}
}

private final class EmptyForegroundRequest: ForegroundRequesting, @unchecked Sendable {
    func perform(handler: VNImageRequestHandler) -> VNInstanceMaskObservation? { nil }
    func cancel() {}
}

private actor ControlledRecipeImageStore: RecipeImageStoring {
    private var saveCount = 0
    private(set) var startedCount = 0
    private(set) var removed: [String] = []
    private var continuations: [Int: CheckedContinuation<String, Never>] = [:]

    func savePhoto(_ result: PhotoCaptureResult) -> RecipePhotoPaths {
        saveCount += 1
        let foreground = "foreground-\(saveCount)"
        return RecipePhotoPaths(original: "original-\(saveCount)", cropped: foreground,
                                sticker: foreground, foreground: foreground)
    }
    func saveSubject(_ data: Data, bounds: CGRect) async -> String {
        startedCount += 1
        let number = startedCount
        return await withCheckedContinuation { continuations[number] = $0 }
    }
    func finish(_ number: Int) { continuations.removeValue(forKey: number)?.resume(returning: "sticker-\(number)") }
    func read(_ path: String) -> Data { Data([1]) }
    func saveComposite(_ data: Data) -> String { "composite" }
    func remove(_ path: String) { removed.append(path) }
}

private actor RecipeImageTestStore: RecipeImageStoring {
    private(set) var removed: [String] = []
    private(set) var saves = 0
    func saveSubject(_ data: Data, bounds: CGRect) -> String { saves += 1; return "/new.png" }
    func savePhoto(_ result: PhotoCaptureResult) -> RecipePhotoPaths {
        saves += 1
        return RecipePhotoPaths(original: "/original.jpg", cropped: "/cropped.png", sticker: "/new.png",
                                food: result.platePlacement == nil ? nil : "/food.png")
    }
    func saveComposite(_ data: Data) -> String { saves += 1; return "/new.png" }
    func read(_ path: String) throws -> Data { throw RecipeImageError.sourceMissing }
    func remove(_ path: String) { removed.append(path) }
}

private actor RecordingPhotoSubjectExtractor: FoodSubjectExtracting {
    private(set) var input: Data?
    func prepare(_ data: Data) async throws -> PreparedPhoto {
        try await PhotoSubjectExtractor().preparePhoto(data)
    }
    func extractFood(from photo: PreparedPhoto, id: UUID) async throws -> FoodSubjectExtraction {
        input = photo.data
        return try await FixtureFoodSubjectExtractor().extractFood(from: photo, id: id)
    }
    func discard() {}
}

private actor PlateComposerTestStub: PlateImageComposing {
    let data: Data
    let fails: Bool
    init(data: Data, fails: Bool = false) { self.data = data; self.fails = fails }
    func compose(_ photo: PhotoCaptureResult, selection: PlateSelection) async throws -> Data {
        try await Task.sleep(for: .milliseconds(40))
        if fails { throw PlateCompositionError.invalidImage }
        return data
    }
}

@MainActor
private final class DeferredRecipeBackgroundActivityManager: RecipeBackgroundActivityManaging {
    private var launch: (@MainActor (RecipeBackgroundExecution) -> Void)?
    private(set) var execution: RecipeBackgroundExecution?
    private(set) var completionResult: Bool?
    private(set) var submittedTitle: String?
    private(set) var submittedSubtitle: String?
    private(set) var presentations: [(title: String, subtitle: String)] = []

    func submit(
        taskID: UUID,
        attempt: Int,
        title: String,
        subtitle: String,
        launch: @escaping @MainActor (RecipeBackgroundExecution) -> Void
    ) throws {
        self.launch = launch
        submittedTitle = title
        submittedSubtitle = subtitle
    }

    func start() {
        let execution = RecipeBackgroundExecution(
            progress: Progress(totalUnitCount: 4),
            completion: { [weak self] success in self?.completionResult = success },
            presentationUpdate: { [weak self] title, subtitle in
                self?.presentations.append((title, subtitle))
            }
        )
        self.execution = execution
        launch?(execution)
        launch = nil
    }

    func expire() {
        execution?.expire()
    }
}

private actor ControlledQueueRecipeGenerator: RecipeDraftGenerating {
    private var continuations: [String: CheckedContinuation<RecipeDraft, Error>] = [:]
    private var startWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private(set) var startedSources: [String] = []
    private(set) var peakConcurrency = 0

    func generateDraft(from sourceText: String) async throws -> RecipeDraft {
        try await withCheckedThrowingContinuation { continuation in
            continuations[sourceText] = continuation
            startedSources.append(sourceText)
            peakConcurrency = max(peakConcurrency, continuations.count)
            let ready = startWaiters.filter { startedSources.count >= $0.0 }
            startWaiters.removeAll { startedSources.count >= $0.0 }
            for waiter in ready { waiter.1.resume() }
        }
    }

    func streamDraft(from sourceText: String) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error> {
        let draft = try await generateDraft(from: sourceText)
        return AsyncThrowingStream { continuation in
            continuation.yield(.completed(draft))
            continuation.finish()
        }
    }

    func waitForStarts(_ count: Int) async {
        if startedSources.count >= count { return }
        await withCheckedContinuation { continuation in
            startWaiters.append((count, continuation))
        }
    }

    func resolve(_ sourceText: String, result: Result<RecipeDraft, Error> = .success(.fixture)) {
        continuations.removeValue(forKey: sourceText)?.resume(with: result)
    }
}

@MainActor
private final class RecipeNotificationTransportStub: RecipeNotificationTransport {
    var isAppActive = false
    var status: UNAuthorizationStatus = .authorized
    var alerts: UNNotificationSetting = .enabled
    var requestCount = 0
    var existing = Set<String>()
    var added: [UNNotificationRequest] = []

    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func alertSetting() async -> UNNotificationSetting { alerts }
    func requestAuthorization() async { requestCount += 1 }
    func contains(identifier: String) async -> Bool { existing.contains(identifier) }
    func add(_ request: UNNotificationRequest) async throws {
        added.append(request)
        existing.insert(request.identifier)
    }
}

extension YouPuTests {
    @Test("整理卡、流式摘要与通知文案具有中英翻译")
    func recipeGenerationLocalizationsExist() throws {
        let keys = [
            "recipeGeneration.home.active", "recipeGeneration.home.unfinished",
            "recipeGeneration.home.continue", "recipeGeneration.home.inProgress",
            "recipeGeneration.home.error.generic", "recipeGeneration.home.error.offline",
            "recipeGeneration.home.error.rateLimited", "recipeGeneration.home.error.timeout",
            "recipeGeneration.notification.unfinished.title", "recipeGeneration.notification.unfinished.body",
            "recipeGeneration.card.discard",
            "recipeGeneration.card.discardConfirmMessage",
            "recipeGeneration.card.discardConfirmTitle",
            "recipeGeneration.card.editSource",
            "recipeGeneration.card.failedTitle",
            "recipeGeneration.card.goToSettings",
            "recipeGeneration.card.moreActions",
            "recipeGeneration.card.organizingTitle",
            "recipeGeneration.card.reason.generic",
            "recipeGeneration.card.reason.interrupted",
            "recipeGeneration.card.reason.notConfigured",
            "recipeGeneration.card.reason.offline",
            "recipeGeneration.card.reason.rateLimited",
            "recipeGeneration.card.reason.serverUnavailable",
            "recipeGeneration.card.reason.timeout",
            "recipeGeneration.card.reason.unauthorized",
            "recipeGeneration.card.reason.validationFailed",
            "recipeGeneration.card.recognizing",
            "recipeGeneration.card.retry",
            "recipeGeneration.card.retryAll",
            "recipeGeneration.stream.cooking",
            "recipeGeneration.stream.ingredients",
            "recipeGeneration.stream.preparation",
            "recipeGeneration.stream.reading",
            "recipeGeneration.stream.validating",
            "recipeLibrary.plate.awaitingCooking",
        ]
        let english = try #require(localizationBundle(named: "en"))
        let chinese = try #require(localizationBundle(named: "zh-Hans"))
        for key in keys {
            #expect(english.localizedString(forKey: key, value: nil, table: nil) != key)
            #expect(chinese.localizedString(forKey: key, value: nil, table: nil) != key)
        }
        for bundle in [english, chinese] {
            for field in ["title", "body"] {
                let unfinished = bundle.localizedString(
                    forKey: "recipeGeneration.notification.unfinished.\(field)", value: nil, table: nil
                )
                let completed = bundle.localizedString(
                    forKey: "recipeGeneration.notification.\(field)", value: nil, table: nil
                )
                #expect(unfinished != completed)
            }
        }
    }

    @Test("通知授权状态、前后台与同次任务去重")
    @MainActor
    func recipeNotificationsRespectAuthorizationAndDeduplicate() async {
        let transport = RecipeNotificationTransportStub()
        let notifier = LocalRecipeCompletionNotifier(transport: transport)
        let id = UUID()
        transport.status = .notDetermined
        await notifier.prepareAuthorization()
        #expect(transport.requestCount == 1)
        transport.status = .denied
        await notifier.notifyRecipeUnfinished(taskID: id, attempt: 1)
        #expect(transport.added.isEmpty)
        transport.status = .provisional
        transport.isAppActive = true
        await notifier.notifyRecipeUnfinished(taskID: id, attempt: 1)
        #expect(transport.added.isEmpty)
        transport.isAppActive = false
        await notifier.notifyRecipeUnfinished(taskID: id, attempt: 1)
        await notifier.notifyRecipeUnfinished(taskID: id, attempt: 1)
        #expect(transport.added.count == 1)
        #expect(transport.added.first?.content.title == String(localized: "recipeGeneration.notification.unfinished.title"))
        #expect(transport.added.first?.content.body == String(localized: "recipeGeneration.notification.unfinished.body"))
        transport.status = .authorized
        transport.alerts = .disabled
        await notifier.notifyRecipeCompleted(name: "番茄炒蛋", taskID: id)
        #expect(transport.added.count == 1)
        transport.alerts = .enabled
        await notifier.notifyRecipeCompleted(name: "番茄炒蛋", taskID: id)
        await notifier.notifyRecipeCompleted(name: "番茄炒蛋", taskID: id)
        #expect(transport.added.count == 2)
        #expect(transport.added.last?.content.body == String(localized: "recipeGeneration.notification.body"))

        let sessionID = UUID()
        await notifier.notifySessionCompleted(recipeCount: 4, sessionID: sessionID)
        await notifier.notifySessionCompleted(recipeCount: 4, sessionID: sessionID)
        #expect(transport.added.count == 3)
        #expect(transport.added.last?.content.body == String(localized: "recipeGeneration.notification.batch.body"))
        transport.isAppActive = true
        await notifier.notifySessionCompleted(recipeCount: 1, sessionID: UUID())
        #expect(transport.added.count == 3)
    }

    @Test("系统过期回调从后台线程进入主 actor 不触发隔离断言")
    @MainActor
    func recipeBackgroundExpirationCallbackHopsToMainActor() async {
        let execution = RecipeBackgroundExecution(
            progress: Progress(totalUnitCount: 4), completion: { _ in }
        )
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            execution.expirationHandler = {
                MainActor.assertIsolated()
                continuation.resume()
            }
            let callback = SystemRecipeBackgroundActivityManager.expirationCallback(for: execution)
            Task.detached { callback() }
        }
    }

    @Test("SwiftData V4 持久化生成任务快照")
    @MainActor
    func recipeGenerationTaskStorePersistsSnapshot() throws {
        let schema = Schema(versionedSchema: RecipeSchemaV4.self)
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration("RecipeGenerationTaskTests", schema: schema, isStoredInMemoryOnly: true)]
        )
        let store = SwiftDataRecipeGenerationTaskStore(container: container)
        let task = RecipeGenerationTaskRecord(request: RecipeGenerationRequestSnapshot(
            sourceText: "测试菜谱原文",
            provider: "DeepSeek",
            modelName: "deepseek-flash",
            promptVersion: "recipe-draft-v21",
            temperature: 0.2,
            maximumOutputTokens: 4_096
        ))

        try store.save(task)

        #expect(try store.task(id: task.id) == task)
        #expect(try store.recoverableTasks() == [task])
    }

    @Test("旧版任务快照缺少会话 ID 仍可解码恢复")
    func recipeGenerationDecodesLegacySnapshotWithoutSessionID() throws {
        let task = RecipeGenerationTaskRecord(request: RecipeGenerationRequestSnapshot(
            sourceText: "旧版原文", provider: "DeepSeek", modelName: "deepseek-flash",
            promptVersion: "recipe-draft-v3", temperature: 0.2, maximumOutputTokens: 4_096
        ))
        let encoded = try JSONEncoder().encode(task)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "sessionID")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(RecipeGenerationTaskRecord.self, from: legacy)
        #expect(decoded.id == task.id)
        #expect(decoded.sessionID == nil)
        #expect(decoded.request.sourceText == "旧版原文")
    }

}

private final class YouPuTestsBundleMarker: NSObject {}

@MainActor
private struct DelayedMealPhotoStore: MealPhotoStoring {
    func delete(id: UUID) throws { throw CocoaError(.fileWriteUnknown) }
    let slowDate: Date
    let yesterdayID = UUID()

    func save(_ photo: PhotoCaptureResult, on date: Date) async throws {}

    func photos(on date: Date, calendar: Calendar) async throws -> [MealPhoto] {
        if calendar.isDate(date, inSameDayAs: slowDate) {
            try await Task.sleep(for: .milliseconds(200))
            return [MealPhoto(id: UUID(), savedAt: date, image: UIImage())]
        }
        return [MealPhoto(id: yesterdayID, savedAt: date, image: UIImage())]
    }
}

private actor MealReplacementRecognizer: ObjectRecognizing {
    private(set) var receivedImage: Data?
    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        receivedImage = image
        return ObjectRecognition(name: "新食物", edible: true, language: language, isPlatable: true,
            subjectPoints: [[100, 100], [900, 100], [900, 900], [100, 900]])
    }
}

private actor RetryObjectRecognizer: ObjectRecognizing {
    private var attempts = 0
    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        attempts += 1
        if attempts == 1 { throw QiShiAIError.offline }
        return ObjectRecognition(name: "苹果", edible: true, category: "食品饮料", confidence: 0.95, categoryCode: "food_drink", language: "zh-CN")
    }
}

private actor DeferredPlatableAnalyzer: ObjectRecognizing {
    private var pending: [CheckedContinuation<ObjectRecognition, Never>] = []
    var count: Int { pending.count }
    private(set) var languages: [String] = []

    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        languages.append(language)
        return await withCheckedContinuation { pending.append($0) }
    }

    func finish(index: Int, decision: DishRegionDecision) {
        switch decision {
        case .notPlatable:
            pending[index].resume(returning: ObjectRecognition(name: "食物", language: "zh-CN", isPlatable: false))
        case .platable(let rectangle):
            pending[index].resume(returning: ObjectRecognition(name: languages[index] == "en-US" ? "Food" : "食物", edible: true, language: languages[index], isPlatable: true,
                subjectPoints: rectangle.orderedPoints.map { [$0.x, $0.y] }))
        }
    }
}

private struct FixedNotPlatableAnalyzer: ObjectRecognizing {
    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        ObjectRecognition(name: "食物", edible: false, language: language, isPlatable: false)
    }
}

private struct FixedMealPlatableRecognizer: ObjectRecognizing {
    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        ObjectRecognition(name: "Food", edible: true, language: language, isPlatable: true,
                          subjectPoints: [[120, 180], [620, 180], [620, 580], [120, 580]])
    }
}

private actor CoordinateRetryRecorder {
    private(set) var count = 0
    let alwaysInvalid: Bool

    init(alwaysInvalid: Bool = false) { self.alwaysInvalid = alwaysInvalid }

    func response() -> Data {
        count += 1
        let coordinates = alwaysInvalid || count < 3 ? "[120,580,620,180]" : "[120,180,620,580]"
        return Data("{\"name\":\"食物\",\"edible\":true,\"is_platable\":true,\"subject_points\":\(coordinates),\"negative_points\":[]}".utf8)
    }
}

private actor ControlledMealAnalysisRecognizer: ObjectRecognizing {
    private(set) var receivedImage: Data?
    private var continuation: AsyncThrowingStream<MealAnalysisEvent, Error>.Continuation?
    private var ready: CheckedContinuation<Void, Never>?

    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        ObjectRecognition(name: "苹果")
    }

    func streamMealAnalysis(in image: Data) async throws -> AsyncThrowingStream<MealAnalysisEvent, Error> {
        receivedImage = image
        let (stream, continuation) = AsyncThrowingStream<MealAnalysisEvent, Error>.makeStream()
        self.continuation = continuation
        ready?.resume()
        ready = nil
        return stream
    }

    func waitUntilReady() async {
        if continuation != nil { return }
        await withCheckedContinuation { ready = $0 }
    }

    func send(content: String) {
        continuation?.yield(.content(content))
    }

    func finish(with result: ObjectRecognition) {
        continuation?.yield(.completed(result))
        continuation?.finish()
    }
}

@MainActor
private final class PagedMealPhotoTestStore: MealPhotoStoring {
    func delete(id: UUID) throws { values.removeAll { $0.id == id } }
    private(set) var values: [MealPhoto]
    private(set) var offsets: [Int] = []

    init(count: Int) {
        values = (0..<count).map { _ in MealPhoto(id: UUID(), savedAt: .now, image: UIImage()) }
    }

    func save(_ photo: PhotoCaptureResult, on date: Date) async throws { }
    func photos(on date: Date, calendar: Calendar) async throws -> [MealPhoto] { values }
    func photoPage(on date: Date, calendar: Calendar, offset: Int, limit: Int) async throws -> MealPhotoPage {
        offsets.append(offset)
        let end = min(offset + limit, values.count)
        return MealPhotoPage(photos: Array(values[offset..<end]), nextOffset: end < values.count ? end : nil)
    }
}

private actor RetryJSONResponses {
    private let values: [String]
    private(set) var count = 0

    init(_ values: [String]) { self.values = values }

    func next() -> String {
        defer { count += 1 }
        return values[min(count, values.count - 1)]
    }
}

extension YouPuTests {
    @Test("食谱食记独立保存图片并在来源删除后保留")
    @MainActor
    func recipeMealKeepsImagesAfterSourceDeletion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageStore = LocalRecipeImageStore(directory: directory)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let data = try #require(image.pngData())
        let sourcePath = try await imageStore.saveComposite(data)
        var recipe = Recipe.fixtureLibrary[0]
        recipe.ingredients[0].emoji = "🍅"
        recipe.imagePath = sourcePath
        recipe.originalImagePath = sourcePath
        recipe.foregroundImagePath = sourcePath
        recipe.foodImagePath = sourcePath
        recipe.croppedImagePath = sourcePath
        recipe.visionStickerImagePath = sourcePath
        let placement = PlatePlacement(foodScale: 1.15, offsetX: 0.12, offsetY: -0.08, plateAngle: 45)
        recipe.vesselID = PlateTemplate.options[0].id
        recipe.platePlacement = placement
        recipe.platableAnalysis = .init(isPlatable: true,
            subjectPoints: [[1, 1], [7, 1], [7, 7], [1, 7]], imageWidth: 8, imageHeight: 8,
            promptVersion: "object-recognition-and-plating-prompt-v1.1.0", name: "食物", language: "zh-CN",
            coordinateSpace: "foreground_pixels_v1", normalizedSubjectPoints: [[125, 125], [875, 125], [875, 875], [125, 875]],
            edible: true, negativePoints: [[500, 800]])
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        let mealStore = try SwiftDataMealPhotoStore(inMemory: true)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), mealStore: mealStore, imageStore: imageStore)
        model.load()
        #expect(await model.addToMealRecord())
        #expect(await model.addToMealRecord())
        let photos = try await mealStore.photos(on: .now, calendar: .current)
        #expect(photos.count == 2)
        let context = try #require(Mirror(reflecting: mealStore).children.first { $0.label == "context" }?.value as? ModelContext)
        let imageDirectory = try #require(Mirror(reflecting: mealStore).children.first { $0.label == "imageDirectory" }?.value as? URL)
        let records = try context.fetch(FetchDescriptor<MealRecord>())
        let expectedRoles: Set<String> = ["display", "original", "foreground", "edible", "crop"]
        #expect(records.count == 2)
        for record in records {
            #expect(Set(record.images.map(\.role)) == expectedRoles)
            #expect(Set(record.images.map(\.fileName)).count == expectedRoles.count)
            for image in record.images {
                #expect(try Data(contentsOf: imageDirectory.appendingPathComponent(image.fileName)) == data)
            }
        }
        try repository.delete(id: recipe.id)
        await imageStore.remove(sourcePath)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(sourcePath).path))
        #expect(try mealStore.snapshot(for: photos[0].id)?.name == recipe.name)
        #expect(try mealStore.snapshot(for: photos[0].id)?.category == recipe.category)
        #expect(try mealStore.snapshot(for: photos[0].id)?.ingredients.first?.emoji == "🍅")
        #expect(try await mealStore.photos(on: .now, calendar: .current).count == 2)
        let mealID = photos[0].id
        let copied = try #require(try mealStore.platingRecord(for: mealID))
        #expect(copied.recognition?.isPlatable == true)
        #expect(copied.recognition?.name == "食物")
        #expect(copied.recognition?.negativePoints == [[500, 800]])
        #expect(copied.recognition?.foregroundCoordinates?.subjectPoints == recipe.platableAnalysis?.subjectPoints)
        #expect(copied.recognition?.subjectPoints == recipe.platableAnalysis?.normalizedSubjectPoints)
        #expect(copied.vesselID == recipe.vesselID)
        #expect(copied.placement == placement)
        let savedRecord = try #require(records.first { $0.id == mealID })
        let copiedForeground = try #require(savedRecord.images.first { $0.role == "foreground" })
        #expect(copied.foregroundID == copiedForeground.id)
        #expect(savedRecord.recognitions.first { $0.kind == "mealPhotoPlating" }?.promptVersion == recipe.platableAnalysis?.promptVersion)
        let recognizer = MealReplacementRecognizer()
        let archive = MealArchiveViewModel(store: mealStore, recognizer: recognizer)
        archive.startPlatingRecognition(id: mealID)
        #expect(archive.platingRecords[mealID]?.recognition?.isPlatable == true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await recognizer.receivedImage == nil)
        let (_, _, selection) = try #require(try await archive.loadSavedPlating(id: mealID))
        #expect(selection.template.id == recipe.vesselID)
        #expect(selection.placement == placement)
        let deletedFiles = try #require(records.first { $0.id == photos[0].id }).images.map(\.fileName)
        let remainingFiles = try #require(records.first { $0.id == photos[1].id }).images.map(\.fileName)
        try mealStore.delete(id: photos[0].id)
        #expect(deletedFiles.allSatisfy { !FileManager.default.fileExists(atPath: imageDirectory.appendingPathComponent($0).path) })
        #expect(remainingFiles.allSatisfy { FileManager.default.fileExists(atPath: imageDirectory.appendingPathComponent($0).path) })
        #expect(try await mealStore.photos(on: .now, calendar: .current).count == 1)
    }
}

extension YouPuTests {
    @Test("食谱无图或展示图损坏时仍显示食记")
    @MainActor
    func recipeMealRemainsVisibleWithoutReadableImage() async throws {
        let mealStore = try SwiftDataMealPhotoStore(inMemory: true)
        let snapshot = MealSnapshot(name: "无图食谱", source: .recipe, ingredients: [],
            recipeServingsText: nil, recipeEstimatedPeople: nil, consumedAmountText: nil,
            consumedMultiplier: nil, sourceRecipeID: UUID(), sourceRecipeName: "无图食谱", sourceRecipeUpdatedAt: nil)
        try await mealStore.saveRecipe(snapshot: snapshot, images: [:], on: .now, platingPayload: nil, promptVersion: nil)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        try await mealStore.saveRecipe(snapshot: snapshot, images: ["display": try #require(image.pngData())],
                                       on: .now, platingPayload: nil, promptVersion: nil)
        let context = try #require(Mirror(reflecting: mealStore).children.first { $0.label == "context" }?.value as? ModelContext)
        let imageDirectory = try #require(Mirror(reflecting: mealStore).children.first { $0.label == "imageDirectory" }?.value as? URL)
        let records = try context.fetch(FetchDescriptor<MealRecord>())
        let display = try #require(records.flatMap(\.images).first { $0.role == "display" })
        try Data("corrupt".utf8).write(to: imageDirectory.appendingPathComponent(display.fileName))
        let photos = try await mealStore.photos(on: .now, calendar: .current)
        #expect(photos.count == 2)
        #expect(photos.allSatisfy { $0.name == "无图食谱" && $0.image.size != .zero })
        let recipeID = try #require(snapshot.sourceRecipeID)
        let assetName = RecipeOrganizingPlateCatalog.assetName(for: recipeID)
        let plate = try #require(UIImage(named: assetName)?.cgImage)
        let sticker = try DieCutStickerRenderer.renderTightlyTrimmedSticker(plate, appearance: .foodDieCut)
        let placeholder = try #require(UIImage(cgImage: sticker).pngData())
        for photo in photos {
            #expect(photo.image.pngData() == placeholder)
        }
    }
}

struct AIModelTransportDecouplingTests {
    private struct MockBFFTransport: AIModelTransporting {
        let reply: String

        func metadata(for scene: AITaskScene) -> AIModelMetadata {
            AIModelMetadata(provider: "QiShiBFF", modelName: "bff-proxy-v1")
        }

        func generateText(
            instructions: String,
            input: String,
            schema: JSONValue?,
            scene: AITaskScene
        ) async throws -> AITextGenerationResponse {
            AITextGenerationResponse(text: reply, metadata: metadata(for: scene))
        }
    }

    @Test("业务用例通过 AIModelTransporting 可无缝切换至未来 BFF 传输实现")
    func mealEditUseCaseWorksWithPluggableBFFTransport() async throws {
        let foodID = UUID()
        let snapshot = MealNutritionSnapshot(
            name: "米饭套餐",
            foods: [
                .init(
                    id: foodID, name: "白米饭", category: "grains_tubers", emoji: "🍚",
                    quantityText: "1碗", estimatedGrams: 200, estimatedEatenGrams: 200,
                    eaten: true, isDeleted: false, ingredients: [],
                    nutrition: .init(energyKcal: 232, proteinG: 5, fatG: 0.6, carbsG: 52, fiberG: 0.6),
                    assumption: nil
                )
            ],
            summary: "一碗白米饭。"
        )
        var updated = snapshot
        updated.foods[0].quantityText = "半碗"
        updated.foods[0].estimatedEatenGrams = 100
        updated.foods[0].nutrition = .init(energyKcal: 116, proteinG: 2.5, fatG: 0.3, carbsG: 26, fiberG: 0.3)
        let editResult = MealEditResult(
            snapshot: updated,
            changes: [.init(foodID: foodID, ingredientID: nil, before: "1碗", after: "半碗", displayText: "白米饭改为半碗")],
            unresolved: [],
            summary: "已按半碗米饭重新计算营养。"
        )
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let rawReply = String(decoding: try encoder.encode(editResult), as: UTF8.self)

        let client = MealEditClient(transport: MockBFFTransport(reply: rawReply))
        let response = try await client.editMeal(snapshot: snapshot, message: "米饭只吃了一半")
        #expect(response.provider == "QiShiBFF")
        #expect(response.modelName == "bff-proxy-v1")
        #expect(response.result.snapshot?.foods.first?.estimatedEatenGrams == 100)
    }

    @Test("DeepSeekModelTransport 在未配置 Key 时返回 apiKeyNotConfigured")
    func deepSeekTransportRequiresConfiguredKey() async {
        let transport = DeepSeekModelTransport(keyStore: InMemoryAPIKeyStore())
        #expect(transport.metadata(for: .recipeDraft).provider == "DeepSeek")
        await #expect(throws: QiShiAIError.apiKeyNotConfigured) {
            _ = try await transport.generateText(instructions: "test", input: "test", schema: nil, scene: .mealEdit)
        }
    }
}

struct CollapsingNavigationScrollTests {
    @Test("顶部导航在同方向滚动 200 点后吸附到终点")
    func snapsAtScrollThreshold() {
        let tracking = QiShiCollapsingScrollTracking()
        let height = QiShiSectionHeaderLayout.height
        tracking.isUserScrolling = true
        for offset in 1..<200 {
            #expect(tracking.record(previous: CGFloat(offset - 1), offset: CGFloat(offset), collapseDistance: 0) == 0)
        }
        #expect(tracking.record(previous: 199, offset: 200, collapseDistance: 0) == height)

        tracking.isUserScrolling = false
        #expect(tracking.record(previous: 200, offset: 200, collapseDistance: height) == height)

        tracking.isUserScrolling = true
        #expect(tracking.record(previous: 200, offset: 1, collapseDistance: height) == height)
        #expect(tracking.record(previous: 1, offset: 0, collapseDistance: height) == 0)
    }

    @Test("程序滚动不触发顶部导航")
    func programmaticScroll() {
        let tracking = QiShiCollapsingScrollTracking()
        let height = QiShiSectionHeaderLayout.height
        tracking.isUserScrolling = true
        #expect(tracking.record(previous: 400, offset: 300, collapseDistance: height) == height)

        tracking.resetForContentChange()
        #expect(tracking.record(previous: 300, offset: 52, collapseDistance: height) == height)
        #expect(tracking.offset == 52)

        tracking.isUserScrolling = true
        #expect(tracking.applyMovement(-100, collapseDistance: height) == height)
        #expect(tracking.applyMovement(-100, collapseDistance: height) == 0)
    }
}

struct ImagePipelineTests {
    @Test("大图按目标像素档位降采样并命中缓存，失效后重新读取")
    func downsamplesCachesAndInvalidates() async throws {
        let pipeline = QiShiImagePipeline()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 1200), format: format).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 1200))
        }
        try #require(large.pngData()).write(to: url)

        #expect(pipeline.cachedImage(for: url, maxPixelDimension: 300) == nil)
        let first = try #require(await pipeline.load(url: url, maxPixelDimension: 300))
        let cg = try #require(first.image.cgImage)
        #expect(max(cg.width, cg.height) <= 320)
        #expect(first.originalPixelSize == CGSize(width: 1600, height: 1200))

        // 相近尺寸落入同一 320px 档位，同步命中缓存。
        let cached = try #require(pipeline.cachedImage(for: url, maxPixelDimension: 260))
        #expect(cached.image === first.image)

        pipeline.invalidate(url: url)
        #expect(pipeline.cachedImage(for: url, maxPixelDimension: 300) == nil)
    }

    @Test("摆盘透明图降采样后仍保留精确盘面缩放比例")
    @MainActor
    func preservesPlateReferenceRatioAfterDownsampling() async throws {
        let pipeline = QiShiImagePipeline()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plate-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let canvasSide: CGFloat = 1400
        let image = UIGraphicsImageRenderer(size: CGSize(width: canvasSide, height: canvasSide), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 200, y: 200, width: 1000, height: 1000))
        }
        let png = try #require(image.pngData())
        try png.write(to: url)

        let decoded = try #require(await pipeline.load(url: url, maxPixelDimension: 600))
        let downsampledCG = try #require(decoded.image.cgImage)
        #expect(max(downsampledCG.width, downsampledCG.height) <= 640)
        #expect(decoded.hasAlpha)

        let container = CGSize(width: 200, height: 200)
        let directSize = LocalImageView.transparentImageSize(image: image, imageData: png, fitting: container)
        let pipelineSize = LocalImageView.transparentImageSize(decoded: decoded, fitting: container)
        #expect(abs(directSize.width - pipelineSize.width) < 0.5)
        #expect(abs(directSize.height - pipelineSize.height) < 0.5)
    }
}

struct RootRenderIsolationTests {
    @Test("倒计时在无活跃截止点或宽限期结束后自动释放定时唤醒状态")
    @MainActor
    func countdownStorePrunesExpiredDeadlines() {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)

        #expect(!store.hasScheduledDeadlines)
        store.toggle("step-1", duration: 10, label: "焖煮", at: start)
        #expect(store.hasScheduledDeadlines)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(5)) != nil)

        // 5 秒展示宽限期内不清理
        store.pruneExpiredDeadlines(at: start.addingTimeInterval(14))
        #expect(store.hasScheduledDeadlines)

        // 超过 5 秒宽限期后清理 deadline，允许底部胶囊卸载 1 秒 TimelineView
        store.pruneExpiredDeadlines(at: start.addingTimeInterval(15))
        #expect(!store.hasScheduledDeadlines)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(15)) == nil)
    }

    @Test("RootChromeState 独立维护各栏目折叠状态与阅读字号切换")
    @MainActor
    func chromeStateTracksPerSectionValuesAndReadingSize() {
        let state = RootChromeState()
        let binding = state.collapseDistanceBinding(for: .home)
        binding.wrappedValue = 36
        #expect(state.collapseDistance(for: .home) == 36)
        #expect(state.collapseDistance(for: .calendar) == 0)

        state.setPinnedTop(88, for: .calendar)
        #expect(state.pinnedTop(for: .calendar) == 88)
        #expect(state.pinnedTop(for: .home) == nil)

        #expect(state.readingSize == .standard)
        #expect(state.cycleReadingSize())
        #expect(state.readingSize == .larger)
        #expect(state.cycleReadingSize())
        #expect(state.readingSize == .largest)
        #expect(state.cycleReadingSize())
        #expect(state.readingSize == .larger)
        #expect(state.cycleReadingSize())
        #expect(state.readingSize == .standard)
    }
}

struct MobileSAMMemoryGuardTests {
    @Test("收到系统内存告警或退入后台后卸载 MobileSAM 会话，再次使用时自动重新开辟")
    @MainActor
    func unloadsOnMemoryWarningAndBackgroundThenRecreates() async throws {
        let recorder = MobileSAMSessionFactoryRecorder()
        let segmenter = MobileSAMBoxSegmenter(idleUnloadTimeout: nil, sessionFactory: { recorder.makeSession() })

        try await segmenter.warmUp()
        #expect(recorder.creationCount == 1)

        // 模拟 iOS 系统发送内存告警通知
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        // 等待串行推理队列执行卸载后再次预热，应重新创建会话
        try await Task.sleep(for: .milliseconds(50))
        try await segmenter.warmUp()
        #expect(recorder.creationCount == 2)

        // 模拟 App 退入后台
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        try await segmenter.warmUp()
        #expect(recorder.creationCount == 3)
    }

    @Test("闲置超时后自动释放 MobileSAM 会话，下次调用透明重建")
    @MainActor
    func unloadsAfterIdleTimeoutAndRecreatesOnDemand() async throws {
        let recorder = MobileSAMSessionFactoryRecorder()
        let segmenter = MobileSAMBoxSegmenter(idleUnloadTimeout: 0.08, sessionFactory: { recorder.makeSession() })

        try await segmenter.warmUp()
        #expect(recorder.creationCount == 1)

        // 超过闲置阈值后自动卸载
        try await Task.sleep(for: .milliseconds(160))
        try await segmenter.warmUp()
        #expect(recorder.creationCount == 2)
    }
}

struct RecipeBackgroundPersistenceTests {
    @Test("V6 索引表在后台 @ModelActor 上完成数据库层分类过滤、排序与统计")
    @MainActor
    func backgroundActorFiltersAndSortsAtDatabaseLayer() async throws {
        let schema = Schema(versionedSchema: RecipeSchemaV6.self)
        let config = ModelConfiguration("V6IndexTest-\(UUID().uuidString)", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, migrationPlan: RecipeMigrationPlan.self, configurations: [config])
        let repository = try SwiftDataRecipeRepository(container: container, prefersAsyncQueries: true)

        let olderMeat = Recipe(name: "红烧肉", category: "meat", createdAt: Date(timeIntervalSince1970: 100))
        let newerMeat = Recipe(name: "葱爆牛肉", category: "meat", createdAt: Date(timeIntervalSince1970: 200))
        let soup = Recipe(name: "番茄蛋汤", category: "soups", createdAt: Date(timeIntervalSince1970: 150))

        try repository.save(olderMeat)
        try repository.save(newerMeat)
        try repository.save(soup)

        let snapshot = try await repository.fetchLibrarySnapshotAsync(category: "meat", sort: .newestFirst)
        #expect(snapshot.totalRecipeCount == 3)
        #expect(snapshot.categoryCounts["meat"] == 2)
        #expect(snapshot.categoryCounts["soups"] == 1)
        #expect(snapshot.recipes.map(\.id) == [newerMeat.id, olderMeat.id])

        // 验证 ViewModel 异步加载链路
        let library = RecipeLibraryViewModel(repository: repository)
        library.selectedCategory = "meat"
        await library.loadAsync()
        #expect(library.phase == .content)
        #expect(library.totalRecipeCount == 3)
        #expect(library.recipes.map(\.id) == [newerMeat.id, olderMeat.id])

        let detail = RecipeDetailViewModel(
            recipeID: newerMeat.id,
            repository: repository,
            cookingListRepository: InMemoryCookingListRepository()
        )
        await detail.loadAsync()
        #expect(detail.phase == .content)
        #expect(detail.recipe?.name == "葱爆牛肉")
    }

    @Test("V5 老数据库轻量迁移到 V6 后后台自动回填索引表")
    @MainActor
    func migratesFromV5ToV6AndBackfillsIndex() async throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("recipe-v5-to-v6-\(UUID().uuidString).store")
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
            }
        }

        let meat = Recipe(name: "回锅肉", category: "meat", createdAt: Date(timeIntervalSince1970: 300))
        let veggie = Recipe(name: "清炒时蔬", category: "vegetables", createdAt: Date(timeIntervalSince1970: 400))

        // 先用 V5 Schema 写入老数据（无索引表）
        do {
            let v5Schema = Schema(versionedSchema: RecipeSchemaV5.self)
            let v5Config = ModelConfiguration("V5ToV6", schema: v5Schema, url: storeURL, cloudKitDatabase: .none)
            let v5Container = try ModelContainer(for: v5Schema, migrationPlan: RecipeMigrationPlan.self, configurations: [v5Config])
            let v5Repo = try SwiftDataRecipeRepository(container: v5Container)
            try v5Repo.save(meat)
            try v5Repo.save(veggie)
        }

        // 用 V6 Schema 打开并走后台 @ModelActor 查询，应自动回填索引并准确过滤
        let v6Schema = Schema(versionedSchema: RecipeSchemaV6.self)
        let v6Config = ModelConfiguration("V5ToV6", schema: v6Schema, url: storeURL, cloudKitDatabase: .none)
        let v6Container = try ModelContainer(for: v6Schema, migrationPlan: RecipeMigrationPlan.self, configurations: [v6Config])
        let v6Repo = try SwiftDataRecipeRepository(container: v6Container, storeURL: storeURL, prefersAsyncQueries: true)

        let snapshot = try await v6Repo.fetchLibrarySnapshotAsync(category: "vegetables", sort: .newestFirst)
        #expect(snapshot.totalRecipeCount == 2)
        #expect(snapshot.categoryCounts == ["meat": 1, "vegetables": 1])
        #expect(snapshot.recipes.map(\.id) == [veggie.id])

        // 确认索引表已持久化回填
        let indexCount = try ModelContext(v6Container).fetchCount(FetchDescriptor<RecipeIndexPersistentModel>())
        #expect(indexCount == 2)
    }

    @Test("食谱详情顶图下拉微放、渐显顶栏与器皿色值解析满足边界约束")
    func recipeDetailHeroMetricsClampingAndHexParsing() {
        #expect(RecipeDetailHeroMetrics.pullScale(overscroll: 0, reduceMotion: false) == 1)
        #expect(RecipeDetailHeroMetrics.pullScale(overscroll: -20, reduceMotion: false) == 1)
        #expect(RecipeDetailHeroMetrics.pullScale(overscroll: 45, reduceMotion: false) == 1.05)
        #expect(RecipeDetailHeroMetrics.pullScale(overscroll: 200, reduceMotion: false) == 1.10)
        #expect(RecipeDetailHeroMetrics.pullScale(overscroll: 45, reduceMotion: true) == 1)

        #expect(RecipeDetailHeroMetrics.pullRotationDegrees(overscroll: 0, reduceMotion: false) == 0)
        #expect(abs(RecipeDetailHeroMetrics.pullRotationDegrees(overscroll: 100, reduceMotion: false) - (-3.5)) < 0.0001)
        #expect(abs(RecipeDetailHeroMetrics.pullRotationDegrees(overscroll: 1000, reduceMotion: false) - (-4.5)) < 0.0001)
        #expect(RecipeDetailHeroMetrics.pullRotationDegrees(overscroll: 100, reduceMotion: true) == 0)

        #expect(RecipeDetailHeroMetrics.navigationRevealProgress(titleMinY: 40) == 0)
        #expect(RecipeDetailHeroMetrics.navigationRevealProgress(titleMinY: 28) == 0)
        #expect(RecipeDetailHeroMetrics.navigationRevealProgress(titleMinY: 8) == 0.5)
        #expect(RecipeDetailHeroMetrics.navigationRevealProgress(titleMinY: -12) == 1)
        #expect(RecipeDetailHeroMetrics.navigationRevealProgress(titleMinY: -100) == 1)

        #expect(RecipeDetailHeroMetrics.retreatProgress(scrollDown: -10, heroHeight: 400) == 0)
        #expect(RecipeDetailHeroMetrics.retreatProgress(scrollDown: 200, heroHeight: 400) == 0.5)
        #expect(RecipeDetailHeroMetrics.retreatProgress(scrollDown: 800, heroHeight: 400) == 1)

        #expect(RecipeDetailHeroMetrics.hexColor("#DCE8F3") != nil)
        #expect(RecipeDetailHeroMetrics.hexColor("FFF1E8") != nil)
        #expect(RecipeDetailHeroMetrics.hexColor("#ZZZ") == nil)
        #expect(RecipeDetailHeroMetrics.hexColor(nil) == nil)
    }
}

@Suite("入谱原文规则与流式解析")
struct RecipeStreamProgressTests {
    @Test("分片扫描保留完整中文和转义字符")
    func parsesSplitJSON() {
        var parser = RecipeStreamProgressParser()
        #expect(parser.snapshot.progressAnchor == 0.20)
        #expect(parser.feed(#"{"na"#).progressAnchor == 0.48)
        #expect(parser.feed(#"me":"葱爆\"#).resolvedName == nil)
        let named = parser.feed(#""牛肉\"","#)
        #expect(named.resolvedName == "葱爆\"牛肉\"")
        #expect(named.progressAnchor == 0.62)

        let ingredients = parser.feed(#""ingredients":[{"name":"牛肉"},{"name":"大葱"},{"name":"牛肉"}],"preparation":[{"step":"切"#)
        #expect(ingredients.ingredients == ["牛肉", "大葱"])
        #expect(ingredients.summaryText == "识别食材：牛肉、大葱…")
        #expect(ingredients.progressAnchor == 0.76)

        let preparation = parser.feed(#"葱"}],"steps":[{"order":1,"step":"#)
        #expect(preparation.currentPreparationStep == "切葱")
        #expect(preparation.summaryText == "整理备菜：切葱")
        #expect(preparation.progressAnchor == 0.88)
        let cooking = parser.feed(#""爆炒"}]"#)
        #expect(cooking.currentCookingStep == "爆炒")
        #expect(cooking.summaryText == "整理步骤：爆炒")
        #expect(parser.feed("}").summaryText == "正在校验用量与步骤顺序…")
    }

    @Test("字段乱序时锚点单调递增，重置后丢弃旧分片")
    func resetsAndKeepsProgressMonotonic() {
        var parser = RecipeStreamProgressParser()
        #expect(parser.feed(#"{"steps":[{"step":"翻炒"}],"equipment":[{"name":"铁锅"}],"name":"#).progressAnchor == 0.88)
        let lateName = parser.feed(#""\u7092蛋","ingredients":[{"name":"鸡蛋"}],"tips":["未结束"#)
        #expect(lateName.progressAnchor == 0.88)
        #expect(lateName.resolvedName == "炒蛋")
        #expect(lateName.ingredients == ["鸡蛋"])
        parser.reset()
        #expect(parser.snapshot == RecipeStreamProgressSnapshot())
        #expect(parser.feed(#"{"name":"新菜"}"#).resolvedName == "新菜")
    }

    @Test("原文校验保留完整内容并检查长度边界")
    func recipeSourceValidationBoundaries() {
        let maximum = String(repeating: "菜", count: 3_500)
        #expect(RecipeSourceValidation.validate(" \n\t ") == .empty)
        #expect(RecipeSourceValidation.validate(" 红烧 ") == .tooShort(length: 2))
        #expect(RecipeSourceValidation.validate(" 红烧肉\n") == .valid("红烧肉"))
        #expect(RecipeSourceValidation.warningThreshold == 3_150)
        #expect(RecipeSourceValidation.validate(maximum) == .valid(maximum))
        #expect(RecipeSourceValidation.validate(maximum + "菜") == .tooLong(length: 3_501))
        #expect(RecipeSourceValidation.normalizedForSubmission("  红烧肉\n  小火慢炖 ") == "红烧肉\n  小火慢炖")
        #expect(RecipeSourceValidation.normalizedForDeduplication("  红烧肉\n\t　小火慢炖 ") == "红烧肉 小火慢炖")
    }

    @Test("活页页脚提供完整中英文文案")
    func recipeEntryFooterLocalizations() throws {
        let enURL = try #require(Bundle.main.url(forResource: "en", withExtension: "lproj"))
        let zhURL = try #require(Bundle.main.url(forResource: "zh-Hans", withExtension: "lproj"))
        let en = try #require(Bundle(url: enURL))
        let zh = try #require(Bundle(url: zhURL))
        let entries = [
            ("recipeEntry.footer.paste", "粘贴", "Paste"),
            ("recipeEntry.footer.clear", "清空", "Clear"),
            ("recipeEntry.footer.undo", "撤销", "Undo"),
            ("recipeEntry.footer.dismissKeyboard", "收起键盘", "Dismiss Keyboard"),
            ("recipeEntry.footer.clipboardEmpty", "剪贴板暂无文字", "Clipboard is empty"),
            ("recipeEntry.footer.tooShort", "再多写几个字吧（至少 3 字）", "Add a bit more (at least 3 characters)"),
            ("recipeEntry.footer.tooLong", "内容偏长，精简至 3,500 字内更准", "Keep within 3,500 characters for best results"),
            ("recipeEntry.footer.duplicateActive", "这份菜谱已在整理中", "Already organizing this recipe"),
            ("recipeEntry.footer.duplicateFailed", "已有相同原文待重试", "Same recipe is waiting to retry"),
        ]
        for (key, chinese, english) in entries {
            #expect(zh.localizedString(forKey: key, value: nil, table: nil) == chinese)
            #expect(en.localizedString(forKey: key, value: nil, table: nil) == english)
        }
    }

}

