/**
 * [INPUT]: 依赖食谱和食记仓库、媒体缓存及测试传输。
 * [OUTPUT]: 验证食谱媒体落库、按需下载和跨库引用保护。
 * [POS]: 用独立临时目录验证食谱和食记共享文件的生命周期。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData
import Testing
@testable import YouPu

@MainActor
struct RecipeSharedMediaStoreTests {
    @Test func cachedDisplayIsBoundAndDetailDownloadsOnDemand() async throws {
        let fixture = try MediaTestDirectory()
        let detailFile = fixture.layout.mediaTempDirectory.appending(path: "detail.png")
        try FileManager.default.moveItem(at: fixture.png(width: 24, height: 24), to: detailFile)
        let detailData = try Data(contentsOf: detailFile)
        let file = try fixture.png()
        let hash = try MediaUploadPreparer.sha256(of: file)
        let bytes = try Data(contentsOf: file).count
        let index = AccountMediaCacheIndex(layout: fixture.layout)
        try index.record(assetId: UUID(), entry: .init(
            fileName: file.lastPathComponent, sha256: hash, byteSize: bytes, mimeType: .png
        ))

        let (api, transfer) = downloadFakes(content: detailData)
        let download = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        let repository = try makeRepository()
        let store = RecipeSharedMediaStore(repository: repository, mealStore: nil,
                                           download: download, layout: fixture.layout)
        var recipe = Recipe(name: "米饭")
        recipe.serverRevision = 1
        let display = MealSyncImage(role: "display", assetId: UUID(), sha256: hash,
                                    mimeType: "image/png", byteSize: bytes, width: 32, height: 24)
        let detail = MealSyncImage(role: "edible", assetId: UUID(),
                                   sha256: try MediaUploadPreparer.sha256(of: detailFile),
                                   mimeType: "image/png", byteSize: detailData.count, width: 32, height: 24)
        recipe.syncedImages = [display, detail]
        try store.save(recipe, replacing: nil)

        let stored = try #require(try repository.recipe(id: recipe.id))
        let displayPath = try #require(stored.imagePath)
        #expect(stored.syncedImages == [display, detail])
        #expect(stored.foodImagePath == nil)
        #expect(RecipeImageReference.url(for: displayPath, directory: fixture.layout.recipeImages).path == file.path)
        #expect(await api.downloadBatches.isEmpty)

        let hydrated = try #require(await store.hydrate(id: recipe.id))
        let hydratedPath = try #require(hydrated.foodImagePath)
        let hydratedURL = RecipeImageReference.url(for: hydratedPath, directory: fixture.layout.recipeImages)
        #expect(try Data(contentsOf: hydratedURL) == detailData)
        #expect(await api.downloadBatches == [[detail.assetId]])
        #expect(try repository.recipe(id: recipe.id)?.foodImagePath == hydratedPath)
    }

    @Test func cleanupKeepsFilesUntilBothEntitiesReleaseThem() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let meals = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: fixture.layout.mealImages)
        let repository = try makeRepository()
        let download = MediaDownloadCoordinator(layout: fixture.layout,
            api: FakeMediaAPI(), transfer: FakeObjectStorageTransferClient())
        let store = RecipeSharedMediaStore(repository: repository, mealStore: meals,
                                           download: download, layout: fixture.layout)
        let path = RecipeImageReference.sharedMediaPath(for: file.lastPathComponent)
        let recipe = Recipe(name: "米饭", imagePath: path)
        try repository.save(recipe)
        let snapshot = MealSnapshot(name: recipe.name, source: .recipe, ingredients: [])
        let placement = PlatePlacement(foodScale: 0.8, offsetX: 0.1, offsetY: 0.2, plateAngle: 15)
        let mealId = try await meals.createRecipe(snapshot: snapshot, images: [:], on: .now,
                                                  vesselID: "ceramic-round-white", platePlacement: placement)
        #expect(try meals.platingRecord(for: mealId)?.placement == placement)
        let meal = try #require(try meals.mealRecord(for: mealId))
        meal.images.append(MealImageRecord(role: "display", fileName: file.lastPathComponent))
        try meals.context.save()

        var cleared = recipe
        cleared.imagePath = nil
        try store.save(cleared, replacing: recipe)
        #expect(try repository.recipe(id: recipe.id)?.imagePath == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))

        try repository.save(recipe)
        try meals.applySyncedMealDeletion(entityId: mealId)
        #expect(FileManager.default.fileExists(atPath: file.path))

        try repository.delete(id: recipe.id)
        store.cleanup(recipe.imagePaths)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    private func makeRepository() throws -> SwiftDataRecipeRepository {
        let schema = Schema(versionedSchema: RecipeSchemaV6.self)
        return try SwiftDataRecipeRepository(container: ModelContainer(
            for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        ))
    }
}
