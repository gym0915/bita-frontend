/**
 * [INPUT]: 依赖 PhotoReviewLayout、CapturedMealDraft、MealMultiCaptureViewModel、PhotoCropView、StickerCutoutPipeline 与设计令牌。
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
        PhotoReviewLayout(actions: PhotoReviewActions(
            source: .draft, showsOriginal: workingDisplayMode == .original,
            canToggle: canShowCutout, isBusy: isCropping,
            onToggle: toggleOriginalMode, onBack: onCancel,
            onConfirm: {
                if case .pending = workingCutoutState {
                    onCancel()
                    return
                }
                onCommit(workingOriginalData, workingOriginalImage, workingOriginalSticker,
                         workingCutoutState, workingDisplayMode)
            },
            onCrop: { showsCrop = true }
        )) { frame in
            GeometryReader { geometry in
                let origin = geometry.frame(in: .global).origin
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX - origin.x, y: frame.midY - origin.y)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: workingDisplayMode)
            }
        }
        .background(AppPaperTextureBackground())
        .onChange(of: draft.cutoutState) { _, state in
            guard case .pending = workingCutoutState else { return }
            workingCutoutState = state
            workingDisplayMode = draft.displayMode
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
