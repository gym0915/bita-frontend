/**
 * [INPUT]: 依赖食记归档状态、账号仓储和任务协调器。
 * [OUTPUT]: 提供营养分析、重试、状态和后台执行。按日和周汇总营养快照及手动预览。
 * [POS]: 复用食记归档模型的状态与生命周期。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftUI
import UIKit

extension MealArchiveViewModel {
    func startAnalysis(_ photo: PhotoCaptureResult) {
        guard !isAccountClosed else { return }
        currentAnalysisID = photo.id
        if usesServerAnalysis {
            if let mealJobs { mealJobs.startMeal(photo.id) }
            else { failUnavailableServerAnalysis(id: photo.id) }
            return
        }
        guard analysisTasks[photo.id] == nil,
              (analyses[photo.id] == nil || analyses[photo.id]?.failed == true),
              let image = photo.recognitionImage else { return }
        let id = photo.id
        analyses[id] = MealAnalysisDisplay()
        if savedDates[id] != nil {
            do {
                try (store as? any MealSnapshotStoring)?.setRecognitionStatus("analyzing", for: id)
            } catch {
                analyses[id] = MealAnalysisDisplay(isAnalyzing: false, failed: true)
                return
            }
        }
        beginAnalysisActivity(id: id) { [weak self] in
            guard let self else { return }
            self.analysisTasks[id]?.cancel()
            self.analysisTasks[id] = nil
            self.analyses[id]?.failed = true
            self.analyses[id]?.isAnalyzing = false
            if self.savedDates[id] != nil {
                try? (self.store as? any MealSnapshotStoring)?.setRecognitionStatus("failed", for: id)
            }
        }
        analysisTasks[id] = Task {
            var output = ""
            do {
                let stream = try await recognizer.streamMealAnalysis(in: image)
                for try await event in stream {
                    try Task.checkCancellation()
                    switch event {
                    case .thinking:
                        break
                    case .content(let delta):
                        output += delta
                        if let name = MealAnalysisJSONPreview.value("name", in: output), analyses[id]?.name != name {
                            analyses[id]?.name = name
                        }
                    case .reset:
                        output = ""
                        analyses[id]?.name = ""
                    case .completed(let recognition):
                        results[id] = recognition
                        analyses[id]?.name = recognition.name
                        analyses[id]?.recognition = recognition
                        if savedDates[id] != nil {
                            try persistRecognition(recognition, id: id)
                            if let snapshots = store as? any MealSnapshotStoring,
                               let saved = try? snapshots.snapshot(for: id) {
                                analyses[id]?.name = saved.name ?? ""
                                analyses[id]?.recognition = saved.recognition
                                updateCachedPhoto(id: id) { photo in
                                    photo.name = saved.name
                                    photo.snapshot = saved
                                    photo.recognitionFailed = false
                                }
                            }
                        }
                        analyses[id]?.isAnalyzing = false
                        AppLogger.info(.mealArchive, "mealAnalysis.displayCompleted photoID=\(id)")
                    }
                }
            } catch {
                if !Task.isCancelled {
                    analyses[id]?.failed = true
                    analyses[id]?.isAnalyzing = false
                    if savedDates[id] != nil {
                        try? (store as? any MealSnapshotStoring)?.setRecognitionStatus("failed", for: id)
                    }
                }
            }
            if !Task.isCancelled {
                analysisTasks[id] = nil
                endAnalysisActivity(id: id)
            }
        }
    }

    func retryPreview(_ photo: PhotoCaptureResult) {
        guard analyses[photo.id]?.failed == true, analysisTasks[photo.id] == nil else { return }
        if usesServerAnalysis {
            if let mealJobs { mealJobs.startMeal(photo.id, retry: true) }
            else { failUnavailableServerAnalysis(id: photo.id) }
            return
        }
        analyses[photo.id] = nil
        startAnalysis(photo)
    }

    func retryAnalysis(id: UUID) async {
        if usesServerAnalysis {
            if let mealJobs { mealJobs.startMeal(id, retry: true) }
            else { failUnavailableServerAnalysis(id: id) }
            return
        }
        if photos.first(where: { $0.id == id })?.snapshot?.source == .recipe {
            startRecipeAnalysis(id: id)
            return
        }
        guard analyses[id]?.isAnalyzing != true, let snapshots = store as? any MealSnapshotStoring else { return }
        analyses[id] = MealAnalysisDisplay()
        do {
            let image = try await snapshots.recognitionData(for: id)
            guard !deletedIDs.contains(id), !Task.isCancelled else { return }
            analyses[id] = nil
            savedDates[id] = selectedDate ?? .now
            let subject = PhotoSubject(image: image, mask: Data(), bounds: .zero)
            let photo = PhotoCaptureResult(id: id, originalData: Data(), workingImage: image, subject: subject)
            startAnalysis(photo)
            currentAnalysisID = nil
        } catch {
            if !deletedIDs.contains(id), !Task.isCancelled {
                try? snapshots.setRecognitionStatus("failed", for: id)
                analyses[id] = MealAnalysisDisplay(isAnalyzing: false, failed: true)
            }
        }
    }

    func startRecipeAnalysis(id: UUID) {
        guard !isAccountClosed else { return }
        recordedDatesDirty = true
        if usesServerAnalysis {
            if let mealJobs { mealJobs.startMeal(id) }
            else { failUnavailableServerAnalysis(id: id) }
            return
        }
        guard analysisTasks[id] == nil,
              let repository = store as? any MealRecipeNutritionStoring else { return }
        let requestID = UUID()
        let input: RecipeMealAnalysis
        do {
            guard let started = try repository.startRecipeNutritionAnalysis(for: id, requestID: requestID) else { return }
            input = started
        } catch {
            analyses[id] = MealAnalysisDisplay(isAnalyzing: false, failed: true)
            return
        }
        analyses[id] = MealAnalysisDisplay()
        beginAnalysisActivity(id: id) { [weak self] in
            guard let self else { return }
            self.analysisTasks[id]?.cancel()
            self.analysisTasks[id] = nil
            _ = try? repository.failRecipeNutritionAnalysis(
                for: id, requestID: requestID, inputRevision: input.inputRevision,
                errorCode: "interrupted")
            self.analyses[id] = MealAnalysisDisplay(isAnalyzing: false, failed: true)
        }
        analysisTasks[id] = Task {
            defer {
                if !Task.isCancelled {
                    analysisTasks[id] = nil
                    endAnalysisActivity(id: id)
                }
            }
            do {
                guard let analyzer = recognizer as? any RecipeMealNutritionAnalyzing else {
                    throw MealRecognitionError.failed
                }
                let response = try await analyzer.analyzeRecipeMeal(mealID: id, requestID: requestID, snapshotJSON: input.inputJSON)
                try Task.checkCancellation()
                let saved = try repository.finishRecipeNutritionAnalysis(
                    for: id, requestID: requestID, inputRevision: input.inputRevision,
                    rawJSON: response.rawJSON, promptVersion: response.promptVersion,
                    provider: response.provider, model: response.modelName)
                AppLogger.info(.mealArchive, "recipeMeal.save mealID=\(id) requestID=\(requestID) status=\(saved ? "success" : "stale")")
                guard !deletedIDs.contains(id) else { return }
                guard saved else {
                    analyses[id] = MealAnalysisDisplay(isAnalyzing: false, failed: true)
                    return
                }
                refreshMealRevision(id: id)
                analyses[id] = MealAnalysisDisplay(isAnalyzing: false, name: response.result.name)
                if let selectedDate {
                    invalidateDayCache(for: selectedDate, calendar: selectedCalendar)
                    await load(date: selectedDate, calendar: selectedCalendar)
                }
            } catch {
                guard !Task.isCancelled, !deletedIDs.contains(id) else { return }
                let saved = (try? repository.failRecipeNutritionAnalysis(
                    for: id, requestID: requestID, inputRevision: input.inputRevision,
                    errorCode: String(describing: type(of: error)))) == true
                AppLogger.error(.mealArchive, "recipeMeal.failed mealID=\(id) requestID=\(requestID) stage=saveOrRequest errorType=\(String(reflecting: type(of: error))) status=\(saved ? "failed" : "stale")")
                analyses[id] = MealAnalysisDisplay(isAnalyzing: false, failed: true)
            }
        }
    }

    private func failUnavailableServerAnalysis(id: UUID) {
        try? (store as? SwiftDataMealPhotoStore)?.setServerAnalysisState("failed", blocksSync: true, for: id)
        analyses[id] = MealAnalysisDisplay(isAnalyzing: false, failed: true)
    }

    func finishPreview() { currentAnalysisID = nil }

    func discardAnalysis(_ id: UUID) {
        if currentAnalysisID == id { currentAnalysisID = nil }
        guard savedDates[id] == nil else { return }
        analysisTasks[id]?.cancel()
        analysisTasks[id] = nil
        endAnalysisActivity(id: id)
        analyses[id] = nil
        results[id] = nil
    }

    func refreshDailyBalance(for targetDate: Date? = nil, calendar: Calendar? = nil) {
        let cal = calendar ?? selectedCalendar
        guard let date = targetDate ?? selectedDate,
              let interval = cal.dateInterval(of: .day, for: date) else {
            dailyBalance = .empty
            return
        }
        dailyBalance = summarizeBalance(from: interval.start, to: interval.end, fallbackDate: date, calendar: cal)
    }

    func weeklyBalance(containing date: Date, calendar: Calendar? = nil) -> MealBalanceSummary {
        var cal = calendar ?? selectedCalendar
        cal.firstWeekday = 2
        guard let interval = cal.dateInterval(of: .weekOfYear, for: date) else {
            return dailyBalance
        }
        return summarizeBalance(from: interval.start, to: interval.end, fallbackDate: date, calendar: cal)
    }

    private func summarizeBalance(from start: Date, to end: Date, fallbackDate: Date, calendar: Calendar) -> MealBalanceSummary {
        let range = MealLocalDateFormatter.localDateRange(from: start, to: end, in: calendar)
        if let balanceStore = store as? any MealBalanceStoring {
            do {
                let sources = try balanceStore.balanceSources(fromLocalDate: range.startLocalDate,
                                                              toExclusiveLocalDate: range.endExclusiveLocalDate)
                guard !manualPreviews.isEmpty else { return MealBalanceAggregator.summarize(sources) }
                return MealBalanceAggregator.summarize(sources.map { source in
                    guard let preview = manualPreviews[source.mealID] else { return source }
                    return MealBalanceSource(mealID: source.mealID, mealDate: source.mealDate,
                                             mealLocalDate: source.mealLocalDate, snapshot: preview)
                })
            } catch {
                AppLogger.warning(.mealArchive, "饮食均衡统计读取失败 错误=\(AppLogger.describe(error))")
            }
        }
        // 非 SwiftData 测试桩回退到内存快照。
        let memorySources: [MealBalanceSource] = photos.compactMap { photo in
            guard let snapshot = nutritionSnapshots[photo.id] else { return nil }
            let day = savedDates[photo.id] ?? fallbackDate
            let localDate = photo.mealLocalDate.isEmpty
                ? MealLocalDateFormatter.localDateString(from: day, in: calendar) : photo.mealLocalDate
            guard localDate >= range.startLocalDate && localDate < range.endExclusiveLocalDate else { return nil }
            return MealBalanceSource(mealID: photo.id, mealDate: photo.savedAt, mealLocalDate: localDate, snapshot: snapshot)
        }
        return MealBalanceAggregator.summarize(memorySources)
    }
}
