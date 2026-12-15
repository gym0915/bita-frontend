/**
 * [INPUT]: 依赖通用布局 Token； 依赖 SwiftUI、导航状态、灶单营养操作、整理队列、入谱提交结果与设计系统
 * [OUTPUT]: 提供底部浮层、拍照流程和详情页装配
 * [POS]: 装配根视图浮层和详情。食记确认时启动营养分析。主体展示还启动摆盘识别。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

/// 独立托管底部所有悬浮层（羽化遮罩、首页空态引导箭头、倒计时胶囊、返回今天按钮、上下文主操作按钮），
/// 将 1s 倒计时刷新、60s 跨天刷新与底栏显隐状态完全隔离在此子容器内，不触发 RootView 重绘。
struct RootBottomOverlayContainer: View {
    let router: AppRouter
    let chromeState: RootChromeState
    let recipeLibrary: RecipeLibraryViewModel
    let recipeGeneration: RecipeGenerationCoordinator
    let countdownStore: CookingCountdownStore
    @Binding var calendarSelection: Date
    let containerSize: CGSize
    let cameraPresentationNamespace: Namespace.ID
    let onTimerTapped: (CookingCountdownStore.Destination) -> Void
    let onCookingNutritionTapped: () -> Void
    let isAddingCookingMeals: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsBottomNavigation: Bool {
        router.path(for: router.selectedSection).isEmpty
    }

    private var isBottomNavigationHidden: Bool {
        showsBottomNavigation && !chromeState.isBottomNavigationVisible
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if showsBottomNavigation {
                ZStack {
                    QiShiNavigationBackdrop(featherEdge: .top)
                        .padding(.bottom, -QiShiSpacing.large)
                        .ignoresSafeArea(.container, edges: .bottom)
                    if router.selectedSection == .home {
                        // 模糊背景接收空白处点击，避免穿透到下方菜谱。
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { }
                            .accessibilityHidden(true)
                    }
                }
                .frame(height: 28 + QiShiSpacing.xSmall)
                .allowsHitTesting(!isBottomNavigationHidden)
                .transition(.identity)
            }

            if router.selectedSection == .home,
               router.path(for: .home).isEmpty,
               recipeLibrary.phase == .empty,
               recipeLibrary.totalRecipeCount == 0,
               !recipeGeneration.isActive,
               recipeGeneration.failedTasks.isEmpty,
               recipeLibrary.finishingGeneration == nil,
               !dynamicTypeSize.isAccessibilitySize {
                RecipeLibraryEmptyGuide()
                    .frame(width: containerSize.width, height: containerSize.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            AppBottomNavigation(
                router: router,
                calendarSelection: calendarSelection,
                countdownStore: countdownStore,
                showsCookingListNutritionAction: chromeState.showsCookingListNutritionAction,
                cameraPresentationNamespace: cameraPresentationNamespace,
                onTimerTapped: onTimerTapped,
                onCookingNutritionTapped: onCookingNutritionTapped,
                isAddingCookingMeals: isAddingCookingMeals
            )
            .overlay(alignment: .bottomTrailing) {
                if router.selectedSection == .calendar && router.path(for: .calendar).isEmpty {
                    CalendarReturnTodayButton(calendarSelection: $calendarSelection)
                }
            }
            .padding(.horizontal, QiShiSpacing.large)
            .padding(.top, QiShiSpacing.xSmall)
            .padding(.bottom, QiShiSpacing.xSmall)
            .opacity(showsBottomNavigation ? 1 : 0)
            .allowsHitTesting(showsBottomNavigation)
            .accessibilityHidden(!showsBottomNavigation)
            .transaction(value: showsBottomNavigation) { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}

private struct CalendarReturnTodayButton: View {
    @Binding var calendarSelection: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let dates = WeeklyCalendarDates()
            if dates.week(calendarSelection) < dates.week(context.date) {
                Button {
                    let today = Calendar.autoupdatingCurrent.startOfDay(for: Date())
                    if !Calendar.autoupdatingCurrent.isDate(calendarSelection, inSameDayAs: today) {
                        withAnimation(QiShiMotion.navigationSelection(reduceMotion: reduceMotion)) {
                            calendarSelection = today
                        }
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                } label: {
                    QiShiIconView(icon: .returnToday, size: QiShiIconSize.medium, isDecorative: true)
                        .frame(width: 44, height: 44)
                        .contentShape(Capsule())
                }
                .foregroundStyle(QiShiColor.textPrimary)
                .qiShiNavigationCapsuleSurface(interactive: true)
                .buttonStyle(.plain)
                .accessibilityLabel(Text("calendar.today"))
                .accessibilityIdentifier("calendar-return-today")
                .offset(y: -(56 + QiShiSpacing.small))
            }
        }
    }
}

private struct AppBottomNavigation: View {
    let router: AppRouter
    let calendarSelection: Date
    let countdownStore: CookingCountdownStore
    let showsCookingListNutritionAction: Bool
    let cameraPresentationNamespace: Namespace.ID
    let onTimerTapped: (CookingCountdownStore.Destination) -> Void
    let onCookingNutritionTapped: () -> Void
    let isAddingCookingMeals: Bool

    private var showsTrailingAction: Bool {
        switch router.selectedSection {
        case .mealArchive:
            false
        case .cookingList:
            showsCookingListNutritionAction
        default:
            true
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: QiShiSpacing.small) {
            RunningTimerCapsuleSlot(
                countdownStore: countdownStore,
                onTimerTapped: onTimerTapped
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 56, alignment: .leading)

            if showsTrailingAction {
                Group {
                    if router.selectedSection == .cookingList {
                        QiShiSectionNavigationActions(
                            large: true,
                            tint: QiShiColor.brandPrimary
                        ) {
                            Button {
                                onCookingNutritionTapped()
                            } label: {
                                QiShiIconView(
                                    icon: .nutritionAnalysis,
                                    size: 24,
                                    isDecorative: true,
                                    tint: QiShiColor.textInverse
                                )
                            }
                            .disabled(isAddingCookingMeals)
                        }
                    } else if router.selectedSection == .calendar || router.selectedSection == .mealArchive {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            let dates = WeeklyCalendarDates()
                            let isEnabled = router.selectedSection != .calendar
                                || dates.week(calendarSelection) == dates.week(context.date)
                            QiShiSectionNavigationActions(
                                large: true,
                                tint: isEnabled ? QiShiColor.brandPrimary : nil,
                                interactive: isEnabled
                            ) {
                                Button {
                                    router.presentContextualAction()
                                } label: {
                                    QiShiIconView(
                                        icon: isEnabled ? .capture : .captureDisabled,
                                        size: 24,
                                        isDecorative: true,
                                        tint: isEnabled ? QiShiColor.textInverse : QiShiColor.iconSecondary
                                    )
                                }
                                .disabled(!isEnabled)
                            }
                            .qiShiCameraTransitionSource(id: "meal-camera", in: cameraPresentationNamespace)
                        }
                    } else {
                        QiShiSectionNavigationActions(
                            large: true,
                            tint: QiShiColor.brandPrimary
                        ) {
                            Button {
                                router.presentContextualAction()
                            } label: {
                                QiShiIconView(
                                    icon: .plus,
                                    size: 24,
                                    isDecorative: true,
                                    tint: QiShiColor.textInverse
                                )
                            }
                        }
                    }
                }
                .accessibilityLabel(contextActionTitle)
                .accessibilityIdentifier(contextActionIdentifier)
                .transition(.identity)
                .animation(nil, value: router.selectedSection)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var contextActionTitle: LocalizedStringKey {
        if router.selectedSection == .cookingList {
            return "action.nutritionAnalysis"
        }
        return router.selectedSection == .calendar || router.selectedSection == .mealArchive
            ? "action.mealCapture" : "action.recipeEntry"
    }

    private var contextActionIdentifier: String {
        if router.selectedSection == .cookingList {
            return "context-action-nutrition-analysis"
        }
        return router.selectedSection == .calendar || router.selectedSection == .mealArchive
            ? "context-action-meal-capture"
            : "context-action-recipe-entry"
    }
}

/// 按需挂载 1 秒 TimelineView 的倒计时胶囊：
/// 胶囊自身保持稳定的 SwiftUI 视图身份以保留完整进出场弹性动效；
/// 仅在 countdownStore 存在活跃截止点时才在后台驱动层启用 1 秒 TimelineView，无倒计时时主线程零定时唤醒。
private struct RunningTimerCapsuleSlot: View {
    let countdownStore: CookingCountdownStore
    let onTimerTapped: (CookingCountdownStore.Destination) -> Void

    @State private var activeTimer: CookingCountdownStore.RunningTimer?
    @State private var lastDisplayedTimer: CookingCountdownStore.RunningTimer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        capsuleContent(timer: activeTimer)
            .background {
                if countdownStore.hasScheduledDeadlines {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Color.clear
                            .onChange(of: timeline.date, initial: true) { _, date in
                                syncTimer(at: date)
                            }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: countdownStore.hasScheduledDeadlines, initial: true) { _, hasDeadlines in
                if hasDeadlines {
                    syncTimer(at: .now)
                } else {
                    activeTimer = nil
                }
            }
    }

    private func syncTimer(at date: Date) {
        let current = countdownStore.nextRunningTimer(at: date)
        if activeTimer != current {
            activeTimer = current
        }
        if current == nil && countdownStore.hasScheduledDeadlines {
            // 留出完整缩回动画时间后再清理过期截止点并卸载 TimelineView。
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                countdownStore.pruneExpiredDeadlines(at: .now)
            }
        }
    }

    private func capsuleContent(timer: CookingCountdownStore.RunningTimer?) -> some View {
        // 独立合成玻璃和文字，使缩放、透明度作用于整个胶囊。
        GlassEffectContainer {
            Button {
                if let destination = timer?.destination {
                    onTimerTapped(destination)
                }
            } label: {
                let displayedTimer = timer ?? lastDisplayedTimer ?? .init(
                    label: "", remainingSeconds: 0, totalSeconds: 1, queueCount: 0, destination: nil
                )
                ViewThatFits(in: .horizontal) {
                    runningTimerCapsule(displayedTimer)
                        .fixedSize(horizontal: true, vertical: false)
                    compactRunningTimerCapsule(displayedTimer)
                }
            }
            .buttonStyle(.plain)
            .disabled(timer?.destination == nil)
            .accessibilityIdentifier("app-running-timer")
        }
        .compositingGroup()
        .scaleEffect(timer != nil || reduceMotion ? 1 : 0.001, anchor: .leading)
        .opacity(timer != nil ? 1 : 0)
        .animation(QiShiMotion.timerCapsuleVisibility(reduceMotion: reduceMotion), value: timer != nil)
        .accessibilityHidden(timer == nil)
        .allowsHitTesting(timer != nil)
        .onChange(of: timer, initial: true) { _, current in
            if let current {
                lastDisplayedTimer = current
            }
        }
    }

    private func runningTimerCapsule(_ timer: CookingCountdownStore.RunningTimer) -> some View {
        let time = formattedTime(timer.remainingSeconds)
        let title = timer.label.isEmpty ? String(localized: "cookingList.timer.countdown") : timer.label
        let ringColor = timerAccentColor(for: timer)
        let showsQueueBadge = timer.queueCount > 1

        return HStack(spacing: QiShiSpacing.small) {
            timerProgressRing(progress: timer.remainingProgress, color: ringColor, size: 34, iconSize: 15)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .qiShiTypography(.caption, lineSpacing: 0)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(time)
                    .qiShiTypography(.quantity, lineSpacing: 0)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(timer.remainingSeconds == 0 ? QiShiColor.brandPrimary : QiShiColor.textPrimary)
                    .lineLimit(1)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: timer.remainingSeconds)
            }
            .frame(minWidth: 52, maxWidth: 132, alignment: .leading)

            if showsQueueBadge {
                Rectangle()
                    .fill(QiShiColor.borderSubtle)
                    .frame(width: QiShiBorder.hairline, height: 22)
                    .accessibilityHidden(true)

                Text(timer.queueCount, format: .number)
                    .qiShiTypography(.metadata, lineSpacing: 0)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(QiShiColor.brandPrimary)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(QiShiColor.brandPrimary.opacity(0.10), in: Capsule())
            }
        }
        .padding(.leading, QiShiSpacing.small)
        .padding(.trailing, showsQueueBadge ? QiShiSpacing.small : QiShiSpacing.regular)
        .frame(height: 56)
        .qiShiNavigationCapsuleSurface(interactive: true)
        .background {
            if showsQueueBadge {
                Capsule()
                    .fill(QiShiColor.surfaceRaised.opacity(0.75))
                    .overlay {
                        Capsule().stroke(QiShiColor.borderSubtle.opacity(0.8), lineWidth: QiShiBorder.hairline)
                    }
                    .padding(.horizontal, QiShiSpacing.small)
                    .offset(y: 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(
            showsQueueBadge
                ? Text("\(time), \(timer.queueCount, format: .number) \(String(localized: "cookingList.timer.queueUnit"))")
                : Text(time)
        )
        .accessibilityHint(Text("cookingList.timer.openStep"))
    }

    private func compactRunningTimerCapsule(_ timer: CookingCountdownStore.RunningTimer) -> some View {
        let time = formattedTime(timer.remainingSeconds)
        let title = timer.label.isEmpty ? String(localized: "cookingList.timer.countdown") : timer.label
        let ringColor = timerAccentColor(for: timer)

        return HStack(spacing: QiShiSpacing.xSmall) {
            timerProgressRing(progress: timer.remainingProgress, color: ringColor, size: 26, iconSize: 12)
            Text(time)
                .qiShiTypography(.quantity, lineSpacing: 0)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(timer.remainingSeconds == 0 ? QiShiColor.brandPrimary : QiShiColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.numericText(countsDown: true))
        }
        .padding(.horizontal, QiShiSpacing.small)
        .frame(height: 56)
        .qiShiNavigationCapsuleSurface(interactive: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(time))
        .accessibilityHint(Text("cookingList.timer.openStep"))
    }

    private func timerProgressRing(progress: Double, color: Color, size: CGFloat, iconSize: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(QiShiColor.borderSubtle, lineWidth: 2.2)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: progress)
            QiShiIconView(icon: .recipeTime, size: iconSize, isDecorative: true, tint: color)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func timerAccentColor(for timer: CookingCountdownStore.RunningTimer) -> Color {
        if timer.remainingSeconds > 0 && timer.remainingSeconds <= 60 {
            return QiShiColor.statusWarning
        }
        return QiShiColor.brandPrimary
    }

    private func formattedTime(_ remainingSeconds: Int) -> String {
        let hours = remainingSeconds / 3_600
        let minutes = (remainingSeconds % 3_600) / 60
        let seconds = remainingSeconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

/// 独立托管全屏食记拍照、确认后无缝过渡到食记详情以及飞图交接动画，
/// 将 PhotoImageHandoff 与确认过渡状态彻底移出 RootView。
struct RootMealCaptureFlowView: View {
    let captureDate: Date
    let mealArchive: MealArchiveViewModel
    let mealSyncRevision: Int?
    let onDemandWarmUp: () async -> Void
    let onConfirmedNavigateToCalendar: () -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var mealImageHandoff = PhotoImageHandoff()
    @State private var confirmedMealID: UUID?
    @State private var confirmedMealImage: UIImage?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let id = confirmedMealID {
                    MealDetailView(id: id, viewModel: mealArchive,
                                   transitionImage: confirmedMealImage,
                                   hidesTransitionImage: mealImageHandoff.isActive,
                                   onImageFrame: { mealImageHandoff.destination = $0 },
                                   generatesPendingSticker: false,
                                   mealSyncRevision: mealSyncRevision,
                                   onBack: onDismiss)
                    .transition(.opacity)
                    .onAppear { mealImageHandoff.land(after: reduceMotion ? 0 : 0.5) }
                } else {
                    PhotoCaptureView(
                        selectionLimit: 1,
                        captureDate: captureDate,
                        onReview: { result in
                            try await mealArchive.saveImmediately(result, date: captureDate)
                            mealArchive.startAnalysis(result)
                            if !result.usesOriginalDisplay { mealArchive.startPlatingRecognition(id: result.id) }
                        },
                        onDiscard: { mealArchive.discardAnalysis($0) },
                        onRetryAnalysis: { mealArchive.retryPreview($0) },
                        selectsPlate: false,
                        reviewColorScheme: .light,
                        onImageHandoff: { image, frame in mealImageHandoff.begin(image: image, frame: frame) },
                        onMealConfirmed: { result, image in
                            openConfirmedMeal(result, image: image)
                            mealArchive.finishPreview()
                        },
                        onClose: onDismiss,
                        onDemandWarmUp: onDemandWarmUp,
                        onConfirm: { result in
                            try await mealArchive.saveImmediately(result, date: captureDate)
                        }
                    )
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .ignoresSafeArea()
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.05, anchor: .bottomTrailing).combined(with: .opacity))
                    .zIndex(1)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
        .background(PhotoImageHandoffAnchor(handoff: mealImageHandoff))
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { mealImageHandoff.cancel() }
        }
        .onDisappear {
            mealImageHandoff.cancel()
        }
    }

    private func openConfirmedMeal(_ result: PhotoCaptureResult, image: UIImage?) {
        mealArchive.ensureVisiblePhoto(result)
        confirmedMealImage = image
        withAnimation(QiShiMotion.photoStickerLanding(reduceMotion: reduceMotion)) {
            onConfirmedNavigateToCalendar()
            confirmedMealID = result.id
        }
    }
}

struct RecipeLibraryEmptyGuide: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawProgress: CGFloat = 0

    var body: some View {
        RecipeLibraryEmptyArrow()
            .trim(from: 0, to: drawProgress)
            .stroke(QiShiColor.textMuted.opacity(0.7), style: StrokeStyle(
                lineWidth: QiShiBorder.emphasized, lineCap: .round, lineJoin: .round, dash: [5, 5]
            ))
            .onAppear {
                if reduceMotion {
                    drawProgress = 1
                } else {
                    drawProgress = 0
                    withAnimation(.easeInOut(duration: 0.75)) {
                        drawProgress = 1
                    }
                }
            }
    }
}

private struct RecipeLibraryEmptyArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let start = CGPoint(x: rect.midX + QiShiSpacing.xLarge, y: rect.midY + QiShiSpacing.screen + QiShiSpacing.xLarge)
        let buttonCenter = CGPoint(
            x: rect.maxX - QiShiSpacing.regular - 28,
            y: rect.maxY - QiShiSpacing.xSmall - 28
        )
        let tip = CGPoint(x: buttonCenter.x - 17, y: buttonCenter.y - 34)
        let lastControl = CGPoint(x: tip.x - 35, y: tip.y - 26)
        let direction = CGVector(dx: tip.x - lastControl.x, dy: tip.y - lastControl.y)
        let length = max(1, hypot(direction.dx, direction.dy))
        let unit = CGVector(dx: direction.dx / length, dy: direction.dy / length)
        let arrowBase = CGPoint(x: tip.x - unit.dx * 12, y: tip.y - unit.dy * 12)
        let perpendicular = CGVector(dx: -unit.dy * 5, dy: unit.dx * 5)

        var path = Path()
        path.move(to: start)
        path.addCurve(
            to: CGPoint(x: start.x - 8, y: start.y + 103),
            control1: CGPoint(x: start.x - 12, y: start.y + 25),
            control2: CGPoint(x: start.x - 14, y: start.y + 75)
        )
        path.addCurve(
            to: CGPoint(x: start.x + 76, y: start.y + 139),
            control1: CGPoint(x: start.x - 6, y: start.y + 133),
            control2: CGPoint(x: start.x + 66, y: start.y + 151)
        )
        path.addCurve(
            to: CGPoint(x: start.x + 63, y: start.y + 97),
            control1: CGPoint(x: start.x + 96, y: start.y + 136),
            control2: CGPoint(x: start.x + 84, y: start.y + 96)
        )
        path.addCurve(
            to: CGPoint(x: start.x + 31, y: start.y + 148),
            control1: CGPoint(x: start.x + 44, y: start.y + 91),
            control2: CGPoint(x: start.x + 19, y: start.y + 125)
        )
        path.addCurve(
            to: tip,
            control1: CGPoint(x: start.x + 37, y: start.y + 190),
            control2: lastControl
        )
        path.move(to: CGPoint(x: arrowBase.x + perpendicular.dx, y: arrowBase.y + perpendicular.dy))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: arrowBase.x - perpendicular.dx, y: arrowBase.y - perpendicular.dy))
        return path
    }
}

struct AppSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let sheet: AppSheet
    let failedRecipe: FailedRecipeGenerationItem?
    let accountStorageKey: String?
    let onRecipeSubmitted: (String, UUID?) -> RecipeGenerationSubmitResult

    @ViewBuilder
    var body: some View {
        if sheet == .recipeEntry {
            RecipeEntryView(
                initialSourceText: failedRecipe?.sourceText ?? "",
                replacingFailedTaskID: failedRecipe?.id,
                accountStorageKey: accountStorageKey,
                onConfirm: onRecipeSubmitted
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(QiShiColor.surfaceCanvas)
        } else {
            NavigationStack {
                PlaceholderContent(
                    icon: .capture,
                    title: title,
                    message: message
                )
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("common.done") { dismiss() }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .accessibilityIdentifier("sheet-" + sheet.rawValue)
        }
    }

    private var title: LocalizedStringKey {
        LocalizedStringKey("sheet." + sheet.rawValue + ".title")
    }

    private var message: LocalizedStringKey {
        LocalizedStringKey("sheet." + sheet.rawValue + ".message")
    }
}

struct RecipeDetailScreen: View {
    @State private var viewModel: RecipeDetailViewModel
    let recipeSync: SyncCoordinator?
    let onBack: () -> Void
    let onDeleted: () -> Void
    let onPhotoSaved: () -> Void
    let onMealAdded: (UUID) -> Void
    let onRefreshMedia: () async -> Void
    let onDisplayLoadFailure: () -> Void
    let foodSubjectExtractor: any FoodSubjectExtracting

    init(
        recipeID: UUID,
        initialRecipe: Recipe?,
        artworkCache: DerivedDisplayCache,
        repository: any RecipeRepository,
        cookingListRepository: any CookingListRepository,
        mealStore: (any MealRecipeStoring)?,
        foodSubjectExtractor: any FoodSubjectExtracting,
        objectRecognizer: any ObjectRecognizing,
        stickerCoordinator: RecipeStickerCoordinator,
        recipeSync: SyncCoordinator? = nil,
        mealJobs: MealAnalysisJobCoordinator? = nil,
        usesServerAnalysis: Bool = false,
        onBack: @escaping () -> Void,
        onDeleted: @escaping () -> Void,
        onPhotoSaved: @escaping () -> Void,
        onMealAdded: @escaping (UUID) -> Void,
        onRefreshMedia: @escaping () async -> Void = {},
        onDisplayLoadFailure: @escaping () -> Void = {}
    ) {
        _viewModel = State(initialValue: RecipeDetailViewModel(
            recipeID: recipeID,
            repository: repository,
            cookingListRepository: cookingListRepository,
            mealStore: mealStore,
            objectRecognizer: objectRecognizer,
            stickerCoordinator: stickerCoordinator,
            recipeSync: recipeSync,
            mealJobs: mealJobs,
            usesServerAnalysis: usesServerAnalysis,
            initialRecipe: initialRecipe,
            artworkCache: artworkCache
        ))
        self.recipeSync = recipeSync
        self.foodSubjectExtractor = foodSubjectExtractor
        self.onBack = onBack
        self.onDeleted = onDeleted
        self.onPhotoSaved = onPhotoSaved
        self.onMealAdded = onMealAdded
        self.onRefreshMedia = onRefreshMedia
        self.onDisplayLoadFailure = onDisplayLoadFailure
    }

    var body: some View {
        NavigationStack {
            RecipeDetailView(
                viewModel: viewModel,
                onBack: onBack,
                onDeleted: onDeleted,
                foodSubjectExtractor: foodSubjectExtractor,
                onPhotoSaved: onPhotoSaved,
                onMealAdded: onMealAdded,
                onRefreshMedia: onRefreshMedia,
                onDisplayLoadFailure: onDisplayLoadFailure
            )
            .onChange(of: recipeSync?.libraryRevision) { _, _ in viewModel.load() }
        }
    }
}

struct PlaceholderContent: View {
    let icon: QiShiIcon
    let title: LocalizedStringKey
    let message: LocalizedStringKey

    var body: some View {
        VStack(spacing: QiShiSpacing.regular) {
            QiShiIconView(icon: icon, size: QiShiIconSize.display, isDecorative: true)
            Text(title)
                .qiShiTypography(.title)
            Text(message)
                .qiShiTypography(.body)
                .foregroundStyle(QiShiColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(QiShiSpacing.large)
        .background(QiShiColor.surfaceCanvas)
    }
}

struct BottomNavigationScrollObserver: ViewModifier {
    let onChange: (Bool) -> Void
    @State private var accumulatedMovement: CGFloat = 0
    @State private var isUserScrolling = false

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                isUserScrolling = phase == .interacting || phase == .decelerating
                if phase == .idle { accumulatedMovement = 0 }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let maximum = max(0, geometry.contentSize.height - geometry.containerSize.height
                    + geometry.contentInsets.top + geometry.contentInsets.bottom)
                return min(max(0, geometry.contentOffset.y + geometry.contentInsets.top), maximum)
            } action: { previous, offset in
                guard isUserScrolling else { return }
                if offset <= 0 {
                    accumulatedMovement = 0
                    onChange(true)
                    return
                }
                let movement = offset - previous
                guard abs(movement) > 0.5 else { return }
                if accumulatedMovement * movement < 0 { accumulatedMovement = 0 }
                accumulatedMovement += movement
                if abs(accumulatedMovement) >= 12 {
                    onChange(accumulatedMovement < 0)
                    accumulatedMovement = 0
                }
            }
    }
}
