#if DEBUG
import Foundation

actor MockRecipeDraftGenerator: RecipeDraftGenerating, AIConnectionTesting {
    enum Outcome: Sendable {
        case draft(RecipeDraft)
        case connectionSuccess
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

    init(responses: [Response] = [.init(outcome: .connectionSuccess)]) {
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
        case .connectionSuccess: throw QiShiAIError.invalidResponse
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

    func testConnection() async throws {
        let response = nextResponse()
        try await wait(for: response.delay)
        switch response.outcome {
        case .connectionSuccess, .draft: return
        case .failure(let error): throw error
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
