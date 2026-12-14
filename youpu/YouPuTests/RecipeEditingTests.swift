/**
 * [INPUT]: 依赖食谱编辑、详情状态、内存仓库和墨晕阶段。
 * [OUTPUT]: 验证用量、摆盘展示图与首帧缓存、墨晕时钟。
 * [POS]: 覆盖食谱编辑和整理卡动画计算。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Testing
import XCTest
import UIKit
@testable import YouPu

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
        let oldArtwork = try #require(RecipePlatedArtwork(recipe: recipe))
        model.artworkCache.store(testComposite(color: .blue), for: oldArtwork)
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
        #expect(snapshot.images.sorted { $0.role < $1.role } == retained.map(\.binding).sorted { $0.role < $1.role })
        #expect(snapshot.plating?.placement?.plateAngle == 45)
        #expect(QiShiImagePipeline.shared.cachedImage(
            for: newURL, maxPixelDimension: RecipeArtworkVariant.card.maxPixelDimension
        ) != nil)
        let savedArtwork = try #require(RecipePlatedArtwork(recipe: saved))
        #expect(model.artworkCache.image(for: savedArtwork) != nil)
        #expect(model.artworkCache.image(for: oldArtwork) == nil)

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
        let request = try #require(RecipePlatedArtwork(recipe: recipe))
        let image = testComposite()
        let cache = RecipePlatedArtworkCache()
        cache.store(image, for: request)
        #expect(cache.image(for: request) === image)
        #expect(RecipePlatedArtworkCache().image(for: request) == nil)

        var edited = recipe
        edited.syncedImages = [remoteImage(.edible)]
        #expect(cache.image(for: RecipePlatedArtwork(recipe: edited)) == nil)
        edited = recipe
        edited.foodImagePath = "replacement.png"
        #expect(cache.image(for: RecipePlatedArtwork(recipe: edited)) == nil)
        edited = recipe
        edited.platePlacement?.offsetX = 0.1
        #expect(cache.image(for: RecipePlatedArtwork(recipe: edited)) == nil)

        cache.retainCurrent(RecipePlatedArtwork(recipe: edited), for: recipe.id)
        #expect(cache.image(for: request) == nil)
        cache.store(image, for: request)
        cache.close()
        cache.store(image, for: request)
        #expect(cache.image(for: request) == nil)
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

    @Test("思考期按 48 秒时间常数扩散，保持淡彩", arguments: [
        (0.0, 0.12), (20.0, 0.3653), (30.0, 0.4546), (45.0, 0.5580), (480.0, 0.83997)
    ])
    func thinkingSpread(elapsed: Double, expectedSpread: Double) {
        let phase = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: nil)
        let state = phase.state(at: start.addingTimeInterval(elapsed), reduceMotion: false)
        #expect(abs(state.spread - expectedSpread) < 0.0001)
        #expect(state.chroma == 0)
    }

    @Test("正文到达瞬间保持连续，后续按时钟扩散和显色")
    func contentBloom() {
        let contentStart = start.addingTimeInterval(30)
        let thinking = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: nil)
        let writing = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: contentStart)
        #expect(writing.state(at: contentStart, reduceMotion: false) == thinking.state(at: contentStart, reduceMotion: false))

        let afterNine = contentStart.addingTimeInterval(9)
        let state = writing.state(at: afterNine, reduceMotion: false)
        let baseline = thinking.state(at: afterNine, reduceMotion: false).spread
        #expect(abs(state.spread - (baseline + (0.90 - baseline) * (1 - exp(-9.0 / 8.0)))) < 0.0001)
        #expect(abs(state.chroma - 0.92 * (1 - exp(-9.0 / 4.5))) < 0.0001)
        let settled = writing.state(at: contentStart.addingTimeInterval(360), reduceMotion: false)
        #expect(abs(settled.spread - 0.90) < 0.0001)
        #expect(abs(settled.chroma - 0.92) < 0.0001)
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
        #expect(abs(quarter.spread - (initial.spread + (1 - initial.spread) * (1 - pow(1 - 0.25 / 0.85, 3)))) < 0.0001)
        #expect(abs(quarter.chroma - (initial.chroma + (1 - initial.chroma) * 0.15625)) < 0.0001)
        #expect(completing.state(at: completedAt.addingTimeInterval(1.25), reduceMotion: false) == .init(spread: 1, chroma: 1))
    }

    @Test("减少动态效果时各阶段使用固定值")
    func reducedMotion() {
        let thinking = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: nil)
        let writing = OrganizingPlateBloomPhase.blooming(startedAt: start, contentStartedAt: start)
        let completing = OrganizingPlateBloomPhase.completing(startedAt: start, contentStartedAt: start, completedAt: start)
        #expect(thinking.state(at: start, reduceMotion: true) == .init(spread: 0.38, chroma: 0))
        #expect(writing.state(at: start, reduceMotion: true) == .init(spread: 0.62, chroma: 0.72))
        #expect(completing.state(at: start, reduceMotion: true) == .init(spread: 1, chroma: 1))
        #expect(OrganizingPlateBloomPhase.monochrome.state(at: start, reduceMotion: true) == .init(spread: 0, chroma: 0))
        #expect(OrganizingPlateBloomPhase.monochrome.state(at: start, reduceMotion: false) == .init(spread: 0, chroma: 0))
    }
}
