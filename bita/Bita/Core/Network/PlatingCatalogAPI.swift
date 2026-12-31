/**
 * [INPUT]: 依赖 BackendAPIClient 公开条件 GET 通道与 RemotePlatingCatalogPayload 契约。
 * [OUTPUT]: 提供 PlatingCatalogFetchResult、PlatingCatalogAPIProviding 与 BackendAPIClient 的目录同步实现。
 * [POS]: 封装 GET /api/v1/catalog/plating-assets 公开只读拉取（支持 If-None-Match 与 304/ETag，暴露 baseURL 用于相对路径补全），供 PlatingCatalogSyncService 调用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum PlatingCatalogFetchResult: Equatable, Sendable {
    case notModified(etag: String?)
    case modified(RemotePlatingCatalogPayload, etag: String?)
}

protocol PlatingCatalogAPIProviding: Sendable {
    var assetBaseURL: URL? { get }

    func fetchPlatingAssets(
        ifNoneMatch etag: String?,
        deadline: ContinuousClock.Instant
    ) async throws -> PlatingCatalogFetchResult
}

extension PlatingCatalogAPIProviding {
    var assetBaseURL: URL? { nil }
}

extension BackendAPIClient: PlatingCatalogAPIProviding {
    var assetBaseURL: URL? { baseURL }

    func fetchPlatingAssets(
        ifNoneMatch etag: String?,
        deadline: ContinuousClock.Instant
    ) async throws -> PlatingCatalogFetchResult {
        let response: ConditionalGetResponse<RemotePlatingCatalogPayload> = try await publicConditionalGet(
            "catalog/plating-assets",
            ifNoneMatch: etag,
            deadline: deadline
        )
        switch response {
        case .notModified(let responseETag):
            return .notModified(etag: responseETag)
        case .modified(let payload, let responseETag):
            return .modified(payload, etag: responseETag)
        }
    }
}
