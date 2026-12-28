/**
 * [INPUT]: 读取详情快照编号、语音任务和 MealAnalysisJobCoordinator 的提交结果。
 * [OUTPUT]: 提供手动分量预览、按食记互斥、提交结果与回滚。
 * [POS]: 连接分量编辑面板与账号仓储。预览只参与内存汇总。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

extension MealArchiveViewModel {
    enum PortionNotice: String {
        case busy = "mealPortion.busy"
        case updated = "mealPortion.updated"
        case offline = "mealPortion.offline"
        case conflict = "mealPortion.conflict"
        case voiceBusy = "mealPortion.voiceBusy"
        case failed = "mealPortion.failed"
    }

    func canEditPortion(id: UUID) -> Bool {
        !isAccountClosed && manualPreviews[id] == nil && snapshotIDs[id] != nil &&
            editChats[id]?.contains(where: { $0.status == .processing }) != true
    }

    func submitPortion(id: UUID, baseID: UUID, edit: MealManualEdit,
                       reduceMotion: Bool) async -> PortionNotice? {
        guard canEditPortion(id: id) else { return .busy }
        guard snapshotIDs[id] == baseID else { return .conflict }
        guard let mealJobs, let snapshot = nutritionSnapshots[id],
              let food = snapshot.foods.first(where: { $0.id == edit.foodID && !$0.isDeleted })
        else { return .failed }
        let ingredient = food.ingredients.first { $0.id == edit.ingredientID && !$0.isDeleted }
        guard edit.ingredientID == nil || ingredient != nil else { return .failed }
        let grams = ingredient.map { $0.estimatedEatenGrams } ?? food.estimatedEatenGrams
        guard edit.eaten != (food.eaten && (ingredient?.eaten ?? true)) ||
                (edit.estimatedEatenGrams != nil && edit.estimatedEatenGrams != grams) else { return nil }

        let request = MealManualEditRequest(clientRequestId: UUID(), baseSnapshotId: baseID, edits: [edit])
        let animation = AppMotion.transition(reduceMotion: reduceMotion)
        withAnimation(animation) {
            previewManualEdit(MealNutritionCalculator.applying(edit, to: snapshot), id: id)
        }
        defer {
            withAnimation(animation) {
                manualPreviews[id] = nil
                if !isAccountClosed && !deletedIDs.contains(id) {
                    refreshMealRevision(id: id)
                }
            }
        }
        do {
            try await mealJobs.submitManualEdit(mealID: id, request: request)
            return .updated
        } catch BackendAPIError.mealSnapshotConflict {
            return .conflict
        } catch BackendAPIError.mealEditInProgress {
            return .voiceBusy
        } catch BackendAPIError.networkUnavailable, BackendAPIError.timeout, is URLError {
            return .offline
        } catch BackendAPIError.sessionRevoked {
            return nil
        } catch {
            AppLogger.error(.mealArchive, "manualEdit.failed meal=\(id) error=\(AppLogger.describe(error))")
            return .failed
        }
    }
}
