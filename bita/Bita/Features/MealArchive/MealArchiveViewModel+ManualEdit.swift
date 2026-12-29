/**
 * [INPUT]: 读取详情快照编号、语音任务和 MealAnalysisJobCoordinator 的提交结果。
 * [OUTPUT]: 提供手动分量预览、按食记串行排队提交、提交结果与回滚。
 * [POS]: 连接分量编辑面板与账号仓储。预览只参与内存汇总，连续编辑按序接力最新快照编号。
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
        !isAccountClosed && snapshotIDs[id] != nil &&
            editChats[id]?.contains(where: { $0.status == .processing }) != true
    }

    func submitPortion(id: UUID, baseID: UUID, edit: MealManualEdit,
                       reduceMotion: Bool) async -> PortionNotice? {
        guard canEditPortion(id: id) else { return .busy }
        let currentSnapshot = manualPreviews[id] ?? nutritionSnapshots[id]
        guard let mealJobs, let snapshot = currentSnapshot,
              let food = snapshot.foods.first(where: { $0.id == edit.foodID && !$0.isDeleted })
        else { return .failed }
        let ingredient = food.ingredients.first { $0.id == edit.ingredientID && !$0.isDeleted }
        guard edit.ingredientID == nil || ingredient != nil else { return .failed }
        let grams = ingredient.map { $0.estimatedEatenGrams } ?? food.estimatedEatenGrams
        guard edit.eaten != (food.eaten && (ingredient?.eaten ?? true)) ||
                (edit.estimatedEatenGrams != nil && edit.estimatedEatenGrams != grams) else { return nil }

        let animation = AppMotion.transition(reduceMotion: reduceMotion)
        withAnimation(animation) {
            previewManualEdit(MealNutritionCalculator.applying(edit, to: snapshot), id: id)
        }

        let previousTask = manualEditTails[id]
        manualEditPendingCounts[id, default: 0] += 1

        var notice: PortionNotice?
        let currentTask = Task { @MainActor in
            await previousTask?.value
            defer {
                let remaining = max(0, (manualEditPendingCounts[id] ?? 1) - 1)
                manualEditPendingCounts[id] = remaining == 0 ? nil : remaining
                if remaining == 0 {
                    manualEditTails[id] = nil
                    withAnimation(animation) {
                        manualPreviews[id] = nil
                        if !isAccountClosed && !deletedIDs.contains(id) {
                            refreshMealRevision(id: id)
                        }
                    }
                }
            }

            guard !isAccountClosed, !deletedIDs.contains(id) else {
                notice = nil
                return
            }
            guard let latestBaseID = snapshotIDs[id] else {
                notice = .failed
                return
            }
            // 仅在无前序排队任务时校验弹窗打开时的基准，避免拦截连续编辑接力。
            if previousTask == nil && latestBaseID != baseID {
                notice = .conflict
                return
            }

            let request = MealManualEditRequest(clientRequestId: UUID(), baseSnapshotId: latestBaseID, edits: [edit])
            do {
                try await mealJobs.submitManualEdit(mealID: id, request: request)
                if !isAccountClosed && !deletedIDs.contains(id) {
                    refreshMealRevision(id: id)
                }
                notice = .updated
            } catch BackendAPIError.mealSnapshotConflict {
                notice = .conflict
            } catch BackendAPIError.mealEditInProgress {
                notice = .voiceBusy
            } catch BackendAPIError.networkUnavailable, BackendAPIError.timeout, is URLError {
                notice = .offline
            } catch BackendAPIError.sessionRevoked {
                notice = nil
            } catch {
                AppLogger.error(.mealArchive, "manualEdit.failed meal=\(id) error=\(AppLogger.describe(error))")
                notice = .failed
            }
        }
        manualEditTails[id] = currentTask
        await currentTask.value
        return notice
    }
}
