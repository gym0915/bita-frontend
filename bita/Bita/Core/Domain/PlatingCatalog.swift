/**
 * [INPUT]: 依赖 Foundation、Observation、os、BackendConfiguration 与 PlateSelection 内置器皿模型。
 * [OUTPUT]: 提供 PlatingAssetSource、RemotePlatingCatalogPayload、PlatingCatalogSnapshot、PlatingCatalogMerger、PlatingCatalogDiskStore 与 PlatingCatalogStore。
 * [POS]: 动态摆盘目录的领域真相源与本地优先存储中心，合并内置与云端单盘三图实体，仅为权限完整的缓存恢复 ETag，支持相对路径解析与已下架盘子兜底。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import os

enum PlatingAssetSource: Equatable, Hashable, Sendable {
    case bundle(name: String)
    case remote(url: URL)

    init?(rawValue: String, baseURL: URL? = nil) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("asset://") {
            let name = String(trimmed.dropFirst("asset://".count))
            guard !name.isEmpty else { return nil }
            self = .bundle(name: name)
            return
        }
        if trimmed.hasPrefix("/") {
            guard let base = baseURL ?? BackendConfiguration.current.baseURL,
                  let resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL,
                  let scheme = resolved.scheme?.lowercased(),
                  scheme == "https" || scheme == "http",
                  let host = resolved.host, !host.isEmpty else {
                return nil
            }
            self = .remote(url: resolved)
            return
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        self = .remote(url: url)
    }

    static func bundleAssetName(from rawValue: String) -> String? {
        guard case .bundle(let name) = Self(rawValue: rawValue) else { return nil }
        return name
    }

    static func remoteURL(from rawValue: String, baseURL: URL? = nil) -> URL? {
        guard case .remote(let url) = Self(rawValue: rawValue, baseURL: baseURL) else { return nil }
        return url
    }

    /// 若为相对路径（如 /api/v1/catalog/assets/...），拼接 baseURL 返回规范绝对链接；否则原样返回。
    static func normalizedURLString(_ rawValue: String, baseURL: URL? = nil) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"),
              let resolved = remoteURL(from: trimmed, baseURL: baseURL) else {
            return trimmed
        }
        return resolved.absoluteString
    }
}

/// 后端 GET /api/v1/catalog/plating-assets 统一单盘三图契约与本地落盘载荷。
struct RemotePlatingCatalogPayload: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let catalogVersion: String?
    let vessels: [VesselTemplate]
    let retiredUrls: [String: String]

    init(
        schemaVersion: Int = 2,
        catalogVersion: String? = nil,
        vessels: [VesselTemplate] = [],
        retiredUrls: [String: String] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.catalogVersion = catalogVersion
        self.vessels = vessels
        self.retiredUrls = retiredUrls
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, catalogVersion, vessels, retiredUrls
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        catalogVersion = try container.decodeIfPresent(String.self, forKey: .catalogVersion)
        vessels = Self.decodeLossyArray(VesselTemplate.self, from: container, forKey: .vessels)
        retiredUrls = try container.decodeIfPresent([String: String].self, forKey: .retiredUrls) ?? [:]
    }

    /// 跳过单条字段损坏的云端条目，避免整份目录降级。
    private static func decodeLossyArray<Element: Decodable>(
        _ type: Element.Type,
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> [Element] {
        guard container.contains(key),
              var list = try? container.nestedUnkeyedContainer(forKey: key) else {
            return []
        }
        var results: [Element] = []
        while !list.isAtEnd {
            if let item = try? list.decode(Element.self) {
                results.append(item)
            } else {
                _ = try? list.decode(DiscardableJSON.self)
            }
        }
        return results
    }

    private struct DiscardableJSON: Decodable {
        init(from decoder: Decoder) throws {
            _ = try? decoder.singleValueContainer()
        }
    }
}

/// 合并内置目录与云端目录后的不可变快照。
struct PlatingCatalogSnapshot: Equatable, Sendable {
    let catalogVersion: String?
    let vessels: [VesselTemplate]
    let defaultArtwork: VesselTemplate
    let retiredUrls: [String: String]

    static var builtin: PlatingCatalogSnapshot {
        let embedded = VesselTemplate.builtinCatalog
        return PlatingCatalogSnapshot(
            catalogVersion: nil,
            vessels: embedded.vessels,
            defaultArtwork: embedded.defaultArtwork,
            retiredUrls: [:]
        )
    }

    /// 按活跃器皿 -> 已下架盘子映射的顺序解析，保证历史食记与食谱不白图。
    func resolveVessel(id: String, baseURL: URL? = nil) -> VesselTemplate? {
        if let active = vessels.first(where: { $0.id == id }) {
            return active
        }
        if let retiredURL = retiredUrls[id],
           PlatingAssetSource(rawValue: retiredURL, baseURL: baseURL) != nil {
            let normalized = PlatingAssetSource.normalizedURLString(retiredURL, baseURL: baseURL)
            return VesselTemplate.retired(id: id, imageUrl: normalized)
        }
        return nil
    }
}

/// 纯函数双源合并器：同 ID 云端覆盖内置，云端新盘按 sortOrder 排在前面，并兼容相对路径补全。
enum PlatingCatalogMerger {
    static func merge(
        builtin: PlatingCatalogSnapshot = .builtin,
        remote: RemotePlatingCatalogPayload?,
        baseURL: URL? = nil
    ) -> PlatingCatalogSnapshot {
        guard let remote, remote.schemaVersion == 2 else {
            return builtin
        }

        let validRemote = deduplicatedValid(remote.vessels, baseURL: baseURL)
        let activeIDs = Set(validRemote.map(\.id))

        var cleanRetired: [String: String] = [:]
        for (id, rawURL) in remote.retiredUrls {
            let cleanID = id.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanID.isEmpty, !activeIDs.contains(cleanID),
                  PlatingAssetSource(rawValue: cleanURL, baseURL: baseURL) != nil else { continue }
            cleanRetired[cleanID] = PlatingAssetSource.normalizedURLString(cleanURL, baseURL: baseURL)
        }

        return PlatingCatalogSnapshot(
            catalogVersion: remote.catalogVersion,
            vessels: mergeVessels(
                builtin: builtin.vessels.filter { cleanRetired[$0.id] == nil },
                remote: validRemote
            ),
            defaultArtwork: builtin.defaultArtwork,
            retiredUrls: cleanRetired
        )
    }

    private static func mergeVessels(
        builtin: [VesselTemplate],
        remote: [VesselTemplate]
    ) -> [VesselTemplate] {
        guard !remote.isEmpty else { return builtin }

        let builtinIDs = Set(builtin.map(\.id))
        var overrides: [String: VesselTemplate] = [:]
        var cloudOnly: [(index: Int, item: VesselTemplate)] = []

        for (index, item) in remote.enumerated() {
            if builtinIDs.contains(item.id) {
                overrides[item.id] = item
            } else {
                cloudOnly.append((index, item))
            }
        }

        let sortedCloudOnly = cloudOnly.sorted { lhs, rhs in
            let leftOrder = lhs.item.sortOrder ?? Int.max
            let rightOrder = rhs.item.sortOrder ?? Int.max
            return leftOrder == rightOrder ? lhs.index < rhs.index : leftOrder < rightOrder
        }.map(\.item)

        let mergedBuiltin = builtin.map { item in
            overrides[item.id] ?? item
        }

        return sortedCloudOnly + mergedBuiltin
    }

    private static func deduplicatedValid(
        _ items: [VesselTemplate],
        baseURL: URL?
    ) -> [VesselTemplate] {
        var seen: Set<String> = []
        var result: [VesselTemplate] = []
        for item in items {
            let key = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty,
                  seen.insert(key).inserted,
                  PlatingAssetSource(rawValue: item.imageUrl, baseURL: baseURL) != nil else {
                continue
            }
            result.append(item.resolvingRelativeURLs(relativeTo: baseURL))
        }
        return result
    }
}

/// 本地目录缓存文件读写（Application Support/Catalog/plating_assets.json）。
struct PlatingCatalogDiskStore: Sendable {
    struct CachedEnvelope: Codable, Equatable, Sendable {
        let etag: String?
        let savedAt: Date
        let catalog: RemotePlatingCatalogPayload
    }

    let fileURL: URL

    init(fileURL: URL = Self.defaultFileURL) {
        self.fileURL = fileURL
    }

    static var defaultFileURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Catalog", directoryHint: .isDirectory)
            .appending(path: "plating_assets.json", directoryHint: .notDirectory)
    }

    func load() -> CachedEnvelope? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let envelope = try? decoder.decode(CachedEnvelope.self, from: data),
           envelope.catalog.schemaVersion == 2 {
            return envelope
        }
        if let rawPayload = try? decoder.decode(RemotePlatingCatalogPayload.self, from: data),
           rawPayload.schemaVersion == 2 {
            return CachedEnvelope(etag: rawPayload.catalogVersion, savedAt: .distantPast, catalog: rawPayload)
        }
        return nil
    }

    func save(catalog: RemotePlatingCatalogPayload, etag: String?, savedAt: Date = Date()) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let envelope = CachedEnvelope(etag: etag, savedAt: savedAt, catalog: catalog)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(envelope)
        try data.write(to: fileURL, options: .atomic)
    }

    func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// 线程安全且可被 SwiftUI 自动订阅的动态摆盘目录状态容器。
final class PlatingCatalogStore: Observable, @unchecked Sendable {
    static let shared = PlatingCatalogStore(loadsDiskCacheOnInit: !isRunningUnitTests)

    private struct State: Sendable {
        var snapshot: PlatingCatalogSnapshot
        var etag: String?
        var revision: Int
    }

    private let _$observationRegistrar = ObservationRegistrar()
    private let lock: OSAllocatedUnfairLock<State>
    private let builtin: PlatingCatalogSnapshot
    let diskStore: PlatingCatalogDiskStore

    init(
        builtin: PlatingCatalogSnapshot = .builtin,
        diskStore: PlatingCatalogDiskStore = PlatingCatalogDiskStore(),
        loadsDiskCacheOnInit: Bool = true,
        baseURL: URL? = nil
    ) {
        self.builtin = builtin
        self.diskStore = diskStore
        if loadsDiskCacheOnInit, let cached = diskStore.load() {
            let merged = PlatingCatalogMerger.merge(builtin: builtin, remote: cached.catalog, baseURL: baseURL)
            let hasAccessFlags = cached.catalog.vessels.allSatisfy { $0.isPro != nil }
            let initialETag = hasAccessFlags ? (cached.etag ?? cached.catalog.catalogVersion) : nil
            self.lock = OSAllocatedUnfairLock(initialState: State(snapshot: merged, etag: initialETag, revision: 0))
        } else {
            self.lock = OSAllocatedUnfairLock(initialState: State(snapshot: builtin, etag: nil, revision: 0))
        }
    }

    var snapshot: PlatingCatalogSnapshot {
        _$observationRegistrar.access(self, keyPath: \.snapshot)
        return lock.withLock { $0.snapshot }
    }

    var revision: Int {
        _$observationRegistrar.access(self, keyPath: \.revision)
        return lock.withLock { $0.revision }
    }

    var etag: String? {
        lock.withLock { $0.etag }
    }

    var vessels: [VesselTemplate] {
        snapshot.vessels
    }

    var defaultArtwork: VesselTemplate {
        snapshot.defaultArtwork
    }

    var retiredUrls: [String: String] {
        snapshot.retiredUrls
    }

    func resolveVessel(id: String, baseURL: URL? = nil) -> VesselTemplate? {
        snapshot.resolveVessel(id: id, baseURL: baseURL)
    }

    /// 持久化新目录并原子更新内存快照，通知 SwiftUI 视图刷新。
    @discardableResult
    func applyRemoteCatalog(
        _ payload: RemotePlatingCatalogPayload,
        etag: String?,
        baseURL: URL? = nil,
        savedAt: Date = Date()
    ) throws -> PlatingCatalogSnapshot {
        let effectiveETag = etag?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? payload.catalogVersion?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let merged = PlatingCatalogMerger.merge(builtin: builtin, remote: payload, baseURL: baseURL)
        try diskStore.save(catalog: payload, etag: effectiveETag, savedAt: savedAt)
        updateState(snapshot: merged, etag: effectiveETag)
        return merged
    }

    /// 仅更新缓存的 ETag（304 Not Modified 时复用当前本地目录）。
    func updateETagIfPresent(_ etag: String?) throws {
        guard let clean = etag?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else { return }
        guard clean != self.etag, let cached = diskStore.load() else { return }
        try diskStore.save(catalog: cached.catalog, etag: clean, savedAt: cached.savedAt)
        lock.withLock { $0.etag = clean }
    }

    /// 重置回内置目录（供单元测试隔离或故障恢复使用）。
    func resetToBuiltin(removeDiskCache: Bool = false) {
        if removeDiskCache {
            diskStore.remove()
        }
        updateState(snapshot: builtin, etag: nil)
    }

    private func updateState(snapshot: PlatingCatalogSnapshot, etag: String?) {
        _$observationRegistrar.withMutation(of: self, keyPath: \.snapshot) {
            _$observationRegistrar.withMutation(of: self, keyPath: \.revision) {
                lock.withLock { state in
                    state.snapshot = snapshot
                    state.etag = etag
                    state.revision &+= 1
                }
            }
        }
    }

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
