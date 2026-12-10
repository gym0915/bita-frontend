/**
 * [INPUT]: 接收菜谱 JSON 字符串分片。使用 Foundation 解码完整字符串。
 * [OUTPUT]: 提供 RecipeStreamProgressParser 和 RecipeStreamProgressSnapshot。
 * [POS]: 为整理队列提取展示进度。完整菜谱由 AI 客户端解码和校验。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct RecipeStreamProgressSnapshot: Equatable, Sendable {
    var resolvedName: String?
    var ingredients: [String] = []
    var currentPreparationStep: String?
    var currentCookingStep: String?
    var isValidating = false
    var summaryText: String { summary(locale: Locale(identifier: "zh-Hans")) }

    func semanticSummary(locale: Locale) -> String? {
        if isValidating {
            return String(localized: "recipeGeneration.stream.validating",
                          defaultValue: "正在校验用量与步骤顺序…", locale: locale)
        }
        if let currentCookingStep {
            return String(localized: "recipeGeneration.stream.cooking",
                          defaultValue: "整理步骤：\(currentCookingStep)", locale: locale)
        }
        if let currentPreparationStep {
            return String(localized: "recipeGeneration.stream.preparation",
                          defaultValue: "整理备菜：\(currentPreparationStep)", locale: locale)
        }
        if !ingredients.isEmpty {
            let separator = locale.language.languageCode == .chinese ? "、" : ", "
            let names = ingredients.prefix(3).joined(separator: separator)
            return String(localized: "recipeGeneration.stream.ingredients",
                          defaultValue: "识别食材：\(names)…", locale: locale)
        }
        return nil
    }

    func summary(locale: Locale) -> String {
        semanticSummary(locale: locale) ?? String(
            localized: "recipeGeneration.stream.reading",
            defaultValue: "正在理解原文食材与做法…",
            locale: locale
        )
    }
    var progressAnchor = 0.20
}

struct RecipeStreamProgressParser: Sendable {
    private struct Container: Sendable {
        let delimiter: UInt8
        let key: String?
        var candidateKey: String?
        var valueKey: String?
    }

    private(set) var snapshot = RecipeStreamProgressSnapshot()
    private var containers: [Container] = []
    private var seenIngredients: Set<String> = []
    private var stringBytes: [UInt8] = []
    private var inString = false
    private var escaped = false
    private var finished = false

    @discardableResult
    mutating func feed(_ delta: String) -> RecipeStreamProgressSnapshot {
        if !delta.isEmpty {
            snapshot.progressAnchor = max(snapshot.progressAnchor, 0.48)
        }
        for byte in delta.utf8 {
            if finished { break }
            if inString {
                stringBytes.append(byte)
                if escaped {
                    escaped = false
                } else if byte == 0x5C {
                    escaped = true
                } else if byte == 0x22 {
                    inString = false
                    if let value = try? JSONDecoder().decode(String.self, from: Data(stringBytes)) {
                        recordString(value)
                    }
                    stringBytes.removeAll(keepingCapacity: true)
                }
                continue
            }
            if containers.isEmpty {
                if byte == 0x7B { containers.append(Container(delimiter: byte, key: nil)) }
                continue
            }
            let index = containers.count - 1
            switch byte {
            case 0x22:
                inString = true
                stringBytes.append(byte)
            case 0x3A:
                containers[index].valueKey = containers[index].candidateKey
                containers[index].candidateKey = nil
            case 0x7B, 0x5B:
                let key = containers[index].valueKey
                containers[index].valueKey = nil
                containers.append(Container(delimiter: byte, key: key))
            case 0x7D, 0x5D:
                containers.removeLast()
                if containers.isEmpty {
                    finished = true
                    snapshot.isValidating = true
                }
            case 0x2C:
                containers[index].candidateKey = nil
                containers[index].valueKey = nil
            default:
                break
            }
        }
        return snapshot
    }

    mutating func reset() {
        self = Self()
    }

    private mutating func recordString(_ value: String) {
        let index = containers.count - 1
        guard containers[index].delimiter == 0x7B else { return }
        guard let key = containers[index].valueKey else {
            containers[index].candidateKey = value
            return
        }
        containers[index].valueKey = nil
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if index == 0, key == "name" {
            snapshot.resolvedName = text
            snapshot.progressAnchor = max(snapshot.progressAnchor, 0.62)
        } else if index == 2, containers[1].delimiter == 0x5B {
            switch (containers[1].key, key) {
            case ("ingredients", "name"):
                guard seenIngredients.insert(text).inserted else { return }
                snapshot.ingredients.append(text)
                snapshot.progressAnchor = max(snapshot.progressAnchor, 0.76)
            case ("preparation", "step"):
                snapshot.currentPreparationStep = text
                snapshot.progressAnchor = 0.88
            case ("steps", "step"):
                snapshot.currentCookingStep = text
                snapshot.progressAnchor = 0.88
            default:
                break
            }
        }
    }
}
