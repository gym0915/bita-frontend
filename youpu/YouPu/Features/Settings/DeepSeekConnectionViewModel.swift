import Foundation
import Observation

@MainActor
@Observable
final class DeepSeekConnectionViewModel {
    enum Status: Equatable {
        case notConfigured
        case configured
        case testing
        case connected
        case failed(QiShiAIError)
    }

    private static let verifiedDefaultsKey = "youpu.deepseek.verified"

    var apiKeyInput = ""
    private(set) var savedAPIKeyPreview = ""
    private(set) var status: Status = .notConfigured
    private(set) var isConfigured = false
    private(set) var isVerified = false

    var apiKeyPreview: String {
        apiKeyInput.isEmpty ? savedAPIKeyPreview : Self.maskedAPIKeyPreview(apiKeyInput)
    }

    private let keyStore: any APIKeyStoring
    private let connectionTester: any AIConnectionTesting
    private let defaults: UserDefaults
    private let onValidationChange: @MainActor (Bool) -> Void
    private var connectionTask: Task<Void, Never>?
    private var currentRequestID: UUID?

    init(
        keyStore: any APIKeyStoring,
        connectionTester: any AIConnectionTesting,
        defaults: UserDefaults = .standard,
        onValidationChange: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.keyStore = keyStore
        self.connectionTester = connectionTester
        self.defaults = defaults
        self.onValidationChange = onValidationChange
        self.isVerified = defaults.bool(forKey: Self.verifiedDefaultsKey)
    }

    func loadConfiguration() async {
        do {
            let key = try await keyStore.loadAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines)
            isConfigured = key?.isEmpty == false
            savedAPIKeyPreview = key.map(Self.maskedAPIKeyPreview) ?? ""
            if !isConfigured {
                setVerified(false)
            }
            status = isConfigured ? .configured : .notConfigured
        } catch {
            status = .failed(.storageFailure)
        }
    }

    func saveKey() async {
        cancelConnectionTest()
        let key = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            status = .failed(.apiKeyNotConfigured)
            return
        }
        do {
            try await keyStore.saveAPIKey(key)
            savedAPIKeyPreview = Self.maskedAPIKeyPreview(key)
            apiKeyInput = ""
            isConfigured = true
            status = .configured
            setVerified(false)
        } catch {
            status = .failed(.storageFailure)
        }
    }

    func deleteKey() async {
        cancelConnectionTest()
        do {
            try await keyStore.deleteAPIKey()
            apiKeyInput = ""
            savedAPIKeyPreview = ""
            isConfigured = false
            status = .notConfigured
            setVerified(false)
        } catch {
            status = .failed(.storageFailure)
        }
    }

    func testConnection() {
        cancelConnectionTest()
        guard isConfigured else {
            status = .failed(.apiKeyNotConfigured)
            return
        }

        let requestID = UUID()
        currentRequestID = requestID
        status = .testing
        let tester = connectionTester
        connectionTask = Task { [weak self] in
            do {
                try await tester.testConnection()
                guard let self, self.currentRequestID == requestID, !Task.isCancelled else { return }
                self.status = .connected
                self.setVerified(true)
            } catch {
                guard let self, self.currentRequestID == requestID, !Task.isCancelled else { return }
                self.status = .failed((error as? QiShiAIError) ?? .unknown)
                self.setVerified(false)
            }
        }
    }

    func cancelConnectionTest() {
        currentRequestID = nil
        connectionTask?.cancel()
        connectionTask = nil
        if status == .testing {
            status = isConfigured ? .configured : .notConfigured
        }
    }

    func waitForCurrentOperation() async {
        await connectionTask?.value
    }

    private func setVerified(_ value: Bool) {
        isVerified = value
        defaults.set(value, forKey: Self.verifiedDefaultsKey)
        onValidationChange(value)
    }

    private static func maskedAPIKeyPreview(_ key: String) -> String {
        let characters = Array(key)
        guard characters.count > 8 else { return key }
        return String(characters.prefix(4)) + "••••" + String(characters.suffix(4))
    }
}
