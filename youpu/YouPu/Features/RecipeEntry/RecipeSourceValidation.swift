/**
 * [INPUT]: 依赖 Foundation 空白字符集与 Swift 字符计数。
 * [OUTPUT]: 提供 3 至 3500 字校验、3150 字预警和去重规范化。
 * [POS]: 入谱编辑器和任务协调器共用的原文规则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum RecipeSourceValidationResult: Equatable {
    case valid(String)
    case empty
    case tooShort(length: Int)
    case tooLong(length: Int)
}

enum RecipeSourceValidation {
    static let minimumLength = 3
    static let maximumLength = 3_500
    static let warningThreshold = 3_150

    static func normalizedForSubmission(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizedForDeduplication(_ raw: String) -> String {
        raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func validate(_ raw: String) -> RecipeSourceValidationResult {
        let source = normalizedForSubmission(raw)
        let length = source.count
        switch length {
        case 0: return .empty
        case ..<minimumLength: return .tooShort(length: length)
        case ...maximumLength: return .valid(source)
        default: return .tooLong(length: length)
        }
    }
}
