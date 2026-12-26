/**
 * [INPUT]: 依赖 Foundation、MediaImageNormalizer 与 QiShiImagePipeline。
 * [OUTPUT]: 提供账号隔离的食记媒体文件读写、活跃路径追踪、待删队列与孤儿图片清理器 MealMediaFileStore。
 * [POS]: 从 SwiftDataMealPhotoStore 剥离磁盘图片生命周期管理，消除全局静态 activeImagePaths 共享状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

/// 食记图片物理文件管理器：按仓库实例隔离目录与活跃写入路径，封装原子落盘、失效重试和孤儿清扫。
@MainActor
final class MealMediaFileStore {
    let directory: URL
    private let removesDirectoryOnDeinit: Bool
    private(set) var activePaths: Set<String> = []

    private static let orphanPattern = "^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}-[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\\.(display|original|foreground|platingForeground|edible|mask|crop)$"

    var cleanupURL: URL {
        directory.appending(path: "pending-cleanup.json")
    }

    var activeFileNames: [String] {
        activePaths.map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    init(directory: URL, removesDirectoryOnDeinit: Bool) throws {
        self.directory = directory
        self.removesDirectoryOnDeinit = removesDirectoryOnDeinit
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        if removesDirectoryOnDeinit {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func fileURL(for fileName: String) -> URL {
        directory.appending(path: fileName)
    }

    func fileExists(named fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: fileName).path)
    }

    func resetDirectory() throws {
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // =========================================================================
    // 活跃写入路径保护（实例级，防止并发清理误删刚落盘但尚未提交事务的图片）
    // =========================================================================

    func beginActive(_ path: String) {
        activePaths.insert(path)
    }

    func beginActive(_ paths: [String]) {
        activePaths.formUnion(paths)
    }

    func endActive(_ path: String) {
        activePaths.remove(path)
    }

    func endActive(_ paths: [String]) {
        activePaths.subtract(paths)
    }

    func isActive(_ path: String) -> Bool {
        activePaths.contains(path)
    }

    // =========================================================================
    // 图片原子落盘与前景归一化
    // =========================================================================

    func writeImages(_ images: [String: Data], mealID: UUID) async throws -> [(role: String, url: URL)] {
        let entries = images.map { role, data in
            (role: role, data: data, url: directory.appending(path: "\(mealID.uuidString)-\(UUID().uuidString).\(role)"))
        }
        let paths = entries.map { $0.url.path }
        beginActive(paths)
        do {
            try await Task.detached(priority: .userInitiated) {
                var written: [URL] = []
                do {
                    for entry in entries {
                        try entry.data.write(to: entry.url, options: .atomic)
                        written.append(entry.url)
                        if entry.role == "foreground" || entry.role == "platingForeground" {
                            _ = try MediaImageNormalizer().normalizeForegroundForStorage(at: entry.url)
                        }
                    }
                } catch {
                    for file in written { try? FileManager.default.removeItem(at: file) }
                    throw error
                }
            }.value
        } catch {
            endActive(paths)
            throw error
        }
        return entries.map { ($0.role, $0.url) }
    }

    // =========================================================================
    // 删除、失败重试与延迟孤儿清扫
    // =========================================================================

    func remove(_ urls: [URL]) {
        var pending = (try? Data(contentsOf: cleanupURL)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        let rootPath = directory.standardizedFileURL.path
        for url in urls where url.deletingLastPathComponent().standardizedFileURL.path == rootPath {
            QiShiImagePipeline.shared.invalidate(url: url)
            do { try FileManager.default.removeItem(at: url) }
            catch where (error as NSError).code == NSFileNoSuchFileError { }
            catch { pending.append(url.lastPathComponent) }
        }
        if pending.isEmpty {
            try? FileManager.default.removeItem(at: cleanupURL)
        } else if let data = try? JSONEncoder().encode(Array(Set(pending))) {
            try? data.write(to: cleanupURL, options: .atomic)
        }
    }

    func filterOwnedInactiveCandidates(_ urls: [URL]) -> [URL] {
        let rootPath = directory.standardizedFileURL.path
        return urls.filter {
            $0.deletingLastPathComponent().standardizedFileURL.path == rootPath && !activePaths.contains($0.path)
        }
    }

    func retryPendingCleanup(referenced: Set<String>) {
        guard let data = try? Data(contentsOf: cleanupURL),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return }
        try? FileManager.default.removeItem(at: cleanupURL)
        remove(names.filter { !referenced.contains($0) }.map { directory.appending(path: $0) })
    }

    func cleanupOrphanedImages(referenced: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
              let expression = try? NSRegularExpression(pattern: Self.orphanPattern) else { return }
        let orphans = files.filter { url in
            let name = url.lastPathComponent
            return !referenced.contains(name) && !activePaths.contains(url.path)
                && expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
        }
        remove(orphans)
    }

    func collectDeferredMaintenanceTargets(referenced: Set<String>) async -> [URL] {
        let snapshotActive = activePaths
        let directory = self.directory
        let pendingURL = self.cleanupURL
        let pattern = Self.orphanPattern
        return await Task.detached(priority: .utility) {
            var targets: [URL] = []
            if let data = try? Data(contentsOf: pendingURL),
               let names = try? JSONDecoder().decode([String].self, from: data) {
                try? FileManager.default.removeItem(at: pendingURL)
                targets.append(contentsOf: names.filter { !referenced.contains($0) }.map { directory.appending(path: $0) })
            }
            if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
               let expression = try? NSRegularExpression(pattern: pattern) {
                let orphans = files.filter { url in
                    let name = url.lastPathComponent
                    return !referenced.contains(name) && !snapshotActive.contains(url.path)
                        && expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
                }
                targets.append(contentsOf: orphans)
            }
            return targets
        }.value
    }
}
