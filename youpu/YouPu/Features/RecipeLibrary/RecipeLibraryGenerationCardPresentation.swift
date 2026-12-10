/**
 * [INPUT]: 依赖任务阶段、尝试次数、离线等待、失败信息和落库快照。
 * [OUTPUT]: 提供状态卡模式、长耗时提示时间、墨晕阶段和原文摘录。
 * [POS]: 确定食谱库顶部卡片的状态文案。失败原因优先采用服务端文案。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

@MainActor
struct RecipeLibraryGenerationCardPresentation {
    let generation: RecipeGenerationCoordinator
    let finishing: ActiveRecipeGenerationItem?
    let completedAt: Date
    let locale: Locale
    let onEdit: (FailedRecipeGenerationItem) -> Void

    var longProcessingDeadline: Date? {
        guard finishing == nil, generation.failedTasks.isEmpty, !generation.isOfflineWaiting,
              let item = generation.activeTasks.first else { return nil }
        return Self.longProcessingDeadline(for: item)
    }

    private static func longProcessingDeadline(for item: ActiveRecipeGenerationItem) -> Date? {
        guard item.stage == .processing, item.attemptCount == 1 else { return nil }
        return item.processingStartedAt?.addingTimeInterval(30)
    }

    func mode(now: Date = .now) -> RecipeOrganizingDeckCardView.Mode? {
        if finishing == nil, let failed = generation.failedTasks.first { return failure(failed) }
        guard let item = finishing ?? generation.activeTasks.first else { return nil }
        let total = max(1, generation.totalInSessionCount)
        let completed = generation.completedInSessionCount
        let index = min(max(1, finishing == nil ? completed + 1 : completed), total)
        let isOffline = finishing == nil && item.stage.isPollable && generation.isOfflineWaiting
        let status: String
        if finishing != nil {
            status = String(localized: "recipeGeneration.card.completed", locale: locale)
        } else if isOffline {
            status = String(localized: "recipeGeneration.card.offlineWaiting", locale: locale)
        } else {
            switch item.stage {
            case .submitting: status = String(localized: "recipeGeneration.card.submitting", locale: locale)
            case .queued: status = String(localized: "recipeGeneration.card.queued", locale: locale)
            case .processing where item.attemptCount > 1:
                status = String(localized: "recipeGeneration.card.retrying", locale: locale)
            case .processing, .failed:
                if let deadline = Self.longProcessingDeadline(for: item), now >= deadline {
                    status = String(localized: "recipeGeneration.card.processingLong", locale: locale)
                } else {
                    status = String(localized: "recipeGeneration.card.processing", locale: locale)
                }
            }
        }
        let subtitle = item.stage.isPollable && finishing == nil
            ? String(localized: "recipeGeneration.card.continuesInBackground", locale: locale)
            : nil
        return .organizing(
            title: item.resolvedName,
            subtitle: subtitle,
            status: status,
            pulses: !isOffline && finishing == nil,
            bloom: finishing == nil
                ? .blooming(startedAt: item.startedAt, contentStartedAt: item.processingStartedAt)
                : .completing(startedAt: item.startedAt, contentStartedAt: item.processingStartedAt, completedAt: completedAt),
            recipeID: item.plateSeedID,
            stackIndex: index,
            stackTotal: total
        )
    }

    private func failure(_ task: FailedRecipeGenerationItem) -> RecipeOrganizingDeckCardView.Mode {
        let multiple = generation.failedTasks.count > 1
        let reason: String
        if let message = task.errorMessage, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reason = message
        } else {
            switch task.errorCode {
            case "JOB_NOT_FOUND":
                reason = String(localized: "recipeGeneration.card.reason.jobNotFound", locale: locale)
            case "IDEMPOTENCY_CONFLICT":
                reason = String(localized: "recipeGeneration.card.reason.idempotencyConflict", locale: locale)
            case "JOB_RETRY_NOT_ALLOWED":
                reason = String(localized: "recipeGeneration.card.reason.retryNotAllowed", locale: locale)
            case "INVALID_RECIPE", "VALIDATION_ERROR":
                reason = String(localized: "recipeGeneration.card.reason.validationFailed", locale: locale)
            case "TOO_MANY_ACTIVE_JOBS":
                reason = String(localized: "recipeGeneration.card.reason.tooManyActiveJobs", locale: locale)
            case "AI_TIMEOUT":
                reason = String(localized: "recipeGeneration.card.reason.aiTimeout", locale: locale)
            case "AI_RATE_LIMITED":
                reason = String(localized: "recipeGeneration.card.reason.aiRateLimited", locale: locale)
            case "AI_OUTPUT_INVALID":
                reason = String(localized: "recipeGeneration.card.reason.aiOutputInvalid", locale: locale)
            case "AI_BAD_REQUEST", "JOB_INPUT_INVALID":
                reason = String(localized: "recipeGeneration.card.reason.invalidJobInput", locale: locale)
            case "AI_AUTH_FAILED", "AI_UPSTREAM_ERROR", "AI_NETWORK_ERROR":
                reason = String(localized: "recipeGeneration.card.reason.aiUnavailable", locale: locale)
            default:
                switch task.failureKind {
                case .submitOffline: reason = String(localized: "recipeGeneration.card.reason.offline", locale: locale)
                case .submitTimeout: reason = String(localized: "recipeGeneration.card.reason.timeout", locale: locale)
                default: reason = String(localized: "recipeGeneration.card.reason.generic", locale: locale)
                }
            }
        }
        return .failed(
            recipeID: task.plateSeedID,
            sourceText: task.sourceText,
            reasonText: reason,
            primaryActionTitle: multiple ? "recipeGeneration.card.retryAll" : "recipeGeneration.card.retry",
            stackRemainingCount: generation.failedTasks.count,
            onPrimaryAction: {
                if multiple { generation.retryAllFailedTasks() }
                else { generation.retryTask(id: task.id) }
            },
            onEditSource: { onEdit(task) },
            onDiscard: { generation.deleteTask(id: task.id) }
        )
    }

    static func sourceExcerpt(_ source: String, limit: Int) -> String {
        let line = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }

    static func discardMessage(source: String, locale: Locale) -> String {
        let excerpt = sourceExcerpt(source, limit: 15)
        let format = QiShiFormat.localizedString("recipeGeneration.card.discardConfirmMessageWithExcerpt", locale: locale)
        return String(format: format, locale: locale, excerpt)
    }
}
