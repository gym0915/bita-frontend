/**
 * [INPUT]: 依赖食谱编辑、详情状态、内存仓库和墨晕阶段。
 * [OUTPUT]: 验证用量、摆盘展示图与首帧缓存、墨晕时钟。
 * [POS]: 覆盖食谱编辑和整理卡动画计算。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Testing
import XCTest
import UIKit
@testable import Bita

final class RecipeEditingTests: XCTestCase {
    func testQuantityValidationAndFormat() throws {
        XCTAssertEqual(try RecipeEditing.normalizedQuantity(1.2), 1.2)
        XCTAssertThrowsError(try RecipeEditing.normalizedQuantity(1.26))
        XCTAssertThrowsError(try RecipeEditing.normalizedQuantity(0))
        XCTAssertEqual(RecipeEditQuantity.format(200), "200")
        XCTAssertEqual(RecipeEditQuantity.format(2.5), "2.5")
    }

    func testEditOneUseKeepsUnitModifierAndAnchor() throws {
        let ingredient = Recipe.Ingredient(name: "蛋", isEstimated: true, uses: [
            .init(at: "准备", quantityValue: 1, unit: "颗", anchor: "蛋", quantityModifier: "小"),
            .init(at: "准备", quantityValue: 2, unit: "颗", anchor: "蛋"),
            .init(at: "制作", quantityValue: 3, unit: "颗", anchor: nil)
        ])
        let recipe = Recipe(name: "菜", ingredients: [ingredient], preparation: [.init(step: "准备", details: "蛋")], steps: [.init(step: "制作", details: "煮")])
        let edited = try RecipeEditing.editUse(recipe, ingredientID: ingredient.id, useIndex: 0, quantity: 1.5)
        XCTAssertFalse(edited.ingredients[0].isEstimated)
        XCTAssertEqual(edited.ingredients[0].uses[0].quantityValue, 1.5)
        XCTAssertEqual(edited.ingredients[0].uses[0].unit, "颗")
        XCTAssertEqual(edited.ingredients[0].uses[0].quantityModifier, "小")
        XCTAssertEqual(edited.ingredients[0].uses[0].anchor, "蛋")
        XCTAssertEqual(Array(edited.ingredients[0].uses.dropFirst()), Array(ingredient.uses.dropFirst()))
        XCTAssertThrowsError(try RecipeEditing.editUse(recipe, ingredientID: ingredient.id, useIndex: 0, quantity: 0))
        let usages = edited.ingredientUsages(forStep: "准备")
        XCTAssertEqual(usages.map(\.useIndex), [0, 1])
        XCTAssertEqual(RecipeDisplayFormat.ingredientAmount(edited.ingredients[0], locale: Locale(identifier: "zh_CN")), "1.5 小颗 + 5 颗")
        let presentation = RecipeStepPresentation(details: "蛋", usages: usages, timers: [], locale: Locale(identifier: "zh_CN"))
        XCTAssertEqual(presentation.segments.compactMap(\.usage).map(\.useIndex), [0, 1])
        XCTAssertTrue(presentation.segments.contains { $0.text.contains("小颗") })
        let fallback = edited.ingredientUsages(forStep: "制作")
        XCTAssertEqual(RecipeStepPresentation(details: "煮", usages: fallback, timers: [], locale: Locale(identifier: "zh_CN")).unanchoredUsages.first?.useIndex, 2)
    }
}

@MainActor
final class RecipeDetailEditingTests: XCTestCase {
    func testSaveKeepsLatestFieldsAndCookingSnapshot() throws {
        let ingredient = Recipe.Ingredient(name: "盐", uses: [.init(at: "准备", quantityValue: 1, unit: "g", anchor: nil)])
        let recipe = Recipe(name: "菜", ingredients: [ingredient], preparation: [.init(step: "准备", details: "")])
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        let cookingList = InMemoryCookingListRepository()
        _ = try cookingList.addRecipe(id: recipe.id, from: repository)
        let snapshot = try cookingList.load()
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository, cookingListRepository: cookingList)
        model.load()
        var latest = recipe
        latest.imagePath = "new-image"
        try repository.save(latest)
        XCTAssertTrue(model.saveIngredientUse(ingredientID: ingredient.id, useIndex: 0, quantity: 2.5))
        XCTAssertEqual(model.recipe?.imagePath, "new-image")
        XCTAssertEqual(try repository.recipe(id: recipe.id)?.ingredients[0].uses[0].quantityValue, 2.5)
        XCTAssertEqual(try repository.recipe(id: recipe.id)?.ingredients[0].uses[0].unit, "g")
        XCTAssertEqual(try cookingList.load(), snapshot)
    }

    func testSaveFailureKeepsRecipe() {
        let ingredient = Recipe.Ingredient(name: "盐", uses: [.init(at: "准备", quantityValue: 1, unit: "g", anchor: nil)])
        let recipe = Recipe(name: "菜", ingredients: [ingredient], preparation: [.init(step: "准备", details: "")])
        let repository = InMemoryRecipeRepository(recipes: [recipe], saveError: .saveFailed)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository, cookingListRepository: InMemoryCookingListRepository())
        model.load()
        XCTAssertFalse(model.saveIngredientUse(ingredientID: ingredient.id, useIndex: 0, quantity: 2))
        XCTAssertEqual(model.recipe, recipe)
        XCTAssertNotNil(model.saveError)
    }
}

@MainActor
struct RecipeDetailMediaEditingTests {
    @Test("离线摆盘保存新展示图并保留可食图和贴纸")
    func placementEditReplacesDisplay() async throws {
        let directory = RecipeImageReference.defaultDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let foodPath = "\(UUID().uuidString).png"
        let displayPath = "\(UUID().uuidString).png"
        let food = try #require(testComposite().pngData())
        let originalDisplay = try #require(testComposite(color: .blue).pngData())
        var savedDisplayPath: String?
        defer {
            for path in [foodPath, displayPath, savedDisplayPath].compactMap({ $0 }) {
                RecipeImageReference.removeLocalImage(path, directory: directory)
            }
        }
        try food.write(to: directory.appending(path: foodPath))
        try originalDisplay.write(to: directory.appending(path: displayPath))
        var recipe = try makeSyncedRecipe()
        recipe.foodImagePath = foodPath
        recipe.imagePath = displayPath
        recipe.visionStickerImagePath = foodPath
        recipe.syncedImages = [remoteImage(.display), remoteImage(.edible), remoteImage(.visionSticker)]
        recipe.vesselID = "vessel_builtin_000001"
        recipe.platePlacement = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: 0)
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        let cookingList = InMemoryCookingListRepository()
        let pending = InMemoryAccountPendingSyncStore()
        let sync = makeOfflineSync(repository: repository, cookingList: cookingList, pending: pending)
        defer { sync.closeAccount() }
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: repository,
            cookingListRepository: cookingList, imageStore: LocalRecipeImageStore(directory: directory), recipeSync: sync)
        let oldArtwork = try #require(PlatedArtworkRequest(recipe: recipe))
        _ = try await model.artworkCache.load(oldArtwork, download: nil)
        var edited = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        edited.editableFoodImage = food
        let composite = try #require(testComposite(color: .green).pngData())
        edited.compositedImage = composite
        edited.vesselID = recipe.vesselID
        edited.platePlacement = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: 45)

        try await model.savePlating(edited, expectedImagePath: displayPath)

        let saved = try #require(try repository.recipe(id: recipe.id))
        let newPath = try #require(saved.imagePath)
        savedDisplayPath = newPath
        let newURL = try #require(saved.displayImageURL)
        let snapshot = try #require(pending.records(for: "editor").last?.latestSnapshot)
        let retained = recipe.syncedImages.filter { $0.role != MediaPurpose.display.rawValue }
        #expect(newPath != displayPath)
        #expect(try Data(contentsOf: newURL) == composite)
        #expect(saved.foodImagePath == foodPath && saved.visionStickerImagePath == foodPath)
        #expect(saved.syncedImages == retained)
        #expect(snapshot.images == retained.filter { $0.role == "edible" }.map(\.binding))
        #expect(snapshot.plating?.placement?.plateAngle == 45)
        #expect(QiShiImagePipeline.shared.cachedImage(
            for: newURL, maxPixelDimension: RecipeArtworkVariant.card.maxPixelDimension
        ) != nil)
        let savedArtwork = try #require(PlatedArtworkRequest(recipe: saved))
        #expect(model.artworkCache.image(for: savedArtwork) == nil)
        #expect(model.artworkCache.image(for: oldArtwork) != nil)
        _ = try await model.artworkCache.load(savedArtwork, download: nil)

        let reopened = RecipeDetailViewModel(recipeID: saved.id, repository: repository,
            cookingListRepository: cookingList, initialRecipe: saved, artworkCache: model.artworkCache)
        #expect(reopened.phase == .content)
        #expect(reopened.artworkCache.image(for: savedArtwork) != nil)
    }

    @Test("合成图按食谱、可食图版本和摆盘匹配，账号关闭后撤销")
    func platedArtworkCacheIdentity() throws {
        var recipe = try makeSyncedRecipe()
        recipe.vesselID = "vessel_builtin_000001"
        recipe.platePlacement = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: 0)
        recipe.foodImagePath = "food.png"
        recipe.syncedImages = [remoteImage(.edible)]
        let request = try #require(PlatedArtworkRequest(recipe: recipe))
        var edited = recipe
        edited.syncedImages = [remoteImage(.edible)]
        #expect(PlatedArtworkRequest(recipe: edited)?.key != request.key)
        edited = recipe
        edited.foodImagePath = "new-local-cache-path.heic"
        #expect(PlatedArtworkRequest(recipe: edited)?.key == request.key)
        edited.platePlacement?.offsetX = 0.1
        #expect(PlatedArtworkRequest(recipe: edited)?.key != request.key)
    }

    @Test("列表已解码的展示图可初始化详情，随后重查仓库")
    func detailSeedsFromCardCache() async throws {
        var snapshot = try makeSyncedRecipe()
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-hero-test.png")
        defer {
            QiShiImagePipeline.shared.invalidate(url: file)
            try? FileManager.default.removeItem(at: file)
        }
        try #require(testComposite().pngData()).write(to: file)
        snapshot.imagePath = file.path
        let displayURL = try #require(snapshot.displayImageURL)
        _ = try #require(await QiShiImagePipeline.shared.load(
            url: displayURL, maxPixelDimension: RecipeArtworkVariant.card.maxPixelDimension
        ))

        var latest = snapshot
        latest.imagePath = nil
        let repository = InMemoryRecipeRepository(recipes: [latest])
        let model = RecipeDetailViewModel(recipeID: snapshot.id, repository: repository,
            cookingListRepository: InMemoryCookingListRepository(), initialRecipe: snapshot)
        #expect(model.phase == .content)
        #expect(model.recipe?.imagePath == file.path)
        await model.loadAsync()
        #expect(model.phase == .content)
        #expect(model.recipe?.imagePath == nil)
    }

    private func testComposite(color: UIColor = .red) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    private func makeSyncedRecipe() throws -> Recipe {
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        return try ServerRecipeMapper.recipe(entityId: UUID(),
            from: .init(revision: 1, syncSeq: 1, updatedAt: .now, deletedAt: nil, plateSeedId: nil, data: draft),
            existing: nil)
    }

    private func remoteImage(_ role: MediaPurpose) -> MealSyncImage {
        MealSyncImage(role: role.rawValue, assetId: UUID(), sha256: String(repeating: "a", count: 64),
                      mimeType: "image/png", byteSize: 3, width: 1, height: 1)
    }

    private func makeOfflineSync(repository: InMemoryRecipeRepository, cookingList: InMemoryCookingListRepository,
                                 pending: InMemoryAccountPendingSyncStore) -> SyncCoordinator {
        SyncCoordinator(userId: "editor", api: OfflineEditingSyncAPI(), pendingStore: pending,
            cursorStore: InMemorySyncCursorStore(), repository: repository, cookingList: cookingList,
            isNetworkAvailable: { false })
    }
}

private struct OfflineEditingSyncAPI: SyncAPIProviding {
    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
        throw BackendAPIError.networkUnavailable
    }

    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
        throw BackendAPIError.networkUnavailable
    }
}

struct RecipeOrganizingBloomTests {
    private let start = Date(timeIntervalSinceReferenceDate: 100)

    @Test("思考从零开始，直出从完整灰纹开始")
    func thinkingSpread() {
        let phase = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: nil)
        #expect(phase.state(at: start, reduceMotion: false) == .init(spread: 0, chroma: 0))
        let direct = OrganizingPlateBloomPhase.blooming(startedAt: nil, contentStartedAt: start)
        #expect(direct.state(at: start, reduceMotion: false) == .init(spread: 1, chroma: 0))
        #expect(direct.state(at: start.addingTimeInterval(1), reduceMotion: false).chroma > 0)
    }

    @Test("思考阶段缓入，40 秒时仍未铺满")
    func thinkingPace() {
        let phase = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: nil)
        let early = phase.state(at: start.addingTimeInterval(0.2), reduceMotion: false).spread
        #expect(early > 0 && early < 0.005)
        let fourteen = phase.state(at: start.addingTimeInterval(14), reduceMotion: false).spread
        #expect(fourteen < 0.5)
        let forty = phase.state(at: start.addingTimeInterval(40), reduceMotion: false).spread
        #expect(forty > 0.65 && forty < 0.85)
    }

    @Test("正文到达后灰纹平滑补满")
    func contentFillIsMonotonic() {
        let contentStart = start.addingTimeInterval(4)
        let writing = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: contentStart)
        var previous = writing.state(at: contentStart, reduceMotion: false).spread
        for step in 1...40 {
            let spread = writing.state(at: contentStart.addingTimeInterval(Double(step) * 0.05), reduceMotion: false).spread
            #expect(spread >= previous && spread - previous < 0.07)
            previous = spread
        }
        #expect(previous == 1)
    }

    @Test("正文到达瞬间保持连续，后续按时钟扩散和显色")
    func contentBloom() {
        let contentStart = start.addingTimeInterval(30)
        let thinking = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: nil)
        let writing = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: contentStart)
        #expect(writing.state(at: contentStart, reduceMotion: false) == thinking.state(at: contentStart, reduceMotion: false))

        let afterNine = contentStart.addingTimeInterval(9)
        let state = writing.state(at: afterNine, reduceMotion: false)
        #expect(state.spread == 1)
        #expect(state.chroma > 0 && state.chroma < 0.93)
        let settled = writing.state(at: contentStart.addingTimeInterval(360), reduceMotion: false)
        #expect(abs(settled.spread - 1) < 0.0001)
        #expect(abs(settled.chroma - 0.93) < 0.0001)
    }

    @Test("落库从当前扩散量和显色量开始，1.25 秒后达到原色", arguments: [false, true])
    func completion(hasContent: Bool) {
        let contentStart = hasContent ? start.addingTimeInterval(20) : nil
        let completedAt = start.addingTimeInterval(30)
        let blooming = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: contentStart)
        let completing = OrganizingPlateBloomPhase.completing(startedAt: start, contentStartedAt: contentStart, completedAt: completedAt)
        let initial = blooming.state(at: completedAt, reduceMotion: false)
        #expect(completing.state(at: completedAt, reduceMotion: false) == initial)
        let quarter = completing.state(at: completedAt.addingTimeInterval(1.25 / 4), reduceMotion: false)
        #expect(quarter.spread >= initial.spread)
        #expect(quarter.chroma >= initial.chroma)
        #expect(completing.state(at: completedAt.addingTimeInterval(1.25), reduceMotion: false) == .init(spread: 1, chroma: 1))
    }

    @Test("减少动态效果时各阶段使用固定值")
    func reducedMotion() {
        let thinking = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: nil)
        let writing = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: start)
        let completing = OrganizingPlateBloomPhase.completing(startedAt: start, contentStartedAt: start, completedAt: start)
        #expect(thinking.state(at: start, reduceMotion: true) == .init(spread: 1, chroma: 0))
        #expect(writing.state(at: start, reduceMotion: true) == .init(spread: 1, chroma: 0.72))
        #expect(completing.state(at: start, reduceMotion: true) == .init(spread: 1, chroma: 1))
        #expect(OrganizingPlateBloomPhase.monochrome.state(at: start, reduceMotion: true) == .init(spread: 1, chroma: 0))
        #expect(OrganizingPlateBloomPhase.monochrome.state(at: start, reduceMotion: false) == .init(spread: 1, chroma: 0))
    }
}
