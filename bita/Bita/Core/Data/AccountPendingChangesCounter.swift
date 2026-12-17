/**
 * [INPUT]: 依赖账号同步队列与媒体上传队列。
 * [OUTPUT]: 提供账号未同步实体数量。
 * [POS]: 只读账号文件，按实体类型和 ID 去重。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
enum AccountPendingChangesCounter {
    static func count(for userId: String, applicationSupport: URL = .applicationSupportDirectory) -> Int {
        let layout = AccountStorageLayout(userId: userId, applicationSupport: applicationSupport)
        let mutations = (try? FileAccountPendingSyncStore(applicationSupport: applicationSupport).records(for: userId)) ?? []
        var keys = Set(mutations.map(\.entityKey))
        let uploads = (try? AccountPendingMediaUploadStore(layout: layout).load()) ?? []
        for item in uploads where item.state != .ready {
            switch item.ownerEntityType {
            case .recipe: keys.insert(.init(entityType: .recipe, entityId: item.ownerEntityId))
            case .meal: keys.insert(.init(entityType: .meal, entityId: item.ownerEntityId))
            case .recipeAnalysis: continue
            }
        }
        return keys.count
    }
}
