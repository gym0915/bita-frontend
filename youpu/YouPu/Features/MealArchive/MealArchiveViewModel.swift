/**
 * [INPUT]: 依赖 MealPhotoStoring 及修订/贴纸/摆盘存储协议、食记任务协调器、对话模型与 MobileSAM 分割。
 * [OUTPUT]: 提供 MealArchiveViewModel，管理食记分页、按日 LRU 快照缓存、AI 识别、营养修订、贴纸与摆盘状态。
 * [POS]: 按归属日期缓存列表。账号协调器提交分析和对话修改。同步与任务事件刷新营养摘要和摆盘。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class MealArchiveViewModel {
    private struct DayCacheKey: Hashable {
        let localDate: String
    }

    private struct DayCacheEntry {
        var photos: [MealPhoto]
        var nextOffset: Int?
        var lastAccessedTick: UInt64
    }

    private let store: any MealPhotoStoring
    private let mediaDownload: MediaDownloadCoordinator?
    private let mealJobs: MealAnalysisJobCoordinator?
    private let usesServerAnalysis: Bool
    private let recognizer: any ObjectRecognizing
    private let backgroundActivity: any RecipeBackgroundActivityManaging
    private let segmenter: any BoxPromptSegmenting
    private let onDemandWarmUp: (() async -> Void)?
    private var analysisActivityTokens: [UUID: UUID] = [:]
    private var analysisExecutions: [UUID: RecipeBackgroundExecution] = [:]
    private(set) var photos: [MealPhoto] = []
    private(set) var recordedDates: [Date] = []
    private var recordedDatesDirty = true
    private var recordedDatesTimezone: String?
    private(set) var hasLoadError = false
    private var loadGeneration = 0
    private let pageSize = 12
    private var nextOffset: Int?
    private var selectedCalendar = Calendar.autoupdatingCurrent
    private(set) var isLoading = false
    private(set) var showsLoadingIndicator = false
    private var loadingIndicatorTask: Task<Void, Never>?
    private let loadingIndicatorDelay: Duration
    private(set) var hasMoreError = false
    private var dayCache: [DayCacheKey: DayCacheEntry] = [:]
    private let dayCacheLimit: Int
    private var dayCacheAccessTick: UInt64 = 0
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?
    var cachedDayCount: Int { dayCache.count }
    private(set) var analyses: [UUID: MealAnalysisDisplay] = [:]
    private var isAccountClosed = false
    private var analysisTasks: [UUID: Task<Void, Never>] = [:]
    private var platingRecognitionTasks: [UUID: Task<Void, Never>] = [:]
    private var platingRecognitionTokens: [UUID: UUID] = [:]
    private(set) var platingRecords: [UUID: MealPlatingRecord] = [:]
    private var stickerTasks: [UUID: Task<Void, Never>] = [:]
    private(set) var stickerStates: [UUID: MealStickerGenerationState] = [:]

    private func setStickerState(_ state: MealStickerGenerationState?, for id: UUID) {
        let previous = stickerStates[id]
        guard previous != state else { return }
        stickerStates[id] = state
        QiShiLogger.notice(.mealArchive, "sticker.state mealID=\(id) from=\(previous?.rawValue ?? "none") to=\(state?.rawValue ?? "none")")
    }
    private var results: [UUID: ObjectRecognition] = [:]
    private(set) var nutritionSnapshots: [UUID: MealNutritionSnapshot] = [:]
    private(set) var dailyBalance: MealBalanceSummary = .empty
    private(set) var initialMealSummaries: [UUID: String] = [:]
    private(set) var initialMealSummaryDates: [UUID: Date] = [:]
    private(set) var editChats: [UUID: [MealEditChatItem]] = [:]
    private(set) var editErrors: Set<UUID> = []
#if DEBUG
    private var editTasks: [UUID: Task<Void, Never>] = [:]
#endif
    private var savedDates: [UUID: Date] = [:]
    private var deletedIDs: Set<UUID> = []
    private var selectedDate: Date?
    private var currentAnalysisID: UUID?
    var currentAnalysis: MealAnalysisDisplay? { currentAnalysisID.flatMap { analyses[$0] } }

#if DEBUG
    init(
        store: any MealPhotoStoring,
        recognizer: any ObjectRecognizing = FixtureObjectRecognizer(),
        backgroundActivity: any RecipeBackgroundActivityManaging = ImmediateRecipeBackgroundActivityManager(),
        segmenter: any BoxPromptSegmenting = MobileSAMBoxSegmenter.shared,
        onDemandWarmUp: (() async -> Void)? = nil,
        mediaDownload: MediaDownloadCoordinator? = nil,
        mealJobs: MealAnalysisJobCoordinator? = nil,
        usesServerAnalysis: Bool = false,
        dayCacheLimit: Int = 7,
        loadingIndicatorDelay: Duration = .milliseconds(120)
    ) {
        self.store = store
        self.recognizer = recognizer
        self.backgroundActivity = backgroundActivity
        self.segmenter = segmenter
        self.onDemandWarmUp = onDemandWarmUp
        self.mediaDownload = mediaDownload
        self.mealJobs = mealJobs
        self.usesServerAnalysis = usesServerAnalysis || mealJobs != nil
        self.dayCacheLimit = max(1, dayCacheLimit)
        self.loadingIndicatorDelay = loadingIndicatorDelay
        installMemoryWarningObserver()
        bindMealJobUpdates()
    }
#else
    init(
        store: any MealPhotoStoring,
        recognizer: any ObjectRecognizing,
        backgroundActivity: any RecipeBackgroundActivityManaging,
        segmenter: any BoxPromptSegmenting = MobileSAMBoxSegmenter.shared,
        onDemandWarmUp: (() async -> Void)? = nil,
        mediaDownload: MediaDownloadCoordinator? = nil,
        mealJobs: MealAnalysisJobCoordinator? = nil,
        usesServerAnalysis: Bool = false,
        dayCacheLimit: Int = 7,
        loadingIndicatorDelay: Duration = .milliseconds(120)
    ) {
        self.store = store
        self.recognizer = recognizer
        self.backgroundActivity = backgroundActivity
        self.segmenter = segmenter
        self.onDemandWarmUp = onDemandWarmUp
        self.mediaDownload = mediaDownload
        self.mealJobs = mealJobs
        self.usesServerAnalysis = usesServerAnalysis || mealJobs != nil
        self.dayCacheLimit = max(1, dayCacheLimit)
        self.loadingIndicatorDelay = loadingIndicatorDelay
        installMemoryWarningObserver()
        bindMealJobUpdates()
    }
#endif

    private func bindMealJobUpdates() {
        guard let mealJobs else { return }
        let owner = ObjectIdentifier(self)
        QiShiLogger.mealEditTrace("refresh.bind owner=\(owner)")
        mealJobs.onMealUpdated = { [weak self] id in
            QiShiLogger.mealEditTrace("refresh.callback meal=\(id) owner=\(owner) alive=\(self != nil)")
            self?.refreshMealRevision(id: id)
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func installMemoryWarningObserver() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.purgeInactiveDayCaches()
            }
        }
    }

    private func dayCacheKey(for date: Date, calendar: Calendar) -> DayCacheKey {
        DayCacheKey(localDate: MealLocalDateFormatter.localDateString(from: date, in: calendar))
    }

    private func nextCacheAccessTick() -> UInt64 {
        dayCacheAccessTick &+= 1
        return dayCacheAccessTick
    }

    private func storeDayCache(photos: [MealPhoto], nextOffset: Int?, for date: Date, calendar: Calendar) {
        let key = dayCacheKey(for: date, calendar: calendar)
        dayCache[key] = DayCacheEntry(
            photos: photos,
            nextOffset: nextOffset,
            lastAccessedTick: nextCacheAccessTick()
        )
        while dayCache.count > dayCacheLimit {
            guard let oldestKey = dayCache.min(by: { $0.value.lastAccessedTick < $1.value.lastAccessedTick })?.key else {
                break
            }
            dayCache.removeValue(forKey: oldestKey)
        }
    }

    private func invalidateDayCache(for date: Date, calendar: Calendar? = nil) {
        dayCache.removeValue(forKey: dayCacheKey(for: date, calendar: calendar ?? selectedCalendar))
    }

    private func updateCachedPhoto(id: UUID, transform: (inout MealPhoto) -> Void) {
        if let index = photos.firstIndex(where: { $0.id == id }) {
            transform(&photos[index])
        }
        for key in Array(dayCache.keys) {
            guard var entry = dayCache[key],
                  let index = entry.photos.firstIndex(where: { $0.id == id }) else { continue }
            transform(&entry.photos[index])
            dayCache[key] = entry
        }
    }

    private func removeCachedPhoto(id: UUID) {
        for key in Array(dayCache.keys) {
            guard var entry = dayCache[key] else { continue }
            let originalCount = entry.photos.count
            entry.photos.removeAll { $0.id == id }
            if entry.photos.count != originalCount {
                if let offset = entry.nextOffset {
                    entry.nextOffset = max(0, offset - (originalCount - entry.photos.count))
                }
                dayCache[key] = entry
            }
        }
    }

    func purgeInactiveDayCaches() {
        guard let selectedDate else {
            dayCache.removeAll()
            return
        }
        let activeKey = dayCacheKey(for: selectedDate, calendar: selectedCalendar)
        if let activeEntry = dayCache[activeKey] {
            dayCache = [activeKey: activeEntry]
        } else {
            dayCache.removeAll()
        }
    }

    private func scheduleLoadingIndicator(generation: Int) {
        loadingIndicatorTask?.cancel()
        showsLoadingIndicator = false
        let delay = loadingIndicatorDelay
        loadingIndicatorTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.loadGeneration == generation,
                  self.isLoading, self.photos.isEmpty else { return }
            self.showsLoadingIndicator = true
        }
    }

    private func stopLoadingIndicator() {
        loadingIndicatorTask?.cancel()
        loadingIndicatorTask = nil
        showsLoadingIndicator = false
    }

    func warmUpPlatingModel() async {
        if let onDemandWarmUp {
            await onDemandWarmUp()
        } else {
            try? await segmenter.warmUp()
        }
    }

    func closeAccount() {
        isAccountClosed = true
        loadingIndicatorTask?.cancel()
        for task in analysisTasks.values { task.cancel() }
        for task in platingRecognitionTasks.values { task.cancel() }
#if DEBUG
        for task in editTasks.values { task.cancel() }
#endif
        for task in stickerTasks.values { task.cancel() }
        for id in Array(analysisActivityTokens.keys) { endAnalysisActivity(id: id) }
        analysisTasks.removeAll()
        platingRecognitionTasks.removeAll()
#if DEBUG
        editTasks.removeAll()
#endif
        stickerTasks.removeAll()
        do {
            try (store as? SwiftDataMealPhotoStore)?.recoverInterruptedTasks(
                keepingActiveMealIDs: mealJobs?.activeNutritionMeals ?? [],
                keepingActiveEditIDs: mealJobs?.activeEditIDs ?? []
            )
        } catch {
            QiShiLogger.error(.mealArchive, "mealAnalysis.closeAccountFailed error=\(QiShiLogger.describe(error))")
        }
    }

    private func beginAnalysisActivity(id: UUID, onExpire: @escaping @MainActor () -> Void) {
        let token = UUID()
        analysisActivityTokens[id] = token
        do {
            try backgroundActivity.submit(
                taskID: token, attempt: 1,
                title: String(localized: "mealArchive.background.title"),
                subtitle: String(localized: "mealArchive.background.subtitle")
            ) { [weak self] execution in
                guard let self, self.analysisActivityTokens[id] == token else {
                    execution.finish(success: true)
                    return
                }
                self.analysisExecutions[id] = execution
                execution.progress.totalUnitCount = 2
                execution.progress.completedUnitCount = 1
                execution.expirationHandler = { [weak self] in
                    guard let self, self.analysisActivityTokens[id] == token else { return }
                    onExpire()
                    self.endAnalysisActivity(id: id)
                }
            }
        } catch {
            analysisActivityTokens[id] = nil
            QiShiLogger.warning(.mealArchive, "mealAnalysis.backgroundSubmitFailed mealID=\(id) error=\(QiShiLogger.describe(error))")
        }
    }

    private func endAnalysisActivity(id: UUID) {
        analysisActivityTokens[id] = nil
        guard let execution = analysisExecutions.removeValue(forKey: id) else { return }
        execution.progress.completedUnitCount = execution.progress.totalUnitCount
        execution.finish(success: true)
    }

    func refreshMealRevision(id: UUID) {
        guard let revisions = store as? any MealRevisionStoring else { return }
        do {
            if usesServerAnalysis, let meal = try (store as? SwiftDataMealPhotoStore)?.record(for: id) {
                let status = meal.imageRecognitionStatus
                analyses[id] = MealAnalysisDisplay(isAnalyzing: status == "analyzing",
                    name: meal.syncedTitle ?? "", failed: status == "failed" && meal.edible != false)
                platingRecords[id] = try (store as? any MealPlatingStoring)?.platingRecord(for: id)
                updateCachedPhoto(id: id) { photo in
                    photo.edible = meal.edible
                    photo.initialSummary = meal.initialSummary
                    photo.imageRecognitionStatus = status
                    photo.recognitionFailed = status == "failed"
                    photo.name = meal.syncedTitle ?? photo.name
                }
            }
            if let revision = try revisions.currentRevision(for: id) {
                let snapshot = try JSONDecoder().decode(MealNutritionSnapshot.self, from: revision.payload)
                nutritionSnapshots[id] = snapshot
                if analyses[id]?.isAnalyzing != true {
                    analyses[id] = MealAnalysisDisplay(isAnalyzing: false, name: snapshot.name)
                }
                updateCachedPhoto(id: id) { photo in
                    if !snapshot.name.isEmpty {
                        photo.name = snapshot.name
                        photo.revisedName = snapshot.name
                    }
                    photo.recognitionFailed = false
                }
            } else {
                nutritionSnapshots[id] = nil
            }
            refreshDailyBalance()
            if let initial = try revisions.initialRevision(for: id) {
                initialMealSummaries[id] = try JSONDecoder().decode(MealNutritionSnapshot.self, from: initial.payload).summary
                initialMealSummaryDates[id] = initial.createdAt
            } else {
                let meal = try (store as? SwiftDataMealPhotoStore)?.record(for: id)
                initialMealSummaries[id] = meal?.initialSummary
                initialMealSummaryDates[id] = meal?.createdAt
            }
            let storedEdits = try revisions.edits(for: id)
            let awaiting = storedEdits.first {
                $0.status == "running" && mealJobs?.isAwaitingEditAcknowledgement($0.id) == true
            }
            let visibleIDs = Set(editChats[id, default: []].map(\.id))
            let edits = storedEdits.filter { edit in
                guard let awaiting, edit.status == "succeeded" || edit.status == "unchanged",
                      !visibleIDs.contains(edit.id) else { return true }
                // 等待受理 ID，避免提前显示同一指令的第二个气泡。
                return edit.baseSnapshotID != awaiting.baseSnapshotID ||
                    edit.text != awaiting.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let isEditing = edits.contains { $0.status == "running" }
            editChats[id] = try edits.map { edit in
                let result = edit.response.flatMap { try? JSONDecoder().decode(MealEditResult.self, from: $0) }
                let questions = result?.unresolved.filter(MealEditResult.isQuestion) ?? []
                let warnings = result?.unresolved.filter { !questions.contains($0) } ?? []
                var feedback = warnings.map { MealEditChatItem.Feedback(text: $0, isWarning: true) }
                let update: MealNutritionUpdate?
                if edit.status == "succeeded", let after = result?.snapshot,
                   let base = try revisions.revision(for: id, id: edit.baseSnapshotID) {
                    let before = try JSONDecoder().decode(MealNutritionSnapshot.self, from: base.payload)
                    update = MealNutritionUpdate(before: before, after: after)
                    feedback = MealEditChatItem.verifiedFeedback(before: before, after: after, unresolved: warnings)
                } else {
                    update = nil
                }
                let status: MealEditChatItem.Status = edit.status == "running" ? .processing : (edit.status == "failed" ? .failed : .completed)
                let summary = edit.status == "succeeded" ? result?.snapshot?.summary : (edit.status == "unchanged" ? result?.summary : nil)
                let reply = ([summary].compactMap { $0 } + questions).joined(separator: "\n")
                return MealEditChatItem(id: edit.id, userText: edit.text, sentAt: edit.createdAt,
                                        repliedAt: edit.status == "running" ? nil : edit.updatedAt, feedback: feedback,
                                        nutritionUpdate: update,
                                        summary: reply.isEmpty ? nil : reply,
                                        status: status,
                                        canRetry: status == .failed && !isEditing,
                                        failureMessage: edit.failureMessage)
            }
            QiShiLogger.mealEditTrace("refresh.loaded meal=\(id) owner=\(ObjectIdentifier(self)) statuses=\(edits.map(\.status))")
        } catch {
            editErrors.insert(id)
            QiShiLogger.mealEditTrace("refresh.error meal=\(id) owner=\(ObjectIdentifier(self)) type=\(type(of: error))")
            StartupDiagnostics.failure("mealArchive.revision", error: error)
            QiShiLogger.error(.mealArchive, "mealEdit.loadFailed meal=\(id) error=\(QiShiLogger.describe(error))")
        }
    }

    @discardableResult
    func submitMealEdit(id: UUID, text: String) -> Bool {
        guard !isAccountClosed else { return false }
        guard canStartMealEdit(id: id), let revisions = store as? any MealRevisionStoring else { return false }
        mealJobs?.restoreOnLaunch()
        do {
            let request = try revisions.beginEdit(mealID: id, text: text)
            editErrors.remove(id)
            refreshMealRevision(id: id)
            startMealEdit(id: id, request: request, revisions: revisions)
            return true
        } catch {
            editErrors.insert(id)
            QiShiLogger.error(.mealArchive, "mealEdit.beginFailed meal=\(id) error=\(QiShiLogger.describe(error))")
            return false
        }
    }

    func retryMealEdit(id: UUID, editID: UUID) {
        guard !isAccountClosed else { return }
        guard canStartMealEdit(id: id), let revisions = store as? any MealRevisionStoring else { return }
        mealJobs?.restoreOnLaunch()
        do {
            let request = try revisions.retryEdit(mealID: id, editID: editID)
            editErrors.remove(id)
            refreshMealRevision(id: id)
            startMealEdit(id: id, request: request, revisions: revisions)
        } catch {
            editErrors.insert(id)
            QiShiLogger.error(.mealArchive, "mealEdit.retryFailed meal=\(id) error=\(QiShiLogger.describe(error))")
        }
    }

    private func canStartMealEdit(id: UUID) -> Bool {
        if mealJobs != nil { return true }
#if DEBUG
        return !usesServerAnalysis && editTasks[id] == nil && recognizer is any MealEditing
#else
        return false
#endif
    }

    private func startMealEdit(id: UUID, request: MealEditRequest, revisions: any MealRevisionStoring) {
        if let mealJobs {
            mealJobs.startEdit(mealID: id, request: request)
            return
        }
#if DEBUG
        performFixtureEdit(id: id, request: request, revisions: revisions)
#endif
    }

#if DEBUG
    private func performFixtureEdit(id: UUID, request: MealEditRequest, revisions: any MealRevisionStoring) {
        editTasks[id] = Task {
            defer { editTasks[id] = nil }
            var responseData: Data?
            var snapshotData: Data?
            var stage = "load_base"
            do {
                guard let editor = recognizer as? any MealEditing else { throw MealRecognitionError.failed }
                let snapshot = try JSONDecoder().decode(MealNutritionSnapshot.self, from: request.base.payload)
                let previous = try revisions.edits(for: id).last { $0.status == "succeeded" || $0.status == "unchanged" }
                let previousResult = previous?.response.flatMap { try? JSONDecoder().decode(MealEditResult.self, from: $0) }
                let question = previousResult?.unresolved.last(where: MealEditResult.isQuestion)
                let followUp = previous.flatMap { edit in question.map { MealEditFollowUpContext(previousMessage: edit.text, question: $0) } }
                stage = "edit_and_validate"
                let response = try await editor.editMeal(snapshot: snapshot, message: request.text, followUp: followUp)
                try Task.checkCancellation()
                stage = "encode_result"
                let resultData = try JSONEncoder().encode(response.result)
                responseData = resultData
                snapshotData = try response.result.snapshot.map { try JSONEncoder().encode($0) }
                stage = "save_result"
                let committed = try revisions.finishEdit(mealID: id, editID: request.editID, requestID: request.requestID,
                    baseSnapshotID: request.base.id, response: resultData, snapshot: snapshotData,
                    provider: response.provider, model: response.modelName, promptVersion: response.promptVersion)
                if !committed && !deletedIDs.contains(id) {
                    QiShiLogger.error(.mealArchive, "mealEdit.saveRejected meal=\(id) edit=\(request.editID) request=\(request.requestID) base=\(request.base.id)")
                    QiShiLogger.errorData(.mealArchive, label: "mealEdit.saveResponse request=\(request.requestID)", data: resultData)
                    if let snapshotData { QiShiLogger.errorData(.mealArchive, label: "mealEdit.saveSnapshot request=\(request.requestID)", data: snapshotData) }
                    editErrors.insert(id)
                }
                if !deletedIDs.contains(id) { refreshMealRevision(id: id) }
            } catch {
                guard !Task.isCancelled else { return }
                QiShiLogger.error(.mealArchive, "mealEdit.failed meal=\(id) edit=\(request.editID) request=\(request.requestID) base=\(request.base.id) stage=\(stage) error=\(QiShiLogger.describe(error))")
                QiShiLogger.errorData(.mealArchive, label: "mealEdit.message request=\(request.requestID)", data: Data(request.text.utf8))
                QiShiLogger.errorData(.mealArchive, label: "mealEdit.baseSnapshot request=\(request.requestID)", data: request.base.payload)
                if let responseData { QiShiLogger.errorData(.mealArchive, label: "mealEdit.saveResponse request=\(request.requestID)", data: responseData) }
                if let snapshotData { QiShiLogger.errorData(.mealArchive, label: "mealEdit.saveSnapshot request=\(request.requestID)", data: snapshotData) }
                if !deletedIDs.contains(id) {
                    do {
                        let recorded = try revisions.failEdit(mealID: id, editID: request.editID, requestID: request.requestID,
                            baseSnapshotID: request.base.id, errorCode: String(reflecting: type(of: error)))
                        if !recorded { QiShiLogger.error(.mealArchive, "mealEdit.saveFailureStatusRejected meal=\(id) edit=\(request.editID) request=\(request.requestID) base=\(request.base.id)") }
                    } catch {
                        QiShiLogger.error(.mealArchive, "mealEdit.saveFailureStatusFailed meal=\(id) edit=\(request.editID) request=\(request.requestID) error=\(QiShiLogger.describe(error))")
                    }
                    refreshMealRevision(id: id)
                }
            }
        }
    }

#endif

    func logPreparationAndCooking(for id: UUID) {
        (store as? any MealProcessLogging)?.logPreparationAndCooking(for: id)
    }

    private func refreshRecordedDates(force: Bool = false, calendar: Calendar? = nil) {
        let calendar = calendar ?? selectedCalendar
        let timezone = calendar.timeZone.identifier
        guard force || recordedDatesDirty || recordedDatesTimezone != timezone else { return }
        do {
            recordedDates = try store.recordedDates(in: calendar)
            recordedDatesTimezone = timezone
            recordedDatesDirty = false
        } catch {
            StartupDiagnostics.failure("mealArchive.recordedDates", error: error)
        }
    }

    func load(date: Date, calendar: Calendar = .autoupdatingCurrent) async {
        guard !isAccountClosed, !Task.isCancelled else { return }
        if recordedDatesDirty || recordedDatesTimezone != calendar.timeZone.identifier {
            StartupDiagnostics.stage("mealArchive.recordedDates.begin")
            refreshRecordedDates(calendar: calendar)
            StartupDiagnostics.stage("mealArchive.recordedDates.end")
        }
        let sameDay = selectedDate.map { calendar.isDate($0, inSameDayAs: date) } == true
            && selectedCalendar == calendar
        selectedDate = date
        selectedCalendar = calendar
        loadGeneration += 1
        let generation = loadGeneration
        hasLoadError = false
        hasMoreError = false

        let targetKey = dayCacheKey(for: date, calendar: calendar)
        if !sameDay, var cached = dayCache[targetKey] {
            cached.lastAccessedTick = nextCacheAccessTick()
            dayCache[targetKey] = cached
            photos = cached.photos
            nextOffset = cached.nextOffset
            isLoading = false
            stopLoadingIndicator()
            applyLightweightCardStates(for: cached.photos)
            refreshDailyBalance(for: date, calendar: calendar)
            let limit = max(pageSize, cached.photos.count)
            await fetchPage(date: date, calendar: calendar, offset: 0, limit: limit, generation: generation, silent: true, sameDay: false)
            return
        }

        let limit = sameDay ? max(pageSize, photos.count + 1) : pageSize
        if !sameDay {
            photos = []
            nextOffset = nil
        }
        isLoading = true
        if photos.isEmpty {
            scheduleLoadingIndicator(generation: generation)
        } else {
            stopLoadingIndicator()
        }
        await fetchPage(date: date, calendar: calendar, offset: 0, limit: limit, generation: generation, silent: false, sameDay: sameDay)
    }

    @discardableResult
    func loadMore(after photoID: UUID? = nil) async -> Bool {
        guard !isAccountClosed, !Task.isCancelled, !isLoading,
              (photoID == nil || !hasMoreError), let date = selectedDate, let offset = nextOffset,
              photoID == nil || photos.last?.id == photoID else { return true }
        loadGeneration += 1
        let generation = loadGeneration
        let previousCount = photos.count
        isLoading = true
        hasMoreError = false
        await fetchPage(date: date, calendar: selectedCalendar, offset: offset,
                        limit: pageSize, generation: generation, silent: false, sameDay: true)
        guard generation == loadGeneration else { return true }
        return await downloadDisplayImages(Array(photos.dropFirst(previousCount)), for: date)
    }

    private func hasMeaningfulPageDifference(
        oldPhotos: [MealPhoto],
        oldNextOffset: Int?,
        newPhotos: [MealPhoto],
        newNextOffset: Int?
    ) -> Bool {
        guard oldNextOffset == newNextOffset, oldPhotos.count == newPhotos.count else { return true }
        for (old, new) in zip(oldPhotos, newPhotos) {
            if old.id != new.id ||
                old.imageVersion != new.imageVersion ||
                old.name != new.name ||
                old.revisedName != new.revisedName ||
                old.stickerPending != new.stickerPending ||
                old.recognitionFailed != new.recognitionFailed ||
                old.savedAt != new.savedAt ||
                old.mealLocalDate != new.mealLocalDate ||
                old.mealTimezone != new.mealTimezone ||
                old.photoTakenAt != new.photoTakenAt ||
                old.edible != new.edible ||
                old.initialSummary != new.initialSummary ||
                old.imageRecognitionStatus != new.imageRecognitionStatus ||
                old.displayAssetID != new.displayAssetID ||
                old.isDisplayLocalReady != new.isDisplayLocalReady ||
                old.isSyncedFromRemote != new.isSyncedFromRemote ||
                old.displayImageURL != new.displayImageURL {
                return true
            }
        }
        return false
    }

    private func applyLightweightCardStates(for pagePhotos: [MealPhoto]) {
        for photo in pagePhotos {
            if stickerTasks[photo.id] == nil {
                if !photo.stickerPending { setStickerState(.completed, for: photo.id) }
                else if stickerStates[photo.id] == nil || stickerStates[photo.id] == .completed {
                    setStickerState(.pending, for: photo.id)
                }
            }
            guard analysisTasks[photo.id] == nil else { continue }
            if usesServerAnalysis {
                analyses[photo.id] = MealAnalysisDisplay(isAnalyzing: photo.imageRecognitionStatus == "analyzing",
                    name: photo.revisedName ?? photo.name ?? "", failed: photo.recognitionFailed)
            } else if let revisedName = photo.revisedName, !revisedName.isEmpty {
                analyses[photo.id] = MealAnalysisDisplay(isAnalyzing: false, name: revisedName)
            } else if let snapshot = nutritionSnapshots[photo.id] {
                analyses[photo.id] = MealAnalysisDisplay(isAnalyzing: false, name: snapshot.name)
            } else if photo.recognitionFailed {
                analyses[photo.id] = MealAnalysisDisplay(isAnalyzing: false, failed: true)
            }
        }
    }

    private func fetchPage(date: Date, calendar: Calendar, offset: Int, limit: Int, generation: Int, silent: Bool, sameDay: Bool) async {
        defer {
            if generation == loadGeneration && !silent {
                isLoading = false
                stopLoadingIndicator()
            }
        }
        do {
            var currentOffset = offset
            var page: MealPhotoPage
            repeat {
                StartupDiagnostics.stage("mealArchive.page.begin offset=\(currentOffset) limit=\(limit)")
                page = try await store.photoPage(on: date, calendar: calendar, offset: currentOffset, limit: limit)
                StartupDiagnostics.stage("mealArchive.page.end count=\(page.photos.count)")
                guard generation == loadGeneration, !isAccountClosed, !Task.isCancelled else { return }
                if page.photos.isEmpty, let next = page.nextOffset { currentOffset = next }
                else { break }
            } while true

            let wasEmpty = photos.isEmpty
            if offset == 0 {
                if !silent || hasMeaningfulPageDifference(
                    oldPhotos: photos,
                    oldNextOffset: nextOffset,
                    newPhotos: page.photos,
                    newNextOffset: page.nextOffset
                ) {
                    photos = page.photos
                    nextOffset = page.nextOffset
                }
            } else {
                photos.append(contentsOf: page.photos)
                nextOffset = page.nextOffset
            }
            applyLightweightCardStates(for: page.photos)
            storeDayCache(photos: photos, nextOffset: nextOffset, for: date, calendar: calendar)
            if offset == 0 {
                let dateHasRecordedDot = recordedDates.contains { calendar.isDate($0, inSameDayAs: date) }
                if (!photos.isEmpty && !dateHasRecordedDot) || ((sameDay || silent) && wasEmpty != photos.isEmpty) {
                    refreshRecordedDates(force: true, calendar: calendar)
                }
                refreshDailyBalance(for: date, calendar: calendar)
            }
            hasLoadError = false
        } catch {
            guard generation == loadGeneration, !isAccountClosed, !Task.isCancelled,
                  !(error is CancellationError) else { return }
            StartupDiagnostics.failure("mealArchive.page", error: error)
            if silent {
                QiShiLogger.warning(.mealArchive, "食记静默校准失败 错误=\(QiShiLogger.describe(error))")
                return
            }
            if offset == 0 {
                nextOffset = nil
                hasLoadError = true
            } else {
                hasMoreError = true
            }
            QiShiLogger.error(.mealArchive, "食记分页加载失败 偏移=\(offset) 错误=\(QiShiLogger.describe(error))")
        }
    }

    func startPlatingRecognition(id: UUID, force: Bool = false) {
        guard !isAccountClosed else { return }
        if usesServerAnalysis {
            if force { mealJobs?.startReplacementPlating(id) }
            return
        }
        guard platingRecognitionTasks[id] == nil, let platingStore = store as? any MealPlatingStoring else { return }
        do {
            guard let saved = try platingStore.platingRecord(for: id) else { return }
            platingRecords[id] = saved
            let isRemote = photos.first(where: { $0.id == id })?.isSyncedFromRemote == true
            if saved.disabled || saved.recognition != nil || (!force && isRemote) { return }
        } catch { return }
        let token = UUID()
        platingRecognitionTokens[id] = token
        platingRecognitionTasks[id] = Task {
            defer {
                if platingRecognitionTokens[id] == token {
                    platingRecognitionTasks[id] = nil
                    platingRecognitionTokens[id] = nil
                }
            }
            do {
                let (foregroundID, image) = try await platingStore.platingForeground(for: id)
                let result = try await recognizer.recognizeForeground(image, language: "zh-CN", source: "食记", recordID: id)
                try Task.checkCancellation()
                guard try platingStore.savePlatingRecognition(result, foregroundID: foregroundID, for: id) else { return }
                platingRecords[id] = try platingStore.platingRecord(for: id)
            } catch {
                if !Task.isCancelled { QiShiLogger.error(.plating, "食记摆盘识别失败 id=\(id) error=\(QiShiLogger.describe(error))") }
            }
        }
    }

    func reloadSyncedMeals(date: Date) async -> Bool {
        guard !isAccountClosed, !Task.isCancelled else { return true }
        dayCache.removeAll()
        recordedDatesDirty = true
        await load(date: date, calendar: selectedCalendar)
        return await downloadMissingDisplayImages(for: date)
    }

    func downloadMissingDisplayImages(for date: Date) async -> Bool {
        await downloadDisplayImages(photos, for: date)
    }

    func downloadDisplayImage(for photo: MealPhoto) async -> Bool {
        guard let date = selectedDate else { return true }
        return await downloadDisplayImages([photo], for: date)
    }

    private func downloadDisplayImages(_ candidates: [MealPhoto], for date: Date) async -> Bool {
        guard isActiveDate(date) else { return true }
        let missing = candidates.filter { !$0.isDisplayLocalReady }
        guard !missing.isEmpty else { return true }
        var succeeded = true
        var downloadedAny = false
        for photo in missing {
            guard isActiveDate(date) else { return true }
            do {
                try await ensureMealImage(id: photo.id, roles: ["display"])
                downloadedAny = true
            } catch is CancellationError {
                continue
            } catch {
                succeeded = false
            }
        }
        guard isActiveDate(date) else { return true }
        if downloadedAny {
            dayCache.removeAll()
            await load(date: date, calendar: selectedCalendar)
        }
        return !isActiveDate(date) || succeeded
    }

    private func isActiveDate(_ date: Date) -> Bool {
        guard !isAccountClosed, !Task.isCancelled, let selectedDate else { return false }
        return selectedCalendar.isDate(date, inSameDayAs: selectedDate)
    }

    private func ensureMealImage(id: UUID, roles: [String]) async throws {
        guard let localStore = store as? SwiftDataMealPhotoStore,
              let meal = try localStore.record(for: id),
              let image = roles.lazy.compactMap({ role in meal.images.first { $0.role == role } }).first else { return }
        let localURL = localStore.imageDirectory.appending(path: image.fileName)
        guard !image.localFileReady || !FileManager.default.fileExists(atPath: localURL.path) else { return }
        guard let mediaDownload, let asset = image.mediaAssetID,
              let mimeString = image.mimeType, let mime = MediaMimeType(rawValue: mimeString),
              let purpose = MediaPurpose(rawValue: ServerMealMapper.serverRole(image.role)) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let role = image.role
        let descriptor = MediaDownloadDescriptor(assetId: asset, role: purpose,
            expectedSha256: image.sha256, expectedByteSize: image.byteSize,
            mimeType: mime, preferredFileName: image.fileName)
        let url = try await mediaDownload.ensureLocalFile(for: descriptor, priority: .high)
        guard let latest = try localStore.record(for: id)?.images.first(where: { $0.role == role }),
              latest.mediaAssetID == asset else { throw CancellationError() }
        try localStore.markImageLocalReady(mealID: id, role: role, fileName: url.lastPathComponent)
    }

    private func savedPlatingSelection(_ state: MealPlatingRecord) -> PlateSelection {
        if let vesselID = state.vesselID, let vessel = PlateTemplate.options.first(where: { $0.id == vesselID }) {
            return state.placement.map { PlateSelection(template: vessel, placement: $0) } ?? PlateSelection(template: vessel)
        }
        return PlateSelection()
    }

    func loadSavedPlating(id: UUID) async throws -> (PhotoCaptureResult, String, PlateSelection)? {
        guard let store = store as? any MealPlatingStoring,
              let state = try store.platingRecord(for: id), state.recognition?.isPlatable == true else { return nil }
        do {
            try await ensureMealImage(id: id, roles: ["edible"])
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            QiShiLogger.warning(.plating, "摆盘成品下载失败，改用前景图 meal=\(id) error=\(QiShiLogger.describe(error))")
            return nil
        }
        let (display, food) = try await store.platingAssets(for: id)
        guard let food, UIImage(data: food) != nil else { return nil }
        try Task.checkCancellation()
        let (latestDisplay, _) = try await store.platingAssets(for: id)
        guard latestDisplay == display else { throw CocoaError(.fileReadUnknown) }
        var photo = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        photo.editableFoodImage = food
        return (photo, display, savedPlatingSelection(state))
    }

    func preparePlating(id: UUID, onForegroundReady: (URL, ObjectRecognition) -> Void = { _, _ in }) async throws
        -> (PhotoCaptureResult, String, PlateSelection) {
        guard let store = store as? any MealPlatingStoring,
              let state = try store.platingRecord(for: id), let recognition = state.recognition,
              recognition.isPlatable == true, let coordinates = recognition.foregroundCoordinates,
              let points = coordinates.subjectPoints, points.count == 4,
              points.allSatisfy({ $0.count == 2 }) else { throw CocoaError(.fileReadUnknown) }
        let (display, savedFood) = try await store.platingAssets(for: id)
        var photo = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        if let savedFood, UIImage(data: savedFood) != nil { photo.editableFoodImage = savedFood }
        if photo.editableFoodImage == nil {
            if let localStore = store as? SwiftDataMealPhotoStore,
               let role = try localStore.platingForegroundRole(for: id) {
                try await ensureMealImage(id: id, roles: [role])
            }
            let (foregroundID, data) = try await store.platingForeground(for: id)
            guard foregroundID == state.foregroundID else { throw CocoaError(.fileReadUnknown) }
            let prepared = try await Task.detached { try PhotoSubjectExtractor.prepareImage(data) }.value
            guard prepared.pixelWidth == coordinates.imageWidth, prepared.pixelHeight == coordinates.imageHeight else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            guard try store.platingRecord(for: id)?.foregroundID == foregroundID else {
                throw CocoaError(.fileReadUnknown)
            }
            let path = try store.platingForegroundPath(for: id)
            onForegroundReady(URL(fileURLWithPath: path), recognition)
            let box = MobileSAMBox(x0: points[0][0], y0: points[0][1], x1: points[2][0], y1: points[2][1])
            let segmentation = try await segmenter.segment(prepared, box: box, id: photo.id, negativePoints: recognition.negativePoints)
            let subject = try await Task.detached { try PhotoSubjectBuilder.build(photo: prepared, segmentation: segmentation) }.value
            guard let food = PlateImageComposer.croppedFood(subject)?.pngData() else { throw CocoaError(.fileReadCorruptFile) }
            photo.editableFoodImage = food
        }
        try Task.checkCancellation()
        let (latest, _) = try await store.platingAssets(for: id)
        guard latest == display else { throw CocoaError(.fileReadUnknown) }
        return (photo, display, savedPlatingSelection(state))
    }

    func savePlating(id: UUID, result: PhotoCaptureResult, expectedDisplay: String) async throws {
        guard let store = store as? any MealPlatingStoring else { throw CocoaError(.fileWriteUnknown) }
        try await store.savePlating(result, expectedDisplay: expectedDisplay, for: id)
        stickerTasks[id]?.cancel(); stickerTasks[id] = nil
        setStickerState(.completed, for: id)
        platingRecords[id] = try store.platingRecord(for: id)
        if let index = photos.firstIndex(where: { $0.id == id }),
           let data = result.compositedImage, let image = UIImage(data: data) {
            let updated = photoReplacingDisplay(photos[index], with: image)
            photos[index] = updated
            updateCachedPhoto(id: id) { $0 = updated }
        }
        if let selectedDate {
            invalidateDayCache(for: selectedDate, calendar: selectedCalendar)
            await load(date: selectedDate, calendar: selectedCalendar)
        }
    }

    private func photoReplacingDisplay(_ photo: MealPhoto, with image: UIImage) -> MealPhoto {
        var updated = photo
        updated.image = image
        updated.imageVersion = UUID().uuidString
        updated.stickerPending = false
        updated.displayImageURL = nil
        updated.displayAssetID = nil
        updated.isDisplayLocalReady = true
        return updated
    }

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
                        QiShiLogger.info(.mealArchive, "mealAnalysis.displayCompleted photoID=\(id)")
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
                QiShiLogger.info(.mealArchive, "recipeMeal.save mealID=\(id) requestID=\(requestID) status=\(saved ? "success" : "stale")")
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
                QiShiLogger.error(.mealArchive, "recipeMeal.failed mealID=\(id) requestID=\(requestID) stage=saveOrRequest errorType=\(String(reflecting: type(of: error))) status=\(saved ? "failed" : "stale")")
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

    func deleteAnalysis(_ id: UUID) throws {
        platingRecognitionTasks[id]?.cancel()
        platingRecognitionTasks[id] = nil
        platingRecognitionTokens[id] = nil
        platingRecords[id] = nil
        try store.delete(id: id)
        mealJobs?.cancel(targetID: id, targetType: .meal)
        deletedIDs.insert(id)
        refreshRecordedDates(force: true)
        removeCachedPhoto(id: id)
        let wasLoading = isLoading
        if photos.contains(where: { $0.id == id }), let offset = nextOffset {
            nextOffset = max(0, offset - 1)
        }
        analysisTasks[id]?.cancel()
        analysisTasks[id] = nil
        endAnalysisActivity(id: id)
        stickerTasks[id]?.cancel()
        stickerTasks[id] = nil
        setStickerState(nil, for: id)
        analyses[id] = nil
        results[id] = nil
#if DEBUG
        editTasks[id]?.cancel()
        editTasks[id] = nil
#endif
        nutritionSnapshots[id] = nil
        refreshDailyBalance()
        initialMealSummaries[id] = nil
        initialMealSummaryDates[id] = nil
        editChats[id] = nil
        editErrors.remove(id)
        savedDates[id] = nil
        // 防止删除前启动的分页加载重新显示这条食记。
        loadGeneration += 1
        isLoading = false
        stopLoadingIndicator()
        if currentAnalysisID == id { currentAnalysisID = nil }
        photos.removeAll { $0.id == id }
        if wasLoading, let selectedDate {
            Task { await load(date: selectedDate, calendar: selectedCalendar) }
        }
    }

    func saveImmediately(_ photo: PhotoCaptureResult, date: Date) async throws {
        try await store.save(photo, on: date)
        invalidateDayCache(for: date)
        refreshRecordedDates(force: true)
        savedDates[photo.id] = date
        if let result = results[photo.id] {
            try persistRecognition(result, id: photo.id)
        } else if analyses[photo.id]?.isAnalyzing == true {
            try (store as? any MealSnapshotStoring)?.setRecognitionStatus("analyzing", for: photo.id)
        } else if analyses[photo.id]?.failed == true {
            try (store as? any MealSnapshotStoring)?.setRecognitionStatus("failed", for: photo.id)
        }
        if let selectedDate, selectedCalendar.isDate(date, inSameDayAs: selectedDate) {
            await load(date: selectedDate, calendar: selectedCalendar)
        }
    }

    func replaceDisplayPhoto(id: UUID, result: PhotoCaptureResult) async throws {
        guard let images = store as? any MealPlatingStoring, let landing = PhotoLanding(result),
              let data = result.selectedOriginalSticker ?? result.confirmedSubjectSticker ?? (landing.sticker ?? landing.subject).pngData(),
              let foreground = result.subject?.image else { throw CocoaError(.fileReadCorruptFile) }
        try await images.replacePlatingPhoto(display: data, foreground: foreground, for: id)
        platingRecognitionTasks[id]?.cancel()
        platingRecognitionTasks[id] = nil
        platingRecognitionTokens[id] = nil
        platingRecords[id] = nil
        stickerTasks[id]?.cancel()
        stickerTasks[id] = nil
        setStickerState(.completed, for: id)
        if let index = photos.firstIndex(where: { $0.id == id }), let image = UIImage(data: data) {
            let updated = photoReplacingDisplay(photos[index], with: image)
            photos[index] = updated
            updateCachedPhoto(id: id) { $0 = updated }
        }
        if let selectedDate {
            invalidateDayCache(for: selectedDate, calendar: selectedCalendar)
        }
        startPlatingRecognition(id: id, force: true)
    }

    func ensureVisiblePhoto(_ result: PhotoCaptureResult) {
        guard let landing = PhotoLanding(result) else { return }
        if let index = photos.firstIndex(where: { $0.id == result.id }) {
            if let sticker = landing.sticker {
                var updated = photos[index]
                updated.image = sticker
                photos[index] = updated
                updateCachedPhoto(id: result.id) { $0 = updated }
            }
        } else {
            let meal = try? (store as? SwiftDataMealPhotoStore)?.record(for: result.id)
            let recordedAt = meal?.mealDate ?? .now
            let day = savedDates[result.id] ?? recordedAt
            photos.insert(MealPhoto(id: result.id, savedAt: recordedAt, image: landing.sticker ?? landing.subject,
                name: meal?.syncedTitle,
                mealLocalDate: meal?.mealLocalDate ?? MealLocalDateFormatter.localDateString(from: day, in: selectedCalendar),
                mealTimezone: meal?.mealTimezone ?? MealLocalDateFormatter.recordingTimezoneIdentifier(),
                photoTakenAt: meal?.photoTakenAt ?? result.photoTakenAt,
                edible: meal?.edible, initialSummary: meal?.initialSummary,
                imageRecognitionStatus: meal?.imageRecognitionStatus), at: 0)
        }
    }

    func startStickerIfNeeded(id: UUID) {
        guard !isAccountClosed else { return }
        guard stickerTasks[id] == nil, photos.first(where: { $0.id == id })?.stickerPending == true,
              let stickers = store as? any MealStickerStoring else { return }
        setStickerState(.generating, for: id)
        stickerTasks[id] = Task {
            defer { stickerTasks[id] = nil }
            do {
                guard let (image, bounds) = try await stickers.pendingSticker(for: id) else {
                    setStickerState(.completed, for: id)
                    return
                }
                let sticker = try await VisionStickerStore.shared.save(image, bounds: bounds)
                let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: sticker.url) }.value
                try await stickers.saveSticker(data, for: id)
                setStickerState(.completed, for: id)
                if let selectedDate {
                    invalidateDayCache(for: selectedDate, calendar: selectedCalendar)
                    await load(date: selectedDate, calendar: selectedCalendar)
                }
            } catch {
                if !Task.isCancelled {
                    setStickerState(.failed, for: id)
                    QiShiLogger.error(.mealArchive, "sticker.failed mealID=\(id) error=\(QiShiLogger.describe(error))")
                }
            }
        }
    }

    private func persistRecognition(_ recognition: ObjectRecognition, id: UUID) throws {
        guard let snapshots = store as? any MealSnapshotStoring else { return }
        let snapshot = MealSnapshot(name: recognition.name, source: .image, recognition: recognition, ingredients: [],
            recipeServingsText: nil, recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: nil, sourceRecipeName: nil, sourceRecipeUpdatedAt: nil)
        try snapshots.saveSnapshot(snapshot, for: id)
        refreshMealRevision(id: id)
    }

    func save(_ result: PhotoCaptureResult, date: Date, language: String) async throws {
        let calendar = Calendar.autoupdatingCurrent
        QiShiLogger.info(.mealArchive, "确认保存 id=\(result.id) 食记日期=\(QiShiLogger.dateDescription(date, calendar: calendar)) 时区=\(calendar.timeZone.identifier)")
        guard let image = result.recognitionImage else { throw QiShiAIError.validationFailed }
        var recognizedPhoto = result
        do {
            let recognition = try await recognizer.recognizeForeground(image, language: language, source: "食记", recordID: result.id)
            recognizedPhoto.recognition = recognition
        } catch is CancellationError {
            QiShiLogger.info(.mealArchive, "食记主体识别取消 id=\(result.id)")
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            QiShiLogger.error(.mealArchive, "食记主体识别失败，显示失败提示 id=\(result.id) 错误=\(QiShiLogger.describe(error))")
            throw MealRecognitionError.failed
        }
        try Task.checkCancellation()
        try await store.save(recognizedPhoto, on: date)
        invalidateDayCache(for: date)
        refreshRecordedDates(force: true)
        await load(date: date)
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
                return MealBalanceAggregator.summarize(sources)
            } catch {
                QiShiLogger.warning(.mealArchive, "饮食均衡统计读取失败 错误=\(QiShiLogger.describe(error))")
            }
        }
        // 非 SwiftData 测试桩回退到内存快照。
        let memorySources: [MealBalanceSource] = photos.compactMap { photo in
            guard let snapshot = nutritionSnapshots[photo.id] else { return nil }
            let day = savedDates[photo.id] ?? fallbackDate
            let localDate = photo.mealLocalDate.isEmpty
                ? MealLocalDateFormatter.localDateString(from: day, in: calendar) : photo.mealLocalDate
            guard localDate >= range.startLocalDate && localDate < range.endExclusiveLocalDate else { return nil }
            return MealBalanceSource(mealID: photo.id, mealDate: photo.savedAt, snapshot: snapshot)
        }
        return MealBalanceAggregator.summarize(memorySources)
    }
}

