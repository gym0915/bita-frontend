import Foundation

enum DeepSeekTransportError: Error, Equatable, Sendable {
    case httpStatus(Int)
    case emptyResponse
    case invalidResponse
    case incompleteResponse
    case serverFailure
    case unsupportedFeature
}

enum DeepSeekSearchMode: Sendable, Equatable {
    case disabled
    case enabled
}

enum DeepSeekReasoningEffort: String, Sendable, Equatable, Encodable {
    case none
    case low
    case high
    case max
}

struct DeepSeekSceneOptions: Sendable, Equatable {
    let search: DeepSeekSearchMode
    let thinkingEnabled: Bool
    let reasoningEffort: DeepSeekReasoningEffort
    private let modelOverride: String?

    init(
        search: DeepSeekSearchMode = .disabled,
        thinkingEnabled: Bool = false,
        reasoningEffort: DeepSeekReasoningEffort = .low,
        modelName: String? = nil
    ) {
        self.search = search
        self.thinkingEnabled = thinkingEnabled
        self.reasoningEffort = reasoningEffort
        self.modelOverride = modelName
    }

    func modelName(for configuration: DeepSeekConfiguration) -> String {
        configuration.provider == "DeepSeek" ? (modelOverride ?? configuration.modelName) : configuration.modelName
    }

    var requestReasoningEffort: DeepSeekReasoningEffort {
        thinkingEnabled ? reasoningEffort : .none
    }

    static let standard = DeepSeekSceneOptions()
    static let recipeDraft = DeepSeekSceneOptions(thinkingEnabled: true, reasoningEffort: .high, modelName: "deepseek-flash")
    static let recipeMealNutrition = DeepSeekSceneOptions(thinkingEnabled: true, reasoningEffort: .high, modelName: "deepseek-flash")
    static let dishRegion = DeepSeekSceneOptions()
    static let mealImage = DeepSeekSceneOptions(thinkingEnabled: true, reasoningEffort: .high)
    static let mealEdit = DeepSeekSceneOptions(thinkingEnabled: false)

    static func options(for scene: AITaskScene) -> DeepSeekSceneOptions {
        switch scene {
        case .standard: .standard
        case .recipeDraft: .recipeDraft
        case .recipeMealNutrition: .recipeMealNutrition
        case .dishRegion: .dishRegion
        case .mealImage: .mealImage
        case .mealEdit: .mealEdit
        }
    }
}

/// DeepSeek 直连传输适配器：将 Keychain 读取与 DeepSeek HTTP/SSE 通信封装在传输层，隔离上层业务用例。
struct DeepSeekModelTransport: AIModelTransporting, Sendable {
    let keyStore: any APIKeyStoring
    let configuration: DeepSeekConfiguration
    private let transport: DeepSeekTransport

    init(
        keyStore: any APIKeyStoring,
        configuration: DeepSeekConfiguration = DeepSeekConfiguration(),
        urlSession: URLSession = .shared
    ) {
        self.keyStore = keyStore
        self.configuration = configuration
        self.transport = DeepSeekTransport(configuration: configuration, urlSession: urlSession)
    }

    func metadata(for scene: AITaskScene) -> AIModelMetadata {
        let options = DeepSeekSceneOptions.options(for: scene)
        return AIModelMetadata(
            provider: configuration.provider,
            modelName: options.modelName(for: configuration)
        )
    }

    func streamText(
        instructions: String,
        input: String,
        schema: JSONValue?,
        scene: AITaskScene
    ) async throws -> AsyncThrowingStream<String, Error> {
        let apiKey = try await loadConfiguredKey()
        let options = DeepSeekSceneOptions.options(for: scene)
        return transport.stream(
            apiKey: apiKey,
            instructions: instructions,
            input: input,
            schema: schema,
            scene: options
        )
    }

    func analyzeImage(
        instructions: String,
        image: Data,
        inputText: String,
        schema: JSONValue,
        schemaName: String,
        scene: AITaskScene
    ) async throws -> Data {
        let apiKey = try await loadConfiguredKey()
        let options = DeepSeekSceneOptions.options(for: scene)
        return try await transport.analyzeDishRegion(
            apiKey: apiKey,
            instructions: instructions,
            image: image,
            schema: schema,
            scene: options,
            inputText: inputText,
            schemaName: schemaName
        )
    }

    private func loadConfiguredKey() async throws -> String {
        let key: String?
        do {
            key = try await keyStore.loadAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            throw QiShiAIError.storageFailure
        }
        guard let key, !key.isEmpty else {
            throw QiShiAIError.apiKeyNotConfigured
        }
        return key
    }
}

struct DeepSeekTransport: Sendable {
    private let configuration: DeepSeekConfiguration
    private let urlSession: URLSession

    init(configuration: DeepSeekConfiguration, urlSession: URLSession) {
        self.configuration = configuration
        self.urlSession = urlSession
    }

    func stream(
        apiKey: String,
        instructions: String,
        input: String,
        schema: JSONValue?,
        scene: DeepSeekSceneOptions = .standard
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let diagnosticID = DeepSeekLogContext.diagnosticID ?? UUID().uuidString
                let startedAt = Date()
                var stage = "buildRequest"
                var lineCount = 0
                var eventCount = 0
                var outputCharacterCount = 0
                var reasoningCharacterCount = 0
                var outputText = ""
                var reasoningText = ""
                var providerRequestID = "none"
                var usage: DeepSeekTokenUsage?
                defer { Self.logUsage(usage, requestID: diagnosticID, providerRequestID: providerRequestID) }
                QiShiLogger.info(
                    .llm,
                    "deepSeek.streamStarted diagnosticID=\(diagnosticID) model=\(scene.modelName(for: configuration)) host=\(configuration.responsesURL.host ?? "unknown") inputCharacters=\(input.count) instructionCharacters=\(instructions.count) timeoutSeconds=\(configuration.requestTimeout.timeInterval)"
                )
                do {
                    let request = try makeRequest(
                        apiKey: apiKey,
                        instructions: instructions,
                        input: input,
                        schema: schema,
                        scene: scene
                    )
                    stage = "sendRequest"
                    let (bytes, response) = try await urlSession.bytes(for: request)
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw DeepSeekTransportError.invalidResponse
                    }
                    providerRequestID = httpResponse.value(forHTTPHeaderField: "x-request-id") ?? "none"
                    guard (200...299).contains(httpResponse.statusCode) else {
                        QiShiLogger.error(
                            .llm,
                            "deepSeek.httpFailure diagnosticID=\(diagnosticID) providerRequestID=\(providerRequestID) status=\(httpResponse.statusCode) model=\(scene.modelName(for: configuration))"
                        )
                        throw DeepSeekTransportError.httpStatus(httpResponse.statusCode)
                    }

                    var receivedContent = false
                    var completed = false
                    stage = "readEventStream"
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        lineCount += 1
                        let event: DeepSeekSSEEvent?
                        do {
                            event = try DeepSeekSSEParser.parse(line: line) { usage = $0 }
                        } catch {
                            QiShiLogger.error(
                                .llm,
                                "deepSeek.eventParseFailed diagnosticID=\(diagnosticID) line=\(lineCount) lineCharacters=\(line.count) error=\(QiShiLogger.describe(error))"
                            )
                            throw error
                        }
                        guard let event else { continue }
                        eventCount += 1
                        switch event {
                        case .reasoningDelta(let delta):
                            reasoningCharacterCount += delta.count
                            reasoningText += delta
                        case .reasoningDone(let text):
                            reasoningCharacterCount = text.count
                            reasoningText = text
                            Self.logContent(text, stage: "reasoning", requestID: diagnosticID)
                            reasoningText = ""
                        case .outputDelta(let delta):
                            receivedContent = receivedContent || !delta.isEmpty
                            outputCharacterCount += delta.count
                            outputText += delta
                            continuation.yield(delta)
                        case .outputDone(let text):
                            receivedContent = receivedContent || !text.isEmpty
                            if outputCharacterCount == 0 && !text.isEmpty { continuation.yield(text) }
                            outputCharacterCount = text.count
                            outputText = text
                            Self.logContent(text, stage: "output", requestID: diagnosticID)
                            outputText = ""
                        case .completed:
                            completed = true
                        case .incomplete:
                            QiShiLogger.error(.llm, "deepSeek.incompleteEvent diagnosticID=\(diagnosticID) providerRequestID=\(providerRequestID)")
                            throw DeepSeekTransportError.incompleteResponse
                        case .failed:
                            QiShiLogger.error(.llm, "deepSeek.failedEvent diagnosticID=\(diagnosticID) providerRequestID=\(providerRequestID)")
                            throw DeepSeekTransportError.serverFailure
                        }
                    }
                    guard completed else {
                        QiShiLogger.error(.llm, "deepSeek.completionEventMissing diagnosticID=\(diagnosticID) providerRequestID=\(providerRequestID) lines=\(lineCount)")
                        throw DeepSeekTransportError.invalidResponse
                    }
                    guard receivedContent else {
                        QiShiLogger.error(.llm, "deepSeek.outputEmpty diagnosticID=\(diagnosticID) providerRequestID=\(providerRequestID) events=\(eventCount)")
                        throw DeepSeekTransportError.emptyResponse
                    }
                    if !reasoningText.isEmpty {
                        Self.logContent(reasoningText, stage: "reasoningFinal", requestID: diagnosticID)
                        reasoningText = ""
                    }
                    if !outputText.isEmpty {
                        Self.logContent(outputText, stage: "outputFinal", requestID: diagnosticID)
                        outputText = ""
                    }
                    QiShiLogger.info(
                        .llm,
                        "deepSeek.streamCompleted diagnosticID=\(diagnosticID) providerRequestID=\(providerRequestID) elapsedMs=\(Int(Date().timeIntervalSince(startedAt) * 1_000)) lines=\(lineCount) events=\(eventCount) outputCharacters=\(outputCharacterCount) reasoningCharacters=\(reasoningCharacterCount)"
                    )
                    continuation.finish()
                } catch {
                    if !reasoningText.isEmpty {
                        Self.logContent(reasoningText, stage: "reasoningPartial", requestID: diagnosticID)
                    }
                    if !outputText.isEmpty {
                        Self.logContent(outputText, stage: "outputPartial", requestID: diagnosticID)
                    }
                    let message = "deepSeek.streamFailed diagnosticID=\(diagnosticID) providerRequestID=\(providerRequestID) stage=\(stage) elapsedMs=\(Int(Date().timeIntervalSince(startedAt) * 1_000)) lines=\(lineCount) events=\(eventCount) reasoningCharacters=\(reasoningCharacterCount) outputCharacters=\(outputCharacterCount) error=\(QiShiLogger.describe(error))"
                    if (error as? QiShiAIError) == .cancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                        QiShiLogger.notice(.llm, message)
                    } else {
                        QiShiLogger.error(.llm, message)
                    }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func makeRequest(
        apiKey: String,
        instructions: String,
        input: String,
        schema: JSONValue?,
        scene: DeepSeekSceneOptions = .standard
    ) throws -> URLRequest {
        guard scene.search == .disabled || scene.modelName(for: configuration) == "deepseek-v4-pro" else {
            throw DeepSeekTransportError.unsupportedFeature
        }
        var request = URLRequest(url: configuration.responsesURL)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.requestTimeout.timeInterval
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            DeepSeekResponsesRequest(
                model: scene.modelName(for: configuration),
                instructions: instructions,
                input: input,
                stream: true,
                temperature: configuration.temperature,
                topP: configuration.topP,
                maxOutputTokens: configuration.maximumOutputTokens,
                reasoning: .init(effort: scene.requestReasoningEffort),
                tools: scene.search == .enabled ? [.init(type: "web_search")] : nil,
                text: schema.map {
                    .init(format: .init(type: "json_schema", name: "recipe_draft", schema: $0))
                } ?? .init(format: .init(type: "json_object", name: nil, schema: nil))
            )
        )
        return request
    }

    func analyzeDishRegion(
        apiKey: String,
        instructions: String,
        image: Data,
        schema: JSONValue,
        scene: DeepSeekSceneOptions,
        inputText: String = "请分析这张图片并按指定结构判断可摆盘对象并返回主体坐标。",
        schemaName: String = "object_recognition_and_plating_v2"
    ) async throws -> Data {
        let diagnosticID = DeepSeekLogContext.diagnosticID ?? UUID().uuidString
        var providerRequestID = "none"
        var usage: DeepSeekTokenUsage?
        defer { Self.logUsage(usage, requestID: diagnosticID, providerRequestID: providerRequestID) }
        let request = try makeDishRegionRequest(
            apiKey: apiKey,
            instructions: instructions,
            image: image,
            schema: schema,
            scene: scene, inputText: inputText, schemaName: schemaName
        )
        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw DeepSeekTransportError.invalidResponse
        }
        providerRequestID = httpResponse.value(forHTTPHeaderField: "x-request-id") ?? "none"
        usage = try? JSONDecoder().decode(DeepSeekUsageEnvelope.self, from: data).usage
        guard (200...299).contains(httpResponse.statusCode) else {
            throw DeepSeekTransportError.httpStatus(httpResponse.statusCode)
        }
        guard !data.isEmpty else { throw DeepSeekTransportError.emptyResponse }
        let responseBody: DeepSeekResponsesBody
        do {
            responseBody = try JSONDecoder().decode(DeepSeekResponsesBody.self, from: data)
        } catch {
            throw DeepSeekTransportError.invalidResponse
        }
        guard let text = responseBody.output
            .lazy
            .filter({ $0.type == "message" })
            .compactMap(\.content)
            .joined()
            .first(where: { $0.type == "output_text" })?
            .text,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DeepSeekTransportError.emptyResponse
        }
        return Data(text.utf8)
    }

    func streamMealImage(apiKey: String, instructions: String, image: Data, diagnosticID: String, startedAt: Date, scene: DeepSeekSceneOptions = .mealImage) -> AsyncThrowingStream<DeepSeekSSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var reasoning = ""
                var output = ""
                var reasoningLogged = false
                var outputLogged = false
                var firstReasoning = false
                var firstOutput = false
                var reasoningChunk = 0
                var outputChunk = 0
                var stage = "buildRequest"
                var providerRequestID = "none"
                var usage: DeepSeekTokenUsage?
                defer { Self.logUsage(usage, requestID: diagnosticID, providerRequestID: providerRequestID) }
                func elapsed() -> Int { Int(Date().timeIntervalSince(startedAt) * 1_000) }
                do {
                    let request = try makeDishRegionRequest(apiKey: apiKey, instructions: instructions, image: image,
                        schema: nil, scene: scene,
                        inputText: "请分析这张图片并按要求返回 JSON。", streaming: true)
                    QiShiLogger.info(.llm, "mealAnalysis.requestReady requestID=\(diagnosticID) elapsedMs=\(elapsed()) bodyBytes=\(request.httpBody?.count ?? 0) model=\(configuration.modelName) reasoning=\(scene.requestReasoningEffort.rawValue)")
                    stage = "awaitResponse"
                    let (bytes, response) = try await urlSession.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw DeepSeekTransportError.invalidResponse }
                    let providerID = http.value(forHTTPHeaderField: "x-request-id") ?? "none"
                    providerRequestID = providerID
                    QiShiLogger.info(.llm, "mealAnalysis.headers requestID=\(diagnosticID) elapsedMs=\(elapsed()) status=\(http.statusCode) providerRequestID=\(providerID)")
                    guard (200...299).contains(http.statusCode) else { throw DeepSeekTransportError.httpStatus(http.statusCode) }
                    var completed = false
                    stage = "readEvents"
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard let event = try DeepSeekSSEParser.parse(line: line, onUsage: { usage = $0 }) else { continue }
                        switch event {
                        case .reasoningDelta(let delta):
                            if !firstReasoning {
                                firstReasoning = true
                                QiShiLogger.info(.llm, "mealAnalysis.firstReasoning requestID=\(diagnosticID) elapsedMs=\(elapsed())")
                            }
                            reasoningChunk += 1
                            Self.logDelta(delta, stage: "mealReasoningDelta", requestID: diagnosticID,
                                          sequence: reasoningChunk, elapsedMs: elapsed())
                            reasoning += delta
                        case .reasoningDone(let text):
                            Self.logContent(text, stage: "mealReasoning", requestID: diagnosticID)
                            reasoningLogged = true
                            QiShiLogger.info(.llm, "mealAnalysis.reasoningDone requestID=\(diagnosticID) elapsedMs=\(elapsed()) characters=\(text.count)")
                        case .outputDelta(let delta):
                            if !firstOutput {
                                firstOutput = true
                                QiShiLogger.info(.llm, "mealAnalysis.firstOutput requestID=\(diagnosticID) elapsedMs=\(elapsed())")
                            }
                            outputChunk += 1
                            Self.logDelta(delta, stage: "mealOutputDelta", requestID: diagnosticID,
                                          sequence: outputChunk, elapsedMs: elapsed())
                            output += delta
                        case .outputDone(let text):
                            Self.logContent(text, stage: "mealOutput", requestID: diagnosticID)
                            outputLogged = true
                            QiShiLogger.info(.llm, "mealAnalysis.outputDone requestID=\(diagnosticID) elapsedMs=\(elapsed()) characters=\(text.count)")
                        case .completed: completed = true
                        case .incomplete: throw DeepSeekTransportError.incompleteResponse
                        case .failed: throw DeepSeekTransportError.serverFailure
                        }
                        continuation.yield(event)
                    }
                    guard completed else { throw DeepSeekTransportError.invalidResponse }
                    if !reasoningLogged { Self.logContent(reasoning, stage: "mealReasoningPartial", requestID: diagnosticID) }
                    if !outputLogged { Self.logContent(output, stage: "mealOutputPartial", requestID: diagnosticID) }
                    QiShiLogger.info(.llm, "mealAnalysis.streamCompleted requestID=\(diagnosticID) elapsedMs=\(elapsed())")
                    continuation.finish()
                } catch {
                    if !reasoningLogged { Self.logContent(reasoning, stage: "mealReasoningPartial", requestID: diagnosticID) }
                    if !outputLogged { Self.logContent(output, stage: "mealOutputPartial", requestID: diagnosticID) }
                    QiShiLogger.error(.llm, "mealAnalysis.streamFailed requestID=\(diagnosticID) elapsedMs=\(elapsed()) stage=\(stage) error=\(QiShiLogger.describe(error))")
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func logUsage(_ usage: DeepSeekTokenUsage?, requestID: String, providerRequestID: String) {
        let values = usage.map { "inputTokens=\($0.inputTokens.map(String.init) ?? "unavailable") outputTokens=\($0.outputTokens.map(String.init) ?? "unavailable") reasoningTokens=\($0.outputTokensDetails?.reasoningTokens.map(String.init) ?? "unavailable") totalTokens=\($0.totalTokens.map(String.init) ?? "unavailable")" } ?? "unavailable"
        QiShiLogger.info(.llm, "deepSeek.tokenUsage requestID=\(requestID) providerRequestID=\(providerRequestID) usage=\(values)")
    }

    private static func logDelta(_ text: String, stage: String, requestID: String, sequence: Int, elapsedMs: Int) {
        guard QiShiLogger.isEnabled, !text.isEmpty else { return }
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
        QiShiLogger.info(.llm, "deepSeek.\(stage) requestID=\(requestID) sequence=\(sequence) elapsedMs=\(elapsedMs) text=\(escaped)")
    }

    static func logContent(_ text: String, stage: String, requestID: String) {
        guard QiShiLogger.isEnabled, !text.isEmpty else { return }
        let escapedText = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
        let maximumCharacterCount = 1_000
        var chunks: [String] = []
        var start = escapedText.startIndex
        while start < escapedText.endIndex {
            let end = escapedText.index(
                start,
                offsetBy: maximumCharacterCount,
                limitedBy: escapedText.endIndex
            ) ?? escapedText.endIndex
            chunks.append(String(escapedText[start..<end]))
            start = end
        }
        QiShiLogger.info(
            .llm,
            "deepSeek.\(stage)ContentStarted requestID=\(requestID) characters=\(text.count) chunks=\(chunks.count)"
        )
        for (index, chunk) in chunks.enumerated() {
            QiShiLogger.info(
                .llm,
                "deepSeek.\(stage)Content requestID=\(requestID) chunk=\(index + 1)/\(chunks.count) text=\(chunk)"
            )
        }
        QiShiLogger.info(.llm, "deepSeek.\(stage)ContentEnded requestID=\(requestID)")
    }

    func makeDishRegionRequest(
        apiKey: String,
        instructions: String,
        image: Data,
        schema: JSONValue?,
        scene: DeepSeekSceneOptions = .dishRegion,
        inputText: String = "请分析这张图片并按指定结构判断可摆盘对象并返回主体坐标。",
        schemaName: String = "object_recognition_and_plating_v2",
        streaming: Bool = false
    ) throws -> URLRequest {
        guard scene.search == .disabled else {
            // DeepSeek Responses API 当前忽略内置搜索工具；显式拒绝避免调用者误以为搜索已启用。
            throw DeepSeekTransportError.unsupportedFeature
        }
        guard let mediaType = Self.imageMediaType(for: image) else {
            throw DeepSeekTransportError.invalidResponse
        }
        var request = URLRequest(url: configuration.responsesURL)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.requestTimeout.timeInterval
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(streaming ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let imageURL = "data:\(mediaType);base64,\(image.base64EncodedString())"
        request.httpBody = try JSONEncoder().encode(DeepSeekDishRegionRequest(
            model: configuration.modelName,
            instructions: instructions,
            input: [
                .init(role: "user", content: [
                    .init(type: "input_text", text: inputText),
                    .init(type: "input_image", imageURL: imageURL, detail: "original"),
                ]),
            ],
            stream: streaming,
            temperature: configuration.temperature,
            topP: configuration.topP,
            maxOutputTokens: configuration.maximumOutputTokens,
            reasoning: .init(effort: scene.requestReasoningEffort),
            text: schema.map { .init(format: .init(type: "json_schema", name: schemaName, schema: $0)) }
                ?? .init(format: .init(type: "json_object", name: nil, schema: nil))
        ))
        return request
    }

    private static func imageMediaType(for data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if bytes.starts(with: Array("GIF8".utf8)) { return "image/gif" }
        if bytes.count >= 12,
           Array(bytes[0..<4]) == Array("RIFF".utf8),
           Array(bytes[8..<12]) == Array("WEBP".utf8) {
            return "image/webp"
        }
        return nil
    }

}

enum DeepSeekSSEEvent: Equatable, Sendable {
    case reasoningDelta(String)
    case reasoningDone(String)
    case outputDelta(String)
    case outputDone(String)
    case completed
    case incomplete
    case failed
}

enum DeepSeekSSEParser {
    static func parse(line: String, onUsage: (DeepSeekTokenUsage) -> Void = { _ in }) throws -> DeepSeekSSEEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return nil }
        let event = try JSONDecoder().decode(DeepSeekResponsesEvent.self, from: Data(payload.utf8))
        if ["response.completed", "response.incomplete", "response.failed"].contains(event.type),
           let usage = event.response?.usage { onUsage(usage) }
        switch event.type {
        case "response.reasoning_text.delta":
            guard let delta = event.delta else { throw DeepSeekTransportError.invalidResponse }
            return .reasoningDelta(delta)
        case "response.reasoning_text.done":
            guard let text = event.text else { throw DeepSeekTransportError.invalidResponse }
            return .reasoningDone(text)
        case "response.output_text.delta":
            guard let delta = event.delta else { throw DeepSeekTransportError.invalidResponse }
            return .outputDelta(delta)
        case "response.output_text.done":
            guard let text = event.text else { throw DeepSeekTransportError.invalidResponse }
            return .outputDone(text)
        case "response.completed": return .completed
        case "response.incomplete": return .incomplete
        case "response.failed": return .failed
        default: return nil
        }
    }
}

private struct DeepSeekResponsesRequest: Encodable {
    struct Reasoning: Encodable { let effort: DeepSeekReasoningEffort }
    struct TextOutput: Encodable {
        struct Format: Encodable {
            let type: String
            let name: String?
            let schema: JSONValue?
        }
        let format: Format
    }

    struct Tool: Encodable { let type: String }

    let model: String
    let instructions: String
    let input: String
    let stream: Bool
    let temperature: Double
    let topP: Double
    let maxOutputTokens: Int
    let reasoning: Reasoning
    let tools: [Tool]?
    let text: TextOutput?

    enum CodingKeys: String, CodingKey {
        case model, instructions, input, stream, temperature, reasoning, tools, text
        case topP = "top_p"
        case maxOutputTokens = "max_output_tokens"
    }
}

private struct DeepSeekDishRegionRequest: Encodable {
    struct InputItem: Encodable {
        let role: String
        let content: [ContentPart]
    }

    struct ContentPart: Encodable {
        let type: String
        let text: String?
        let imageURL: String?
        let detail: String?

        init(type: String, text: String? = nil, imageURL: String? = nil, detail: String? = nil) {
            self.type = type
            self.text = text
            self.imageURL = imageURL
            self.detail = detail
        }

        enum CodingKeys: String, CodingKey {
            case type, text, detail
            case imageURL = "image_url"
        }
    }

    struct Reasoning: Encodable { let effort: DeepSeekReasoningEffort }
    struct TextOutput: Encodable {
        struct Format: Encodable {
            let type: String
            let name: String?
            let schema: JSONValue?
        }
        let format: Format
    }

    let model: String
    let instructions: String
    let input: [InputItem]
    let stream: Bool
    let temperature: Double
    let topP: Double
    let maxOutputTokens: Int
    let reasoning: Reasoning
    let text: TextOutput?

    enum CodingKeys: String, CodingKey {
        case model, instructions, input, stream, temperature, reasoning, text
        case topP = "top_p"
        case maxOutputTokens = "max_output_tokens"
    }
}

private struct DeepSeekResponsesBody: Decodable {
    struct OutputItem: Decodable {
        let type: String
        let content: [ContentPart]?
    }

    struct ContentPart: Decodable {
        let type: String
        let text: String?
    }

    let output: [OutputItem]
}

struct DeepSeekTokenUsage: Decodable, Equatable, Sendable {
    struct OutputDetails: Decodable, Equatable, Sendable {
        let reasoningTokens: Int?
        enum CodingKeys: String, CodingKey { case reasoningTokens = "reasoning_tokens" }
    }
    let inputTokens: Int?
    let outputTokens: Int?
    let outputTokensDetails: OutputDetails?
    let totalTokens: Int?
    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens", outputTokens = "output_tokens"
        case outputTokensDetails = "output_tokens_details", totalTokens = "total_tokens"
    }
}

struct DeepSeekUsageEnvelope: Decodable {
    let usage: DeepSeekTokenUsage?
}

private struct DeepSeekResponsesEvent: Decodable {
    let type: String
    let delta: String?
    let text: String?
    let response: DeepSeekUsageEnvelope?
}

private extension Duration {
    var timeInterval: TimeInterval {
        let components = self.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
