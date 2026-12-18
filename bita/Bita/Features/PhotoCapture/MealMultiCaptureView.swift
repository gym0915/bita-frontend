/**
 * [INPUT]: 依赖 MealMultiCaptureViewModel、CameraPreview、CapturePrimaryButtonStyle、QiShiIconView 与设计令牌。
 * [OUTPUT]: 提供 MealMultiCaptureFlowView 与 MealMultiCaptureView（食记多图连拍相机页）。
 * [POS]: 承载食记多图连拍取景、顶部紧凑单行缩略图、固定焦距栏、相册多选与一键确认直达食记页。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import PhotosUI
import SwiftUI
import UIKit

/// 食记多图连拍全屏流容器：拍完直接点击确认返回食记列表。
struct MealMultiCaptureFlowView: View {
    @State private var viewModel = MealMultiCaptureViewModel()

    let onConfirmBatch: (@escaping () async -> [CapturedMealDraft]) -> Void
    let onClose: () -> Void

    var body: some View {
        MealMultiCaptureView(
            viewModel: viewModel,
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
    let onClose: () -> Void
    let onConfirm: () -> Void

    @State private var isPhotoPickerPresented = false
    @State private var selectedPickerItems: [PhotosPickerItem] = []
    @State private var showsShutterFlash = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            QiShiColor.cameraPreview.ignoresSafeArea()

            cameraStage
            shutterFlashOverlay
            chromeOverlay
        }
        .statusBarHidden(true)
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $selectedPickerItems,
            maxSelectionCount: max(1, viewModel.remainingSlots),
            matching: .images
        )
        .onChange(of: selectedPickerItems) { _, items in
            guard !items.isEmpty else { return }
            let picked = items
            selectedPickerItems = []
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
                .ignoresSafeArea()
            } else {
                simulatorViewfinder
            }

            if let point = viewModel.focusIndicatorPoint {
                Circle()
                    .stroke(QiShiColor.cameraOverlay.opacity(0.92), lineWidth: 1.5)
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
                colors: [Color(red: 0.14, green: 0.13, blue: 0.12), Color(red: 0.08, green: 0.08, blue: 0.08)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: QiShiSpacing.small) {
                QiShiIconView(icon: .capture, size: 40, isDecorative: true, tint: .white.opacity(0.5))
                Text("连拍多道菜品，自动抠出食物贴纸")
                    .qiShiTypography(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(.bottom, 160)
        }
    }

    private var cameraUnavailableView: some View {
        VStack(spacing: QiShiSpacing.regular) {
            QiShiIconView(icon: .captureDisabled, size: 36, isDecorative: true, tint: .white.opacity(0.75))
            Text("无法访问相机，可从相册多选照片")
                .qiShiTypography(.body)
                .foregroundStyle(.white.opacity(0.85))
            Button {
                isPhotoPickerPresented = true
            } label: {
                Text("打开相册")
                    .qiShiTypography(.bodyEmphasized)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .padding(.horizontal, QiShiSpacing.large)
                    .padding(.vertical, QiShiSpacing.small)
                    .background(QiShiColor.surfaceCanvas, in: Capsule())
            }
        }
        .padding(.bottom, 120)
    }

    private var shutterFlashOverlay: some View {
        Color.white
            .ignoresSafeArea()
            .opacity(showsShutterFlash ? 0.22 : 0)
            .allowsHitTesting(false)
    }

    // MARK: - 顶部与底部浮层控件

    private var chromeOverlay: some View {
        VStack(spacing: 0) {
            topBar
            if let message = viewModel.limitBannerMessage {
                Text(message)
                    .qiShiTypography(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, QiShiSpacing.medium)
                    .padding(.vertical, QiShiSpacing.xSmall)
                    .background(Color.black.opacity(0.68), in: Capsule())
                    .padding(.top, QiShiSpacing.xSmall)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
            bottomDock
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: viewModel.limitBannerMessage)
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: onClose) {
                QiShiIconView(icon: .close, size: 18, isDecorative: true, tint: .white)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .environment(\.colorScheme, .dark)
            }
            .accessibilityLabel("关闭相机")
            .accessibilityIdentifier("meal-multi-capture-close")

            filmstripTraySlot
        }
        .padding(.leading, QiShiSpacing.regular)
        .padding(.trailing, QiShiSpacing.small)
        .padding(.top, QiShiSpacing.medium)
    }

    private var bottomDock: some View {
        VStack(spacing: QiShiSpacing.medium) {
            if viewModel.zoom.presets.count > 1 && viewModel.cameraError == nil {
                zoomPresetBar
            } else {
                Color.clear.frame(height: 36)
            }

            shutterControlBar
        }
        .padding(.top, QiShiSpacing.medium)
        .padding(.bottom, QiShiSpacing.large)
        .background(
            LinearGradient(
                colors: [.clear, Color.black.opacity(0.55), Color.black.opacity(0.86)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: viewModel.drafts.count)
    }

    private var zoomPresetBar: some View {
        HStack(spacing: 6) {
            ForEach(viewModel.zoom.presets, id: \.self) { preset in
                let isSelected = abs(viewModel.zoom.factor - preset) < 0.12
                Button {
                    viewModel.setZoom(preset)
                } label: {
                    Text(preset == floor(preset) ? "\(Int(preset))x" : String(format: "%.1fx", preset))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? Color.black : Color.white.opacity(0.9))
                        .frame(width: 34, height: 28)
                        .background(isSelected ? Color.white : Color.black.opacity(0.38), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.black.opacity(0.32), in: Capsule())
    }

    // MARK: - 顶部紧凑单行连拍缩略图槽位（关闭按钮右侧，可左右滚动）

    private var filmstripTraySlot: some View {
        ZStack(alignment: .leading) {
            if viewModel.hasDrafts {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(viewModel.drafts) { draft in
                                FilmstripThumbnailItem(
                                    draft: draft,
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
                        .padding(.trailing, QiShiSpacing.regular)
                        .padding(.vertical, 4)
                    }
                    .onChange(of: viewModel.drafts.count) { _, _ in
                        if let lastID = viewModel.drafts.last?.id {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                proxy.scrollTo(lastID, anchor: .trailing)
                            }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 54)
        .accessibilityIdentifier("meal-multi-capture-filmstrip")
    }

    // MARK: - 快门控制栏（右侧白色「确认」按钮直达食记）

    private var shutterControlBar: some View {
        HStack(alignment: .center) {
            // 左侧：相册多选入口
            Button {
                isPhotoPickerPresented = true
            } label: {
                ZStack {
                    if let thumb = viewModel.recentThumbnail {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(.white.opacity(0.65), lineWidth: 1.5)
                            )
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.white.opacity(0.16))
                            .frame(width: 48, height: 48)
                            .overlay {
                                QiShiIconView(icon: .photo, size: 20, isDecorative: true, tint: .white)
                            }
                    }
                }
            }
            .disabled(!viewModel.canCaptureMore)
            .opacity(viewModel.canCaptureMore ? 1 : 0.45)
            .frame(minWidth: 96, alignment: .leading)
            .accessibilityLabel("从相册选择照片")
            .accessibilityIdentifier("meal-multi-capture-album")

            Spacer()

            // 中间：项目原版贝壳胡桃漆器快门
            Button {
                Task { await viewModel.capturePhoto() }
            } label: {
                Color.clear.frame(width: 88, height: 88)
            }
            .buttonStyle(CapturePrimaryButtonStyle(
                isLiveShutter: true,
                isLiveActive: viewModel.isPreviewing || !viewModel.captureService.usesLivePreview,
                captureTrigger: viewModel.shutterFlashToken
            ))
            .disabled(!viewModel.canCaptureMore)
            .accessibilityLabel("拍摄食物照片")
            .accessibilityIdentifier("meal-multi-capture-shutter")

            Spacer()

            // 右侧：白色「确认」按钮，点击直接提交回到食记列表
            Group {
                if viewModel.hasDrafts {
                    Button(action: onConfirm) {
                        Text("确认")
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(QiShiColor.textPrimary)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(Color.white, in: Capsule())
                            .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
                    .accessibilityIdentifier("meal-multi-capture-confirm")
                } else {
                    Color.clear.frame(width: 96, height: 44)
                }
            }
            .frame(minWidth: 96, alignment: .trailing)
        }
        .padding(.horizontal, QiShiSpacing.large)
    }
}

private struct FilmstripThumbnailItem: View {
    let draft: CapturedMealDraft
    let onDelete: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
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
            .frame(width: 44, height: 44)
            .background(Color.white.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(.white.opacity(0.75), lineWidth: 1)
            )

            Button(action: onDelete) {
                QiShiIconView(icon: .close, size: 9, isDecorative: true, tint: .white)
                    .frame(width: 17, height: 17)
                    .background(Color.black.opacity(0.76), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .offset(x: 4, y: -4)
            .accessibilityLabel("移除这张照片")
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
    }
}
