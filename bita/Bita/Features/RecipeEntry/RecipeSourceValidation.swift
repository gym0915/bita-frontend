/**
 * [INPUT]: 依赖 Foundation 空白字符集与 UTF-16 计数。
 * [OUTPUT]: 提供 1 至 20000 个 UTF-16 单元校验、18000 单元预警和去重规范化。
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
    static let minimumLength = 1
    static let maximumLength = 20_000
    static let warningThreshold = 18_000

    static func normalizedForSubmission(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizedForDeduplication(_ raw: String) -> String {
        raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func validate(_ raw: String) -> RecipeSourceValidationResult {
        let source = normalizedForSubmission(raw)
        let length = source.utf16.count
        switch length {
        case 0: return .empty
        case ..<minimumLength: return .tooShort(length: length)
        case ...maximumLength: return .valid(source)
        default: return .tooLong(length: length)
        }
    }
}
