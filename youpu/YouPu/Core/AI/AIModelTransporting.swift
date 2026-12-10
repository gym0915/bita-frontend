import Foundation

/// 与具体模型厂商解耦的业务场景枚举；由具体 Transport 实现映射为模型名、推理强度或 BFF 路由。
enum AITaskScene: String, Sendable, Equatable {
    case standard
    case recipeDraft
    case recipeMealNutrition
    case dishRegion
    case mealImage
    case mealEdit
}

/// 统一模型调用元数据（记录于分析快照与审计日志中）。
struct AIModelMetadata: Sendable, Equatable {
    let provider: String
    let modelName: String
}

/// 统一的非流式文本生成响应。
struct AITextGenerationResponse: Sendable, Equatable {
    let text: String
    let metadata: AIModelMetadata
}

/// 底层 AI 模型传输抽象协议：
/// 业务用例层（入谱、营养分析、食记编辑、物品识别）只依赖此协议，完全屏蔽厂商协议、Keychain 鉴权与 HTTP/SSE 细节。
/// 未来切换至自家后端 BFF 时，只需新增一个实现并替换注入，所有 ViewModel 与页面零改动。
protocol AIModelTransporting: Sendable {
    func metadata(for scene: AITaskScene) -> AIModelMetadata

    func generateText(
        instructions: String,
        input: String,
        schema: JSONValue?,
        scene: AITaskScene
    ) async throws -> AITextGenerationResponse

    func streamText(
        instructions: String,
        input: String,
        schema: JSONValue?,
        scene: AITaskScene
    ) async throws -> AsyncThrowingStream<String, Error>

    func analyzeImage(
        instructions: String,
        image: Data,
        inputText: String,
        schema: JSONValue,
        schemaName: String,
        scene: AITaskScene
    ) async throws -> Data
}

extension AIModelTransporting {
    func generateText(
        instructions: String,
        input: String,
        schema: JSONValue? = nil,
        scene: AITaskScene
    ) async throws -> AITextGenerationResponse {
        var text = ""
        let stream = try await streamText(
            instructions: instructions,
            input: input,
            schema: schema,
            scene: scene
        )
        for try await chunk in stream {
            text += chunk
        }
        return AITextGenerationResponse(text: text, metadata: metadata(for: scene))
    }

    func streamText(
        instructions: String,
        input: String,
        schema: JSONValue?,
        scene: AITaskScene
    ) async throws -> AsyncThrowingStream<String, Error> {
        let response = try await generateText(
            instructions: instructions,
            input: input,
            schema: schema,
            scene: scene
        )
        return AsyncThrowingStream { continuation in
            continuation.yield(response.text)
            continuation.finish()
        }
    }

    func analyzeImage(
        instructions: String,
        image: Data,
        inputText: String,
        schema: JSONValue,
        schemaName: String,
        scene: AITaskScene
    ) async throws -> Data {
        throw QiShiAIError.configurationFailure
    }
}
