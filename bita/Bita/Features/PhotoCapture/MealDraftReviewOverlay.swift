/**
 * [INPUT]: 依赖 CapturedMealDraft、MealMultiCaptureViewModel、PhotoCropView、StickerCutoutPipeline 与设计令牌。
 * [OUTPUT]: 提供 MealDraftReviewOverlay，用于食记多拍模式下单张草稿的原图/抠图切换、裁剪与确认。
 * [POS]: 点击多图缩略图后弹出；返回按钮放弃本次修改，仅点击确认才将变更写回草稿列表。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics
import SwiftUI
import UIKit

struct MealDraftReviewOverlay: View {
    let draft: CapturedMealDraft
    let onCancel: () -> Void
    let onCommit: (
        _ originalData: Data,
        _ originalImage: UIImage,
        _ originalStickerImage: UIImage?,
        _ cutoutState: MealCutoutState,
        _ displayMode: MealCaptureDisplayMode
    ) -> Void

    @State private var workingOriginalData: Data
    @State private var workingOriginalImage: UIImage
    @State private var workingOriginalSticker: UIImage?
    @State private var workingCutoutState: MealCutoutState
    @State private var workingDisplayMode: MealCaptureDisplayMode
    @State private var showsCrop = false
    @State private var isCropping = false
    @State private var cropFailed = false
    @State private var cropRect: CGRect?
    @State private var cropPreviewRect: CGRect?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSession.self) private var session: AppSession?

    private static let sideControlSize: CGFloat = 52

    init(
        draft: CapturedMealDraft,
        onCancel: @escaping () -> Void,
        onCommit: @escaping (
            _ originalData: Data,
            _ originalImage: UIImage,
            _ originalStickerImage: UIImage?,
            _ cutoutState: MealCutoutState,
            _ displayMode: MealCaptureDisplayMode
        ) -> Void
    ) {
        self.draft = draft
        self.onCancel = onCancel
        self.onCommit = onCommit
        _workingOriginalData = State(initialValue: draft.originalData)
        _workingOriginalImage = State(initialValue: draft.originalImage)
        _workingOriginalSticker = State(initialValue: draft.originalStickerImage)
        _workingCutoutState = State(initialValue: draft.cutoutState)
        _workingDisplayMode = State(initialValue: draft.displayMode)
    }

    private var canShowCutout: Bool {
        if case .ready = workingCutoutState { return true }
        return false
    }

    private var previewImage: UIImage {
        if workingDisplayMode == .cutout, case let .ready(image, _) = workingCutoutState {
            return image
        }
        return workingOriginalSticker ?? workingOriginalImage
    }

    var body: some View {
        ZStack {
            QiShiPaperTextureBackground()

            // 主体/原图居中预览
            Image(uiImage: previewImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 320, maxHeight: 380)
                .padding(.bottom, 96)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: workingDisplayMode)

            // 右上角：切换原图 / 抠图
            QiShiCircularNavigationControl {
                Button {
                    session?.emitFeedback(.impactLight)
                    toggleOriginalMode()
                } label: {
                    QiShiIconView(icon: .photo, size: 26, isDecorative: true, tint: QiShiColor.iconPrimary)
                        .frame(width: 56, height: 56)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .disabled(isCropping || !canShowCutout)
            .opacity(canShowCutout ? 1 : 0.45)
            .accessibilityLabel(Text("photoCapture.toggleOriginal"))
            .accessibilityValue(Text(workingDisplayMode == .original ? "photoCapture.originalSelected" : "photoCapture.subjectSelected"))
            .accessibilityIdentifier("meal-draft-review-toggle-original")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.trailing, QiShiSpacing.large)
            .padding(.top, QiShiSpacing.xSmall)

            // 底部控制栏：左侧返回（放弃修改）、中间确认（应用变更）、右侧裁剪
            VStack {
                Spacer(minLength: 0)
                HStack {
                    Button {
                        session?.emitFeedback(.impactLight)
                        onCancel()
                    } label: {
                        QiShiIconView(icon: .retake, size: QiShiIconSize.medium, isDecorative: true, tint: QiShiColor.iconPrimary)
                            .frame(width: Self.sideControlSize, height: Self.sideControlSize)
                    }
                    .buttonStyle(CameraControlButtonStyle())
                    .disabled(isCropping)
                    .accessibilityLabel(Text("common.cancel"))
                    .accessibilityIdentifier("meal-draft-review-cancel")

                    Spacer(minLength: QiShiSpacing.regular)

                    Button {
                        session?.emitFeedback(.impactLight)
                        onCommit(
                            workingOriginalData,
                            workingOriginalImage,
                            workingOriginalSticker,
                            workingCutoutState,
                            workingDisplayMode
                        )
                    } label: {
                        if isCropping {
                            ProgressView().tint(QiShiColor.textInverse)
                        } else {
                            QiShiIconView(icon: .checkFat, size: QiShiIconSize.large, isDecorative: true, tint: QiShiColor.textInverse)
                        }
                    }
                    .buttonStyle(CapturePrimaryButtonStyle(isLiveShutter: false, isLiveActive: false, captureTrigger: 0))
                    .disabled(isCropping)
                    .accessibilityLabel(Text("photoCapture.confirm"))
                    .accessibilityIdentifier("meal-draft-review-confirm")

                    Spacer(minLength: QiShiSpacing.regular)

                    Button {
                        session?.emitFeedback(.impactLight)
                        showsCrop = true
                    } label: {
                        QiShiIconView(icon: .crop, size: QiShiIconSize.medium, isDecorative: true, tint: QiShiColor.iconPrimary)
                            .frame(width: Self.sideControlSize, height: Self.sideControlSize)
                    }
                    .buttonStyle(CameraControlButtonStyle())
                    .disabled(isCropping)
                    .accessibilityLabel(Text("photoCrop.title"))
                    .accessibilityIdentifier("meal-draft-review-crop")
                }
                .padding(.horizontal, QiShiSpacing.xxLarge)
                .padding(.bottom, QiShiSpacing.large)
            }
        }
        .overlay {
            if showsCrop {
                PhotoCropView(
                    image: workingOriginalImage,
                    initialRect: cropRect,
                    initialPreviewRect: cropPreviewRect,
                    isProcessing: isCropping,
                    fillsViewport: false,
                    onCancel: { showsCrop = false },
                    onConfirm: { rect, previewRect in
                        applyCrop(rect: rect, previewRect: previewRect)
                    }
                )
                .ignoresSafeArea()
            }
        }
        .alert("photoCrop.error", isPresented: $cropFailed) {
            Button("photoCrop.ok", role: .cancel) {}
        }
        .task {
            if workingDisplayMode == .original && workingOriginalSticker == nil {
                let source = workingOriginalImage
                let rendered = await Task.detached(priority: .userInitiated) {
                    MealMultiCaptureViewModel.renderOriginalSticker(from: source)
                }.value
                workingOriginalSticker = rendered
            }
        }
    }

    private func toggleOriginalMode() {
        if workingDisplayMode == .cutout {
            workingDisplayMode = .original
            if workingOriginalSticker == nil {
                let source = workingOriginalImage
                Task {
                    let rendered = await Task.detached(priority: .userInitiated) {
                        MealMultiCaptureViewModel.renderOriginalSticker(from: source)
                    }.value
                    workingOriginalSticker = rendered
                }
            }
        } else if canShowCutout {
            workingDisplayMode = .cutout
        }
    }

    private func applyCrop(rect: CGRect, previewRect: CGRect) {
        guard let sourceCG = workingOriginalImage.cgImage else {
            cropFailed = true
            return
        }
        isCropping = true
        let width = CGFloat(sourceCG.width)
        let height = CGFloat(sourceCG.height)
        let pixelRect = CGRect(
            x: floor(max(0, rect.minX) * width),
            y: floor(max(0, rect.minY) * height),
            width: ceil(min(1, rect.width) * width),
            height: ceil(min(1, rect.height) * height)
        ).intersection(CGRect(x: 0, y: 0, width: width, height: height))

        guard pixelRect.width >= 32, pixelRect.height >= 32,
              let croppedCG = sourceCG.cropping(to: pixelRect) else {
            isCropping = false
            cropFailed = true
            return
        }

        let croppedUIImage = UIImage(cgImage: croppedCG, scale: 1, orientation: .up)
        let preferredMode = workingDisplayMode

        Task {
            defer { isCropping = false }
            let croppedData = await Task.detached(priority: .userInitiated) {
                croppedUIImage.jpegData(compressionQuality: 0.9)
            }.value
            guard let croppedData else {
                cropFailed = true
                return
            }

            let outcome: MealCutoutState
            do {
                let output = try await StickerCutoutPipeline.cutout(image: croppedCG)
                let areaRatio = output.bounds.width * output.bounds.height
                if areaRatio >= 0.04, areaRatio <= 0.94,
                   let sticker = MealMultiCaptureViewModel.renderTightSticker(from: output.image) {
                    outcome = .ready(image: sticker, subject: CutoutSubject(image: output.image, bounds: output.bounds))
                } else {
                    outcome = .failed
                }
            } catch {
                outcome = .failed
            }

            let originalSticker = await Task.detached(priority: .userInitiated) {
                MealMultiCaptureViewModel.renderOriginalSticker(from: croppedUIImage)
            }.value

            workingOriginalData = croppedData
            workingOriginalImage = croppedUIImage
            workingOriginalSticker = originalSticker
            workingCutoutState = outcome
            cropRect = rect
            cropPreviewRect = previewRect
            if case .ready = outcome {
                workingDisplayMode = preferredMode
            } else {
                workingDisplayMode = .original
            }
            showsCrop = false
        }
    }
}
