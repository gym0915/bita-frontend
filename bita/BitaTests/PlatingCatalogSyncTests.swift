/**
 * [INPUT]: 依赖 Foundation、Testing、UIKit、os 与 Bita 模块的动态摆盘目录、同步服务、双源图片加载器及离线合成器。
 * [OUTPUT]: 验证在架选盘与历史图片隔离、器皿权限、旧缓存刷新、单盘三图统一 vessels 契约解码、相对路径补全、双源合并、已下架盘子渲染、ETag 304/200 落盘节流与磁盘缓存加载。
 * [POS]: 动态摆盘目录同步阶段 3 单元测试套件。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import UIKit
import os
@testable import Bita

@Suite("动态摆盘目录同步与双源图片加载", .serialized)
struct PlatingCatalogSyncTests {
    private actor StubPlatingCatalogAPI: PlatingCatalogAPIProviding {
        let assetBaseURL: URL?
        var responses: [Result<PlatingCatalogFetchResult, Error>]
        private(set) var receivedETags: [String?] = []

        init(assetBaseURL: URL? = URL(string: "http://127.0.0.1:3000"), responses: [Result<PlatingCatalogFetchResult, Error>]) {
            self.assetBaseURL = assetBaseURL
            self.responses = responses
        }

        func fetchPlatingAssets(
            ifNoneMatch etag: String?,
            deadline: ContinuousClock.Instant
        ) async throws -> PlatingCatalogFetchResult {
            receivedETags.append(etag)
            guard !responses.isEmpty else { throw BackendAPIError.invalidResponse }
            let next = responses.removeFirst()
            return try next.get()
        }
    }

    private final class StubAuthSessionStore: AuthSessionStoring, @unchecked Sendable {
        func installationID() throws -> String { "test-install-id" }
        func clearInstallationID() throws {}
        func loadSession() throws -> AuthSession? { nil }
        func saveSession(_ session: AuthSession) throws {}
        func clearSession() throws {}
    }

    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "PlatingCatalogTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func makeSolidPlatePNG(color: UIColor = .systemBlue, side: CGFloat = 128) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let image = renderer.image { context in
            color.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 8, y: 8, width: side - 16, height: side - 16))
        }
        return image.pngData() ?? Data()
    }

    @Test("统一单盘三图 vessels 契约解码：支持三图字段与缺失字段安全默认值兜底")
    func resilientUnifiedVesselsDecoding() throws {
        let json = """
        {
          "schemaVersion": 2,
          "catalogVersion": "etag-2026-01",
          "vessels": [
            {
              "id": "vessel_cloud_0001",
              "name": "星夜旋光盘",
              "nameEn": "Starry Night Swirl Plate",
              "imageUrl": "https://cdn.example.com/vessels/001/complete.png",
              "thumbUrl": "https://cdn.example.com/vessels/001/thumb.webp",
              "plainImageUrl": "https://cdn.example.com/vessels/001/plain.png",
              "textureImageUrl": "https://cdn.example.com/vessels/001/texture.png",
              "width": 1254,
              "height": 1254,
              "hasAlpha": true,
              "sha256": "sha-complete-001",
              "plainSha256": "sha-plain-001",
              "textureSha256": "sha-texture-001",
              "sortOrder": 0,
              "vesselType": "plate",
              "shape": "circle",
              "innerShape": "circle",
              "material": "ceramic",
              "viewAngle": "top",
              "primaryColor": "blue",
              "secondaryColors": [],
              "innerColor": "ivory",
              "themePrimaryColor": { "light": "#DCE8F3", "dark": "#303A50" },
              "style": ["artistic"],
              "pattern": "other",
              "visualComplexity": "medium",
              "patternPlacement": "full"
            },
            {
              "id": "vessel_cloud_minimal",
              "name": "极简云端盘",
              "imageUrl": "https://cdn.example.com/vessels/minimal.png",
              "sortOrder": 1
            },
            {
              "id": "vessel_broken_no_url"
            }
          ],
          "retiredUrls": {
            "vessel_retired_001": "https://cdn.example.com/retired/001.png"
          }
        }
        """

        let payload = try JSONDecoder().decode(RemotePlatingCatalogPayload.self, from: Data(json.utf8))
        #expect(payload.schemaVersion == 2)
        #expect(payload.catalogVersion == "etag-2026-01")
        #expect(payload.vessels.count == 2)

        let fullPlate = try #require(payload.vessels.first)
        #expect(fullPlate.id == "vessel_cloud_0001")
        #expect(fullPlate.plainImageUrl == "https://cdn.example.com/vessels/001/plain.png")
        #expect(fullPlate.textureImageUrl == "https://cdn.example.com/vessels/001/texture.png")
        #expect(fullPlate.sha256 == "sha-complete-001")
        #expect(fullPlate.plainSha256 == "sha-plain-001")
        #expect(fullPlate.textureSha256 == "sha-texture-001")
        #expect(fullPlate.effectiveThumbUrl == "https://cdn.example.com/vessels/001/thumb.webp")
        #expect(fullPlate.themePrimaryColor == .init(light: "#DCE8F3", dark: "#303A50"))

        let minimal = payload.vessels[1]
        #expect(minimal.id == "vessel_cloud_minimal")
        #expect(minimal.nameEn == "极简云端盘")
        #expect(minimal.vesselType == "plate")
        #expect(minimal.shape == "circle")
        #expect(minimal.width == 1254)
        #expect(minimal.height == 1254)
        #expect(minimal.hasAlpha == true)
        #expect(minimal.themePrimaryColor == .defaultNeutral)
        #expect(minimal.effectiveThumbUrl == "https://cdn.example.com/vessels/minimal.png")
        #expect(minimal.plainImageUrl == nil)
        #expect(minimal.textureImageUrl == nil)
        #expect(minimal.localizedDisplayName(locale: Locale(identifier: "zh-Hans")) == "极简云端盘")
        #expect(payload.retiredUrls["vessel_retired_001"] == "https://cdn.example.com/retired/001.png")
    }

    @MainActor
    @Test("云端器皿补全图片地址后保留免费和 Pro 设置", arguments: [false, true])
    func cloudPlateAccess(isPro: Bool) throws {
        let json = #"{"id":"vessel_cloud_d45e0ea8","name":"夏日青柠盘","imageUrl":"/plate.png","isPro":\#(isPro)}"#
        let plate = try JSONDecoder().decode(VesselTemplate.self, from: Data(json.utf8))
        let resolved = plate.resolvingRelativeURLs(relativeTo: URL(string: "https://example.com"))
        #expect(resolved.isPro == isPro)
        #expect(PlatePickerViewModel.isPremiumTemplate(resolved) == isPro)
    }

    @Test("相对路径资源兼容：使用 BackendAPIClient baseURL 自动拼装完整 URL")
    func relativeAssetPathResolvesWithBackendBaseURL() throws {
        let baseURL = try #require(URL(string: "http://127.0.0.1:3000"))
        let resolved = PlatingAssetSource.remoteURL(
            from: "/api/v1/catalog/assets/vessel_01/complete.png",
            baseURL: baseURL
        )
        #expect(resolved?.absoluteString == "http://127.0.0.1:3000/api/v1/catalog/assets/vessel_01/complete.png")

        let relativeVessel = VesselTemplate(
            id: "vessel_dev_001",
            name: "本地开发盘",
            imageUrl: "/api/v1/catalog/assets/vessel_dev_001/complete.png",
            thumbUrl: "/api/v1/catalog/assets/vessel_dev_001/thumb.webp",
            plainImageUrl: "/api/v1/catalog/assets/vessel_dev_001/plain.png",
            textureImageUrl: "/api/v1/catalog/assets/vessel_dev_001/texture.png",
            sortOrder: 0
        )
        let payload = RemotePlatingCatalogPayload(
            schemaVersion: 2,
            catalogVersion: "dev-v1",
            vessels: [relativeVessel],
            retiredUrls: [
                "vessel_dev_retired": "/api/v1/catalog/assets/retired/old.png"
            ]
        )

        let merged = PlatingCatalogMerger.merge(builtin: .builtin, remote: payload, baseURL: baseURL)
        let first = try #require(merged.vessels.first)
        #expect(first.id == "vessel_dev_001")
        #expect(first.imageUrl == "http://127.0.0.1:3000/api/v1/catalog/assets/vessel_dev_001/complete.png")
        #expect(first.thumbUrl == "http://127.0.0.1:3000/api/v1/catalog/assets/vessel_dev_001/thumb.webp")
        #expect(first.plainImageUrl == "http://127.0.0.1:3000/api/v1/catalog/assets/vessel_dev_001/plain.png")
        #expect(first.textureImageUrl == "http://127.0.0.1:3000/api/v1/catalog/assets/vessel_dev_001/texture.png")
        #expect(merged.retiredUrls["vessel_dev_retired"] == "http://127.0.0.1:3000/api/v1/catalog/assets/retired/old.png")
        #expect(merged.resolveVessel(id: "vessel_dev_retired")?.imageUrl == "http://127.0.0.1:3000/api/v1/catalog/assets/retired/old.png")
    }

    @Test("双源合并：同 ID 云端覆盖内置，云端新盘按 sortOrder 排在前面，并保留内置兜底")
    func dualSourceMergeOrderingAndOverride() {
        let overrideBuiltin = VesselTemplate(
            id: "vessel_builtin_000002",
            name: "金葵映青盘·云端新版",
            imageUrl: "https://cdn.example.com/override/002.png",
            thumbUrl: "https://cdn.example.com/override/002_thumb.png",
            plainImageUrl: "https://cdn.example.com/override/002_plain.png",
            textureImageUrl: "https://cdn.example.com/override/002_texture.png",
            sha256: "sha-override",
            sortOrder: 99
        )
        let cloudLater = VesselTemplate(
            id: "vessel_cloud_0002",
            name: "云端二号盘",
            imageUrl: "https://cdn.example.com/cloud/002.png",
            sortOrder: 20
        )
        let cloudFirst = VesselTemplate(
            id: "vessel_cloud_0001",
            name: "云端一号盘",
            imageUrl: "https://cdn.example.com/cloud/001.png",
            sortOrder: 5
        )
        let payload = RemotePlatingCatalogPayload(
            schemaVersion: 2,
            catalogVersion: "v2",
            vessels: [cloudLater, overrideBuiltin, cloudFirst]
        )

        let merged = PlatingCatalogMerger.merge(builtin: .builtin, remote: payload)
        #expect(merged.vessels.map(\.id) == [
            "vessel_cloud_0001",
            "vessel_cloud_0002",
            "vessel_builtin_000001",
            "vessel_builtin_000002",
            "vessel_builtin_000003",
            "vessel_builtin_000004"
        ])
        let updatedBuiltin = merged.vessels.first(where: { $0.id == "vessel_builtin_000002" })
        #expect(updatedBuiltin?.name == "金葵映青盘·云端新版")
        #expect(updatedBuiltin?.imageUrl == "https://cdn.example.com/override/002.png")
        #expect(updatedBuiltin?.plainImageUrl == "https://cdn.example.com/override/002_plain.png")
        #expect(PlatePickerCategory.options == [.vessel("plate")])
    }

    @MainActor
    @Test("历史盘保留图片，选盘页打开和刷新时只预览在架盘")
    func retiredPlateIsHistoryOnly() throws {
        let id = "vessel_cloud_d45e0ea8"
        let url = "https://example.com/retired.png"
        let payload = RemotePlatingCatalogPayload(retiredUrls: [id: url])
        let catalog = PlatingCatalogMerger.merge(builtin: .builtin, remote: payload)
        let history = try #require(catalog.resolveVessel(id: id))
        #expect(history.imageUrl == url)
        #expect(history.isRetired)
        let photo = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        let initial = PlateSelection(template: history, angle: 15)
        let picker = PlatePickerViewModel(photo: photo, initialSelection: initial)
        #expect(picker.selection.template == PlateTemplate.options.first)
        #expect(picker.selection.placement == initial.placement)
        #expect(!picker.isSelectedPlatePremium)
        let replacement = try #require(catalog.vessels.dropFirst().first)
        picker.reconcileCatalogUpdate(options: [replacement])
        #expect(picker.selection.template == replacement)
        #expect(picker.selection.placement == initial.placement)
        picker.reconcileCatalogUpdate(options: [])
        #expect(picker.selection.template == PlateTemplate.defaultArtwork)
        #expect(!picker.canConfirm)
    }

    @Test("缺少权限的缓存保留离线器皿，下次同步请求完整目录")
    func cachedPlateWithoutAccessNeedsRefresh() throws {
        let directory = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = PlatingCatalogDiskStore(fileURL: directory.appending(path: "plates.json"))
        let plate = VesselTemplate(id: "cloud", name: "青柠盘", imageUrl: "https://example.com/plate.png")
        try disk.save(catalog: RemotePlatingCatalogPayload(catalogVersion: "v1", vessels: [plate]), etag: "v1")
        let store = PlatingCatalogStore(diskStore: disk)
        #expect(store.vessels.contains { $0.id == plate.id })
        #expect(store.etag == nil)
    }

    @Test("同步服务：200 持久化 JSON 与 ETag，304 复用缓存，前台受 5 分钟节流")
    @MainActor
    func syncServiceHandles200And304AndThrottle() async throws {
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let catalogFile = tempDir.appending(path: "Catalog/plating_assets.json")
        let diskStore = PlatingCatalogDiskStore(fileURL: catalogFile)
        let baseURL = try #require(URL(string: "http://127.0.0.1:3000"))
        let store = PlatingCatalogStore(builtin: .builtin, diskStore: diskStore, loadsDiskCacheOnInit: true, baseURL: baseURL)

        let payload = RemotePlatingCatalogPayload(
            schemaVersion: 2,
            catalogVersion: "v-100",
            vessels: [
                VesselTemplate(
                    id: "vessel_cloud_100",
                    name: "新釉盘",
                    imageUrl: "/api/v1/catalog/assets/v100/complete.png",
                    plainImageUrl: "/api/v1/catalog/assets/v100/plain.png",
                    textureImageUrl: "/api/v1/catalog/assets/v100/texture.png",
                    sortOrder: 0,
                    isPro: false
                )
            ],
            retiredUrls: [
                "vessel_retired_001": "/api/v1/catalog/assets/retired/001.png"
            ]
        )

        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_700_000_000))
        let api = StubPlatingCatalogAPI(
            assetBaseURL: baseURL,
            responses: [
                .success(.modified(payload, etag: "\"etag-100\"")),
                .success(.notModified(etag: "\"etag-101\"")),
                .failure(BackendAPIError.networkUnavailable)
            ]
        )
        let service = PlatingCatalogSyncService(
            api: api,
            store: store,
            foregroundThrottleInterval: 300,
            platePickerThrottleInterval: 5,
            now: { clock.withLock { $0 } }
        )

        // 1) Launch -> 200 落盘并刷新 revision，同时相对路径按 baseURL 规范化
        let initialRevision = store.revision
        let outcome1 = await service.syncIfNeeded(trigger: .launch)
        #expect(outcome1 == .updated(catalogVersion: "v-100"))
        #expect(store.revision == initialRevision + 1)
        #expect(store.etag == "\"etag-100\"")
        #expect(store.vessels.first?.id == "vessel_cloud_100")
        #expect(store.vessels.first?.imageUrl == "http://127.0.0.1:3000/api/v1/catalog/assets/v100/complete.png")
        #expect(FileManager.default.fileExists(atPath: catalogFile.path))

        // 冷重启重新从磁盘恢复缓存
        let reloadedStore = PlatingCatalogStore(
            builtin: .builtin,
            diskStore: diskStore,
            loadsDiskCacheOnInit: true,
            baseURL: baseURL
        )
        #expect(reloadedStore.etag == "\"etag-100\"")
        #expect(reloadedStore.vessels.first?.id == "vessel_cloud_100")
        #expect(reloadedStore.resolveVessel(id: "vessel_retired_001")?.isRetired == true)
        #expect(reloadedStore.resolveVessel(id: "vessel_retired_001")?.imageUrl == "http://127.0.0.1:3000/api/v1/catalog/assets/retired/001.png")

        // 2) 120 秒后切前台 -> 被 5 分钟节流拦截
        clock.withLock { $0.addTimeInterval(120) }
        let outcomeThrottled = await service.syncIfNeeded(trigger: .foreground)
        #expect(outcomeThrottled == .throttled)

        // 3) 超过 5 分钟后切前台 -> 携带 If-None-Match 收到 304，复用缓存不改 revision
        clock.withLock { $0.addTimeInterval(200) }
        let revBefore304 = store.revision
        let outcome304 = await service.syncIfNeeded(trigger: .foreground)
        #expect(outcome304 == .notModified)
        #expect(store.revision == revBefore304)
        #expect(PlatingCatalogStore(diskStore: diskStore, baseURL: baseURL).etag == "\"etag-101\"")

        // 4) 离线失败时保留本地已同步数据不降级
        clock.withLock { $0.addTimeInterval(400) }
        let outcomeFailed = await service.syncIfNeeded(trigger: .foreground)
        #expect(outcomeFailed == .failed)
        #expect(store.vessels.first?.id == "vessel_cloud_100")

        let sentETags = await api.receivedETags
        #expect(sentETags == [nil, "\"etag-100\"", "\"etag-101\""])
    }

    @Test("BackendAPIClient 公开拉取 plating-assets：无鉴权头、传递 If-None-Match、识别 304 与 200")
    func backendAPIClientConditionalGetContract() async throws {
        let state = OSAllocatedUnfairLock(initialState: (requests: [URLRequest](), callIndex: 0))
        let payloadData = Data("""
        {
          "schemaVersion": 2,
          "catalogVersion": "ver-2",
          "vessels": [],
          "retiredUrls": {}
        }
        """.utf8)
        let client = BackendAPIClient(
            baseURL: URL(string: "https://api.example.com"),
            store: StubAuthSessionStore(),
            transport: { request in
                let index = state.withLock { box -> Int in
                    box.requests.append(request)
                    let current = box.callIndex
                    box.callIndex += 1
                    return current
                }
                if index == 0 {
                    let response = HTTPURLResponse(
                        url: request.url!,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: ["ETag": "\"abc\""]
                    )!
                    return (payloadData, response)
                } else {
                    let response = HTTPURLResponse(
                        url: request.url!,
                        statusCode: 304,
                        httpVersion: nil,
                        headerFields: ["ETag": "\"abc\""]
                    )!
                    return (Data(), response)
                }
            }
        )

        #expect(client.assetBaseURL?.absoluteString == "https://api.example.com")

        let first = try await client.fetchPlatingAssets(ifNoneMatch: nil, deadline: .now + .seconds(5))
        guard case .modified(let catalog, let etag1) = first else {
            Issue.record("预期 200 modified")
            return
        }
        #expect(catalog.catalogVersion == "ver-2")
        #expect(etag1 == "\"abc\"")

        let second = try await client.fetchPlatingAssets(ifNoneMatch: etag1, deadline: .now + .seconds(5))
        #expect(second == .notModified(etag: "\"abc\""))

        let capturedRequests = state.withLock { $0.requests }
        #expect(capturedRequests.count == 2)
        #expect(capturedRequests[0].url?.absoluteString == "https://api.example.com/api/v1/catalog/plating-assets")
        #expect(capturedRequests[0].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(capturedRequests[0].value(forHTTPHeaderField: "If-None-Match") == nil)
        #expect(capturedRequests[1].value(forHTTPHeaderField: "If-None-Match") == "\"abc\"")
    }

    @Test("双源图片加载器：支持 asset://、绝对 URL 与相对路径，三图分别磁盘缓存，已下架盘子可正常合成")
    func imageLoaderDiskCacheAndRetiredPlateComposition() async throws {
        let tempDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fullPNG = Self.makeSolidPlatePNG(color: .systemTeal, side: 128)
        let thumbPNG = Self.makeSolidPlatePNG(color: .systemOrange, side: 64)
        let plainPNG = Self.makeSolidPlatePNG(color: .systemGray, side: 128)
        let texturePNG = Self.makeSolidPlatePNG(color: .systemPurple, side: 128)
        let foodPNG = Self.makeSolidPlatePNG(color: .systemRed, side: 64)

        let baseURL = try #require(URL(string: "http://127.0.0.1:3000"))
        let pathsLock = OSAllocatedUnfairLock(initialState: [String]())
        let loader = PlatingAssetImageLoader(
            cacheDirectory: tempDir,
            baseURL: baseURL,
            transport: { request in
                let path = request.url?.path ?? ""
                pathsLock.withLock { $0.append(path) }
                let data: Data
                if path.contains("thumb") { data = thumbPNG }
                else if path.contains("plain") { data = plainPNG }
                else if path.contains("texture") { data = texturePNG }
                else { data = fullPNG }
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (data, response)
            }
        )

        // 1) asset:// 直接读取内置资源，不触发网络
        let builtin = VesselTemplate.builtinCatalog.vessels[0]
        let builtinImage = await loader.loadFullImage(for: builtin)
        #expect(builtinImage != nil)

        // 2) 云端单盘三图（含相对路径）：thumb/full/plain/texture 均可加载并写入磁盘
        let remoteTemplate = VesselTemplate(
            id: "vessel_cloud_cache_test",
            name: "云端测试盘",
            imageUrl: "/api/v1/catalog/assets/test/complete.png",
            thumbUrl: "/api/v1/catalog/assets/test/thumb.png",
            plainImageUrl: "/api/v1/catalog/assets/test/plain.png",
            textureImageUrl: "/api/v1/catalog/assets/test/texture.png",
            sha256: "sha256-full-001",
            plainSha256: "sha256-plain-001",
            textureSha256: "sha256-texture-001"
        )
        #expect(await loader.loadImage(for: remoteTemplate, variant: .thumb) != nil)
        #expect(await loader.loadImage(for: remoteTemplate, variant: .full) != nil)
        #expect(await loader.loadImage(for: remoteTemplate, variant: .plain) != nil)
        #expect(await loader.loadImage(for: remoteTemplate, variant: .texture) != nil)

        // 清空内存缓存后再次读取，应命中磁盘缓存不再发网络请求
        loader.removeMemoryCache()
        #expect(await loader.loadImage(for: remoteTemplate, variant: .full) != nil)
        #expect(await loader.loadImage(for: remoteTemplate, variant: .plain) != nil)
        let pathsSnapshot = pathsLock.withLock { $0 }
        #expect(pathsSnapshot == [
            "/api/v1/catalog/assets/test/thumb.png",
            "/api/v1/catalog/assets/test/complete.png",
            "/api/v1/catalog/assets/test/plain.png",
            "/api/v1/catalog/assets/test/texture.png"
        ])

        let expectedDiskFile = try #require(loader.diskFileURL(
            urlString: remoteTemplate.imageUrl,
            assetID: remoteTemplate.id,
            sha256: remoteTemplate.sha256,
            variantTag: PlatingAssetImageVariant.full.rawValue
        ))
        #expect(FileManager.default.fileExists(atPath: expectedDiskFile.path))

        let offline = PlatingAssetImageLoader(cacheDirectory: tempDir, baseURL: baseURL) { _ in
            throw URLError(.notConnectedToInternet)
        }
        let retiredSnapshot = PlatingCatalogMerger.merge(
            remote: RemotePlatingCatalogPayload(retiredUrls: [
                remoteTemplate.id: remoteTemplate.imageUrl,
                builtin.id: "/api/v1/catalog/assets/retired/override.png"
            ]),
            baseURL: baseURL
        )
        #expect(!retiredSnapshot.vessels.contains { $0.id == builtin.id })
        #expect(retiredSnapshot.resolveVessel(id: builtin.id)?.isRetired == true)
        let retired = try #require(retiredSnapshot.resolveVessel(id: remoteTemplate.id))
        #expect(await offline.loadFullImage(for: retired) != nil)
        #expect(await offline.loadImage(for: retired, variant: .thumb) != nil)

        // 3) 已下架盘子通过 retiredUrls 解析并完成真实摆盘合成，不白图
        let snapshot = PlatingCatalogMerger.merge(
            builtin: .builtin,
            remote: RemotePlatingCatalogPayload(
                retiredUrls: ["vessel_retired_legacy": "/api/v1/catalog/assets/retired/legacy.png"]
            ),
            baseURL: baseURL
        )
        let retiredVessel = try #require(snapshot.resolveVessel(id: "vessel_retired_legacy"))
        #expect(retiredVessel.isRetired)

        var photo = PhotoCaptureResult(id: UUID(), originalData: foodPNG, workingImage: foodPNG)
        photo.editableFoodImage = foodPNG
        let composer = PlateImageComposer(imageLoader: loader)
        let composedData = try await composer.compose(photo, selection: PlateSelection(template: retiredVessel))
        #expect(!composedData.isEmpty)
        #expect(UIImage(data: composedData) != nil)
    }
}
