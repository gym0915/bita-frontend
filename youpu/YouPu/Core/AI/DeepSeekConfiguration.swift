import Foundation

enum JSONValue: Codable, Equatable, Sendable,
    ExpressibleByArrayLiteral, ExpressibleByBooleanLiteral, ExpressibleByDictionaryLiteral,
    ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, ExpressibleByStringLiteral {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(uniqueKeysWithValues: elements))
    }
    init(floatLiteral value: Double) { self = .number(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(stringLiteral value: String) { self = .string(value) }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

struct DeepSeekConfiguration: Equatable, Sendable {
    let provider: String
    let baseURL: URL
    let modelName: String
    let promptVersion = PromptDescriptor.recipe.resourceName
    let maximumInputTokens = 10_000
    // 思考与正式 JSON 共用输出额度，需为 V22 的完整食材和步骤预留空间。
    let maximumOutputTokens: Int
    let temperature: Double
    let reasoningEffortOverride: String?
    let topP = 1.0
    let requestTimeout: Duration = .seconds(30)

    private let promptResourceURL: URL?
    private let objectRecognitionPromptResourceURL: URL?
    private let mealAnalysisPromptResourceURL: URL?

    init(bundle: Bundle = .main, provider: String = "DeepSeek", baseURL: URL = URL(string: "https://api.deepseek.com")!, modelName: String = "deepseek-flash", temperature: Double = 0.2, maximumOutputTokens: Int = 32_768, reasoningEffortOverride: String? = nil) {
        self.provider = provider
        self.baseURL = baseURL
        self.modelName = modelName
        self.temperature = temperature
        self.maximumOutputTokens = maximumOutputTokens
        self.reasoningEffortOverride = reasoningEffortOverride
        promptResourceURL = bundle.url(forResource: PromptDescriptor.recipe.resourceName, withExtension: "md")
        mealAnalysisPromptResourceURL = bundle.url(forResource: PromptDescriptor.meal.resourceName, withExtension: "md")
        objectRecognitionPromptResourceURL = bundle.url(forResource: PromptDescriptor.object.resourceName, withExtension: "md")
    }

    init(promptResourceURL: URL?) {
        provider = "DeepSeek"
        baseURL = URL(string: "https://api.deepseek.com")!
        modelName = "deepseek-flash"
        temperature = 0.2
        maximumOutputTokens = 32_768
        reasoningEffortOverride = nil
        self.promptResourceURL = promptResourceURL
        objectRecognitionPromptResourceURL = nil
        mealAnalysisPromptResourceURL = nil
    }

    var responsesURL: URL { baseURL.appending(path: "responses") }

    func mealAnalysisPrompt() throws -> String {
        guard let url = mealAnalysisPromptResourceURL, let prompt = try? String(contentsOf: url, encoding: .utf8),
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw QiShiAIError.configurationFailure }
        return prompt
    }

    func objectRecognitionPrompt() throws -> String {
        guard let url = objectRecognitionPromptResourceURL,
              let prompt = try? String(contentsOf: url, encoding: .utf8),
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw QiShiAIError.configurationFailure
        }
        return prompt
    }

    func recipePrompt() throws -> RecipePromptResource {
        guard let promptResourceURL else { throw RecipePromptResourceError.missingResource }
        do {
            let markdown = try String(contentsOf: promptResourceURL, encoding: .utf8)
            return try RecipePromptResource.parse(markdown: markdown)
        } catch let error as RecipePromptResourceError {
            throw error
        } catch {
            throw RecipePromptResourceError.unreadableResource
        }
    }

}

struct RecipePromptResource: Equatable, Sendable {
    let instructions: String

    static func parse(markdown: String) throws -> RecipePromptResource {
        let inputSection = "## 六、待处理的美食文案"
        guard let inputRange = markdown.range(of: inputSection) else {
            throw RecipePromptResourceError.invalidPrompt
        }
        let instructions = String(markdown[..<inputRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instructions.isEmpty else { throw RecipePromptResourceError.invalidPrompt }
        // V20 的字段说明与完整示范都作为指令发送，不从中提取或生成 Schema。
        return RecipePromptResource(instructions: instructions)
    }
}

enum RecipePromptResourceError: Error, Equatable {
    case missingResource
    case unreadableResource
    case invalidPrompt
}
