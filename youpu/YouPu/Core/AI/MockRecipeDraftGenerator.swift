/**
 * [INPUT]: 依赖草稿生成协议和食谱草稿模型。
 * [OUTPUT]: 为 Debug 测试提供草稿、延迟和失败响应。
 * [POS]: 入谱任务测试替身用它生成可重复的草稿结果。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import Foundation

actor MockRecipeDraftGenerator: RecipeDraftGenerating {
    enum Outcome: Sendable {
        case draft(RecipeDraft)
        case failure(QiShiAIError)
    }

    struct Response: Sendable {
        let delay: Duration
        let outcome: Outcome

        init(delay: Duration = .zero, outcome: Outcome) {
            self.delay = delay
            self.outcome = outcome
        }
    }

    private var responses: [Response]
    private var requestCount = 0

    init(responses: [Response] = [.init(outcome: .failure(.invalidResponse))]) {
        self.responses = responses
    }

    func generateDraft(from sourceText: String) async throws -> RecipeDraft {
        let response = nextResponse()
        try await wait(for: response.delay)
        switch response.outcome {
        case .draft(let draft):
            do { return try draft.validated() }
            catch { throw QiShiAIError.validationFailed }
        case .failure(let error): throw error
        }
    }

    func streamDraft(from sourceText: String) async throws -> AsyncThrowingStream<RecipeDraftStreamEvent, Error> {
        let draft = try await generateDraft(from: sourceText)
        return AsyncThrowingStream { continuation in
            continuation.yield(.contentDelta(draft.name))
            continuation.yield(.completed(draft))
            continuation.finish()
        }
    }

    func numberOfRequests() -> Int { requestCount }

    private func nextResponse() -> Response {
        let index = min(requestCount, max(responses.count - 1, 0))
        requestCount += 1
        return responses.isEmpty
            ? Response(outcome: .failure(.unknown))
            : responses[index]
    }

    private func wait(for delay: Duration) async throws {
        guard delay > .zero else {
            try Task.checkCancellation()
            return
        }
        do { try await Task.sleep(for: delay) }
        catch { throw QiShiAIError.cancelled }
    }
}
#endif
