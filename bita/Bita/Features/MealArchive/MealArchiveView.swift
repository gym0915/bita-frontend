/**
 * [INPUT]: 依赖 combinedStickerContour 图文模切、UIKit 长按识别器、共用折叠导航、原生刷新、洞洞墙支撑模块、StickerPeelEffect、角落彩虹贴纸、食记照片与饮食摘要。
 * [OUTPUT]: 提供 MealArchiveCanvas（交错竖孔洞洞墙、一行 3 盘图防重叠摆放、拆解式 Peel-Off 长按揭起/拖放/旋转/点击落地交互与切换日期动效）和 MealMicrophoneTip。
 * [POS]: 食记主页洞洞墙画布。原图和盘图就绪后依次落下，空间位置与角度实时持久化同步。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct MealArchiveCanvas: View {
    @Binding var selection: Date
    @Binding var headerCollapseDistance: CGFloat
    let onPinnedCalendarTopChange: (CGFloat?) -> Void
    let photos: [MealPhoto]
    let recordedDates: [Date]
    var syncMealDates: Set<String> = []
    var isRestoringDate = false
    let hasLoadError: Bool
    let landing: PhotoLanding?
    let landingNamespace: Namespace.ID?
    let isCapturePresented: Bool
    let analyses: [UUID: MealAnalysisDisplay]
    let isLoading: Bool
    var showsEmptyLoading: Bool? = nil
    var dailyBalance: MealBalanceSummary = .empty
    var onLoadWeeklyBalance: () -> MealBalanceSummary = { .empty }
    var onBottomNavigationVisibilityChange: (Bool) -> Void = { _ in }
    var onRefresh: () async -> Void = {}
    var onCaptureMeal: (() -> Void)? = nil
    let onLoadMore: (UUID?) -> Void
    let onSelect: (UUID) -> Void
    let onDelete: (UUID) throws -> Void
    var onRetry: (UUID) -> Void = { _ in }
    var onUpdateWallPlacement: (UUID, MealWallPlacement) -> Void = { _, _ in }

    @State private var liftedMealID: UUID?
    @State private var peelDirections: [UUID: CGVector] = [:]
    @State private var livePlacements: [UUID: MealWallPlacement] = [:]
    @State private var dragStartCenter: [UUID: CGPoint] = [:]
    @GestureState private var rotationTouch: CGPoint?
    @State private var rotateLastRadians: [UUID: Double] = [:]
    @State private var rotateLiveDegrees: [UUID: Double] = [:]
    @State private var entranceQueue: [UUID] = []
    @State private var entranceSettledIDs: Set<UUID> = []
    @State private var showDeleteError = false
    @State private var isBalanceSheetPresented = false
    @State private var scrollPosition = ScrollPosition()
    @State private var contentOverflows = false
    @State private var platedRetry = 0

    @Environment(AppSession.self) private var session
    @Environment(MediaDownloadCoordinator.self) private var mediaDownload: MediaDownloadCoordinator?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectedDateKey: String {
        MealLocalDateFormatter.localDateString(from: selection, in: .autoupdatingCurrent)
    }

    private var isInteractingWithSticker: Bool {
        !dragStartCenter.isEmpty || !rotateLastRadians.isEmpty
    }

    var body: some View {
        QiShiCollapsingNavigation(collapseDistance: headerCollapseDistance, onTopChange: onPinnedCalendarTopChange) {
            navigationHeader
        } tabs: {
            calendarStrip
        } content: { headerInset in
            GeometryReader { viewport in
                let minViewportHeight = max(0, viewport.size.height - headerInset + headerCollapseDistance)
                ScrollView {
                    pegboardContent(
                        boardWidth: viewport.size.width,
                        viewportHeight: minViewportHeight
                    )
                    .qiShiCollapsingScrollContent()
                }
                .scrollDisabled(isInteractingWithSticker)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    let contentHeight = geometry.contentSize.height + geometry.contentInsets.top
                    return contentHeight > geometry.containerSize.height + headerCollapseDistance + 1
                } action: { _, overflows in
                    contentOverflows = overflows
                    if overflows {
                        onLoadMore(photos.last?.id)
                    }
                }
                .qiShiCollapsingRefresh(
                    topInset: headerInset,
                    collapseDistance: $headerCollapseDistance,
                    contentSelection: AnyHashable(selection),
                    allowsPullFromRest: !contentOverflows,
                    action: {
                        await onRefresh()
                        platedRetry += 1
                    }
                )
                .onChange(of: selection) { _, date in
                    landActiveSticker(animated: false)
                    livePlacements.removeAll()
                    peelDirections.removeAll()
                    entranceQueue.removeAll()
                    entranceSettledIDs.removeAll()
                    Task { @MainActor in
                        await Task.yield()
                        guard selection == date else { return }
                        if headerCollapseDistance > 0 {
                            scrollPosition.scrollTo(y: headerCollapseDistance)
                        } else {
                            scrollPosition.scrollTo(edge: .top)
                        }
                    }
                }
                .modifier(BottomNavigationScrollObserver(onChange: onBottomNavigationVisibilityChange))
                .scrollIndicators(.hidden)
                .scrollPosition($scrollPosition)
                .scrollClipDisabled(landing?.styled == false)
                .onChange(of: isCapturePresented) { _, presented in
                    if presented {
                        landActiveSticker(animated: false)
                        scrollPosition.scrollTo(edge: .top)
                        headerCollapseDistance = 0
                    }
                }
                .alert("mealArchive.deleteError.title", isPresented: $showDeleteError) {
                    Button("photoCrop.ok", role: .cancel) { }
                } message: {
                    Text("mealArchive.deleteError.message")
                }
                .onChange(of: photos.map(\.id)) { _, ids in
                    if let liftedMealID, !ids.contains(liftedMealID) {
                        self.liftedMealID = nil
                    }
                    if ids.isEmpty {
                        onBottomNavigationVisibilityChange(true)
                    }
                }
                .accessibilityIdentifier("meal-archive-canvas")
            }
        }
        .sheet(isPresented: $isBalanceSheetPresented) {
            MealBalanceSheetView(
                selectedDate: selection,
                dailySummary: dailyBalance,
                loadWeeklySummary: onLoadWeeklyBalance
            )
            .presentationDragIndicator(.visible)
        }
    }

    private var navigationHeader: some View {
        Color.clear
            .frame(height: QiShiSectionHeaderLayout.height)
    }

    private let calendarInset = QiShiSpacing.large

    private var calendarStrip: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let dates = WeeklyCalendarDates()
            QiShiWeeklyCalendarStrip(
                selection: $selection,
                showsTodayButton: false,
                compact: true,
                horizontalInset: calendarInset,
                upperBound: dates.day(context.date),
                hasRecord: { date in
                    let key = MealLocalDateFormatter.localDateString(for: date, timeZone: dates.calendar.timeZone)
                    return syncMealDates.contains(key) || recordedDates.contains { dates.calendar.isDate($0, inSameDayAs: date) }
                }
            )
        }
    }

    // =========================================================================
    // 洞洞墙主舞台
    // =========================================================================

    private func pegboardContent(boardWidth: CGFloat, viewportHeight: CGFloat) -> some View {
        let safeWidth = max(320, boardWidth)
        let hasRainbow = !photos.isEmpty && !dailyBalance.isEmpty
        let resolvedPlacements = currentResolvedPlacements(boardWidth: safeWidth, hasRainbow: hasRainbow)
        let ranks = MealWallLayoutEngine.stackRanks(resolvedPlacements)
        let top = Double(photos.count)
        let centers = photos.compactMap { photo in
            resolvedPlacements[photo.id].map { MealWallLayoutEngine.point(for: $0, boardWidth: safeWidth) }
        }
        let boardHeight = MealWallLayoutEngine.boardHeight(
            centers: centers,
            boardWidth: safeWidth,
            viewportHeight: max(520, viewportHeight - QiShiSpacing.xSmall)
        )
        let plateSide = MealWallLayoutEngine.plateSide(for: safeWidth)
        let clipShape = RoundedRectangle(cornerRadius: QiShiRadius.sheet, style: .continuous)
        let dayWidth = (safeWidth - 2 * calendarInset) / 7
        let mondayCenter = calendarInset + dayWidth / 2

        return ZStack(alignment: .topLeading) {
            MealPegboardBackground()
                .contentShape(Rectangle())
                .onTapGesture { landActiveSticker(animated: true) }

            HStack(spacing: QiShiSpacing.regular) {
                MealPegboardDateSticker(date: selection, calendar: .autoupdatingCurrent)
                CalendarReturnTodayButton(calendarSelection: $selection)
            }
            .frame(height: 48)
            .padding(.leading, mondayCenter - QiShiSpacing.xSmall)
            .padding(.trailing, hasRainbow ? 176 : calendarInset)
            .zIndex(top + 3)

            if hasRainbow {
                MealIndexTabsView(
                    summary: dailyBalance,
                    dateKey: selectedDateKey,
                    isReceding: liftedMealID != nil
                ) {
                    landActiveSticker(animated: true)
                    session.emitFeedback(.selection)
                    isBalanceSheetPresented = true
                }
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                .zIndex(top + 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 洞洞墙盘图贴纸层（按摆放顺序堆叠，支持长按揭起、拖放、旋转、点击详情）
            let dayKey = selectedDateKey
            ForEach(photos, id: \.id) { photo in
                if (photo.mealLocalDate.isEmpty || photo.mealLocalDate == dayKey),
                   let placement = resolvedPlacements[photo.id] {
                    let center = MealWallLayoutEngine.point(for: placement, boardWidth: safeWidth)
                    let isLifted = liftedMealID == photo.id
                    let isSettled = reduceMotion || landing?.id == photo.id || entranceSettledIDs.contains(photo.id)

                    pegboardStickerItem(
                        photo: photo,
                        placement: placement,
                        center: center,
                        angle: rotateLiveDegrees[photo.id] ?? placement.angle,
                        plateSide: plateSide,
                        boardWidth: safeWidth,
                        isLifted: isLifted,
                        isSettled: isSettled
                    )
                    .position(x: center.x, y: center.y)
                    .zIndex(isLifted ? top + 2 : (landing?.id == photo.id ? top + 1 : Double(ranks[photo.id] ?? 0)))
                }
            }

            // 空状态与加载错误提示
            emptyOrErrorOverlay(boardWidth: safeWidth, viewportHeight: boardHeight)
        }
        .coordinateSpace(name: "pegboard")
        .frame(width: safeWidth, height: boardHeight, alignment: .topLeading)
        .clipShape(clipShape)
        .overlay(alignment: .top) {
            clipShape
                .stroke(QiShiColor.brandPrimary.opacity(0.10), lineWidth: QiShiBorder.standard)
                .allowsHitTesting(false)
        }
        .padding(.top, QiShiSpacing.xSmall)
        .task(id: entranceQueue.first) {
            guard let id = entranceQueue.first else { return }
            if reduceMotion {
                entranceSettledIDs.formUnion(entranceQueue)
                entranceQueue.removeAll()
                return
            }
            try? await Task.sleep(for: .seconds(QiShiMotion.feedbackDuration))
            guard !Task.isCancelled, entranceQueue.first == id else { return }
            entranceQueue.removeFirst()
            entranceSettledIDs.insert(id)
        }
        .task {
            if !reduceMotion { await StickerPeelEffect.prepare() }
        }
        .task(id: "\(selectedDateKey)-\(photos.map(\.id.uuidString).joined(separator: ","))") {
            for photo in photos where photo.wallPlacement == nil && livePlacements[photo.id] == nil {
                if let initial = resolvedPlacements[photo.id] {
                    onUpdateWallPlacement(photo.id, initial)
                }
            }
            if !photos.isEmpty && !isLoading {
                onLoadMore(photos.last?.id)
            }
        }
    }

    // =========================================================================
    // 盘图与名称共用纸面形变，编辑控件独立接收手势。
    // =========================================================================

    private func stickerPaper(photo: MealPhoto, placement: MealWallPlacement, plateSide: CGFloat) -> some View {
        // 图文在同一纸面上模切，编辑手柄位于纸面之外。
        VStack(spacing: -13) {
            FoodImageView(
                size: .small,
                available: CGSize(width: plateSide, height: 0),
                aspectRatio: photoAspectRatio(photo)
            ) {
                photoImage(photo)
            }
            .scaleEffect(1.05, anchor: .bottom)
            .contentShape(Rectangle())
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: Text("icon.remove.label")) {
                liftSticker(photo.id, placement: placement)
            }
            .accessibilityIdentifier(
                landing?.id == photo.id
                    ? (landing?.styled == true ? "meal-photo-sticker-styled" : "meal-photo-subject-landing")
                    : "meal-photo-\(photo.id.uuidString)"
            )

            stickerNameBadge(for: photo)
        }
        .combinedStickerContour()
        .contentShape(Rectangle())
    }

    private func pegboardStickerItem(
        photo: MealPhoto,
        placement: MealWallPlacement,
        center: CGPoint,
        angle: Double,
        plateSide: CGFloat,
        boardWidth: CGFloat,
        isLifted: Bool,
        isSettled: Bool
    ) -> some View {
        let longPressAndDrag = MealStickerPress(isLifted: isLifted) { point in
            if liftedMealID != photo.id {
                liftSticker(photo.id, placement: placement)
            }
            peelDirections[photo.id] = CGVector(dx: point.x - center.x, dy: point.y - center.y)
        } move: { translation in
            handleStickerDragChanged(
                photo: photo, currentCenter: center, angle: angle,
                translation: translation, boardWidth: boardWidth
            )
        } finish: {
            if dragStartCenter[photo.id] != nil { commitStickerDragEnded(photoID: photo.id) }
        }

        let tap = TapGesture().onEnded {
            if let liftedMealID {
                if liftedMealID != photo.id { landActiveSticker(animated: true) }
                return
            }
            onSelect(photo.id)
        }

        return ZStack {
            stickerPaper(photo: photo, placement: placement, plateSide: plateSide)
            // 长按成功前，洞洞墙仍可接收从贴纸开始的滑动。
            .gesture(longPressAndDrag)
            .simultaneousGesture(tap)
            .stickerPeelEffect(
                isLifted: isLifted || !isSettled,
                rotation: .degrees(angle),
                direction: peelDirections[photo.id] ?? CGVector(dx: 0, dy: -1)
            )
            .overlay {
                if isLifted {
                    GeometryReader { proxy in
                        let radius = proxy.size.height / 2 + 24
                        let radians = angle * .pi / 180
                        let resting = CGPoint(
                            x: center.x - radius * sin(radians),
                            y: center.y - StickerPeelEffect.liftOffset + radius * cos(radians)
                        )
                        let target = rotationTouch ?? resting
                        let x = min(max(target.x, 22), boardWidth - 22)
                        rotateHandle(
                            for: photo,
                            center: center,
                            currentAngle: angle,
                            boardWidth: boardWidth
                        )
                        .position(
                            x: proxy.size.width / 2 + x - center.x,
                            y: proxy.size.height / 2 + max(22, target.y) - center.y
                        )
                    }
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isLifted {
                    deleteBadge(for: photo)
                        .offset(x: 10, y: -8 - StickerPeelEffect.liftOffset)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
        }
        .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: isLifted)
        .allowsHitTesting(isSettled)
        .accessibilityHidden(!isSettled)
        .opacity(isSettled ? 1 : 0)
        .animation(
            reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.22),
            value: isSettled
        )
    }

    // =========================================================================
    // 悬空编辑手柄：底部旋转手柄 & 右上删除浮钮（100% PikaIcon）
    // =========================================================================

    private func rotateHandle(
        for photo: MealPhoto,
        center: CGPoint,
        currentAngle: Double,
        boardWidth: CGFloat
    ) -> some View {
        let rotateGesture = DragGesture(minimumDistance: 0, coordinateSpace: .named("pegboard"))
            .updating($rotationTouch) { value, touch, _ in
                touch = value.location
            }
            .onChanged { value in
                let dx = Double(value.location.x - center.x)
                let dy = Double(value.location.y - (center.y - StickerPeelEffect.liftOffset))
                guard hypot(dx, dy) >= 8 else {
                    rotateLastRadians[photo.id] = nil
                    return
                }
                let radians = atan2(dy, dx)
                let start = value.startLocation
                let last = rotateLastRadians[photo.id] ?? atan2(
                    Double(start.y - (center.y - StickerPeelEffect.liftOffset)), Double(start.x - center.x)
                )
                let delta = MealWallLayoutEngine.shortestAngleDeltaDegrees(from: last, to: radians)
                rotateLiveDegrees[photo.id] = (rotateLiveDegrees[photo.id] ?? currentAngle) + delta
                rotateLastRadians[photo.id] = radians
            }
            .onEnded { _ in
                rotateLastRadians[photo.id] = nil
                let finalAngle = rotateLiveDegrees.removeValue(forKey: photo.id) ?? currentAngle
                let saved = MealWallLayoutEngine.placement(
                    for: center, angle: finalAngle, boardWidth: boardWidth,
                    zIndex: livePlacements[photo.id]?.zIndex ?? photo.wallPlacement?.zIndex
                )
                livePlacements[photo.id] = nil
                onUpdateWallPlacement(photo.id, saved)
                session.emitFeedback(.selection)
            }

        return ZStack {
            Circle()
                .fill(QiShiColor.surfaceRaised)
                .frame(width: 30, height: 30)
                .overlay {
                    Circle()
                        .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.standard)
                }
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.14), radius: 5, x: 0, y: 2.5)

            QiShiIconView(
                icon: .stickerRotate,
                size: 15,
                isDecorative: true,
                tint: QiShiColor.brandPrimary
            )
        }
        .frame(width: 44, height: 44)
        .contentShape(Circle())
        .highPriorityGesture(rotateGesture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("icon.stickerRotate.label"))
        .accessibilityValue(Text(verbatim: "\(Int(currentAngle.rounded()))°"))
        .accessibilityIdentifier("meal-photo-rotate-\(photo.id.uuidString)")
    }

    private func deleteBadge(for photo: MealPhoto) -> some View {
        Button {
            withAnimation(QiShiMotion.transition(reduceMotion: reduceMotion)) {
                do {
                    try onDelete(photo.id)
                } catch {
                    showDeleteError = true
                }
                liftedMealID = nil
            }
        } label: {
            ZStack {
                Circle()
                    .fill(QiShiColor.surfaceRaised)
                    .frame(width: 30, height: 30)
                    .overlay {
                        Circle()
                            .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.standard)
                    }
                    .shadow(color: QiShiColor.shadowPrimary.opacity(0.14), radius: 5, x: 0, y: 2.5)

                QiShiIconView(
                    icon: .deleteMenu,
                    size: 15,
                    isDecorative: true,
                    tint: QiShiColor.statusError
                )
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("icon.remove.label"))
        .accessibilityIdentifier("meal-photo-delete-\(photo.id.uuidString)")
    }

    @ViewBuilder
    private func stickerNameBadge(for photo: MealPhoto) -> some View {
        switch MealCardLabel(photo: photo, analysis: analyses[photo.id]) {
        case .analyzing:
            MealNameSticker(name: Text("mealArchive.card.analyzing"), cacheKey: "analyzing")
                .accessibilityIdentifier("meal-photo-analyzing")
        case .retry:
            Button {
                session.emitFeedback(.selection)
                onRetry(photo.id)
            } label: {
                MealNameSticker(name: Text("mealArchive.card.retry"), cacheKey: "retry")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("meal-photo-retry-\(photo.id.uuidString)")
        case .name(let name):
            MealNameSticker(name: Text(verbatim: name), cacheKey: name)
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder
    private func emptyOrErrorOverlay(boardWidth: CGFloat, viewportHeight: CGFloat) -> some View {
        if photos.isEmpty {
            let isInteractive = hasLoadError || (!isLoading && !isRestoringDate)
            let isToday = Calendar.autoupdatingCurrent.isDateInToday(selection)
            Group {
                if hasLoadError {
                    QiShiStateView(
                        kind: .error,
                        title: "mealArchive.loadError",
                        message: "mealArchive.loadError.message",
                        actionTitle: "mealDetail.retry",
                        actionAccessibilityIdentifier: "meal-archive-error-retry",
                        action: {
                            session.emitFeedback(.selection)
                            Task { await onRefresh() }
                        }
                    )
                    .accessibilityIdentifier("meal-archive-error")
                } else if isLoading || isRestoringDate {
                    if isRestoringDate || (showsEmptyLoading ?? true) {
                        Color.clear
                            .frame(width: 112, height: 112)
                    }
                } else {
                    QiShiStateView(
                        kind: .empty,
                        illustration: .emptyMeals,
                        title: isToday ? "mealArchive.empty.today.title" : "mealArchive.empty.title",
                        message: isToday ? "mealArchive.empty.today.message" : "mealArchive.empty.message",
                        actionTitle: onCaptureMeal == nil
                            ? nil
                            : (isToday ? "mealArchive.empty.action" : "mealArchive.empty.backfillAction"),
                        actionAccessibilityIdentifier: "meal-archive-empty-action",
                        action: onCaptureMeal.map { capture in
                            {
                                session.emitFeedback(.selection)
                                capture()
                            }
                        }
                    )
                    .accessibilityIdentifier("meal-archive-empty")
                }
            }
            .frame(maxWidth: .infinity)
            .position(x: boardWidth / 2, y: max(220, viewportHeight * 0.44))
            .allowsHitTesting(isInteractive)
        }
    }

    // =========================================================================
    // 位置解析、Peel-Off 状态机与入场错峰动画编排
    // =========================================================================

    private func currentResolvedPlacements(boardWidth: CGFloat, hasRainbow: Bool) -> [UUID: MealWallPlacement] {
        // 按时间升序给尚无位置的食记分配槽位：早记录的从左上日期下方开始，新记录自动往后找空位。
        let chronological = photos.sorted {
            if $0.savedAt != $1.savedAt { return $0.savedAt < $1.savedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        let inputs: [(id: UUID, existing: MealWallPlacement?)] = chronological.map { photo in
            (photo.id, livePlacements[photo.id] ?? photo.wallPlacement)
        }
        let computed = MealWallLayoutEngine.assignMissingPlacements(
            items: inputs,
            boardWidth: boardWidth,
            hasRainbow: hasRainbow
        )
        var merged: [UUID: MealWallPlacement] = [:]
        merged.reserveCapacity(photos.count)
        for photo in photos {
            if let active = livePlacements[photo.id] ?? photo.wallPlacement ?? computed[photo.id] {
                merged[photo.id] = active
            }
        }
        return merged
    }

    private func enqueueSticker(_ id: UUID) {
        guard !entranceSettledIDs.contains(id), !entranceQueue.contains(id) else { return }
        entranceQueue.append(id)
    }

    private func liftSticker(_ id: UUID, placement: MealWallPlacement) {
        var raised = placement
        raised.zIndex = MealWallLayoutEngine.nextLayer(photos.compactMap { livePlacements[$0.id] ?? $0.wallPlacement })
        livePlacements[id] = raised
        onUpdateWallPlacement(id, raised)
        peelDirections[id] = nil
        liftedMealID = id
        session.emitFeedback(.selection)
    }

    private func landActiveSticker(animated: Bool) {
        guard let activeID = liftedMealID else { return }
        livePlacements[activeID] = nil
        dragStartCenter.removeAll()
        rotateLastRadians.removeAll()
        rotateLiveDegrees.removeAll()
        var transaction = Transaction()
        transaction.disablesAnimations = !animated
        withTransaction(transaction) { liftedMealID = nil }
        if animated && !reduceMotion { session.emitFeedback(.selection) }
    }

    private func handleStickerDragChanged(
        photo: MealPhoto,
        currentCenter: CGPoint,
        angle: Double,
        translation: CGSize,
        boardWidth: CGFloat
    ) {
        let origin = dragStartCenter[photo.id] ?? currentCenter
        if dragStartCenter[photo.id] == nil {
            dragStartCenter[photo.id] = origin
        }
        let target = CGPoint(x: origin.x + translation.width, y: origin.y + translation.height)
        livePlacements[photo.id] = MealWallLayoutEngine.placement(
            for: target, angle: angle, boardWidth: boardWidth,
            zIndex: livePlacements[photo.id]?.zIndex ?? photo.wallPlacement?.zIndex
        )
    }

    private func commitStickerDragEnded(photoID: UUID) {
        dragStartCenter[photoID] = nil
        guard let saved = livePlacements.removeValue(forKey: photoID) else { return }
        if photos.first(where: { $0.id == photoID })?.wallPlacement != saved {
            onUpdateWallPlacement(photoID, saved)
        }
    }

    // =========================================================================
    // 盘图与贴纸图像渲染（完整保留既有缓存管线，零重绘闪烁）
    // =========================================================================

    private func photoAspectRatio(_ photo: MealPhoto) -> CGFloat {
        if let landing, landing.id == photo.id {
            if landing.styled, let sticker = landing.sticker, sticker.size.height > 0 {
                return sticker.size.width / sticker.size.height
            }
            if let bounds = landing.subjectBounds, let image = landing.subject.cgImage,
               let layout = StickerSubjectLayout(imageSize: CGSize(width: image.width, height: image.height), bounds: bounds) {
                return layout.canvas.width / layout.canvas.height
            }
            let size = (landing.sticker ?? landing.subject).size
            if size.width > 0, size.height > 0 { return size.width / size.height }
        }
        if photo.platedArtwork != nil { return 1 }
        guard photo.image.size.width > 0, photo.image.size.height > 0 else { return 1 }
        return photo.image.size.width / photo.image.size.height
    }

    @ViewBuilder
    private func photoImage(_ photo: MealPhoto) -> some View {
        if let landing, landing.id == photo.id {
            let image = ZStack {
                if let request = photo.originalStickerRequest ?? landing.originalStickerRequest, landing.usesOriginal {
                    DerivedArtworkImage(request: request, retry: platedRetry)
                } else if let bounds = landing.subjectBounds {
                    StickerSubjectPreview(image: landing.subject, bounds: bounds, cacheKey: "landing-\(landing.id.uuidString)")
                        .opacity(landing.styled && landing.sticker != nil ? 0 : 1)
                } else {
                    Image(uiImage: landing.subject)
                        .resizable()
                        .scaledToFit()
                        .opacity(landing.styled && landing.sticker != nil ? 0 : 1)
                }
                if let sticker = landing.sticker {
                    Image(uiImage: sticker)
                        .resizable()
                        .scaledToFit()
                        .opacity(landing.styled ? 1 : 0)
                }
            }
            .aspectRatio(photoAspectRatio(photo), contentMode: .fit)
            .onAppear { entranceSettledIDs.insert(photo.id) }
            .frame(maxWidth: .infinity)
            if let landingNamespace {
                image.matchedGeometryEffect(
                    id: landing.id,
                    in: landingNamespace,
                    properties: .frame,
                    anchor: .center,
                    isSource: !isCapturePresented
                )
            } else {
                image
            }
        } else if let request = photo.derivedArtworkRequest {
            DerivedArtworkImage(request: request, retry: platedRetry,
                                onReady: { enqueueSticker(photo.id) },
                                onLoadFailure: { enqueueSticker(photo.id) })
                .aspectRatio(photo.platedArtwork == nil ? photoAspectRatio(photo) : 1, contentMode: .fit)
        } else {
            Group {
                if photo.image.size == .zero,
                   let asset = photo.displayAssetID,
                   mediaDownload?.downloadState(for: asset) == .unavailable {
                    RecipeEmptyPlateArtworkView(recipeID: photo.id, showsAwaitingTag: false)
                        .onAppear { enqueueSticker(photo.id) }
                } else if photo.image.size == .zero, let asset = photo.displayAssetID,
                          let state = mediaDownload?.downloadState(for: asset),
                          state == .loading || (state == .idle && !photo.isDisplayLocalReady) {
                    Color.clear
                } else if photo.image.size == .zero {
                    QiShiIconView(icon: .photo, size: QiShiIconSize.large, isDecorative: false, tint: QiShiColor.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 88)
                        .onAppear { enqueueSticker(photo.id) }
                } else {
                    Image(uiImage: photo.image)
                        .resizable()
                        .scaledToFit()
                        .onAppear { enqueueSticker(photo.id) }
                        .frame(maxWidth: .infinity)
                }
            }
            .id(photo.imageVersion)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: QiShiMotion.transitionDuration), value: photo.imageVersion)
        }
    }
}

private struct MealNameSticker: View {
    let name: Text
    let cacheKey: String
    @State private var textSize: CGSize = .zero

    private var label: some View {
        name
            .font(QiShiTypography.font(.caption, locale: Locale(identifier: "zh-Hans"), scaledSize: 13).weight(.medium))
            .foregroundStyle(QiShiColor.textPrimary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(width: 92)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        label.hidden()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { textSize = $0 }
            .overlay {
                if textSize.height > 0 {
                    StickerView(
                        size: CGSize(width: textSize.width + 16, height: textSize.height + 16),
                        ringWidth: 4.5,
                        appearance: .labelDieCut.withoutRim,
                        cacheKey: "meal-peg-label-\(cacheKey)"
                    ) { label }
                }
            }
            .padding(.vertical, 5)
    }
}

struct MealMicrophoneTip: View {
    @AppStorage("meal.microphoneTipDismissed") private var isDismissed = false

    var body: some View {
        if !isDismissed {
            HStack(spacing: QiShiSpacing.xSmall) {
                Text("mealDetail.microphoneTip")
                    .accessibilityIdentifier("meal-microphone-tip")
                    .qiShiTypography(.detailStepNumber)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { isDismissed = true } label: {
                    QiShiIconView(icon: .close, size: QiShiIconSize.small, isDecorative: true)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("icon.close.label"))
                .accessibilityIdentifier("meal-microphone-tip-close")
            }
            .padding(.leading, QiShiSpacing.regular)
            .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: QiShiRadius.controlRegular))
            .overlay {
                RoundedRectangle(cornerRadius: QiShiRadius.controlRegular)
                    .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                    .allowsHitTesting(false)
            }
            .qiShiShadow(.imageSoft)
            .frame(width: 280)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct MealStickerPress: UIGestureRecognizerRepresentable {
    let isLifted: Bool
    let begin: (CGPoint) -> Void
    let move: (CGSize) -> Void
    let finish: () -> Void

    final class Coordinator {
        var origin: CGPoint = .zero
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = isLifted ? 0 : 0.3
        return press
    }

    func updateUIGestureRecognizer(_ press: UILongPressGestureRecognizer, context: Context) {
        if press.state == .possible { press.minimumPressDuration = isLifted ? 0 : 0.3 }
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let point = context.converter.location(in: .named("pegboard"))
        switch press.state {
        case .began:
            context.coordinator.origin = point
            begin(point)
        case .changed:
            let origin = context.coordinator.origin
            move(CGSize(width: point.x - origin.x, height: point.y - origin.y))
        case .ended, .cancelled, .failed:
            finish()
        default:
            break
        }
    }
}
