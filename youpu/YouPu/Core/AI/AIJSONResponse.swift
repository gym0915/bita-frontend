/**
 * [INPUT]: 依赖 Foundation 的 JSON 解析。
 * [OUTPUT]: 提供 AIJSONResponse 和 AIJSONExtractionError。
 * [POS]: 食记修改与食谱营养解析器共用，从原始文本中取出第一个完整 JSON 对象。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum AIJSONExtractionError: Error, Equatable { case empty, invalid }

enum AIJSONResponse {
    static func extract(_ raw: String, requestID: String = UUID().uuidString) throws -> Data {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIJSONExtractionError.empty }
        func objectData(_ value: Substring) -> Data? {
            let data = Data(value.utf8)
            guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { return nil }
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
}
