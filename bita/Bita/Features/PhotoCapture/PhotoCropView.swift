import SwiftUI
import UIKit

struct PhotoCropView: View {
    let image: UIImage
    let initialRect: CGRect?
    let initialPreviewRect: CGRect?
    let isProcessing: Bool
    let fillsViewport: Bool
    let onCancel: () -> Void
    let onConfirm: (CGRect, CGRect) -> Void
    @State private var cropRect: CGRect = .zero
    @GestureState private var isDraggingPhoto = false
    @GestureState private var isZoomingPhoto = false
    @GestureState private var isResizingCrop = false
    @State private var imageScale: CGFloat = 1
    @State private var imageOffset: CGSize = .zero
    @State private var lastDrag: CGSize = .zero
    @State private var lastMagnification: CGFloat = 1
    @State private var resizeStart: CGRect?

    init(image: UIImage, initialRect: CGRect?, initialPreviewRect: CGRect?, isProcessing: Bool, fillsViewport: Bool,
         onCancel: @escaping () -> Void, onConfirm: @escaping (CGRect, CGRect) -> Void) {
        self.image = image
        self.initialRect = initialRect
        self.initialPreviewRect = initialPreviewRect
        self.isProcessing = isProcessing
        self.fillsViewport = fillsViewport
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    var body: some View {
        GeometryReader { geometry in
            let canvas = geometry.size
            let crop = cropRect
            let photo = photoFrame(in: canvas)
            let isEditing = isDraggingPhoto || isZoomingPhoto || isResizingCrop
            ZStack {
                QiShiPaperTextureBackground()
                Image(uiImage: image)
                    .resizable()
                    .frame(width: photo.width, height: photo.height)
                    .position(x: photo.midX, y: photo.midY)
                    .frame(width: canvas.width, height: canvas.height)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(moveGesture(canvas: canvas))
                    .simultaneousGesture(zoomGesture(canvas: canvas))
                    .accessibilityElement()
                    .accessibilityLabel(Text("photoCrop.image"))
                    .accessibilityHint(Text("photoCrop.imageHint"))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: changeZoom(by: 1.25, canvas: canvas)
                        case .decrement: changeZoom(by: 0.8, canvas: canvas)
                        @unknown default: break
                        }
                    }
                    .accessibilityAction(named: Text("photoCrop.moveLeft")) { moveImage(dx: -40, dy: 0, canvas: canvas) }
                    .accessibilityAction(named: Text("photoCrop.moveRight")) { moveImage(dx: 40, dy: 0, canvas: canvas) }
                    .accessibilityAction(named: Text("photoCrop.moveUp")) { moveImage(dx: 0, dy: -40, canvas: canvas) }
                    .accessibilityAction(named: Text("photoCrop.moveDown")) { moveImage(dx: 0, dy: 40, canvas: canvas) }
                    .accessibilityIdentifier("photo-crop-editor")

                if !isEditing {
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: photo.width, height: photo.height)
                        .position(x: photo.midX, y: photo.midY)
                        .frame(width: canvas.width, height: canvas.height)
                        .blur(radius: 10, opaque: true)
                        .clipped()
                        .mask {
                            Path { path in
                                path.addRect(CGRect(origin: .zero, size: canvas))
                                path.addRect(crop)
                            }
                            .fill(style: FillStyle(eoFill: true))
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: canvas))
                    path.addRect(crop)
                }
                .fill(QiShiColor.cameraPreview.opacity(isEditing ? 0.25 : 0.55),
                      style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
                Rectangle()
                    .stroke(QiShiColor.cameraOverlay, lineWidth: QiShiBorder.hairline)
                    .frame(width: crop.width, height: crop.height)
                    .position(x: crop.midX, y: crop.midY)
                    .allowsHitTesting(false)
                ForEach(0..<4, id: \.self) { corner in
                    CropHandle(corner: corner)
                        .position(x: corner % 2 == 0 ? crop.minX + 22 : crop.maxX - 22,
                                  y: corner < 2 ? crop.minY + 22 : crop.maxY - 22)
                        .gesture(resizeGesture(corner, canvas: canvas))
                        .accessibilityLabel(Text(LocalizedStringKey(["photoCrop.corner0", "photoCrop.corner1", "photoCrop.corner2", "photoCrop.corner3"][corner])))
                        .accessibilityIdentifier("photo-crop-handle-\(corner)")
                        .accessibilityAdjustableAction { direction in
                            let delta: CGFloat = direction == .increment ? 20 : -20
                            let translation = CGSize(width: corner % 2 == 0 ? -delta : delta,
                                                     height: corner < 2 ? -delta : delta)
                            cropRect = PhotoCropLayout.resizedRect(cropRect, corner: corner, translation: translation, canvas: canvas)
                        }
                }
                VStack {
                    Text("photoCrop.title")
                        .qiShiTypography(.body)
                        .foregroundStyle(QiShiColor.cameraOverlay)
                        .qiShiShadow(.imageContact)
                        .padding(.top, max(geometry.safeAreaInsets.top, 44) + 20)
                    Spacer()
                    HStack(spacing: QiShiSpacing.regular) {
                        QiShiButton(role: .secondary, action: onCancel) { Text("photoCrop.cancel") }
                            .accessibilityIdentifier("photo-crop-cancel")
                        QiShiButton(isLoading: isProcessing, action: {
                            let rect = PhotoCropLayout.normalizedRect(crop: crop, photo: photo)
                            let visible = CGRect(x: photo.minX + rect.minX * photo.width,
                                                 y: photo.minY + rect.minY * photo.height,
                                                 width: rect.width * photo.width, height: rect.height * photo.height)
                            let previewRect = CGRect(x: visible.minX / canvas.width, y: visible.minY / canvas.height,
                                                     width: visible.width / canvas.width, height: visible.height / canvas.height)
                            onConfirm(rect, previewRect)
                        }) { Text("photoCrop.confirm") }
                            .accessibilityIdentifier("photo-crop-confirm")
                    }
                    .environment(\.colorScheme, .dark)
                    .padding(.horizontal, QiShiSpacing.xLarge)
                    .padding(.bottom, max(geometry.safeAreaInsets.bottom, QiShiSpacing.large) + QiShiSpacing.medium)
                }
                .allowsHitTesting(!isProcessing)
            }
            .frame(width: canvas.width, height: canvas.height)
            .clipped()
            .onAppear { initialize(canvas: canvas) }
        }
    }

    private func photoFrame(in canvas: CGSize) -> CGRect {
        let base = PhotoCropLayout.photoRect(imageSize: image.size, in: canvas, fillsViewport: fillsViewport)
        let size = CGSize(width: base.width * imageScale, height: base.height * imageScale)
        return CGRect(x: (canvas.width - size.width) / 2 + imageOffset.width,
                      y: (canvas.height - size.height) / 2 + imageOffset.height,
                      width: size.width, height: size.height)
    }

    private func initialize(canvas: CGSize) {
        guard cropRect == .zero, canvas.width > 0, canvas.height > 0 else { return }
        let base = PhotoCropLayout.photoRect(imageSize: image.size, in: canvas, fillsViewport: fillsViewport)
        let side = min(canvas.width, canvas.height, base.height)
        cropRect = CGRect(x: (canvas.width - side) / 2, y: (canvas.height - side) / 2, width: side, height: side)
        if let rect = initialRect, let preview = initialPreviewRect,
           let restored = PhotoCropLayout.restoredSelection(rect, preview: preview, imageSize: image.size,
                                                            canvas: canvas, fillsViewport: fillsViewport) {
            cropRect = restored.crop
            imageScale = restored.scale
            imageOffset = restored.offset
            return
        }
        guard let rect = initialRect, rect.width > 0, rect.height > 0 else { return }
        guard base.width > 0, base.height > 0 else { return }
        let maxWidth = max(44, canvas.width)
        let maxHeight = max(44, canvas.height - 240)
        imageScale = max(1, min(side / (rect.width * base.width), side / (rect.height * base.height),
                                maxWidth / (rect.width * base.width), maxHeight / (rect.height * base.height)))
        let width = min(max(44, rect.width * base.width * imageScale), maxWidth)
        let height = min(max(44, rect.height * base.height * imageScale), max(44, canvas.height - 240))
        cropRect = CGRect(x: (canvas.width - width) / 2, y: (canvas.height - height) / 2,
                          width: width, height: height)
        imageOffset = CGSize(width: (0.5 - rect.midX) * base.width * imageScale,
                             height: (0.5 - rect.midY) * base.height * imageScale)
        clampOffset(canvas: canvas)
    }

    private func moveGesture(canvas: CGSize) -> some Gesture {
        DragGesture()
            .updating($isDraggingPhoto) { _, state, _ in state = true }
            .onChanged { value in
                guard !isProcessing else { return }
                imageOffset.width += value.translation.width - lastDrag.width
                imageOffset.height += value.translation.height - lastDrag.height
                lastDrag = value.translation
                clampOffset(canvas: canvas)
            }
            .onEnded { _ in lastDrag = .zero }
    }

    private func zoomGesture(canvas: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($isZoomingPhoto) { _, state, _ in state = true }
            .onChanged { value in
                guard !isProcessing else { return }
                changeZoom(by: value.magnification / lastMagnification, canvas: canvas)
                lastMagnification = value.magnification
            }
            .onEnded { _ in lastMagnification = 1 }
    }

    private func moveImage(dx: CGFloat, dy: CGFloat, canvas: CGSize) {
        guard !isProcessing else { return }
        imageOffset.width += dx
        imageOffset.height += dy
        clampOffset(canvas: canvas)
    }

    private func changeZoom(by factor: CGFloat, canvas: CGSize) {
        guard factor.isFinite, factor > 0 else { return }
        let next = min(max(imageScale * factor, 1), 8)
        let ratio = next / imageScale
        imageOffset.width *= ratio
        imageOffset.height *= ratio
        imageScale = next
        clampOffset(canvas: canvas)
    }

    private func clampOffset(canvas: CGSize) {
        let base = PhotoCropLayout.photoRect(imageSize: image.size, in: canvas, fillsViewport: fillsViewport)
        let maxX = max(0, (base.width * imageScale - canvas.width) / 2)
        let maxY = max(0, (base.height * imageScale - canvas.height) / 2)
        imageOffset.width = min(max(imageOffset.width, -maxX), maxX)
        imageOffset.height = min(max(imageOffset.height, -maxY), maxY)
    }

    private func resizeGesture(_ corner: Int, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isResizingCrop) { _, state, _ in state = true }
            .onChanged { value in
                guard !isProcessing else { return }
                if resizeStart == nil { resizeStart = cropRect }
                guard let start = resizeStart else { return }
                cropRect = PhotoCropLayout.resizedRect(start, corner: corner, translation: value.translation, canvas: canvas)
            }
            .onEnded { _ in resizeStart = nil }
    }

}

enum PhotoCropLayout {
    static func photoRect(imageSize: CGSize, in canvas: CGSize, fillsViewport: Bool) -> CGRect {
        fillsViewport
            ? PhotoCaptureImageLayout.aspectFillRect(imageSize: imageSize, in: canvas)
            : widthFitRect(imageSize: imageSize, in: canvas)
    }

    static func widthFitRect(imageSize: CGSize, in canvas: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, canvas.width > 0, canvas.height > 0 else { return .zero }
        let height = canvas.width * imageSize.height / imageSize.width
        return CGRect(x: 0, y: (canvas.height - height) / 2, width: canvas.width, height: height)
    }

    /// 根据原图选区和上次画布位置恢复构图，避免重新居中改变选区。
    static func restoredSelection(_ rect: CGRect, preview: CGRect, imageSize: CGSize, canvas: CGSize,
                                  fillsViewport: Bool) -> (crop: CGRect, scale: CGFloat, offset: CGSize)? {
        let values = [rect.minX, rect.minY, rect.width, rect.height,
                      preview.minX, preview.minY, preview.width, preview.height,
                      canvas.width, canvas.height]
        guard values.allSatisfy(\.isFinite), rect.width > 0, rect.height > 0,
              preview.width > 0, preview.height > 0, canvas.width > 0, canvas.height > 0,
              rect.minX >= 0, rect.minY >= 0, rect.maxX <= 1, rect.maxY <= 1 else { return nil }
        let base = photoRect(imageSize: imageSize, in: canvas, fillsViewport: fillsViewport)
        guard base.width > 0, base.height > 0 else { return nil }
        let visible = CGRect(x: preview.minX * canvas.width, y: preview.minY * canvas.height,
                             width: preview.width * canvas.width, height: preview.height * canvas.height)
        let scale = min(visible.width / (rect.width * base.width),
                        visible.height / (rect.height * base.height))
        guard scale.isFinite, scale > 0 else { return nil }
        let size = CGSize(width: rect.width * base.width * scale, height: rect.height * base.height * scale)
        let crop = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                          width: size.width, height: size.height)
        let offset = CGSize(width: crop.midX - canvas.width / 2 - (rect.midX - 0.5) * base.width * scale,
                            height: crop.midY - canvas.height / 2 - (rect.midY - 0.5) * base.height * scale)
        return (crop, scale, offset)
    }

    static func resizedRect(_ rect: CGRect, corner: Int, translation: CGSize, canvas: CGSize) -> CGRect {
        let minX: CGFloat = 0
        let maxX = max(44, canvas.width)
        let minY = min(120, max(0, (canvas.height - 44) / 2))
        let maxY = max(minY + 44, canvas.height - minY)
        let left = corner % 2 == 0 ? min(max(minX, rect.minX + translation.width), rect.maxX - 44) : rect.minX
        let right = corner % 2 == 1 ? max(min(maxX, rect.maxX + translation.width), rect.minX + 44) : rect.maxX
        let top = corner < 2 ? min(max(minY, rect.minY + translation.height), rect.maxY - 44) : rect.minY
        let bottom = corner >= 2 ? max(min(maxY, rect.maxY + translation.height), rect.minY + 44) : rect.maxY
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func normalizedRect(crop: CGRect, photo: CGRect) -> CGRect {
        guard photo.width > 0, photo.height > 0 else { return .zero }
        return CGRect(x: (crop.minX - photo.minX) / photo.width,
                      y: (crop.minY - photo.minY) / photo.height,
                      width: crop.width / photo.width, height: crop.height / photo.height)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}

private struct CropHandle: View {
    let corner: Int
    var body: some View {
        Path { path in
            let x: CGFloat = corner % 2 == 0 ? 0 : 44
            let y: CGFloat = corner < 2 ? 0 : 44
            let dx: CGFloat = corner % 2 == 0 ? 18 : -18
            let dy: CGFloat = corner < 2 ? 18 : -18
            path.move(to: CGPoint(x: x, y: y + dy))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + dx, y: y))
        }
        .stroke(QiShiColor.cameraOverlay, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        .frame(width: 44, height: 44)
        .frame(width: 72, height: 72)
        .contentShape(Rectangle())
    }
}
