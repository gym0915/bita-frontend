/**
 * [INPUT]: 依赖共用折叠导航和原生刷新。读取食记照片、归属日期、分析状态和饮食摘要。
 * [OUTPUT]: 提供 MealArchiveCanvas 和 MealMicrophoneTip。
 * [POS]: 按日期呈现食记卡片。原图和盘图等待完整成品。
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
    let onLoadMore: (UUID?) -> Void
    let onSelect: (UUID) -> Void
    let onDelete: (UUID) throws -> Void
    var onRetry: (UUID) -> Void = { _ in }
    @State private var selectedForDeletion: UUID?
    @State private var showDeleteError = false
    @State private var isBalanceSheetPresented = false
    @State private var scrollPosition = ScrollPosition()
    @State private var contentOverflows = false
    @State private var platedRetry = 0
    @Environment(AppSession.self) private var session
    @Environment(MediaDownloadCoordinator.self) private var mediaDownload: MediaDownloadCoordinator?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        QiShiCollapsingNavigation(collapseDistance: headerCollapseDistance, onTopChange: onPinnedCalendarTopChange) {
            navigationHeader
        } tabs: {
            calendarStrip
        } content: { headerInset in
            GeometryReader { viewport in
                ScrollView {
                    archiveContent(
                        viewportWidth: viewport.size.width,
                        viewportHeight: max(0, viewport.size.height - headerInset + headerCollapseDistance)
                    )
                    .qiShiCollapsingScrollContent()
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    let contentHeight = geometry.contentSize.height + geometry.contentInsets.top
                    return contentHeight > geometry.containerSize.height + headerCollapseDistance + 1
                } action: { _, overflows in
                    contentOverflows = overflows
                }
                .qiShiCollapsingRefresh(topInset: headerInset,
                                       collapseDistance: $headerCollapseDistance,
                                       contentSelection: AnyHashable(selection),
                                       allowsPullFromRest: !contentOverflows,
                                       action: {
                                           await onRefresh()
                                           platedRetry += 1
                                       })
                .onChange(of: selection) { _, date in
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
                    if let selectedForDeletion, !ids.contains(selectedForDeletion) { self.selectedForDeletion = nil }
                    if ids.isEmpty {
                        onBottomNavigationVisibilityChange(true)
                    }
                }
                .task(id: selectedForDeletion) {
                    guard let selectedID = selectedForDeletion else { return }
                    do {
                        try await Task.sleep(for: .seconds(5))
                        if selectedForDeletion == selectedID { selectedForDeletion = nil }
                    } catch { }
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
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var navigationHeader: some View {
        Color.clear
            .frame(height: QiShiSectionHeaderLayout.height)
    }

    private var calendarStrip: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let dates = WeeklyCalendarDates()
            QiShiWeeklyCalendarStrip(
                selection: $selection,
                showsTodayButton: false,
                compact: true,
                horizontalInset: QiShiSpacing.large,
                upperBound: dates.day(context.date),
                hasRecord: { date in
                    let key = MealLocalDateFormatter.localDateString(for: date, timeZone: dates.calendar.timeZone)
                    return syncMealDates.contains(key) || recordedDates.contains { dates.calendar.isDate($0, inSameDayAs: date) }
                }
            )
        }
    }

    private func archiveContent(viewportWidth: CGFloat, viewportHeight: CGFloat) -> some View {
        let gridWidth = max(0, viewportWidth - QiShiSpacing.regular * 2)
        return VStack(spacing: 0) {
            if !photos.isEmpty && !dailyBalance.isEmpty {
                MealBalanceSwatchPill(
                    selectedDate: selection,
                    summary: dailyBalance
                ) {
                    isBalanceSheetPresented = true
                }
                .padding(.top, QiShiSpacing.small)
                .padding(.bottom, QiShiSpacing.xSmall)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }

            QiShiMasonryGrid(
                data: photos, id: \.id, availableWidth: gridWidth, viewportHeight: viewportHeight,
                columnSpacing: 8, rowSpacing: QiShiSpacing.xxLarge,
                pinnedIDs: Set([landing?.id, selectedForDeletion].compactMap { $0 }),
                onReachEnd: { onLoadMore(photos.last?.id) },
                estimatedHeight: { photo, width in
                    let imageWidth = max(0, width - QiShiSpacing.small * 2)
                    return imageWidth / max(0.25, photoAspectRatio(photo)) + estimatedLabelHeight(for: photo, columnWidth: imageWidth)
                }
            ) { photo, _, width in
                let imageWidth = max(0, width - QiShiSpacing.small * 2)
                VStack(spacing: -20) {
                    ZStack(alignment: .trailing) {
                        Button {
                            if selectedForDeletion != nil {
                                selectedForDeletion = nil
                            } else {
                                onSelect(photo.id)
                            }
                        } label: {
                            FoodImageView(size: .small, available: CGSize(width: imageWidth, height: 0),
                                          aspectRatio: photoAspectRatio(photo)) {
                                photoImage(photo)
                            }
                        }
                        .buttonStyle(.plain)
                        .highPriorityGesture(
                            LongPressGesture().onEnded { _ in
                                selectedForDeletion = photo.id
                                session.emitFeedback(.selection)
                            }
                        )
                        .accessibilityAction(named: Text("icon.remove.label")) {
                            selectedForDeletion = photo.id
                        }
                        .accessibilityIdentifier(landing?.id == photo.id
                            ? (landing?.styled == true ? "meal-photo-sticker-styled" : "meal-photo-subject-landing")
                            : "meal-photo-\(photo.id.uuidString)")

                        if selectedForDeletion == photo.id {
                            Button {
                                withAnimation(QiShiMotion.transition(reduceMotion: reduceMotion)) {
                                    do { try onDelete(photo.id) }
                                    catch { showDeleteError = true }
                                    selectedForDeletion = nil
                                }
                            } label: {
                                QiShiIconView(icon: .deleteMenu, size: QiShiIconSize.regular, isDecorative: true, tint: QiShiColor.textPrimary)
                                    .frame(width: 44, height: 44)
                                    .background(QiShiColor.surfaceRaised, in: Circle())
                                    .qiShiShadow(.imageSoft)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("icon.remove.label"))
                            .accessibilityIdentifier("meal-photo-delete-\(photo.id.uuidString)")
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        switch MealCardLabel(photo: photo, analysis: analyses[photo.id]) {
                        case .analyzing:
                            MealNameSticker(name: Text("mealArchive.card.analyzing"), cacheKey: "analyzing", id: photo.id)
                                .accessibilityIdentifier("meal-photo-analyzing")
                        case .retry:
                            Button {
                                session.emitFeedback(.selection)
                                onRetry(photo.id)
                            } label: {
                                MealNameSticker(name: Text("mealArchive.card.retry"), cacheKey: "retry", id: photo.id)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("meal-photo-retry-\(photo.id.uuidString)")
                        case .name(let name):
                            MealNameSticker(name: Text(verbatim: name), cacheKey: name, id: photo.id)
                        case .none:
                            EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .zIndex(1)
                }
                .padding(.horizontal, QiShiSpacing.small)
            }
            .padding(.top, (!photos.isEmpty && !dailyBalance.isEmpty) ? QiShiSpacing.small : QiShiSpacing.medium)
            .padding(.horizontal, QiShiSpacing.regular)
            .padding(.bottom, QiShiSpacing.regular + QiShiSpacing.small)
            .frame(maxWidth: .infinity)
            if !photos.isEmpty && isLoading {
                QiShiImageLoadingSkeleton()
                    .frame(height: 100)
                    .padding(QiShiSpacing.regular)
            }
        }
        .frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .top)
        .overlay {
            if photos.isEmpty && hasLoadError {
                Text("mealArchive.loadError")
                    .qiShiTypography(.detailStepNumber)
                    .foregroundStyle(QiShiColor.textSecondary)
            } else if photos.isEmpty && (isLoading || isRestoringDate) {
                if isRestoringDate || (showsEmptyLoading ?? true) {
                    QiShiImageLoadingSkeleton(isRound: true)
                        .frame(width: 112, height: 112)
                }
            } else if photos.isEmpty {
                VStack(spacing: QiShiSpacing.medium) {
                    if let uiImage = UIImage(named: QiShiStateIllustration.emptyMeals.assetName) {
                        Image(uiImage: uiImage)
                            .renderingMode(.original)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 112, height: 112)
                            .accessibilityHidden(true)
                    }
                    Text("mealArchive.empty")
                        .qiShiTypography(.detailStepNumber)
                        .foregroundStyle(QiShiColor.textSecondary)
                }
            }
        }
    }

    private func estimatedLabelHeight(for photo: MealPhoto, columnWidth: CGFloat) -> CGFloat {
        let text: String
        if let name = analyses[photo.id]?.name, !name.isEmpty {
            text = name
        } else if let name = photo.name, !name.isEmpty {
            text = name
        } else {
            return 38
        }
        let charsPerLine = max(6, Int(floor(max(90, columnWidth) / 15)))
        let estimatedLines = max(1, min(3, Int(ceil(Double(text.count) / Double(charsPerLine)))))
        switch estimatedLines {
        case 1: return 38
        case 2: return 58
        default: return 76
        }
    }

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
            .frame(maxWidth: .infinity)
            if let landingNamespace {
                image.matchedGeometryEffect(id: landing.id, in: landingNamespace,
                                            properties: .frame, anchor: .center,
                                            isSource: !isCapturePresented)
            } else {
                image
            }
        } else if let request = photo.derivedArtworkRequest {
            DerivedArtworkImage(request: request, retry: platedRetry)
                .aspectRatio(photo.platedArtwork == nil ? photoAspectRatio(photo) : 1, contentMode: .fit)
        } else {
            Group {
                if photo.image.size == .zero,
                   let asset = photo.displayAssetID,
                   mediaDownload?.downloadState(for: asset) == .unavailable {
                    RecipeEmptyPlateArtworkView(recipeID: photo.id, showsAwaitingTag: false)
                } else if photo.image.size == .zero, let asset = photo.displayAssetID,
                          let state = mediaDownload?.downloadState(for: asset),
                          state == .loading || (state == .idle && !photo.isDisplayLocalReady) {
                    QiShiImageLoadingSkeleton(isRound: true)
                } else if photo.image.size == .zero {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 160)
                        .accessibilityLabel(Text("mealDetail.imageUnavailable"))
                } else {
                    Image(uiImage: photo.image).resizable().scaledToFit()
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
    let id: UUID
    @State private var textSize: CGSize = .zero

    private var angle: Double {
        let value = UInt64(id.uuidString.prefix(8), radix: 16) ?? 0
        return Double(value % 1001) / 100 - 5
    }

    private var label: some View {
        name
                .qiShiTypography(.detailStepNumber)
                .foregroundStyle(QiShiColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        label
            .hidden()
            .accessibilityHidden(true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { textSize = $0 }
            .overlay {
                if textSize.width > 0, textSize.height > 0 {
                    // 18pt 四周留白完整容纳 7pt 模切纸边与下沿微翘重影。
                    let pad: CGFloat = 18
                    StickerView(
                        size: CGSize(width: textSize.width + pad * 2, height: textSize.height + pad * 2),
                        appearance: .labelDieCut,
                        cacheKey: "meal-label-\(cacheKey)"
                    ) {
                        label.frame(width: textSize.width, height: textSize.height)
                    }
                    .rotationEffect(.degrees(angle))
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 10 + textSize.width * abs(sin(angle * .pi / 180)) / 2)
            .padding(.bottom, 14 + textSize.width * abs(sin(angle * .pi / 180)) / 2)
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

