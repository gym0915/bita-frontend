/**
 * [INPUT]: 依赖 SwiftData 和提示词调用记录。
 * [OUTPUT]: 提供调用记录的持久化接口和存储实现。
 * [POS]: 账号上下文打开指定记录库。测试可使用内存库。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData

struct PromptDescriptor: Sendable {
    let name: String
    let version: String
    var resourceName: String { "\(name)-v\(version)" }

    static let recipe = Self(name: "recipe-structuring-prompt", version: "1.2.0")
    static let meal = Self(name: "food-image-nutrition-prompt", version: "1.2.0")
    static let object = Self(name: "object-recognition-and-plating-prompt", version: "1.1.0")
    static let connectionTest = Self(name: "ConnectionTest", version: "1")
}

struct PromptInvocation: Sendable {
    let id: UUID
    let returnedAt: Date
    let purpose: String
    let promptName: String
    let promptVersion: String
    let provider: String
    let modelName: String
    let temperature: Double
    let reasoningEffort: String
    let entityType: String?
    let entityID: UUID?
}

enum PromptInvocationContext {
    struct Entity: Sendable {
        let type: String
        let id: UUID
    }
    @TaskLocal static var entity: Entity?
}

@Model
final class PromptInvocationRecord {
    @Attribute(.unique) var id: UUID
    var returnedAt: Date
    var purpose: String
    var promptName: String
    var promptVersion: String
    var provider: String
    var modelName: String
    var temperature: Double
    var reasoningEffort: String
    var entityType: String?
    var entityID: UUID?

    init(_ invocation: PromptInvocation) {
        id = invocation.id
        returnedAt = invocation.returnedAt
        purpose = invocation.purpose
        promptName = invocation.promptName
        promptVersion = invocation.promptVersion
        provider = invocation.provider
        modelName = invocation.modelName
        temperature = invocation.temperature
        reasoningEffort = invocation.reasoningEffort
        entityType = invocation.entityType
        entityID = invocation.entityID
    }
}

protocol PromptInvocationStoring: Sendable {
    func save(_ invocation: PromptInvocation) async throws
}

actor SwiftDataPromptInvocationStore: PromptInvocationStoring {
    private let inMemory: Bool
    private let storeURL: URL?
    private var container: ModelContainer?

    /// 延迟到首次写入时再打开数据库，避免冷启动阶段阻塞主线程。
    init(inMemory: Bool = false, storeURL: URL? = nil) {
        self.inMemory = inMemory
        self.storeURL = storeURL
    }

    init(opening storeURL: URL) throws {
        inMemory = false
        self.storeURL = storeURL
        container = try Self.makeContainer(inMemory: false, storeURL: storeURL)
    }

    private func resolvedContainer() throws -> ModelContainer {
        if let container { return container }
        let created = try Self.makeContainer(inMemory: inMemory, storeURL: storeURL)
        container = created
        return created
    }

    private static func makeContainer(inMemory: Bool, storeURL: URL?) throws -> ModelContainer {
        let schema = Schema([PromptInvocationRecord.self])
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            let url = storeURL ?? URL.applicationSupportDirectory.appending(path: "PromptInvocations.store")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            configuration = ModelConfiguration("PromptInvocations", schema: schema, url: url, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: configuration)
    }

    func save(_ invocation: PromptInvocation) throws {
        let context = ModelContext(try resolvedContainer())
        context.insert(PromptInvocationRecord(invocation))
        try context.save()
    }
}

struct UnavailablePromptInvocationStore: PromptInvocationStoring {
    func save(_ invocation: PromptInvocation) async throws {
        throw CocoaError(.fileWriteUnknown)
    }
}
