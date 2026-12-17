/**
 * [INPUT]: 依赖账号装配、SwiftData 仓库、可控认证响应和应用级倒计时。
 * [OUTPUT]: 验证账号存储隔离、未同步实体去重和队列续传。退出时清扫媒体临时文件，清空倒计时。
 * [POS]: 在独立的临时目录内验证生产存储路径与账号切换。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import Foundation
import SwiftData
import Testing
import UIKit
@testable import YouPu

@MainActor
struct AccountDataIsolationTests {
    @Test func pendingChangesCountDistinctAccountEntities() throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let recipe = UUID(), meal = UUID()
        let sync = FileAccountPendingSyncStore(applicationSupport: support)
        try sync.save([.init(entityId: recipe, operation: .upsert, baseRevision: 0)], for: "a")
        let media = AccountPendingMediaUploadStore(layout: .init(userId: "a", applicationSupport: support))
        var ready = PendingMediaUploadItem(ownerEntityType: .meal, ownerEntityId: UUID(), role: .display, localFileName: "ready")
        ready.state = .ready
        try media.save([
            .init(ownerEntityType: .recipe, ownerEntityId: recipe, role: .display, localFileName: "a"),
            .init(ownerEntityType: .recipe, ownerEntityId: recipe, role: .original, localFileName: "b"),
            .init(ownerEntityType: .meal, ownerEntityId: meal, role: .display, localFileName: "c"),
            .init(ownerEntityType: .recipeAnalysis, ownerEntityId: UUID(), role: .display, localFileName: "d"),
            ready
        ])
        #expect(AccountPendingChangesCounter.count(for: "a", applicationSupport: support) == 2)
        #expect(AccountPendingChangesCounter.count(for: "b", applicationSupport: support) == 0)
        #expect(try sync.records(for: "a").count == 1)
    }

    @Test func userIdsHaveDistinctSafePathComponents() {
        let inputs = ["", ".", "..", "../../a", "a/b", "a_2fb", "User", "user", "有谱", "\u{00E9}", "e\u{0301}"]
        let names = inputs.map(AccountStorageLayout.safeUserId)
        #expect(Set(names).count == inputs.count)
        for (input, name) in zip(inputs, names) {
            #expect(name.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil)
            #expect(name != "." && name != "..")
            #expect(AccountStorageLayout(userId: input).directory.lastPathComponent == name)
        }
    }

    @Test func accountStoresStaySeparateAndReopenWithTheirData() throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let legacyRecipe = support.appending(path: "YouPuMobileSAM.store")
        let legacyMeal = support.appending(path: "MealRecords-v4.store")
        let legacy = Data("history".utf8)
        try legacy.write(to: legacyRecipe)
        try legacy.write(to: legacyMeal)

        let base = AppDependencies.live()
        let recipe = Recipe.fixtureLibrary[0]
        let mealA = UUID()
        let mealB = UUID()
        do {
            let scope = open("a", from: base, in: support)
            defer { scope.close() }
            try scope.dependencies.recipeRepository.save(recipe)
            try insertMeal(mealA, in: scope.dependencies)
        }

        do {
            let scope = open("b", from: base, in: support)
            defer { scope.close() }
            let dependencies = scope.dependencies
            #expect(try dependencies.recipeRepository.recipes().isEmpty)
            #expect(try mealStore(dependencies).record(for: mealA) == nil)
            try insertMeal(mealB, in: dependencies)
        }

        let scope = open("a", from: base, in: support)
        defer { scope.close() }
        let summary = try scope.dependencies.recipeRepository.storageSummary()
        #expect(summary.recipeCount == 1)
        #expect((summary.databaseBytes ?? 0) > 0)
        #expect(try scope.dependencies.recipeRepository.recipe(id: recipe.id)?.id == recipe.id)
        #expect(try mealStore(scope.dependencies).record(for: mealA) != nil)
        #expect(try mealStore(scope.dependencies).record(for: mealB) == nil)
        #expect(try Data(contentsOf: legacyRecipe) == legacy)
        #expect(try Data(contentsOf: legacyMeal) == legacy)
        for userId in ["a", "b"] {
            let layout = AccountStorageLayout(userId: userId, applicationSupport: support)
            #expect(FileManager.default.fileExists(atPath: layout.recipeStore.path))
            #expect(FileManager.default.fileExists(atPath: layout.mealStore.path))
        }
    }

    @Test func imageReadersWritersAndMealCleanupUseAccountDirectories() async throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let layoutA = AccountStorageLayout(userId: "a", applicationSupport: support)
        let layoutB = AccountStorageLayout(userId: "b", applicationSupport: support)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 2)).pngData { context in
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
        }
        RecipeImageReference.setActiveDirectory(layoutA.recipeImages)
        let recipeA = LocalRecipeImageStore()
        RecipeImageReference.setActiveDirectory(layoutB.recipeImages)
        let recipeB = LocalRecipeImageStore()
        RecipeImageReference.setActiveDirectory(nil)
        let path = try await recipeA.saveComposite(image)

        #expect(try await recipeA.read(path) == image)
        await #expect(throws: (any Error).self) { try await recipeB.read(path) }
        await recipeB.remove(path)
        #expect(FileManager.default.fileExists(atPath: layoutA.recipeImages.appending(path: path).path))
        #expect(!FileManager.default.fileExists(atPath: layoutB.recipeImages.appending(path: path).path))
        do {
            RecipeImageReference.setActiveDirectory(layoutA.recipeImages)
            defer { RecipeImageReference.setActiveDirectory(nil) }
            #expect(RecipeImageMetadata.aspectRatios(paths: [path])[path] == 2)
            RecipeImageReference.setActiveDirectory(layoutB.recipeImages)
            #expect(RecipeImageMetadata.aspectRatios(paths: [path]).isEmpty)
        }

        let mealA = try SwiftDataMealPhotoStore(baseDirectory: layoutA.directory, imageDirectory: layoutA.mealImages)
        let date = Date.now
        let photo = PhotoCaptureResult(
            id: UUID(), originalData: image, workingImage: image, selectedOriginalSticker: image,
            subject: PhotoSubject(image: image, mask: image, bounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        )
        try await mealA.save(photo, on: date)
        let original = try #require(mealA.record(for: photo.id)?.images.first { $0.role == "original" })
        #expect(try Data(contentsOf: layoutA.mealImages.appending(path: original.fileName)) == image)

        let orphanName = "\(UUID().uuidString)-\(UUID().uuidString).display"
        try FileManager.default.createDirectory(at: layoutA.mealImages, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layoutB.mealImages, withIntermediateDirectories: true)
        let orphanA = layoutA.mealImages.appending(path: orphanName)
        let orphanB = layoutB.mealImages.appending(path: orphanName)
        try image.write(to: orphanA)
        try image.write(to: orphanB)
        let mealB = try SwiftDataMealPhotoStore(baseDirectory: layoutB.directory, imageDirectory: layoutB.mealImages)
        #expect(mealB.imageDirectory == layoutB.mealImages)
        #expect(try mealB.record(for: photo.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: layoutB.mealImages.appending(path: original.fileName).path))
        #expect(FileManager.default.fileExists(atPath: orphanA.path))
        #expect(!FileManager.default.fileExists(atPath: orphanB.path))
    }

    @Test func pendingSyncSurvivesNewStoreInstances() throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let first = FileAccountPendingSyncStore(applicationSupport: support)
        let second = FileAccountPendingSyncStore(applicationSupport: support)
        let records = (0..<3).map { _ in
            PendingSyncMutation(entityId: UUID(), operation: .delete, baseRevision: 1)
        }
        try first.save([records[0]], for: "user")
        try second.save([records[1]], for: "User")
        try second.save(second.records(for: "user") + [records[2]], for: "user")
        #expect(try first.records(for: "user") == [records[0], records[2]])
        #expect(try first.records(for: "User") == [records[1]])
        #expect(try second.records(for: "other").isEmpty)
    }

    @Test func unsubmittedDraftsStayWithTheirAccount() throws {
        let suite = "account-drafts.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = try #require(RecipeEntryDraftStore(replacingFailedTaskID: nil, defaults: defaults))
        let draftA = try #require(RecipeEntryDraftStore(replacingFailedTaskID: nil, accountStorageKey: "a", defaults: defaults))
        let draftB = try #require(RecipeEntryDraftStore(replacingFailedTaskID: nil, accountStorageKey: "b", defaults: defaults))
        legacy.flush("旧草稿")
        draftA.flush("账号 A 草稿")
        #expect(draftB.restore() == nil)
        #expect(draftA.restore() == "账号 A 草稿")
        #expect(legacy.restore() == "旧草稿")
    }

    @Test(arguments: [false, true])
    func sessionEndPreservesLocalDataAndPendingSyncAndClearsCountdowns(revoked: Bool) async throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let userId = "account-a"
        let auth = InMemoryAuthSessionStore(session: AuthSession(
            user: AuthUser(userId: userId, account: "dev_a", displayName: "A"),
            sessionId: "session-a", accessToken: "access", refreshToken: "refresh"
        ))
        let client = BackendAPIClient(baseURL: URL(string: "https://example.test"), store: auth) { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.path == "/api/v1/me")
            return (
                Data(#"{"code":"SESSION_REVOKED"}"#.utf8),
                HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            )
        }
        let coordinator = SessionCoordinator(
            store: auth, client: client, monitorNetwork: false, initialNetworkAvailable: false
        )
        await coordinator.start()
        let base = AppDependencies.makeLive(authSession: coordinator)
        let recipe = Recipe.fixtureLibrary[0]
        let mealId = UUID()
        let pending = PendingSyncMutation(entityId: recipe.id, operation: .delete, baseRevision: 1)
        var scope: ActiveAccountScope? = open(userId, from: base, in: support)
        defer { scope?.close() }
        let countdowns = base.cookingCountdownStore
        let start = Date.now
        countdowns.toggle("running", duration: 90, at: start)
        countdowns.toggle("paused", duration: 60, at: start)
        countdowns.toggle("paused", duration: 60, at: start.addingTimeInterval(1))
        #expect(countdowns.entries["paused"]?.remainingSeconds == 59)
        #expect(countdowns.nextRunningTimer(at: start)?.remainingSeconds == 90)
        do {
            let dependencies = try #require(scope?.dependencies)
            #expect(dependencies.authSession === coordinator)
            #expect(dependencies.cookingCountdownStore === base.cookingCountdownStore)
            try dependencies.pendingSyncStore.save([pending], for: userId)
            try dependencies.recipeRepository.save(recipe)
            try insertMeal(mealId, in: dependencies)
        }

        if revoked {
            coordinator.networkDidChange(isAvailable: true)
            #expect(await coordinator.verifySessionNow() == .revoked)
        } else {
            await coordinator.logout()
        }
        #expect(coordinator.state == .unauthenticated)
        #expect(coordinator.user == nil)
        #expect(coordinator.pendingSessionRevokedNotice == revoked)
        #expect(auth.loadSession() == nil)
        scope?.close()
        scope = nil
        #expect(countdowns.entries.isEmpty)
        #expect(countdowns.nextRunningTimer(at: start) == nil)

        let reopened = open(userId, from: base, in: support)
        defer { reopened.close() }
        let saved = reopened.dependencies
        #expect(try saved.pendingSyncStore.records(for: userId) == [pending])
        #expect(try saved.recipeRepository.recipe(id: recipe.id) != nil)
        #expect(try mealStore(saved).record(for: mealId) != nil)
    }

    @Test func closingMediaScopePreservesOnlyDurableAccountData() async throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let layoutA = AccountStorageLayout(userId: "media-a", applicationSupport: support)
        let file = layoutA.mealImages.appending(path: "display.png")
        try FileManager.default.createDirectory(at: layoutA.mealImages, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layoutA.mediaTempDirectory, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 2)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        try image.write(to: file)
        let prepared = try MediaUploadPreparer().prepare(fileURL: file, role: .display)
        let assetID = UUID()
        let part = layoutA.mediaTempDirectory.appending(path: "incomplete.part")
        try Data([1]).write(to: part)
        let owner = UUID()
        let descriptor = MediaDownloadDescriptor(
            assetId: assetID, role: .display, expectedSha256: prepared.sha256,
            expectedByteSize: prepared.byteSize, mimeType: .png, preferredFileName: nil
        )
        let baseA = await mediaDependencies(userID: "media-a") { url in
            let body: String
            switch url.path {
            case "/api/v1/media/uploads":
                body = """
                {"status":"reused","upload":null,"asset":{"id":"\(assetID.uuidString.lowercased())",
                "sha256":"\(prepared.sha256)","mimeType":"image/png","byteSize":\(prepared.byteSize),
                "width":\(prepared.width),"height":\(prepared.height),"purpose":"display","status":"ready",
                "verifiedAt":"2026-12-10T04:00:00Z","createdAt":"2026-12-10T04:00:00Z"}}
                """
            case "/api/v1/me":
                body = #"{"userId":"media-a","account":"media-a","displayName":"media-a","sessionId":"session"}"#
            default:
                Issue.record("账号 A 的本地缓存命中后仍发送了请求")
                body = "{}"
            }
            return body
        }
        try AccountMediaCacheIndex(layout: layoutA).record(assetId: assetID, entry: .init(
            fileName: file.lastPathComponent, sha256: prepared.sha256, byteSize: prepared.byteSize, mimeType: .png
        ))
        let scopeA = open("media-a", from: baseA, in: support)
        defer { scopeA.close() }
        let uploadsA = try #require(scopeA.mediaUpload)
        let downloadsA = try #require(scopeA.mediaDownload)
        try uploadsA.enqueue(ownerEntityType: .meal, ownerEntityId: owner, role: .display, localFileName: file.lastPathComponent)
        #expect(try await downloadsA.ensureLocalFile(for: descriptor, priority: .high) == file)
        #expect(downloadsA.downloadStates[assetID] == .loaded(file))
        scopeA.close()

        #expect(downloadsA.downloadStates.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: part.path))
        #expect(FileManager.default.fileExists(atPath: layoutA.pendingMediaUploads.path))
        #expect(FileManager.default.fileExists(atPath: layoutA.mediaCacheIndex.path))
        #expect(FileManager.default.fileExists(atPath: file.path))

        let baseB = await mediaDependencies(userID: "media-b") { _ in
            Issue.record("验证账号 B 的本地隔离时发送了请求")
            return "{}"
        }
        let scopeB = open("media-b", from: baseB, in: support)
        defer { scopeB.close() }
        let layoutB = try #require(scopeB.dependencies.accountLayout)
        #expect(scopeB.mediaUpload?.items.isEmpty == true)
        #expect(scopeB.mediaDownload?.downloadStates.isEmpty == true)
        #expect(try AccountMediaCacheIndex(layout: layoutB).lookup(descriptor) == nil)
        scopeB.close()

        let reopened = open("media-a", from: baseA, in: support)
        defer { reopened.close() }
        let uploads = try #require(reopened.mediaUpload)
        let downloads = try #require(reopened.mediaDownload)
        #expect(uploads.items.first?.state == .pending)
        #expect(try await downloads.ensureLocalFile(for: descriptor, priority: .high) == file)

        baseA.authSession.networkDidChange(isAvailable: true)
        uploads.handleNetworkRestored()
        let deadline = ContinuousClock.now + .seconds(5)
        while uploads.entityUploadState(for: owner) != .completed && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(uploads.entityUploadState(for: owner) == .completed)
        #expect(try AccountPendingMediaUploadStore(layout: layoutA).load().first?.assetId == assetID)
    }

    @Test func mediaWireRequestsUseRoleMappingAndLowercaseBatches() async throws {
        struct DownloadsBody: Decodable { let assetIds: [String] }
        struct UploadBody: Decodable { let purpose: String }
        let user = AuthUser(userId: "media", account: "media", displayName: "媒体")
        let auth = InMemoryAuthSessionStore(session: .init(
            user: user, sessionId: "session", accessToken: "access", refreshToken: "refresh"
        ))
        let assetIds = (0..<51).map { _ in UUID() }
        let expected = assetIds.map { $0.uuidString.lowercased() }
        let client = BackendAPIClient(baseURL: URL(string: "https://api.example.test"), store: auth) { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
            let body = try #require(request.httpBody)
            var payload: Data
            var status = 200
            if url.path.hasSuffix("/media/download-urls") {
                let batch = try JSONDecoder().decode(DownloadsBody.self, from: body).assetIds
                #expect(batch == Array(expected.prefix(50)) || batch == Array(expected.suffix(1)))
                payload = try JSONSerialization.data(withJSONObject: [
                    "items": batch.map { ["assetId": $0, "status": "unavailable"] }
                ])
            } else {
                #expect(url.path == "/api/v1/media/uploads")
                #expect(try JSONDecoder().decode(UploadBody.self, from: body).purpose == "plating_foreground")
                payload = Data(#"{"code":"VALIDATION_ERROR"}"#.utf8)
                status = 400
            }
            return (payload, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let downloads = try await client.fetchDownloadURLs(assetIds: assetIds)
        #expect(downloads.items.map(\.assetId) == assetIds)
        await #expect(throws: BackendAPIError.validationError(message: nil)) {
            try await client.requestUpload(.init(
                sha256: String(repeating: "a", count: 64), mimeType: .png,
                byteSize: 1, width: 1, height: 1, purpose: .platingForeground
            ))
        }
    }

    private func mediaDependencies(userID: String, body: @escaping @Sendable (URL) -> String) async -> AppDependencies {
        let auth = InMemoryAuthSessionStore(session: .init(
            user: .init(userId: userID, account: userID, displayName: userID),
            sessionId: "session", accessToken: "access", refreshToken: "refresh"
        ))
        let client = BackendAPIClient(baseURL: URL(string: "https://api.example.test"), store: auth) { request in
            let url = try #require(request.url)
            return (Data(body(url).utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let session = SessionCoordinator(store: auth, client: client, monitorNetwork: false, initialNetworkAvailable: false)
        await session.start()
        return AppDependencies.makeLive(authSession: session)
    }

    private func open(_ userId: String, from base: AppDependencies, in support: URL) -> ActiveAccountScope {
        ActiveAccountScope(userId: userId, dependencies: base.scoped(for: userId, applicationSupport: support))
    }

    private func mealStore(_ dependencies: AppDependencies) throws -> SwiftDataMealPhotoStore {
        try #require(dependencies.mealPhotoStore as? SwiftDataMealPhotoStore)
    }

    private func insertMeal(_ id: UUID, in dependencies: AppDependencies) throws {
        let store = try mealStore(dependencies)
        store.context.insert(MealRecord(id: id, mealDate: .now))
        try store.context.save()
    }
}
#endif
