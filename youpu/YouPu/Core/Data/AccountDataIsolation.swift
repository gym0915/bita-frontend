/**
 * [INPUT]: 依赖 Application Support 和认证提供的用户 ID。
 * [OUTPUT]: 提供账号业务库、活跃任务、同步队列、媒体队列、缓存索引和临时路径。
 * [POS]: 业务库、图片和队列按账号隔离。媒体文件名相对 MealImages。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct AccountStorageLayout: Sendable {
    let applicationSupport: URL
    let directory: URL

    init(userId: String, applicationSupport: URL = .applicationSupportDirectory) {
        self.applicationSupport = applicationSupport
        directory = applicationSupport.appending(path: "Accounts", directoryHint: .isDirectory)
            .appending(path: Self.safeUserId(userId), directoryHint: .isDirectory)
    }

    var activeRecipeJobs: URL { directory.appending(path: "active-recipe-jobs.json") }
    var activeMealJobs: URL { directory.appending(path: "active-meal-jobs.json") }
    var recipeStore: URL { directory.appending(path: "YouPuMobileSAM.store") }
    var mealStore: URL { directory.appending(path: "MealRecords-v5.store") }
    var mealImages: URL { directory.appending(path: "MealImages", directoryHint: .isDirectory) }
    var recipeImages: URL { directory.appending(path: "RecipeImages", directoryHint: .isDirectory) }
    var pendingSync: URL { directory.appending(path: "pending-sync.json") }

    var syncCursor: URL { directory.appending(path: "sync-cursor.json") }

    var pendingMediaUploads: URL { directory.appending(path: "pending-media-uploads.json") }
    var mediaCacheIndex: URL { directory.appending(path: "media-cache-index.json") }
    var mediaTempDirectory: URL { directory.appending(path: "MediaTemp", directoryHint: .isDirectory) }

    func mediaFileURL(named fileName: String) -> URL? {
        guard !fileName.isEmpty, fileName != ".", fileName != "..",
              !fileName.contains("/"), !fileName.contains("\\"), !fileName.contains("\0") else { return nil }
        return mealImages.appending(path: fileName, directoryHint: .notDirectory)
    }

    static func safeUserId(_ userId: String) -> String {
        // 转义大写字节与下划线，确保大小写不敏感的卷上也没有路径冲突。
        if userId.isEmpty { return "_" }
        if userId == "." || userId == ".." { return userId == "." ? "_2e" : "_2e_2e" }
        return userId.utf8.map { byte in
            switch byte {
            case 97...122, 48...57, 45, 46:
                String(UnicodeScalar(byte))
            default:
                String(format: "_%02x", Int(byte))
            }
        }.joined()
    }
}
