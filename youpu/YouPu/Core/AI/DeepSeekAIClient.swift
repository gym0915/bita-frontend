/**
 * [INPUT]: 依赖 DeepSeek 请求配置、传输和 API Key 存储。
 * [OUTPUT]: 提供菜谱快照生成、菜谱流式生成和图像识别。
 * [POS]: 将业务请求转换为 DeepSeek 请求，并解码、校验响应。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

private struct ObjectRecognitionHeader: Decodable {
    let name: String
    let edible: Bool
    let isPlatable: Bool

    enum CodingKeys: String, CodingKey {
        case name, edible
        case isPlatable = "is_platable"
    }
}

struct MealAnalysisResponse: Decodable {
    let name: String
    let edible: Bool
    let foods: [ObjectRecognition.Food]
    let summary: String
}

enum AIJSONExtractionError: Error, Equatable { case empty, invalid }

enum AIJSONResponse {
    static func extract(_ raw: String, requestID: String = UUID().uuidString) throws -> Data {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIJSONExtractionError.empty }
        func objectData(_ value: Substring) -> Data? {
            let data = Data(value.utf8)
            guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { return nil }
            DeepSeekTransport.logContent(String(value), stage: "extractedJSON", requestID: requestID)
            return data
        }
        if let data = objectData(text[...]) { return data }
        // 逐个检查完整对象，忽略字符串内的花括号和转义引号。
        var cursor = text.startIndex
        while cursor < text.endIndex, let start = text[cursor...].firstIndex(of: "{") {
            var depth = 0
            var quoted = false
            var escaped = false
            var next = text.endIndex
            for index in text.indices[start...] {
                let char = text[index]
                if quoted {
                    if escaped { escaped = false }
                    else if char == "\\" { escaped = true }
                    else if char == "\"" { quoted = false }
                } else if char == "\"" { quoted = true }
                else if char == "{" { depth += 1 }
                else if char == "}" {
                    depth -= 1
                    if depth == 0 {
                        if let data = objectData(text[start...index]) { return data }
                        next = text.index(after: index)
                        break
                    }
                }
            }
            cursor = next
        }
        throw AIJSONExtractionError.invalid
    }

    static func shouldRetry(_ error: Error) -> Bool {
        if error is AIJSONExtractionError || error is DecodingError || error is RecipeDraftValidationError { return true }
        if let error = error as? DeepSeekTransportError { return error == .emptyResponse || error == .incompleteResponse }
        if let error = error as? QiShiAIError { return error == .emptyResponse || error == .invalidResponse || error == .validationFailed }
        return false
    }
}

enum DeepSeekLogContext {
    @TaskLocal static var diagnosticID: String?
}

struct DeepSeekAIClient: RecipeSnapshotGenerating, AIConnectionTesting, DishRegionAnalyzing, ObjectRecognizing, Sendable {
    typealias StreamOperation = @Sendable (
        _ apiKey: String,
        _ instructions: String,
        _ input: String,
        _ schema: JSONValue?,
        _ scene: DeepSeekSceneOptions
    ) async throws -> AsyncThrowingStream<String, Error>
    typealias RegionOperation = @Sendable (
        _ apiKey: String,
        _ instructions: String,
        _ image: Data,
        _ schema: JSONValue,
        _ scene: DeepSeekSceneOptions
    ) async throws -> Data

    let keyStore: any APIKeyStoring
    let modelTransport: any AIModelTransporting
    private let configuration: DeepSeekConfiguration
    private let streamOperation: StreamOperation
    private let objectOperation: RegionOperation
    private let mealURLSession: URLSession
    private let invocationStore: (any PromptInvocationStoring)?

    init(
        keyStore: any APIKeyStoring,
        configuration: DeepSeekConfiguration = DeepSeekConfiguration(),
        urlSession: URLSession = .shared,
        invocationStore: (any PromptInvocationStoring)? = nil,
        modelTransport: (any AIModelTransporting)? = nil
    ) {
        self.keyStore = keyStore
        self.configuration = configuration
        self.mealURLSession = urlSession
        self.invocationStore = invocationStore
        self.modelTransport = modelTransport ?? DeepSeekModelTransport(
            keyStore: keyStore,
            configuration: configuration,
            urlSession: urlSession
        )
        let transport = DeepSeekTransport(configuration: configuration, urlSession: urlSession)
        streamOperation = { apiKey, instructions, input, schema, scene in
            transport.stream(
                apiKey: apiKey,
                instructions: instructions,
                input: input,
                schema: schema,
                scene: scene
            )
        }
        objectOperation = { apiKey, instructions, image, schema, scene in
            try await transport.analyzeDishRegion(apiKey: apiKey, instructions: instructions, image: image, schema: schema, scene: scene, inputText: "请识别图片中的主体并判断是否适合摆盘。", schemaName: "object_recognition_and_plating_v2")
        }

    }

    init(
        keyStore: any APIKeyStoring,
        configuration: DeepSeekConfiguration = DeepSeekConfiguration(),
        invocationStore: (any PromptInvocationStoring)? = nil,
        modelTransport: (any AIModelTransporting)? = nil,
        streamOperation: @escaping StreamOperation,
        objectOperation: RegionOperation? = nil
    ) {
        self.keyStore = keyStore
        self.configuration = configuration
        self.mealURLSession = .shared
        self.invocationStore = invocationStore
        self.modelTransport = modelTransport ?? DeepSeekModelTransport(
            keyStore: keyStore,
            configuration: configuration,
            urlSession: .shared
        )
        self.streamOperation = streamOperation
        let objectTransport = DeepSeekTransport(configuration: configuration, urlSession: .shared)
        self.objectOperation = objectOperation ?? { apiKey, instructions, image, schema, scene in
            try await objectTransport.analyzeDishRegion(apiKey: apiKey, instructions: instructions, image: image, schema: schema, scene: scene, inputText: "请识别图片中的主体并判断是否适合摆盘。", schemaName: "object_recognition_and_plating_v2")
        }

    }

    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        guard !image.isEmpty, ["zh-CN", "en-US"].contains(language) else { throw QiShiAIError.validationFailed }
        let key = try await configuredKey(operation: "objectRecognitionAndPlating")
        let template = try configuration.objectRecognitionPrompt()
        guard template.contains("{{language}}") else { throw QiShiAIError.configurationFailure }
        let prompt = template.replacingOccurrences(of: "{{language}}", with: language)
        do {
            let rawData = try await objectOperation(key, prompt, image, Self.objectSchema, .dishRegion)
            try await recordInvocation(.object, purpose: "object_recognition", scene: .dishRegion)
            try Task.checkCancellation()
            let logRequestID = ObjectRecognitionLogContext.requestID?.uuidString ?? UUID().uuidString
            let data = try AIJSONResponse.extract(String(decoding: rawData, as: UTF8.self), requestID: logRequestID)
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  Set(object.keys).isSubset(of: Set(["name", "edible", "is_platable", "subject_points", "negative_points"])) else { throw QiShiAIError.invalidResponse }
            guard object["subject_points"] != nil else {
                QiShiLogger.warning(.llm, "坐标校验失败 请求ID=\(logRequestID) 原因=缺少 subject_points")
                throw ObjectRecognitionCoordinateError.invalidCoordinates
            }
            guard let header = try? JSONDecoder().decode(ObjectRecognitionHeader.self, from: data),
                  !header.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !header.isPlatable || header.edible else { throw QiShiAIError.invalidResponse }
            let name = header.name
            let isPlatable = header.isPlatable
            let points: [[Int]]?
            if isPlatable {
                guard let raw = object["subject_points"],
                      let coordinateData = try? JSONSerialization.data(withJSONObject: raw, options: [.fragmentsAllowed]),
                      let box = try? JSONDecoder().decode([Int].self, from: coordinateData), box.count == 4 else {
                    QiShiLogger.warning(.llm, "坐标校验失败 请求ID=\(logRequestID) 原因=不是四个整数")
                    throw ObjectRecognitionCoordinateError.invalidCoordinates
                }
                guard box.allSatisfy({ (0...999).contains($0) }) else {
                    QiShiLogger.warning(.llm, "坐标校验失败 请求ID=\(logRequestID) 原因=坐标超出0至999 坐标=\(box)")
                    throw ObjectRecognitionCoordinateError.invalidCoordinates
                }
                guard box[0] < box[2], box[1] < box[3] else {
                    QiShiLogger.warning(.llm, "坐标校验失败 请求ID=\(logRequestID) 原因=矩形边界顺序无效 坐标=\(box)")
                    throw ObjectRecognitionCoordinateError.invalidCoordinates
                }
                points = [[box[0], box[1]], [box[2], box[1]], [box[2], box[3]], [box[0], box[3]]]
            } else {
                guard object["subject_points"] is NSNull else {
                    QiShiLogger.warning(.llm, "坐标校验失败 请求ID=\(logRequestID) 原因=不可摆盘时坐标不为 null")
                    throw ObjectRecognitionCoordinateError.invalidCoordinates
                }
                points = nil
            }
            guard let rawNegativePoints = object["negative_points"],
                  let negativeData = try? JSONSerialization.data(withJSONObject: rawNegativePoints, options: [.fragmentsAllowed]),
                  let negativePoints = try? JSONDecoder().decode([[Int]].self, from: negativeData),
                  negativePoints.allSatisfy({ $0.count == 2 && $0.allSatisfy { (0...999).contains($0) } }),
                  isPlatable || negativePoints.isEmpty else {
                throw ObjectRecognitionCoordinateError.invalidCoordinates
            }
            return ObjectRecognition(name: name, edible: header.edible, language: language, isPlatable: isPlatable, subjectPoints: points, negativePoints: negativePoints)
        } catch let error as ObjectRecognitionCoordinateError {
            throw error
        } catch { throw Self.map(error) }
    }

    func streamMealAnalysis(in image: Data) async throws -> AsyncThrowingStream<MealAnalysisEvent, Error> {
        try await streamMealAnalysis(in: image, thinkingEnabled: true)
    }

    func streamMealAnalysis(in image: Data, thinkingEnabled: Bool) async throws -> AsyncThrowingStream<MealAnalysisEvent, Error> {
        let scene = DeepSeekSceneOptions(thinkingEnabled: thinkingEnabled, reasoningEffort: .high)
        guard !image.isEmpty else { throw QiShiAIError.validationFailed }
        let key = try await configuredKey(operation: "mealImageAnalysis")
        let prompt = try configuration.mealAnalysisPrompt()
        let diagnosticID = UUID().uuidString
        let startedAt = Date()
        QiShiLogger.info(.llm, "mealAnalysis.started requestID=\(diagnosticID) imageBytes=\(image.count)")
        let prepared = try await Task.detached(priority: .utility) {
            let size = try PhotoSubjectExtractor.orientedPixelSize(of: image)
            let upload = try PhotoSubjectExtractor.prepareImage(image, maxPixelSize: 1536)
            return (size, upload.data)
        }.value
        QiShiLogger.info(.llm, "mealAnalysis.imagePrepared requestID=\(diagnosticID) elapsedMs=\(Int(Date().timeIntervalSince(startedAt) * 1_000)) uploadBytes=\(prepared.1.count) originalSize=\(prepared.0.width)x\(prepared.0.height)")
        let transport = DeepSeekTransport(configuration: configuration, urlSession: mealURLSession)
        return AsyncThrowingStream { continuation in
            let task = Task {
                for attempt in 1...3 {
                    var stage = "receiveContent"
                    do {
                        try Task.checkCancellation()
                        var output = ""
                        var emittedThinking = false
                        for try await event in transport.streamMealImage(apiKey: key, instructions: prompt, image: prepared.1, diagnosticID: diagnosticID, startedAt: startedAt, scene: scene) {
                            switch event {
                            case .reasoningDelta, .reasoningDone:
                                if !emittedThinking { emittedThinking = true; continuation.yield(.thinking) }
                            case .outputDelta(let delta): output += delta; continuation.yield(.content(delta))
                            case .outputDone(let text): if output.isEmpty { output = text; continuation.yield(.content(text)) }
                            case .completed, .incomplete, .failed: break
                            }
                        }
                        try Task.checkCancellation()
                        stage = "saveInvocation"
                        try await recordInvocation(.meal, purpose: "meal_analysis", scene: scene)
                        stage = "extractJSON"
                        let data = try AIJSONResponse.extract(output, requestID: diagnosticID)
                        stage = "decodeJSON"
                        let response = try JSONDecoder().decode(MealAnalysisResponse.self, from: data)
                        stage = "validateMeal"
                        guard !response.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                              !response.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw QiShiAIError.invalidResponse }
                        let result = ObjectRecognition(name: response.name, edible: response.edible, language: "zh-CN",
                                                       foods: response.foods, summary: response.summary)
                        continuation.yield(.completed(result))
                        continuation.finish()
                        return
                    } catch {
                        if !Task.isCancelled && attempt < 3 && AIJSONResponse.shouldRetry(error) {
                            QiShiLogger.warning(.llm, "mealAnalysis.retry requestID=\(diagnosticID) attempt=\(attempt)/3 stage=\(stage) error=\(QiShiLogger.describe(error))")
                            continuation.yield(.reset)
                            continue
                        }
                        if !Task.isCancelled { QiShiLogger.error(.llm, "mealAnalysis.failed requestID=\(diagnosticID) attempt=\(attempt)/3 stage=\(stage) error=\(QiShiLogger.describe(error))") }
                        continuation.finish(throwing: Task.isCancelled ? CancellationError() : error)
                        return
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static let objectSchema: JSONValue = [
        "oneOf": [
            ["type": "object", "properties": ["name": ["type": "string"], "edible": ["const": true],
                "is_platable": ["const": true], "subject_points": ["type": "array", "minItems": 4, "maxItems": 4,
                    "items": ["type": "integer", "minimum": 0, "maximum": 999]],
                "negative_points": ["type": "array", "items": ["type": "array", "minItems": 2, "maxItems": 2, "items": ["type": "integer", "minimum": 0, "maximum": 999]]]],
             "required": ["name", "edible", "is_platable", "subject_points", "negative_points"], "additionalProperties": false],
            ["type": "object", "properties": ["name": ["type": "string"], "edible": ["type": "boolean"],
                "is_platable": ["const": false], "subject_points": ["type": "null"], "negative_points": ["type": "array", "maxItems": 0]],
             "required": ["name", "edible", "is_platable", "subject_points", "negative_points"], "additionalProperties": false]
        ]
    ]

    func analyzeDishRegion(in photo: PreparedPhoto) async throws -> DishRegionDecision {
        // 历史提取管线使用像素坐标；V2 的归一化坐标在此边界换算。
        guard photo.pixelSize.isValid else { throw QiShiAIError.validationFailed }
        var recognized: ObjectRecognition?
        for attempt in 1...3 {
            do {
                try Task.checkCancellation()
                recognized = try await recognizeObject(in: photo.data, language: "zh-CN")
                break
            } catch {
                guard !Task.isCancelled, attempt < 3,
                      error is ObjectRecognitionCoordinateError || AIJSONResponse.shouldRetry(error) else { throw error }
                QiShiLogger.warning(.llm, "dishRegion.retry attempt=\(attempt)/3 error=\(QiShiLogger.describe(error))")
            }
        }
        guard let result = recognized else { throw QiShiAIError.invalidResponse }
        guard result.isPlatable == true, let points = result.subjectPoints else { return .notPlatable }
        func pixel(_ value: Int, _ extent: Int) -> Int { Int((Double(value) * Double(extent) / 999).rounded()) }
        return .platable(.init(minX: pixel(points[0][0], photo.pixelWidth), minY: pixel(points[0][1], photo.pixelHeight),
                               maxX: pixel(points[2][0], photo.pixelWidth), maxY: pixel(points[2][1], photo.pixelHeight),
                               negativePoints: result.negativePoints))
    }

    func snapshot(for sourceText: String) -> RecipeGenerationRequestSnapshot {
        let scene = DeepSeekSceneOptions.recipeDraft
        return RecipeGenerationRequestSnapshot(
            sourceText: sourceText,
            provider: configuration.provider,
            modelName: scene.modelName(for: configuration),
            promptVersion: configuration.promptVersion,
            temperature: configuration.temperature,
            topP: configuration.topP,
            maximumOutputTokens: configuration.maximumOutputTokens,
            thinkingEnabled: scene.thinkingEnabled
        )
    }

    func streamDraft(snapshot: RecipeGenerationRequestSnapshot) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error> {
        try await streamDraft(from: snapshot.sourceText, thinkingEnabled: snapshot.thinkingEnabled)
    }

    func generateDraft(snapshot: RecipeGenerationRequestSnapshot) async throws -> RecipeDraft {
        try await generateDraft(from: snapshot.sourceText, thinkingEnabled: snapshot.thinkingEnabled)
    }

    func generateDraft(from sourceText: String) async throws -> RecipeDraft {
        try await generateDraft(from: sourceText, thinkingEnabled: true)
    }

    func generateDraft(from sourceText: String, thinkingEnabled: Bool) async throws -> RecipeDraft {
        let stream: AsyncThrowingStream<RecipeDraftStreamEvent, Error>
        do {
            stream = try await streamDraft(from: sourceText, thinkingEnabled: thinkingEnabled)
        } catch {
            let mappedError = Self.map(error)
            QiShiLogger.error(
                .llm,
                "recipeDraft.openStreamFailed error=\(QiShiLogger.describe(error)) mappedError=\(mappedError)"
            )
            throw mappedError
        }
        do {
            for try await event in stream {
                if case .completed(let draft) = event {
                    QiShiLogger.info(
                        .llm,
                        "recipeDraft.completed ingredients=\(draft.ingredients.count) preparation=\(draft.preparation.count) steps=\(draft.steps.count) tips=\(draft.tips.count)"
                    )
                    return draft
                }
            }
            try Task.checkCancellation()
            throw QiShiAIError.emptyResponse
        } catch {
            let mappedError = Self.map(error)
            QiShiLogger.error(
                .llm,
                "recipeDraft.consumeFailed error=\(QiShiLogger.describe(error)) mappedError=\(mappedError)"
            )
            throw mappedError
        }
    }

    func streamDraft(from sourceText: String) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error> {
        try await streamDraft(from: sourceText, thinkingEnabled: true)
    }

    func streamDraft(from sourceText: String, thinkingEnabled: Bool) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error> {
        let scene = DeepSeekSceneOptions(thinkingEnabled: thinkingEnabled, reasoningEffort: .high, modelName: "deepseek-flash")
        let diagnosticID = UUID().uuidString
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            QiShiLogger.warning(.llm, "recipeDraft.rejected diagnosticID=\(diagnosticID) reason=emptyInput")
            throw QiShiAIError.validationFailed
        }
        QiShiLogger.info(
            .llm,
            "recipeDraft.requestPrepared diagnosticID=\(diagnosticID) provider=\(configuration.provider) model=\(scene.modelName(for: configuration)) prompt=\(configuration.promptVersion) sourceCharacters=\(sourceText.count)"
        )
        let key = try await configuredKey(operation: "recipeDraft")
        let prompt: RecipePromptResource
        do {
            prompt = try configuration.recipePrompt()
        } catch {
            QiShiLogger.error(
                .llm,
                "recipeDraft.promptLoadFailed diagnosticID=\(diagnosticID) prompt=\(configuration.promptVersion) error=\(QiShiLogger.describe(error))"
            )
            throw QiShiAIError.configurationFailure
        }
        let rawStream: AsyncThrowingStream<String, Error>
        do {
            rawStream = try await DeepSeekLogContext.$diagnosticID.withValue(diagnosticID) {
                try await streamOperation(
                    key,
                    prompt.instructions,
                    sourceText,
                    nil,
                    scene
                )
            }
        } catch {
            let mappedError = Self.map(error)
            QiShiLogger.error(
                .llm,
                "recipeDraft.transportSetupFailed diagnosticID=\(diagnosticID) provider=\(configuration.provider) model=\(scene.modelName(for: configuration)) error=\(QiShiLogger.describe(error)) mappedError=\(mappedError)"
            )
            throw mappedError
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                for attempt in 1...3 {
                    var response = ""
                    var stage = "receiveContent"
                    var sequence = 0
                    do {
                        try Task.checkCancellation()
                        let currentStream = attempt == 1 ? rawStream : try await DeepSeekLogContext.$diagnosticID.withValue(diagnosticID) {
                            try await streamOperation(key, prompt.instructions, sourceText, nil, scene)
                        }
                        for try await delta in currentStream {
                            try Task.checkCancellation()
                            sequence += 1
                            Self.logRecipeDelta(delta, diagnosticID: diagnosticID, attempt: attempt, sequence: sequence)
                            response += delta
                            continuation.yield(.contentDelta(delta))
                        }
                        try Task.checkCancellation()
                        stage = "saveInvocation"
                        try await recordInvocation(.recipe, purpose: "recipe_generation", scene: scene)
                        stage = "extractJSON"
                        let data = try AIJSONResponse.extract(response, requestID: diagnosticID)
                        stage = "decodeJSON"
                        let draft = try JSONDecoder().decode(RecipeDraft.self, from: data)
                        stage = "validateDraft"
                        let validated = try draft.validated()
                        continuation.yield(.completed(validated))
                        continuation.finish()
                        return
                    } catch {
                        if !Task.isCancelled && attempt < 3 && AIJSONResponse.shouldRetry(error) {
                            QiShiLogger.warning(.llm, "recipeDraft.retry diagnosticID=\(diagnosticID) attempt=\(attempt)/3 stage=\(stage) error=\(QiShiLogger.describe(error))")
                            continuation.yield(.reset)
                            continue
                        }
                        QiShiLogger.error(.llm, "recipeDraft.failed diagnosticID=\(diagnosticID) attempt=\(attempt)/3 stage=\(stage) error=\(QiShiLogger.describe(error))")
                        let mapped: QiShiAIError = error is RecipeDraftValidationError ? .validationFailed : Self.map(error)
                        continuation.finish(throwing: Task.isCancelled ? QiShiAIError.cancelled : mapped)
                        return
                    }
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination {
                    QiShiLogger.notice(.llm, "recipeDraft.streamCancelled diagnosticID=\(diagnosticID)")
                }
                task.cancel()
            }
        }
    }

    private static func logRecipeDelta(_ delta: String, diagnosticID: String, attempt: Int, sequence: Int) {
        guard QiShiLogger.isEnabled, !delta.isEmpty else { return }
        let escaped = delta.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
        var start = escaped.startIndex
        var part = 0
        while start < escaped.endIndex {
            let end = escaped.index(start, offsetBy: 1_000, limitedBy: escaped.endIndex) ?? escaped.endIndex
            part += 1
            QiShiLogger.info(.llm, "recipeDraft.outputDelta diagnosticID=\(diagnosticID) attempt=\(attempt) sequence=\(sequence) part=\(part) text=\(escaped[start..<end])")
            start = end
        }
    }

    func testConnection() async throws {
        let key = try await configuredKey(operation: "connectionTest")
        let diagnosticID = UUID().uuidString
        for attempt in 1...3 {
            do {
                try Task.checkCancellation()
                let stream = try await DeepSeekLogContext.$diagnosticID.withValue(diagnosticID) {
                    try await streamOperation(key, "这是连接检查。不要输出任何用户数据。请返回 JSON 对象。",
                                              "返回 JSON：{\"status\":\"OK\"}", nil, .standard)
                }
                var output = ""
                for try await delta in stream { output += delta }
                let data = try AIJSONResponse.extract(output, requestID: diagnosticID)
                let response = try JSONDecoder().decode(ConnectionResponse.self, from: data)
                guard response.status == "OK" else { throw QiShiAIError.invalidResponse }
                try await recordInvocation(.connectionTest, purpose: "connection_test", scene: .standard)
                return
            } catch {
                if !Task.isCancelled && attempt < 3 && AIJSONResponse.shouldRetry(error) {
                    QiShiLogger.warning(.llm, "connectionTest.retry attempt=\(attempt)/3 error=\(QiShiLogger.describe(error))")
                    continue
                }
                throw Task.isCancelled ? QiShiAIError.cancelled : Self.map(error)
            }
        }
    }

    private struct ConnectionResponse: Decodable { let status: String }

    private func recordInvocation(_ prompt: PromptDescriptor, purpose: String, scene: DeepSeekSceneOptions) async throws {
        guard let invocationStore else { return }
        let entity = PromptInvocationContext.entity
        let invocation = PromptInvocation(id: UUID(), returnedAt: .now, purpose: purpose,
            promptName: prompt.name, promptVersion: prompt.version, provider: configuration.provider,
            modelName: scene.modelName(for: configuration), temperature: configuration.temperature, reasoningEffort: configuration.reasoningEffortOverride ?? scene.requestReasoningEffort.rawValue,
            entityType: entity?.type, entityID: entity?.id)
        do {
            try await invocationStore.save(invocation)
            QiShiLogger.info(.llm, "提示词记录保存成功 id=\(invocation.id) 用途=\(purpose) 提示词=\(prompt.resourceName) 模型=\(invocation.modelName) temperature=\(invocation.temperature) reasoningEffort=\(invocation.reasoningEffort) 关联ID=\(entity?.id.uuidString ?? "无")")
        } catch {
            QiShiLogger.error(.llm, "提示词记录保存失败 id=\(invocation.id) 用途=\(purpose) 提示词=\(prompt.resourceName) 错误=\(QiShiLogger.describe(error))")
            throw QiShiAIError.storageFailure
        }
    }

    private func configuredKey(operation: String) async throws -> String {
        let storedKey: String?
        do { storedKey = try await keyStore.loadAPIKey() }
        catch {
            QiShiLogger.error(.llm, "\(operation).apiKeyLoadFailed error=\(QiShiLogger.describe(error))")
            throw QiShiAIError.storageFailure
        }
        guard let key = storedKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            QiShiLogger.error(.llm, "\(operation).apiKeyMissing")
            throw QiShiAIError.apiKeyNotConfigured
        }
        return key
    }

    static func map(_ error: Error) -> QiShiAIError {
        if let error = error as? QiShiAIError { return error }
        if error is CancellationError { return .cancelled }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return .offline
            case .timedOut: return .timeout
            case .cancelled: return .cancelled
            default: return .unknown
            }
        }
        if let error = error as? DeepSeekTransportError {
            switch error {
            case .httpStatus(401), .httpStatus(403): return .unauthorized
            case .httpStatus(429): return .rateLimited
            case .httpStatus(500...599): return .serverUnavailable
            case .httpStatus: return .unknown
            case .emptyResponse: return .emptyResponse
            case .invalidResponse, .incompleteResponse: return .invalidResponse
            case .serverFailure: return .serverUnavailable
            case .unsupportedFeature: return .configurationFailure
            }
        }
        if let error = error as? AIJSONExtractionError {
            return error == .empty ? .emptyResponse : .invalidResponse
        }
        if error is DecodingError { return .invalidResponse }
        return .unknown
    }
}

