/**
 * [INPUT]: 依赖 Foundation 和 os、对象存储与后端错误类型。
 * [OUTPUT]: 提供 QiShiLogLevel、QiShiLogCategory 和 QiShiLogger。
 * [POS]: 应用日志的统一入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import os

enum QiShiLogLevel: String, Sendable {
    case debug = "DEBUG"
    case info = "INFO"
    case notice = "NOTICE"
    case warning = "WARNING"
    case error = "ERROR"
    case critical = "CRITICAL"
}

enum QiShiLogCategory: String, Sendable {
    case photoCapture = "PhotoCapture"
    case plating = "Plating"
    case mealArchive = "MealArchive"
    case vision = "Vision"
    case llm = "LLM"
    case mobileSAM = "MobileSAM"
    case samKit = "SAMKit"
    case subjectImage = "SubjectImage"
    case recipeGeneration = "RecipeGeneration"
    case mediaUpload = "MediaUpload"
    case mealJob = "MealJob"
    case recipeSync = "RecipeSync"
}

/// 统一输出到 Xcode Console 的日志入口。
/// Debug 构建默认开启；在 Scheme 环境变量中设置 `YOUPU_LOGGING_ENABLED=0` 可关闭。
enum QiShiLogger {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.guqinghua.youpu",
        category: "FoodSubjectPipeline"
    )
    private static let enabledState = OSAllocatedUnfairLock(initialState: defaultEnabled)

    static var isEnabled: Bool {
        get { enabledState.withLock { $0 } }
        set { enabledState.withLock { $0 = newValue } }
    }

    static func debug(_ category: QiShiLogCategory, _ message: String) {
        log(.debug, category: category, message: message)
    }

    static func info(_ category: QiShiLogCategory, _ message: String) {
        log(.info, category: category, message: message)
    }

    static func notice(_ category: QiShiLogCategory, _ message: String) {
        log(.notice, category: category, message: message)
    }

    static func warning(_ category: QiShiLogCategory, _ message: String) {
        log(.warning, category: category, message: message)
    }

    static func error(_ category: QiShiLogCategory, _ message: String) {
        log(.error, category: category, message: message)
    }

    static func critical(_ category: QiShiLogCategory, _ message: String) {
        log(.critical, category: category, message: message)
    }

    /// 仅 Debug 构建生效的生命周期诊断日志；Release 构建编译为空操作，避免产生额外插值与日志开销。
    static func debugLifecycle(
        _ category: QiShiLogCategory,
        _ level: QiShiLogLevel = .info,
        _ message: @autoclosure () -> String
    ) {
#if DEBUG
        log(level, category: category, message: "[DEBUG-RG-LIFECYCLE] \(message())")
#endif
    }

    /// 仅在 Debug 记录食记编辑阶段。调用方只传 ID、状态和错误码。
    static func mealEditTrace(_ message: @autoclosure () -> String) {
#if DEBUG
        log(.info, category: .mealArchive, message: "[DEBUG-MEAL-EDIT] \(message())")
#endif
    }

    static func diagnosticFields(_ error: Error) -> String {
        let type = "errorType=\(type(of: error))"
        let code: String
        switch error {
        case ObjectStorageTransferError.retryableHTTPStatus(let status),
             ObjectStorageTransferError.nonRetryableHTTPStatus(let status),
             BackendAPIError.serverError(let status), BackendAPIError.unexpectedStatus(let status):
            return "\(type) httpStatusCode=\(status)"
        case ObjectStorageTransferError.presignedExpired: return "\(type) httpStatusCode=403"
        case ObjectStorageTransferError.networkFailure(let reason): code = String(reason.rawValue)
        case ObjectStorageTransferError.invalidRequest: code = "invalidRequest"
        case ObjectStorageTransferError.invalidResponse, BackendAPIError.invalidResponse: code = "invalidResponse"
        case ObjectStorageTransferError.insecureURLInRelease: code = "insecureURLInRelease"
        case ObjectStorageTransferError.fileTransferFailed: code = "fileTransferFailed"
        case ObjectStorageTransferError.cancelled: code = "cancelled"
        case BackendAPIError.validationError: code = "validationError"
        case BackendAPIError.networkUnavailable: code = "networkUnavailable"
        case BackendAPIError.timeout: code = "timeout"
        case BackendAPIError.tooManyActiveJobs: code = "tooManyActiveJobs"
        case BackendAPIError.jobNotFound: code = "jobNotFound"
        case BackendAPIError.idempotencyConflict: code = "idempotencyConflict"
        case BackendAPIError.jobRetryNotAllowed: code = "jobRetryNotAllowed"
        case BackendAPIError.mediaNotFound: code = "mediaNotFound"
        case BackendAPIError.mediaDeleted: code = "mediaDeleted"
        case BackendAPIError.mediaObjectMissing: code = "mediaObjectMissing"
        case BackendAPIError.mediaVerificationFailed: code = "mediaVerificationFailed"
        case let backend as BackendAPIError where backend.invalidatesSession: code = "sessionInvalidated"
        case let preparation as MediaPreparationError: code = preparation.code
        default: code = String((error as NSError).code)
        }
        return "\(type) errorCode=\(code)"
    }

    static func errorData(_ category: QiShiLogCategory, label: String, data: Data) {
        guard isEnabled else { return }
        let value = String(decoding: data, as: UTF8.self)
        let chunks = stride(from: 0, to: value.count, by: 1000).map { offset in
            let start = value.index(value.startIndex, offsetBy: offset)
            let end = value.index(start, offsetBy: 1000, limitedBy: value.endIndex) ?? value.endIndex
            return String(value[start..<end])
        }
        if chunks.isEmpty { error(category, "\(label) chunk=0/0 text=") }
        for (index, chunk) in chunks.enumerated() {
            error(category, "\(label) chunk=\(index + 1)/\(chunks.count) text=\(chunk)")
        }
    }

    static func logCompletedRecipe(_ recipe: Recipe) {
        guard isEnabled else { return }
        var output = ""
        dump(recipe, to: &output)
        info(.recipeGeneration, "recipe.fields.begin id=\(recipe.id)")
        info(.recipeGeneration, "recipe.fields id=\(recipe.id) search_tags=\(String(reflecting: recipe.searchTags))")
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            var remaining = line[...]
            while !remaining.isEmpty {
                let end = remaining.index(remaining.startIndex, offsetBy: 1000, limitedBy: remaining.endIndex) ?? remaining.endIndex
                info(.recipeGeneration, "recipe.fields id=\(recipe.id) " + String(remaining[..<end]))
                remaining = remaining[end...]
            }
        }
        info(.recipeGeneration, "recipe.fields.end id=\(recipe.id)")
    }

    static func logMealNutritionSnapshot(_ snapshot: MealNutritionSnapshot, mealID: UUID) {
        guard isEnabled else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let text: String
        if let data = try? encoder.encode(snapshot) {
            text = String(decoding: data, as: UTF8.self)
        } else {
            var dumped = ""
            dump(snapshot, to: &dumped)
            text = dumped
        }
        info(.mealArchive, "mealDetail.nutrition.begin id=\(mealID.uuidString)")
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var remaining = line[...]
            while !remaining.isEmpty {
                let end = remaining.index(remaining.startIndex, offsetBy: 1000, limitedBy: remaining.endIndex) ?? remaining.endIndex
                info(.mealArchive, "mealDetail.nutrition id=\(mealID.uuidString) " + String(remaining[..<end]))
                remaining = remaining[end...]
            }
        }
        info(.mealArchive, "mealDetail.nutrition.end id=\(mealID.uuidString)")
    }

    static func dateDescription(_ date: Date, calendar: Calendar) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func describe(_ error: Error) -> String {
        "\(String(reflecting: type(of: error))): \(error)"
    }

    static func formattedLine(
        level: QiShiLogLevel,
        category: QiShiLogCategory,
        message: String,
        date: Date = Date(),
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        "[\(timestamp(date, timeZone: timeZone))][\(level.rawValue)][\(category.rawValue)] \(message)"
    }

    static func timestamp(_ date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private static var defaultEnabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["YOUPU_LOGGING_ENABLED"] != "0"
        #else
        ProcessInfo.processInfo.environment["YOUPU_LOGGING_ENABLED"] == "1"
        #endif
    }

    private static func log(
        _ level: QiShiLogLevel,
        category: QiShiLogCategory,
        message: String
    ) {
        guard isEnabled else { return }
        let line = formattedLine(level: level, category: category, message: message)
        switch level {
        case .debug:
            logger.debug("\(line, privacy: .public)")
        case .info:
            logger.info("\(line, privacy: .public)")
        case .notice:
            logger.notice("\(line, privacy: .public)")
        case .warning:
            logger.warning("\(line, privacy: .public)")
        case .error:
            logger.error("\(line, privacy: .public)")
        case .critical:
            logger.fault("\(line, privacy: .public)")
        }
    }
}

/// 用单调时钟计算耗时，用墙上时间记录阶段起止。
struct QiShiLogInterval {
    private let category: QiShiLogCategory
    private let name: String
    private let id: String
    private let start = ProcessInfo.processInfo.systemUptime

    init(_ category: QiShiLogCategory, _ name: String, id: String = UUID().uuidString) {
        self.category = category
        self.name = name
        self.id = id
        QiShiLogger.info(category, "耗时统计开始，阶段=\(name)，标识=\(id)，时间=\(Self.now())")
    }

    func end() {
        let milliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1000
        QiShiLogger.info(category, "耗时统计结束，阶段=\(name)，标识=\(id)，时间=\(Self.now())，耗时毫秒=\(String(format: "%.2f", milliseconds))")
    }

    private static func now() -> String {
        QiShiLogger.dateDescription(Date(), calendar: .current)
    }
}
