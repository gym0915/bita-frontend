/**
 * [INPUT]: 依赖通用布局 Token； 依赖 SwiftUI、PlatePickerViewModel、QiShiStageTrayScaffold、QiShiAssetTrayPicker、QiShiMotion、BackgroundDissolve.metal 提取特效与 AppSession 触觉服务。
 * [OUTPUT]: 提供 PlatePickerView（固定舞台 + 底部可滑托盘 + 装盘浮落动效）与 PlatingPreparationView（物理因果水波折射与微色散提取过渡页，保留旧版涟漪、液态流动与贴纸描光备选）。
 * [POS]: 食谱详情与食记详情共用的纯器皿选盘与食物提取界面。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

private struct PlateSwapTransitionModifier: ViewModifier {
    let offsetX: CGFloat
    let tiltDegrees: Double
    let scale: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .rotationEffect(.degrees(tiltDegrees))
            .offset(x: offsetX)
            .opacity(opacity)
    }
}

/// 选盘只展示状态和转发操作；最终保存由菜谱详情入口协调。
struct PlatePickerView: View {
    @State private var viewModel: PlatePickerViewModel
    let foodIsInFlight: Bool
    let onFoodFrameChange: (CGRect) -> Void
    let dishName: String?
    let isEditingSavedPlate: Bool
    let onBack: () -> Void
    let onConfirm: (PhotoCaptureResult) async throws -> Void
    let onSaved: () -> Void
    @State private var confirmationTask: Task<Void, Never>?
    @State private var pinchScale: CGFloat?
    @State private var dragOffset: CGSize?
    @State private var isDraggingFood = false
    @State private var hitFoodBoundaryDuringDrag = false
    @State private var isFoodLifted = false
    @State private var swapDirection: CGFloat = 1
    @State private var swapGeneration: UInt64 = 0
    @State private var settleTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSession.self) private var session: AppSession?

    init(photo: PhotoCaptureResult, foodImage: UIImage?, dishName: String?, foodIsInFlight: Bool, onFoodFrameChange: @escaping (CGRect) -> Void, onBack: @escaping () -> Void,
         initialSelection: PlateSelection = PlateSelection(), isEditingSavedPlate: Bool = false,
         onConfirm: @escaping (PhotoCaptureResult) async throws -> Void,
         onSaved: @escaping () -> Void) {
        _viewModel = State(initialValue: PlatePickerViewModel(photo: photo, foodImage: foodImage, initialSelection: initialSelection))
        self.foodIsInFlight = foodIsInFlight
        self.onFoodFrameChange = onFoodFrameChange
        self.dishName = dishName
        self.isEditingSavedPlate = isEditingSavedPlate
        self.onBack = onBack
        self.onConfirm = onConfirm
        self.onSaved = onSaved
    }

    var body: some View {
        QiShiStageTrayScaffold {
            header
        } stage: {
            stageArea
        } tray: {
            trayArea
        }
        .disabled(foodIsInFlight)
        .allowsHitTesting(!foodIsInFlight)
        .background(QiShiPaperTextureBackground())
        .foregroundStyle(QiShiColor.textPrimary)
        .task { await viewModel.warmUpPlatePaperSilhouettes() }
        .onDisappear {
            confirmationTask?.cancel()
            settleTask?.cancel()
        }
    }

    private var header: some View {
        HStack(spacing: QiShiSpacing.small) {
            QiShiButton(background: .glass, size: .icon, fillsWidth: false, action: onBack) {
                QiShiIconView(icon: .back, size: QiShiIconSize.regular, isDecorative: true)
            }
                .accessibilityLabel(isEditingSavedPlate ? "platePicker.backToRecipe" : "platePicker.back")
                .accessibilityIdentifier("plate-picker-back")
                .disabled(viewModel.isConfirming)
            Spacer(minLength: QiShiSpacing.small)
            QiShiButton(background: .glass, size: .icon, fillsWidth: false) {
                guard confirmationTask == nil else { return }
                confirmationTask = Task {
                    defer { confirmationTask = nil }
                    if await viewModel.confirm(save: onConfirm) {
                        session?.emitFeedback(.success)
                        onSaved()
                    }
                }
            } label: {
                QiShiIconView(icon: .check, size: QiShiIconSize.regular, isDecorative: true)
            }
            .accessibilityLabel("platePicker.confirm")
            .accessibilityIdentifier("plate-picker-confirm")
            .disabled(!viewModel.canConfirm)
        }
        .padding(.horizontal, QiShiSpacing.regular)
        .padding(.vertical, QiShiSpacing.small)
    }

    private var stageArea: some View {
        GeometryReader { geometry in
            let maxWidth = max(160, geometry.size.width - QiShiSpacing.large * 2)
            let maxHeight = max(160, geometry.size.height - QiShiPlatePickerLayout.stageTitleReservedHeight - QiShiSpacing.medium)
            let previewSide = min(maxWidth, maxHeight, QiShiPlatePickerLayout.stageMaxSide)

            VStack(spacing: QiShiSpacing.small) {
                preview(size: previewSide)
                    .frame(width: previewSide, height: previewSide)

                VStack(spacing: QiShiSpacing.xxSmall) {
                    Text(selectionTitle)
                        .qiShiTypography(.title)
                        .id(viewModel.selection.template.id)
                        .transition(.opacity)
                        .accessibilityIdentifier("plate-picker-name")
                    if let name = dishName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                        Text(name).qiShiTypography(.caption).foregroundStyle(QiShiColor.textSecondary)
                            .accessibilityIdentifier("plate-picker-dish-name")
                    } else {
                        Text("platePicker.unnamedDish").qiShiTypography(.caption).foregroundStyle(QiShiColor.textSecondary)
                            .accessibilityIdentifier("plate-picker-dish-name")
                    }
                }
                .multilineTextAlignment(.center)
                .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: viewModel.selection.template.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(stageSwipeGesture)
        }
    }

    private var stageSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                guard viewModel.canConfirm, !isDraggingFood, pinchScale == nil, !foodIsInFlight else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) >= QiShiPlatePickerLayout.plateSwipeThreshold,
                      abs(dx) > abs(dy) * 1.5 else { return }
                let step = dx < 0 ? 1 : -1
                if let next = viewModel.adjacentTemplate(step: step) {
                    performPlateSwap(to: next, explicitDirection: step)
                }
            }
    }

    private func preview(size: CGFloat) -> some View {
        // 按 .dieCut 统一安全留白反推盘面边长，使模切白边与底影完整落在预览框内且与成品比例一致。
        let side = size / (1 + 2 * StickerStyle.paddingFraction)
        let borderPt = DieCutOptions.default.borderWidth(for: CGSize(width: size, height: size))
        let shadow = StickerShadowStyle.cardstock
        let liftScale: CGFloat = isFoodLifted
            ? QiShiPlatePickerLayout.foodLiftScale
            : (isDraggingFood ? 1.03 : 1.0)
        let liftOffsetY: CGFloat = isFoodLifted
            ? QiShiPlatePickerLayout.foodLiftOffsetY
            : (isDraggingFood ? -4 : 0)
        let isElevated = isFoodLifted || isDraggingFood
        let foodShadowAlpha: CGFloat = isElevated ? 0.16 : 0.22
        let foodShadowRadius: CGFloat = side * (isElevated
            ? PlateCompositionLayout.foodShadowBlurRatio * 1.8
            : PlateCompositionLayout.foodShadowBlurRatio)
        let foodShadowOffsetY: CGFloat = side * (isElevated
            ? PlateCompositionLayout.foodShadowOffsetRatio * 2.4
            : PlateCompositionLayout.foodShadowOffsetRatio)

        return ZStack {
            if let asset = viewModel.selection.template.assetName, let food = viewModel.foodImage {
                // 模切白纸轮廓与盘子同步旋转，外层固定垂直朝下厚底影；换盘时按方向轻旋滑换。
                ZStack {
                    if let paper = viewModel.paperSilhouette(for: viewModel.selection.template) {
                        Image(uiImage: paper)
                            .resizable()
                            .frame(width: size, height: size)
                            .allowsHitTesting(false)
                    }
                    Image(asset).resizable().scaledToFit()
                        .frame(width: side, height: side)
                }
                .frame(width: size, height: size)
                .rotationEffect(.degrees(viewModel.selection.angle))
                .animation(QiShiMotion.navigationSelection(reduceMotion: reduceMotion), value: viewModel.selection.angle)
                .compositingGroup()
                .shadow(
                    color: Color(.sRGB, red: shadow.color.r, green: shadow.color.g, blue: shadow.color.b,
                                 opacity: shadow.ambientOpacity * shadow.intensity),
                    radius: borderPt * shadow.ambientRadiusRatio,
                    x: 0,
                    y: borderPt * shadow.ambientOffsetYRatio
                )
                .id(viewModel.selection.template.id)
                .transition(plateSwapTransition)

                let baseFoodSize = PlateCompositionLayout.subjectSize(source: food.size, plateSide: side)
                let scale = pinchScale ?? viewModel.selection.foodScale
                let foodSize = CGSize(width: baseFoodSize.width * scale, height: baseFoodSize.height * scale)
                let offset = PlateCompositionLayout.foodOffset(
                    dragOffset ?? viewModel.selection.foodOffset, foodSize: foodSize, plateSide: side
                )
                Image(uiImage: food).resizable().scaledToFit()
                    .frame(width: foodSize.width, height: foodSize.height)
                    .scaleEffect(liftScale)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named("photo-subject-flow"))
                    } action: { frame in
                        onFoodFrameChange(frame)
                    }
                    .opacity(foodIsInFlight ? 0 : 1)
                    .shadow(color: Color.black.opacity(foodShadowAlpha),
                            radius: foodShadowRadius,
                            x: 0, y: foodShadowOffsetY)
                    .contentShape(Rectangle())
                    .offset(x: offset.width * side, y: offset.height * side + liftOffsetY)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                guard viewModel.canConfirm, !foodIsInFlight, pinchScale == nil else { return }
                                if !isDraggingFood {
                                    hitFoodBoundaryDuringDrag = false
                                    session?.emitFeedback(.impactLight)
                                    withAnimation(QiShiMotion.plateLift(reduceMotion: reduceMotion)) {
                                        isDraggingFood = true
                                    }
                                }
                                let proposed = CGSize(
                                    width: viewModel.selection.foodOffset.width + value.translation.width / side,
                                    height: viewModel.selection.foodOffset.height + value.translation.height / side
                                )
                                let clamped = PlateCompositionLayout.foodOffset(
                                    proposed, foodSize: foodSize, plateSide: side
                                )
                                let hitEdge = abs(clamped.width - proposed.width) > 0.001
                                    || abs(clamped.height - proposed.height) > 0.001
                                if hitEdge && !hitFoodBoundaryDuringDrag {
                                    hitFoodBoundaryDuringDrag = true
                                    session?.emitFeedback(.selection)
                                } else if !hitEdge {
                                    hitFoodBoundaryDuringDrag = false
                                }
                                dragOffset = clamped
                            }
                            .onEnded { value in
                                let wasDragging = isDraggingFood
                                hitFoodBoundaryDuringDrag = false
                                withAnimation(QiShiMotion.foodSettle(reduceMotion: reduceMotion)) {
                                    isDraggingFood = false
                                }
                                if wasDragging {
                                    session?.emitFeedback(.impactSoft)
                                }
                                guard pinchScale == nil else {
                                    dragOffset = nil
                                    return
                                }
                                let proposed = CGSize(
                                    width: viewModel.selection.foodOffset.width + value.translation.width / side,
                                    height: viewModel.selection.foodOffset.height + value.translation.height / side
                                )
                                viewModel.setFoodOffset(proposed)
                                dragOffset = nil
                            }
                    )
                    .transition(.identity)
            } else {
                ProgressView("platePicker.preview")
            }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    guard viewModel.canConfirm else { return }
                    dragOffset = nil
                    if isDraggingFood {
                        withAnimation(QiShiMotion.feedback(reduceMotion: reduceMotion)) {
                            isDraggingFood = false
                        }
                    }
                    pinchScale = PlateCompositionLayout.foodScale(
                        base: viewModel.selection.foodScale, magnification: value.magnification
                    )
                }
                .onEnded { value in
                    let scale = PlateCompositionLayout.foodScale(
                        base: viewModel.selection.foodScale, magnification: value.magnification
                    )
                    viewModel.setFoodScale(scale)
                    pinchScale = nil
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("platePicker.preview")
        .accessibilityValue(Text(selectionTitle))
        .accessibilityIdentifier("plate-picker-preview")
        .overlay(alignment: .bottomTrailing) {
            QiShiButton(background: .glass, size: .icon, fillsWidth: false) {
                session?.emitFeedback(.selection)
                viewModel.rotate()
            } label: {
                QiShiIconView(icon: .retry, size: QiShiIconSize.regular, isDecorative: true)
            }
                .accessibilityLabel("platePicker.rotate")
                .accessibilityValue(Text(viewModel.selection.angle, format: .number))
                .accessibilityIdentifier("plate-picker-rotate")
                .disabled(!viewModel.canRotate)
                .padding(.bottom, QiShiSpacing.xxSmall)
        }
    }

    private var plateSwapTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let travel = QiShiPlatePickerLayout.plateSwapTravel
        let tilt = QiShiPlatePickerLayout.plateSwapTiltDegrees
        let dir = Double(swapDirection)
        return .asymmetric(
            insertion: .modifier(
                active: PlateSwapTransitionModifier(
                    offsetX: swapDirection * travel,
                    tiltDegrees: dir * tilt,
                    scale: 0.92,
                    opacity: 0
                ),
                identity: PlateSwapTransitionModifier(offsetX: 0, tiltDegrees: 0, scale: 1, opacity: 1)
            ),
            removal: .modifier(
                active: PlateSwapTransitionModifier(
                    offsetX: -swapDirection * travel,
                    tiltDegrees: -dir * tilt,
                    scale: 0.92,
                    opacity: 0
                ),
                identity: PlateSwapTransitionModifier(offsetX: 0, tiltDegrees: 0, scale: 1, opacity: 1)
            )
        )
    }

    /// 三段式装盘编排：食物浮起 → 盘子按方向旋滑切换 → 食物轻弹落回盘心（连续快切时保持悬浮防抖）。
    private func performPlateSwap(to template: PlateTemplate, explicitDirection: Int? = nil) {
        guard !viewModel.isConfirming, !viewModel.didConfirm,
              viewModel.photo.isPlatable,
              viewModel.selection.template != template else { return }

        let direction = CGFloat(explicitDirection ?? viewModel.swapDirection(to: template))
        session?.emitFeedback(.impactLight)

        if reduceMotion {
            viewModel.select(template)
            return
        }

        swapGeneration &+= 1
        let token = swapGeneration
        settleTask?.cancel()
        swapDirection = direction

        withAnimation(QiShiMotion.plateLift(reduceMotion: false)) {
            isFoodLifted = true
        }

        settleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, swapGeneration == token else { return }
            withAnimation(QiShiMotion.plateSwap(reduceMotion: false)) {
                viewModel.select(template)
            }
            try? await Task.sleep(for: .milliseconds(135))
            guard !Task.isCancelled, swapGeneration == token else { return }
            withAnimation(QiShiMotion.foodSettle(reduceMotion: false)) {
                isFoodLifted = false
            }
            session?.emitFeedback(.impactSoft)
        }
    }

    private var trayArea: some View {
        VStack(spacing: QiShiSpacing.xSmall) {
            if viewModel.isConfirming {
                ProgressView("platePicker.saving")
                    .qiShiTypography(.caption)
                    .accessibilityIdentifier("plate-picker-saving")
            } else if viewModel.confirmationFailed {
                Text("platePicker.error")
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.statusError)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, QiShiSpacing.large)
                    .accessibilityIdentifier("plate-picker-error")
            }

            QiShiAssetTrayPicker(
                categories: PlatePickerCategory.options,
                selectedCategory: viewModel.category,
                items: viewModel.category.templates,
                selectedItem: viewModel.selection.template,
                isDisabled: viewModel.isConfirming || !viewModel.photo.isPlatable,
                categoryAccessibilityPrefix: "plate-picker-category-",
                categoriesAccessibilityID: "plate-picker-categories",
                itemAccessibilityPrefix: "plate-picker-option-",
                itemsAccessibilityID: "plate-picker-grid",
                itemAccessibilityLabel: { Text(LocalizedStringKey($0.nameKey)) },
                onSelectCategory: { category in
                    guard category != viewModel.category else { return }
                    session?.emitFeedback(.selection)
                    withAnimation(QiShiMotion.navigationSelection(reduceMotion: reduceMotion)) {
                        viewModel.selectCategory(category)
                    }
                },
                onSelectItem: { template in
                    performPlateSwap(to: template)
                },
                categoryLabel: { category, _ in
                    categoryTitle(category)
                },
                itemContent: { template, _ in
                    if let asset = template.assetName {
                        Image(asset)
                            .resizable()
                            .scaledToFit()
                            .qiShiShadow(.imageSoft)
                            .padding(QiShiSpacing.xSmall)
                    }
                }
            )
        }
    }

    private var selectionTitle: LocalizedStringKey {
        LocalizedStringKey(viewModel.selection.template.nameKey)
    }

    private func categoryTitle(_ category: PlatePickerCategory) -> Text {
        switch category {
        case .vessel("plate"): Text("platePicker.category.plate")
        case .vessel(let type): Text(verbatim: type)
        }
    }
}

/// 提取过渡页的主体特效。默认物理因果水波折射与比例微色散，保留原版液态涟漪、低频液态流动与贴纸描光，修改 `current` 即可随时切换。
enum PlatingPreparationEffect {
    case causalRipple
    case liquidRipple
    case liquidFlow
    case stickerLift

    static let current: PlatingPreparationEffect = .causalRipple
}

/// 食谱和食记共用的可食部分提取过渡界面：返回按钮、浮起的抠图主体与贴主体下沿的状态文案。
struct PlatingPreparationView: View {
    let imageURL: URL?
    let imageWidth: Int
    let imageHeight: Int
    let subjectPoints: [[Int]]?
    let negativePoints: [[Int]]
    let coordinateSpace: String?
    let onCancel: () -> Void

    @State private var animationStart = Date()
    @State private var isLifted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private typealias Layout = QiShiPlatePickerLayout

    /// LLM 返回的可食区域像素框，归一化到 0...1；坐标缺失或越界时为 nil。
    private var subjectBox: CGRect? {
        guard coordinateSpace == "foreground_pixels_v1",
              imageWidth > 0, imageHeight > 0,
              let points = subjectPoints, points.count == 4,
              points.allSatisfy({ $0.count == 2 }) else { return nil }
        let w = CGFloat(imageWidth)
        let h = CGFloat(imageHeight)
        let x0 = CGFloat(points[0][0]) / w
        let y0 = CGFloat(points[0][1]) / h
        let x1 = CGFloat(points[2][0]) / w
        let y1 = CGFloat(points[2][1]) / h
        guard x0 >= 0, y0 >= 0, x1 <= 1, y1 <= 1, x1 > x0, y1 > y0 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Shader 归一化中心与半径；缺失时柔和居中兜底。
    private var focusRegion: (center: CGPoint, radius: CGFloat) {
        guard let box = subjectBox else { return (CGPoint(x: 0.5, y: 0.5), 0.38) }
        return (CGPoint(x: box.midX, y: box.midY), max(0.22, min(0.50, max(box.width, box.height) * 0.52)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: QiShiSpacing.small) {
                QiShiButton(background: .glass, size: .icon, fillsWidth: false, action: onCancel) {
                    QiShiIconView(icon: .back, size: QiShiIconSize.regular, isDecorative: true)
                }
                .accessibilityLabel("platePicker.back")
                .accessibilityIdentifier("plating-preparation-back")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, QiShiSpacing.regular)
            .padding(.vertical, QiShiSpacing.small)

            GeometryReader { geometry in
                stage(in: geometry.size)
            }
            .padding(.horizontal, QiShiSpacing.large)
            .padding(.bottom, QiShiSpacing.xLarge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("recipeDetail.plating.preparing")
            .accessibilityIdentifier("plating-preparation-canvas")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QiShiPaperTextureBackground())
        .onAppear {
            animationStart = Date()
            withAnimation(QiShiMotion.photoSubjectRise(reduceMotion: reduceMotion)) { isLifted = true }
        }
    }

    // --------------------------------------------------
    // 舞台：主体与状态文案作为一组在可用区域内光学居中
    // --------------------------------------------------
    @ViewBuilder
    private func stage(in size: CGSize) -> some View {
        let statusBlock = Layout.preparationStatusGap + Layout.preparationStatusHeight
        if imageWidth > 0, imageHeight > 0 {
            let imageSize = CGSize(width: imageWidth, height: imageHeight)
            let fitted = PhotoCaptureImageLayout.aspectFitRect(
                imageSize: imageSize,
                in: CGSize(width: size.width, height: max(1, size.height - statusBlock))
            )
            let box = subjectBox ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            let subjectRect = CGRect(x: fitted.minX + box.minX * fitted.width,
                                     y: fitted.minY + box.minY * fitted.height,
                                     width: box.width * fitted.width,
                                     height: box.height * fitted.height)
            // 主体 + 文案整组居中；仅平移透明留白，不让主体越出顶部
            let targetMidY = (size.height - statusBlock) * 0.5
            let shiftY = max(-subjectRect.minY, targetMidY - subjectRect.midY)
            let imageRect = fitted.offsetBy(dx: 0, dy: shiftY)
            let statusY = subjectRect.maxY + shiftY + statusBlock - Layout.preparationStatusHeight * 0.5

            ZStack(alignment: .topLeading) {
                liftedSubject(size: imageRect.size)
                    .position(x: imageRect.midX, y: imageRect.midY)
                statusView
                    .frame(width: size.width, height: Layout.preparationStatusHeight)
                    .position(x: size.width * 0.5, y: min(statusY, size.height - Layout.preparationStatusHeight * 0.5))
            }
            .frame(width: size.width, height: size.height)
        } else {
            VStack(spacing: Layout.preparationStatusGap) {
                liftedSubject(size: nil)
                statusView.frame(height: Layout.preparationStatusHeight)
            }
            .frame(width: size.width, height: size.height)
        }
    }

    // --------------------------------------------------
    // 主体：单层特效 + 随形浮起投影（避免底层静态图产生液态重影）
    // --------------------------------------------------
    @ViewBuilder
    private func liftedSubject(size: CGSize?) -> some View {
        let shadow = isLifted ? Layout.preparationLiftShadow : Layout.preparationRestShadow
        TimelineView(.animation(minimumInterval: Layout.preparationFrameInterval,
                                paused: reduceMotion || scenePhase != .active)) { timeline in
            let elapsed = Float(max(0, timeline.date.timeIntervalSince(animationStart)))
            let focus = focusRegion
            let reduce: Float = reduceMotion ? 1 : 0
            subjectImage
                .visualEffect { content, proxy in
                    content.layerEffect(
                        Self.shader(size: proxy.size, focus: focus, elapsed: elapsed, reduceMotion: reduce),
                        maxSampleOffset: Layout.preparationMaxSampleOffset
                    )
                }
        }
        .shadow(color: QiShiColor.shadowPrimary.opacity(shadow.opacity),
                radius: shadow.radius, x: shadow.x, y: shadow.y)
        .qiShiShadow(.imageContact)
        .frame(width: size?.width, height: size?.height)
        .scaleEffect(isLifted ? 1 : Layout.preparationRestScale)
        .offset(y: isLifted ? Layout.preparationLiftOffsetY : Layout.preparationRestOffsetY)
    }

    private var subjectImage: some View {
        LocalImageView(imagePath: nil, placeholderImageName: "", fileURL: imageURL,
                       showsPlaceholderBackground: false, fitsTransparentImage: true,
                       showsTransparentImageShadow: false)
    }

    nonisolated private static func shader(size: CGSize, focus: (center: CGPoint, radius: CGFloat),
                                           elapsed: Float, reduceMotion: Float) -> Shader {
        switch PlatingPreparationEffect.current {
        case .causalRipple:
            return ShaderLibrary.edibleCausalRipple(
                .float2(size), .float2(focus.center), .float(focus.radius),
                .float(elapsed), .float(reduceMotion)
            )
        case .liquidFlow:
            return ShaderLibrary.edibleLiquidFlow(
                .float2(size), .float2(focus.center), .float(focus.radius),
                .float(elapsed), .float(reduceMotion)
            )
        case .liquidRipple:
            return ShaderLibrary.edibleLiquidRipple(
                .float2(size), .float2(focus.center), .float(focus.radius),
                .float(elapsed), .float(reduceMotion)
            )
        case .stickerLift:
            return ShaderLibrary.edibleStickerLift(
                .float2(size), .float2(focus.center), .float(elapsed), .float(reduceMotion)
            )
        }
    }

    // --------------------------------------------------
    // 状态：一句话说明 + 细进度条，主体浮起后淡入
    // --------------------------------------------------
    private var statusView: some View {
        VStack(spacing: QiShiSpacing.small) {
            Text("recipeDetail.plating.preparing")
                .qiShiTypography(.callout)
                .foregroundStyle(QiShiColor.textSecondary)
            PlatingPreparationProgressBar()
        }
        .opacity(isLifted ? 1 : 0)
        .offset(y: isLifted ? 0 : QiShiSpacing.xxSmall)
        .animation(QiShiMotion.platingStatusReveal(reduceMotion: reduceMotion), value: isLifted)
    }
}

/// 不确定时长的细进度条：短段在细轨道内往复；减少动态效果时静止居中。
private struct PlatingPreparationProgressBar: View {
    @State private var atEnd = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias Layout = QiShiPlatePickerLayout

    var body: some View {
        let travel = Layout.preparationProgressWidth - Layout.preparationProgressSegment
        Capsule()
            .fill(QiShiColor.borderSubtle)
            .frame(width: Layout.preparationProgressWidth, height: Layout.preparationProgressHeight)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(QiShiColor.brandPrimary)
                    .frame(width: Layout.preparationProgressSegment, height: Layout.preparationProgressHeight)
                    .offset(x: reduceMotion ? travel * 0.5 : (atEnd ? travel : 0))
            }
            .onAppear {
                withAnimation(QiShiMotion.platingProgressShuttle(reduceMotion: reduceMotion)) { atEnd = true }
            }
            .accessibilityHidden(true)
    }
}
