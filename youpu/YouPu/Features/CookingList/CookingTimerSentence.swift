import Foundation

struct CookingTimerSentence: Equatable {
    let text: String
    let timerIndices: [Int]

    static func make(details: String, timers: [Recipe.Timer]) -> [Self] {
        var sentences: [String] = []
        var current = ""

        func appendCurrentSentence() {
            let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
            current = ""
        }

        for character in details {
            if character == "\n" {
                appendCurrentSentence()
            } else {
                current.append(character)
                if "。！？.!?".contains(character) {
                    appendCurrentSentence()
                }
            }
        }
        appendCurrentSentence()
        if sentences.isEmpty { sentences.append("") }

        var assigned = Array(repeating: [Int](), count: sentences.count)
        var nextSearchStart: [String: Int] = [:]
        for (index, timer) in timers.enumerated()
            where timer.seconds > 0 && timer.seconds <= CookingCountdownStore.maxCountdownDurationSeconds
        {
            let sentenceIndex: Int?
            if timer.text.isEmpty {
                sentenceIndex = nil
            } else {
                let start = nextSearchStart[timer.text, default: 0]
                let nextMatch = sentences.indices.dropFirst(start).first {
                    sentences[$0].contains(timer.text)
                }
                if let nextMatch {
                    sentenceIndex = nextMatch
                    nextSearchStart[timer.text] = nextMatch + 1
                } else {
                    sentenceIndex = sentences.firstIndex { $0.contains(timer.text) }
                }
            }
            assigned[sentenceIndex ?? sentences.count - 1].append(index)
        }
        return zip(sentences, assigned).map { Self(text: $0.0, timerIndices: $0.1) }
    }
}
