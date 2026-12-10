/**
 * [INPUT]: 依赖菜谱请求快照、菜谱草稿和图像识别模型。
 * [OUTPUT]: 提供 AI 服务协议、流式事件和错误类型。
 * [POS]: 定义 AI 客户端与业务入口之间的调用契约。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

protocol RecipeDraftGenerating: Sendable {
    func generateDraft(from sourceText: String) async throws -> RecipeDraft
    func streamDraft(from sourceText: String) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error>
}

protocol RecipeSnapshotGenerating: RecipeDraftGenerating {
    func snapshot(for sourceText: String) -> RecipeGenerationRequestSnapshot
    func generateDraft(snapshot: RecipeGenerationRequestSnapshot) async throws -> RecipeDraft
    func streamDraft(snapshot: RecipeGenerationRequestSnapshot) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error>
}

extension RecipeSnapshotGenerating {
    func streamDraft(snapshot: RecipeGenerationRequestSnapshot) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error> {
        try await streamDraft(from: snapshot.sourceText)
    }
}

enum RecipeDraftStreamEvent: Equatable, Sendable {
    case contentDelta(String)
    case reset
    case completed(RecipeDraft)
}

protocol ObjectRecognizing: Sendable {
    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition
    func streamMealAnalysis(in image: Data) async throws -> AsyncThrowingStream<MealAnalysisEvent, Error>
}

enum MealAnalysisEvent: Sendable {
    case thinking
    case content(String)
    case reset
    case completed(ObjectRecognition)
}

extension ObjectRecognizing {
    func streamMealAnalysis(in image: Data) async throws -> AsyncThrowingStream<MealAnalysisEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let result = try await recognizeForeground(image, language: "zh-CN", source: "食记")
                    continuation.yield(.completed(result))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

enum ObjectRecognitionLogContext {
    @TaskLocal static var requestID: UUID?
}

enum ObjectRecognitionCoordinateError: Error, Sendable {
    case invalidCoordinates
}

extension ObjectRecognizing {
    /// 两个拍照入口共用同一前景尺寸、坐标校验和重试规则。
    func recognizeForeground(_ image: Data, language: String, source: String = "未指定", recordID: UUID? = nil) async throws -> ObjectRecognition {
        let requestID = UUID()
        let context = "来源=\(source) 记录ID=\(recordID?.uuidString ?? "无") 请求ID=\(requestID)"
        QiShiLogger.info(.llm, "前景识别开始 \(context) 语言=\(language) 图片字节数=\(image.count)")
        let size: PixelSize
        let upload: Data
        do {
            (size, upload) = try await Task.detached(priority: .utility) {
                let size = try PhotoSubjectExtractor.orientedPixelSize(of: image)
                let upload = try PhotoSubjectExtractor.prepareImage(image, maxPixelSize: 1536)
                return (size, upload.data)
            }.value
            try Task.checkCancellation()
        } catch {
            if Task.isCancelled || error is CancellationError {
                QiShiLogger.info(.llm, "前景识别取消 \(context) 阶段=准备图片")
                throw CancellationError()
            }
            QiShiLogger.error(.llm, "前景图片准备失败 \(context) 错误=\(QiShiLogger.describe(error))")
            throw error
        }
        QiShiLogger.info(.llm, "前景图片准备完成 \(context) 前景尺寸=\(size.width)x\(size.height) 上传字节数=\(upload.count)")
        for attempt in 1...3 {
            do {
                try Task.checkCancellation()
                QiShiLogger.info(.llm, "前景识别请求 \(context) 次数=\(attempt)/3")
                let entity = recordID.map { PromptInvocationContext.Entity(type: source == "食谱详情" ? "recipe" : "meal", id: $0) }
                var result = try await PromptInvocationContext.$entity.withValue(entity) {
                    try await ObjectRecognitionLogContext.$requestID.withValue(requestID) {
                        try await recognizeObject(in: upload, language: language)
                    }
                }
                try Task.checkCancellation()
                if result.isPlatable != nil {
                    do {
                        result.foregroundCoordinates = try MobileSAMCoordinateMapper().foregroundCoordinates(for: result, size: size)
                    } catch let error as MobileSAMCoordinateMappingError {
                        QiShiLogger.warning(.llm, "前景坐标换算失败 \(context) 次数=\(attempt)/3 坐标=\(String(describing: result.subjectPoints)) 错误=\(QiShiLogger.describe(error))")
                        throw ObjectRecognitionCoordinateError.invalidCoordinates
                    }
                }
                QiShiLogger.info(.llm, "前景识别完成 \(context) 次数=\(attempt)/3 可摆盘=\(String(describing: result.isPlatable)) 归一化坐标=\(String(describing: result.subjectPoints)) 前景像素坐标=\(String(describing: result.foregroundCoordinates?.subjectPoints))")
                return result
            } catch is ObjectRecognitionCoordinateError {
                if attempt == 3 {
                    QiShiLogger.error(.llm, "前景坐标连续校验失败 \(context) 次数=3/3，将提示用户")
                    throw ObjectRecognitionCoordinateError.invalidCoordinates
                }
                QiShiLogger.warning(.llm, "前景坐标校验失败 \(context) 次数=\(attempt)/3，将重新请求")
            } catch let error as QiShiAIError where (error == .emptyResponse || error == .invalidResponse || error == .validationFailed) && !Task.isCancelled {
                if attempt == 3 { throw error }
                QiShiLogger.warning(.llm, "前景结果校验失败 \(context) 次数=\(attempt)/3，将重新请求 错误=\(error)")
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? QiShiAIError) == .cancelled {
                    QiShiLogger.info(.llm, "前景识别取消 \(context) 次数=\(attempt)/3")
                } else {
                    QiShiLogger.error(.llm, "前景识别请求失败 \(context) 次数=\(attempt)/3，不重试 错误=\(QiShiLogger.describe(error))")
                }
                throw error
            }
        }
        throw ObjectRecognitionCoordinateError.invalidCoordinates
    }

}

#if DEBUG
struct FixtureObjectRecognizer: ObjectRecognizing {
    var isPlatable: Bool = false
    var slowMealAnalysis: Bool = false
    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        ObjectRecognition(name: language == "en-US" ? "Food" : "食物", edible: true, language: language,
                          isPlatable: isPlatable,
                          subjectPoints: isPlatable ? [[1, 2], [9, 2], [9, 8], [1, 8]] : nil)
    }

    func streamMealAnalysis(in image: Data) async throws -> AsyncThrowingStream<MealAnalysisEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if slowMealAnalysis {
                        continuation.yield(.thinking)
                        try await Task.sleep(for: .milliseconds(500))
                        continuation.yield(.content(#"{"name":"食物","#))
                        try await Task.sleep(for: .seconds(8))
                    }
                    let result = try await recognizeForeground(image, language: "zh-CN", source: "食记")
                    continuation.yield(.completed(result))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif

protocol AIConnectionTesting: Sendable {
    func testConnection() async throws
}

enum QiShiAIError: Error, Equatable, Sendable, CustomStringConvertible {
    case apiKeyNotConfigured
    case offline
    case unauthorized
    case rateLimited
    case serverUnavailable
    case timeout
    case cancelled
    case emptyResponse
    case invalidResponse
    case configurationFailure
    case validationFailed
    case storageFailure
    case unknown

    var description: String {
        switch self {
        case .apiKeyNotConfigured: "AI API key is not configured"
        case .offline: "The network is unavailable"
        case .unauthorized: "AI authentication failed"
        case .rateLimited: "The AI service rate limit was reached"
        case .serverUnavailable: "The AI service is unavailable"
        case .timeout: "The AI request timed out"
        case .cancelled: "The AI request was cancelled"
        case .emptyResponse: "The AI service returned no content"
        case .invalidResponse: "The AI response could not be decoded"
        case .configurationFailure: "The recipe prompt is missing or invalid"
        case .validationFailed: "The recipe draft failed validation"
        case .storageFailure: "Secure key storage failed"
        case .unknown: "The AI request failed"
        }
    }

    var localizationKey: String {
        switch self {
        case .apiKeyNotConfigured: "settings.deepseek.error.notConfigured"
        case .offline: "settings.deepseek.error.offline"
        case .unauthorized: "settings.deepseek.error.unauthorized"
        case .rateLimited: "settings.deepseek.error.rateLimited"
        case .serverUnavailable: "settings.deepseek.error.serverUnavailable"
        case .timeout: "settings.deepseek.error.timeout"
        case .cancelled: "settings.deepseek.error.cancelled"
        case .emptyResponse: "settings.deepseek.error.emptyResponse"
        case .invalidResponse: "settings.deepseek.error.invalidResponse"
        case .configurationFailure: "settings.deepseek.error.configurationFailure"
        case .validationFailed: "settings.deepseek.error.validationFailed"
        case .storageFailure: "settings.deepseek.error.storageFailure"
        case .unknown: "settings.deepseek.error.unknown"
        }
    }
}
