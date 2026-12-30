/**
 * [INPUT]: 依赖 MealMultiCaptureViewModel、MealDraftReviewOverlay、CameraPreview、PhotoCaptureFraming、CapturePrimaryButtonStyle、SubscriptionManager 与设计令牌。
 * [OUTPUT]: 提供 MealMultiCaptureFlowView 与 MealMultiCaptureView（与食谱拍照统一视觉的食记多拍相机页）。
 * [POS]: 承载食记多图连拍取景、连拍权益门控、年月日标题、底部缩略图条、单张精修分支与确认直达食记页。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import PhotosUI
import SwiftUI
import UIKit

/// 食记多图连拍全屏流容器：与食谱拍照统一取景界面，支持单张精修或直接确认提交。
struct MealMultiCaptureFlowView: View {
    @State private var viewModel: MealMultiCaptureViewModel
    let captureDate: Date
    let onConfirmBatch: (@escaping () async -> [CapturedMealDraft]) -> Void
    let onClose: () -> Void

    init(
        captureDate: Date = .now,
        maxDraftCount: Int = 1,
        onConfirmBatch: @escaping (@escaping () async -> [CapturedMealDraft]) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.captureDate = captureDate
        self.onConfirmBatch = onConfirmBatch
        self.onClose = onClose
        _viewModel = State(initialValue: MealMultiCaptureViewModel(maxDraftCount: maxDraftCount))
    }

    var body: some View {
        MealMultiCaptureView(
            viewModel: viewModel,
            captureDate: captureDate,
            onClose: {
                viewModel.cancelAllCutoutTasks()
                onClose()
            },
            onConfirm: {
                let model = viewModel
                onConfirmBatch {
                    await model.awaitPendingCutouts()
                }
            }
        )
        .task {
            await viewModel.startCamera()
        }
        .onDisappear {
            Task { await viewModel.stopCamera() }
        }
    }
}

struct MealMultiCaptureView: View {
    @Bindable var viewModel: MealMultiCaptureViewModel
    let captureDate: Date
    let onClose: () -> Void
    let onConfirm: () -> Void

    @State private var isPhotoPickerPresented = false
    @State private var selectedPickerItems: [PhotosPickerItem] = []
    @State private var showsShutterFlash = false
    @State private var reviewingDraftID: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSession.self) private var session: AppSession?
    @Environment(SubscriptionManager.self) private var subscriptions: SubscriptionManager?

    private static let sideControlSize: CGFloat = 52

    private var burstEntitlementLimit: Int? {
        subscriptions?.entitlements?.limits.maxMealPhotoBurstCount
    }

    /// 免费账号达到上限后仍可点按快门查看提示。
    private var canAttemptMoreCapture: Bool {
        if let subscriptions, !subscriptions.isPro {
            return true
        }
        return viewModel.canCaptureMore
    }

    private func syncBurstLimit() {
        guard let subscriptions else { return }
        viewModel.updateMaxDraftCount(subscriptions.entitlements?.limits.maxMealPhotoBurstCount ?? 1)
    }

    private func allowAdditionalPhotos(_ addingCount: Int) -> Bool {
        guard addingCount > 0 else { return true }
        return subscriptions?.allowMealPhoto(count: viewModel.drafts.count + addingCount) ?? true
    }

    private var reviewingDraft: CapturedMealDraft? {
        guard let reviewingDraftID else { return nil }
        return viewModel.drafts.first(where: { $0.id == reviewingDraftID })
    }

    var body: some View {
        GeometryReader { geometry in
            let screenHeight = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
            let previewHeight = PhotoCaptureFraming.previewHeight(in: CGSize(width: geometry.size.width, height: screenHeight))
            let viewfinder = PhotoCaptureFraming.viewfinder(in: CGSize(width: geometry.size.width, height: previewHeight))
                .offsetBy(dx: 0, dy: -geometry.safeAreaInsets.top)

            ZStack {
                AppPaperTextureBackground()

                // 顶部取景区域（与食谱拍照保持完全一致的预览比例与取景框）
                VStack(spacing: 0) {
                    cameraStage
                        .frame(width: geometry.size.width, height: previewHeight)
                        .clipped()
                    Spacer(minLength: 0)
                }
                .ignoresSafeArea()

                shutterFlashOverlay

                // 四角取景框 + 引导文案（拍完第 1 张后自动淡出文案）
                VStack(spacing: AppSpacing.small) {
                    ViewfinderCorners()
                        .stroke(AppColor.cameraOverlay.opacity(0.78), style: StrokeStyle(
                            lineWidth: AppBorder.emphasized,
                            lineCap: .round
                        ))
                        .overlay(alignment: .bottom) {
                            if !viewModel.hasDrafts {
                                Text("photoCapture.guidance")
                                    .appTypography(.body)
                                    .foregroundStyle(AppColor.cameraOverlay.opacity(0.9))
                                    .padding(.horizontal, AppSpacing.small)
                                    .padding(.bottom, AppSpacing.xxSmall)
                                    .transition(.opacity)
                            }
                        }
                }
                .frame(width: viewfinder.width, height: viewfinder.height)
                .position(x: viewfinder.midX, y: viewfinder.midY)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.2), value: viewModel.hasDrafts)

                // 顶部栏：左侧关闭 × + 年月日，右侧连拍张数胶囊
                HStack(alignment: .center, spacing: AppSpacing.small) {
                    Button {
                        session?.emitFeedback(.impactLight)
                        onClose()
                    } label: {
                        AppIconView(icon: .close, size: 18, isDecorative: true, tint: AppColor.cameraOverlay)
                            .frame(width: 38, height: 38)
                            .background(.ultraThinMaterial, in: Circle())
                            .environment(\.colorScheme, .dark)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭相机")
                    .accessibilityIdentifier("meal-multi-capture-close")

                    Text(captureDate, format: .dateTime.year().month().day())
                        .appTypography(.title)
                        .foregroundStyle(AppColor.cameraOverlay)
                        .appShadow(.imageContact)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("meal-multi-capture-date")

                    Spacer(minLength: AppSpacing.xSmall)

                    if let burstLimit = burstEntitlementLimit, viewModel.hasDrafts {
                        Text(verbatim: "\(viewModel.drafts.count) / \(burstLimit)")
                            .appTypography(.metadata, lineSpacing: 0)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.cameraOverlay)
                            .padding(.horizontal, AppSpacing.small)
                            .padding(.vertical, AppSpacing.xxSmall + 2)
                            .background(.ultraThinMaterial, in: Capsule())
                            .environment(\.colorScheme, .dark)
                            .accessibilityIdentifier("meal-multi-capture-burst-count")
                    }
                }
                .padding(.horizontal, AppSpacing.large)
                .padding(.top, AppSpacing.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                // 限额/错误提示条
                if let message = viewModel.limitBannerMessage {
                    Text(message)
                        .appTypography(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, AppSpacing.medium)
                        .padding(.vertical, AppSpacing.xSmall)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, AppSpacing.small + 48)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                // 底部：通栏缩略图条（置于黑色取景区底边内侧） + 白色控制栏
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if viewModel.hasDrafts {
                        filmstripTray
                            .padding(.bottom, 14)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    shutterControlBar
                        .padding(.horizontal, AppSpacing.xxLarge)
                        .padding(.top, AppSpacing.medium)
                        .padding(.bottom, AppSpacing.large)
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.82), value: viewModel.drafts.count)
            }
        }
        .overlay {
            if let draft = reviewingDraft {
                MealDraftReviewOverlay(
                    draft: draft,
                    onCancel: {
                        reviewingDraftID = nil
                    },
                    onCommit: { data, image, originalSticker, cutoutState, displayMode in
                        viewModel.updateDraft(
                            id: draft.id,
                            originalData: data,
                            originalImage: image,
                            originalStickerImage: originalSticker,
                            cutoutState: cutoutState,
                            displayMode: displayMode
                        )
                        reviewingDraftID = nil
                    }
                )
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: reviewingDraftID)
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $selectedPickerItems,
            maxSelectionCount: max(1, viewModel.remainingSlots),
            selectionBehavior: .ordered,
            matching: .images,
            preferredItemEncoding: .current
        )
        .onAppear {
            syncBurstLimit()
        }
        .onChange(of: burstEntitlementLimit) { _, _ in
            syncBurstLimit()
        }
        .onChange(of: selectedPickerItems) { _, items in
            guard !items.isEmpty else { return }
            let picked = items
            selectedPickerItems = []
            guard allowAdditionalPhotos(picked.count) else { return }
            Task {
                _ = await viewModel.importPhotos(from: picked)
            }
        }
        .onChange(of: viewModel.shutterFlashToken) { _, _ in
            guard !reduceMotion else { return }
            showsShutterFlash = true
            withAnimation(.easeOut(duration: 0.16)) {
                showsShutterFlash = false
            }
        }
        .sensoryFeedback(.impact(weight: .medium, intensity: 0.8), trigger: viewModel.hapticToken)
        .membershipPromptHost()
    }

    // MARK: - 取景画布

    private var cameraStage: some View {
        ZStack {
            if viewModel.cameraError != nil {
                cameraUnavailableView
            } else if viewModel.captureService.usesLivePreview {
                CameraPreview(
                    service: viewModel.captureService,
                    onPreviewingChanged: { viewModel.isPreviewing = $0 },
                    onFocus: { layerPoint, devicePoint in
                        viewModel.focus(at: layerPoint, devicePoint: devicePoint)
                    }
                )
            } else {
                simulatorViewfinder
            }

            if let point = viewModel.focusIndicatorPoint {
                Circle()
                    .stroke(AppColor.cameraOverlay.opacity(0.92), lineWidth: 1.5)
                    .frame(width: 68, height: 68)
                    .position(point)
                    .transition(.scale(scale: 1.35).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: viewModel.focusIndicatorPoint)
    }

    private var simulatorViewfinder: some View {
        ZStack {
            LinearGradient(
                colors: AppColor.cameraBackdropGradient,
                startPoint: .top,
                endPoint: .bottom
            )
            VStack(spacing: AppSpacing.small) {
                AppIconView(icon: .capture, size: 40, isDecorative: true, tint: .white.opacity(0.5))
                Text("连拍多道菜品，自动抠出食物贴纸")
                    .appTypography(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
    }

    private var cameraUnavailableView: some View {
        ZStack {
            AppColor.cameraPreview
            VStack(spacing: AppSpacing.regular) {
                AppIconView(icon: .captureDisabled, size: 36, isDecorative: true, tint: .white.opacity(0.75))
                Text("无法访问相机，可从相册多选照片")
                    .appTypography(.body)
                    .foregroundStyle(.white.opacity(0.85))
                Button {
                    guard allowAdditionalPhotos(1) else { return }
                    isPhotoPickerPresented = true
                } label: {
                    Text("打开相册")
                        .appTypography(.bodyEmphasized)
                        .foregroundStyle(AppColor.textPrimary)
                        .padding(.horizontal, AppSpacing.large)
                        .padding(.vertical, AppSpacing.small)
                        .background(AppColor.surfaceCanvas, in: Capsule())
                }
            }
        }
    }

    private var shutterFlashOverlay: some View {
        Color.white
            .ignoresSafeArea()
            .opacity(showsShutterFlash ? 0.22 : 0)
            .allowsHitTesting(false)
    }

    // MARK: - 底部通栏缩略图条（点击进入单张精修，左右全宽不裁切）

    private var filmstripTray: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(viewModel.drafts) { draft in
                        FilmstripThumbnailItem(
                            draft: draft,
                            onTap: {
                                session?.emitFeedback(.impactLight)
                                reviewingDraftID = draft.id
                            },
                            onDelete: {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    viewModel.removeDraft(id: draft.id)
                                }
                            }
                        )
                        .id(draft.id)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.65).combined(with: .opacity),
                            removal: .scale(scale: 0.5).combined(with: .opacity)
                        ))
                    }
                }
                .padding(.horizontal, AppSpacing.large)
                .padding(.top, 6)
                .padding(.bottom, 2)
            }
            .onChange(of: viewModel.drafts.count) { _, _ in
                if let lastID = viewModel.drafts.last?.id {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        proxy.scrollTo(lastID, anchor: .trailing)
                    }
                }
            }
        }
        .frame(height: 60)
        .accessibilityIdentifier("meal-multi-capture-filmstrip")
    }

    // MARK: - 底部控制栏（左相册 / 中快门 / 右深色实心确认 ✓）

    private var shutterControlBar: some View {
        HStack {
            // 左侧：相册多选
            Button {
                guard allowAdditionalPhotos(1) else { return }
                session?.emitFeedback(.impactLight)
                isPhotoPickerPresented = true
            } label: {
                AppIconView(icon: .photo, size: AppIconSize.medium, isDecorative: true, tint: AppColor.iconPrimary)
                    .frame(width: Self.sideControlSize, height: Self.sideControlSize)
            }
            .buttonStyle(CameraControlButtonStyle())
            .disabled(!canAttemptMoreCapture)
            .opacity(canAttemptMoreCapture ? 1 : 0.65)
            .accessibilityLabel("从相册选择照片")
            .accessibilityIdentifier("meal-multi-capture-album")

            Spacer(minLength: AppSpacing.regular)

            // 中间：统一贝壳胡桃漆器快门
            Button {
                guard !viewModel.isCapturing else { return }
                guard allowAdditionalPhotos(1) else { return }
                session?.emitFeedback(.impactSoft)
                Task { await viewModel.capturePhoto() }
            } label: {
                Color.clear
            }
            .buttonStyle(CapturePrimaryButtonStyle(
                isLiveShutter: true,
                isLiveActive: viewModel.isPreviewing || !viewModel.captureService.usesLivePreview,
                captureTrigger: viewModel.shutterFlashToken
            ))
            .disabled(!canAttemptMoreCapture)
            .accessibilityLabel("拍摄食物照片")
            .accessibilityIdentifier("meal-multi-capture-shutter")

            Spacer(minLength: AppSpacing.regular)

            // 右侧：有草稿时显示深色实心确认按钮（带张数角标），无草稿时留空占位
            if viewModel.hasDrafts {
                Button {
                    session?.emitFeedback(.impactLight)
                    onConfirm()
                } label: {
                    HStack(spacing: 4) {
                        AppIconView(icon: .checkFat, size: 18, isDecorative: true, tint: AppColor.textInverse)
                        Text("\(viewModel.drafts.count)")
                            .font(AppTypography.badgeCounterFont)
                            .foregroundStyle(AppColor.textInverse)
                    }
                    .frame(minWidth: Self.sideControlSize, minHeight: Self.sideControlSize)
                    .padding(.horizontal, 6)
                    .background(AppColor.textPrimary, in: Capsule())
                    .appShadow(.imageSoft)
                }
                .buttonStyle(.plain)
                .transition(.scale(scale: 0.82).combined(with: .opacity))
                .accessibilityLabel(Text("photoCapture.confirm"))
                .accessibilityIdentifier("meal-multi-capture-confirm")
            } else {
                Color.clear
                    .frame(width: Self.sideControlSize, height: Self.sideControlSize)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct FilmstripThumbnailItem: View {
    let draft: CapturedMealDraft
    let onTap: () -> Void
    let onDelete: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onTap) {
                Group {
                    if draft.displayMode == .cutout && draft.isCutoutReady {
                        Image(uiImage: draft.displayImage)
                            .resizable()
                            .scaledToFit()
                            .padding(3)
                    } else {
                        Image(uiImage: draft.displayImage)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: 48, height: 48)
                .background(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(.white.opacity(0.35), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑这张照片")

            Button(action: onDelete) {
                AppIconView(icon: .close, size: 9, isDecorative: true, tint: .white)
                    .frame(width: 18, height: 18)
                    .background(Color.black.opacity(0.8), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.55), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .offset(x: 5, y: -5)
            .accessibilityLabel("移除这张照片")
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
    }
}
