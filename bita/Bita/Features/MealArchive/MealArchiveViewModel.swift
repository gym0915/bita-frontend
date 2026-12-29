/**
 * [INPUT]: 依赖 MealPhotoStoring 及修订/贴纸/摆盘存储协议、食记任务协调器、对话模型与 MobileSAM 分割。
 * [OUTPUT]: 提供 MealArchiveViewModel，管理食记分页、按日 LRU 快照缓存、AI 识别、营养修订与手动分量预览、贴纸、摆盘与洞洞墙位置状态。
 * [POS]: 持有食记页面与分页状态。媒体和分析操作复用账号仓储。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class MealArchiveViewModel {
    struct DayCacheKey: Hashable {
        let localDate: String
    }

    struct DayCacheEntry {
        var photos: [MealPhoto]
        var nextOffset: Int?
        var lastAccessedTick: UInt64
    }

    let store: any MealPhotoStoring
    let mediaDownload: MediaDownloadCoordinator?
    let mealJobs: MealAnalysisJobCoordinator?
    let usesServerAnalysis: Bool
    let recognizer: any ObjectRecognizing
    private let backgroundActivity: any RecipeBackgroundActivityManaging
    let segmenter: any BoxPromptSegmenting
    private let onDemandWarmUp: (() async -> Void)?
    private var analysisActivityTokens: [UUID: UUID] = [:]
    private var analysisExecutions: [UUID: RecipeBackgroundExecution] = [:]
    var photos: [MealPhoto] = []
    private(set) var recordedDates: [Date] = []
    var recordedDatesDirty = true
    private var recordedDatesTimezone: String?
    private(set) var hasLoadError = false
    private var loadGeneration = 0
    private let pageSize = 12
    private var nextOffset: Int?
    var selectedCalendar = Calendar.autoupdatingCurrent
    private(set) var isLoading = false
    private(set) var showsLoadingIndicator = false
    private var loadingIndicatorTask: Task<Void, Never>?
    private let loadingIndicatorDelay: Duration
    private(set) var hasMoreError = false
    var dayCache: [DayCacheKey: DayCacheEntry] = [:]
    private let dayCacheLimit: Int
    private var dayCacheAccessTick: UInt64 = 0
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?
    var cachedDayCount: Int { dayCache.count }
    var analyses: [UUID: MealAnalysisDisplay] = [:]
    var isAccountClosed = false
    var analysisTasks: [UUID: Task<Void, Never>] = [:]
    var platingRecognitionTasks: [UUID: Task<Void, Never>] = [:]
    var platingRecognitionTokens: [UUID: UUID] = [:]
    var platingRecords: [UUID: MealPlatingRecord] = [:]
    var stickerTasks: [UUID: Task<Void, Never>] = [:]
    private(set) var stickerStates: [UUID: MealStickerGenerationState] = [:]

    func setStickerState(_ state: MealStickerGenerationState?, for id: UUID) {
        let previous = stickerStates[id]
        guard previous != state else { return }
        stickerStates[id] = state
        AppLogger.notice(.mealArchive, "sticker.state mealID=\(id) from=\(previous?.rawValue ?? "none") to=\(state?.rawValue ?? "none")")
    }
    var results: [UUID: ObjectRecognition] = [:]
    var manualPreviews: [UUID: MealNutritionSnapshot] = [:]
    var manualEditTails: [UUID: Task<Void, Never>] = [:]
    var manualEditPendingCounts: [UUID: Int] = [:]
    private(set) var snapshotIDs: [UUID: UUID] = [:]
    private(set) var nutritionSnapshots: [UUID: MealNutritionSnapshot] = [:]
    var dailyBalance: MealBalanceSummary = .empty
    private(set) var editChats: [UUID: [MealEditChatItem]] = [:]
    private(set) var editErrors: Set<UUID> = []
#if DEBUG
    private var editTasks: [UUID: Task<Void, Never>] = [:]
#endif
    var savedDates: [UUID: Date] = [:]
    var deletedIDs: Set<UUID> = []
    var selectedDate: Date?
    var currentAnalysisID: UUID?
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
        AppLogger.mealEditTrace("refresh.bind owner=\(owner)")
        mealJobs.onMealUpdated = { [weak self] id in
            AppLogger.mealEditTrace("refresh.callback meal=\(id) owner=\(owner) alive=\(self != nil)")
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

    func invalidateDayCache(for date: Date, calendar: Calendar? = nil) {
        dayCache.removeValue(forKey: dayCacheKey(for: date, calendar: calendar ?? selectedCalendar))
    }

    func updateCachedPhoto(id: UUID, transform: (inout MealPhoto) -> Void) {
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

    func updateWallPlacement(_ placement: MealWallPlacement, for id: UUID) {
        let clamped = placement.clamped()
        updateCachedPhoto(id: id) { $0.wallPlacement = clamped }
        do {
            try (store as? any MealWallPlacementStoring)?.updateWallPlacement(clamped, for: id)
        } catch {
            AppLogger.warning(.mealArchive, "wallPlacement.saveFailed mealID=\(id) error=\(AppLogger.describe(error))")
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
        photos.removeAll()
        dayCache.removeAll()
        recordedDates.removeAll()
        do {
            try (store as? SwiftDataMealPhotoStore)?.recoverInterruptedTasks(
                keepingActiveMealIDs: mealJobs?.activeNutritionMeals ?? [],
                keepingActiveEditIDs: mealJobs?.activeEditIDs ?? []
            )
        } catch {
            AppLogger.error(.mealArchive, "mealAnalysis.closeAccountFailed error=\(AppLogger.describe(error))")
        }
    }

    func beginAnalysisActivity(id: UUID, onExpire: @escaping @MainActor () -> Void) {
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
            AppLogger.warning(.mealArchive, "mealAnalysis.backgroundSubmitFailed mealID=\(id) error=\(AppLogger.describe(error))")
        }
    }

    func endAnalysisActivity(id: UUID) {
        analysisActivityTokens[id] = nil
        guard let execution = analysisExecutions.removeValue(forKey: id) else { return }
        execution.progress.completedUnitCount = execution.progress.totalUnitCount
        execution.finish(success: true)
    }

    func previewManualEdit(_ snapshot: MealNutritionSnapshot, id: UUID) {
        manualPreviews[id] = snapshot
        nutritionSnapshots[id] = snapshot
        refreshDailyBalance()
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
                    photo.imageRecognitionStatus = status
                    photo.recognitionFailed = status == "failed"
                    photo.name = meal.syncedTitle ?? photo.name
                }
            }
            if let revision = try revisions.currentRevision(for: id) {
                let snapshot = try JSONDecoder().decode(MealNutritionSnapshot.self, from: revision.payload)
                snapshotIDs[id] = revision.id
                nutritionSnapshots[id] = manualPreviews[id] ?? snapshot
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
                snapshotIDs[id] = nil
                nutritionSnapshots[id] = nil
            }
            refreshDailyBalance()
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
                let needsFollowUp = !questions.isEmpty || (edit.status == "unchanged" && !(result?.unresolved.isEmpty ?? true))
                return MealEditChatItem(id: edit.id, userText: edit.text, sentAt: edit.createdAt,
                                        repliedAt: edit.status == "running" ? nil : edit.updatedAt, feedback: feedback,
                                        nutritionUpdate: update,
                                        status: status,
                                        canRetry: status == .failed && !isEditing,
                                        failureMessage: edit.failureMessage, outcome: edit.status,
                                        needsFollowUp: needsFollowUp)
            }
            AppLogger.mealEditTrace("refresh.loaded meal=\(id) owner=\(ObjectIdentifier(self)) statuses=\(edits.map(\.status))")
        } catch {
            editErrors.insert(id)
            AppLogger.mealEditTrace("refresh.error meal=\(id) owner=\(ObjectIdentifier(self)) type=\(type(of: error))")
            StartupDiagnostics.failure("mealArchive.revision", error: error)
            AppLogger.error(.mealArchive, "mealEdit.loadFailed meal=\(id) error=\(AppLogger.describe(error))")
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
            AppLogger.error(.mealArchive, "mealEdit.beginFailed meal=\(id) error=\(AppLogger.describe(error))")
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
            AppLogger.error(.mealArchive, "mealEdit.retryFailed meal=\(id) error=\(AppLogger.describe(error))")
        }
    }

    private func canStartMealEdit(id: UUID) -> Bool {
        guard manualPreviews[id] == nil else { return false }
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
                    AppLogger.error(.mealArchive, "mealEdit.saveRejected meal=\(id) edit=\(request.editID) request=\(request.requestID) base=\(request.base.id)")
                    AppLogger.errorData(.mealArchive, label: "mealEdit.saveResponse request=\(request.requestID)", data: resultData)
                    if let snapshotData { AppLogger.errorData(.mealArchive, label: "mealEdit.saveSnapshot request=\(request.requestID)", data: snapshotData) }
                    editErrors.insert(id)
                }
                if !deletedIDs.contains(id) { refreshMealRevision(id: id) }
            } catch {
                guard !Task.isCancelled else { return }
                AppLogger.error(.mealArchive, "mealEdit.failed meal=\(id) edit=\(request.editID) request=\(request.requestID) base=\(request.base.id) stage=\(stage) error=\(AppLogger.describe(error))")
                AppLogger.errorData(.mealArchive, label: "mealEdit.message request=\(request.requestID)", data: Data(request.text.utf8))
                AppLogger.errorData(.mealArchive, label: "mealEdit.baseSnapshot request=\(request.requestID)", data: request.base.payload)
                if let responseData { AppLogger.errorData(.mealArchive, label: "mealEdit.saveResponse request=\(request.requestID)", data: responseData) }
                if let snapshotData { AppLogger.errorData(.mealArchive, label: "mealEdit.saveSnapshot request=\(request.requestID)", data: snapshotData) }
                if !deletedIDs.contains(id) {
                    do {
                        let recorded = try revisions.failEdit(mealID: id, editID: request.editID, requestID: request.requestID,
                            baseSnapshotID: request.base.id, errorCode: String(reflecting: type(of: error)))
                        if !recorded { AppLogger.error(.mealArchive, "mealEdit.saveFailureStatusRejected meal=\(id) edit=\(request.editID) request=\(request.requestID) base=\(request.base.id)") }
                    } catch {
                        AppLogger.error(.mealArchive, "mealEdit.saveFailureStatusFailed meal=\(id) edit=\(request.editID) request=\(request.requestID) error=\(AppLogger.describe(error))")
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

    func refreshRecordedDates(force: Bool = false, calendar: Calendar? = nil) {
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
        if var cached = dayCache[targetKey] {
            cached.lastAccessedTick = nextCacheAccessTick()
            dayCache[targetKey] = cached
            if !sameDay {
                photos = cached.photos
                nextOffset = cached.nextOffset
                applyLightweightCardStates(for: cached.photos)
                refreshDailyBalance(for: date, calendar: calendar)
            }
            isLoading = false
            stopLoadingIndicator()
            let limit = sameDay
                ? max(pageSize, max(photos.count + 1, cached.photos.count))
                : max(pageSize, cached.photos.count)
            await fetchPage(date: date, calendar: calendar, offset: 0, limit: limit, generation: generation, silent: true, sameDay: sameDay)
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
    func loadMore(after photoID: UUID? = nil, downloadImages: Bool = true) async -> Bool {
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
        if !downloadImages { return !hasMoreError }
        return await downloadDisplayImages(Array(photos.dropFirst(previousCount)), for: date) && !hasMoreError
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
                old.imageRecognitionStatus != new.imageRecognitionStatus ||
                old.displayAssetID != new.displayAssetID || old.platedArtwork != new.platedArtwork ||
                old.originalStickerRequest?.key != new.originalStickerRequest?.key ||
                old.isDisplayLocalReady != new.isDisplayLocalReady ||
                old.isSyncedFromRemote != new.isSyncedFromRemote ||
                old.displayImageURL != new.displayImageURL ||
                old.wallPlacement != new.wallPlacement {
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
                AppLogger.warning(.mealArchive, "食记静默校准失败 错误=\(AppLogger.describe(error))")
                return
            }
            if offset == 0 {
                nextOffset = nil
                hasLoadError = true
            } else {
                hasMoreError = true
            }
            AppLogger.error(.mealArchive, "食记分页加载失败 偏移=\(offset) 错误=\(AppLogger.describe(error))")
        }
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
        snapshotIDs[id] = nil
        nutritionSnapshots[id] = nil
        refreshDailyBalance()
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
}
