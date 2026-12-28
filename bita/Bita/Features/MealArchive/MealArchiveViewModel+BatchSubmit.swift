/**
 * [INPUT]: 依赖 MealArchiveViewModel、CapturedMealDraft、PhotoCaptureResult 与 AppLogger。
 * [OUTPUT]: 提供 Phase 2 多图连拍批量真实落库、端云同步与独立营养分析编排扩展。
 * [POS]: 复用 saveImmediately、startAnalysis 与 startPlatingRecognition，确保每张图独立持久化与局部容错。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

extension MealArchiveViewModel {
    /// Phase 2：将多图连拍草稿批量落库为 N 条独立食记，并逐条触发真实营养分析与摆盘识别。
    /// 单条失败隔离处理，不影响同批其余食记的保存与分析。
    func submitBatchCapture(_ drafts: [CapturedMealDraft], date: Date) async {
        guard !drafts.isEmpty, !isAccountClosed else { return }
        for draft in drafts {
            guard !isAccountClosed, !Task.isCancelled else { break }
            var result = await Task.detached(priority: .userInitiated) {
                draft.makePhotoCaptureResult()
            }.value
            if !result.usesOriginalDisplay, let stickerData = result.confirmedSubjectSticker {
                result.visionSticker = try? await VisionStickerStore.shared.saveRendered(stickerData)
            }
            guard !isAccountClosed, !Task.isCancelled else { break }
            AppLogger.info(.mealArchive, "step=capture.confirm mealId=\(result.id) batch=true")
            do {
                try await saveImmediately(result, date: date)
                startAnalysis(result)
                if !result.usesOriginalDisplay {
                    startPlatingRecognition(id: result.id)
                }
            } catch {
                AppLogger.error(
                    .mealArchive,
                    "step=capture.failed mealId=\(draft.id) \(AppLogger.diagnosticFields(error))"
                )
            }
        }
        finishPreview()
    }
}
