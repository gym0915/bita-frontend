/**
 * [INPUT]: 依赖 SwiftUI、UIKit、MealPhoto、PhotoLanding、MediaDownloadCoordinator 与设计系统组件。
 * [OUTPUT]: 提供食记洞洞墙贴纸图像视图 MealArchivePhotoArtworkView、名称贴纸 MealNameSticker 与长按拖动手势 MealStickerPress。
 * [POS]: 从 MealArchiveView 抽离贴纸图形渲染与 UIKit 手势桥接，保持主视图聚焦洞洞墙排版与交互状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

/// 食记洞洞墙单张贴纸的盘图/原图/落地转场渲染器。
struct MealArchivePhotoArtworkView: View {
    let photo: MealPhoto
    let landing: PhotoLanding?
    let landingNamespace: Namespace.ID?
    let isCapturePresented: Bool
    let mediaDownload: MediaDownloadCoordinator?
    let platedRetry: Int
    let reduceMotion: Bool
    let onSettleEntrance: (UUID) -> Void
    let onEnqueueSticker: (UUID) -> Void

    static func aspectRatio(for photo: MealPhoto, landing: PhotoLanding?) -> CGFloat {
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

    var body: some View {
        let ratio = Self.aspectRatio(for: photo, landing: landing)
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
            .aspectRatio(ratio, contentMode: .fit)
            .onAppear { onSettleEntrance(photo.id) }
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
                                onReady: { onEnqueueSticker(photo.id) },
                                onLoadFailure: { onEnqueueSticker(photo.id) })
                .aspectRatio(photo.platedArtwork == nil ? ratio : 1, contentMode: .fit)
        } else {
            Group {
                if photo.image.size == .zero,
                   let asset = photo.displayAssetID,
                   mediaDownload?.downloadState(for: asset) == .unavailable {
                    RecipeEmptyPlateArtworkView(recipeID: photo.id, showsAwaitingTag: false)
                        .onAppear { onEnqueueSticker(photo.id) }
                } else if photo.image.size == .zero, let asset = photo.displayAssetID,
                          let state = mediaDownload?.downloadState(for: asset),
                          state == .loading || (state == .idle && !photo.isDisplayLocalReady) {
                    Color.clear
                } else if photo.image.size == .zero {
                    QiShiIconView(icon: .photo, size: QiShiIconSize.large, isDecorative: false, tint: QiShiColor.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 88)
                        .onAppear { onEnqueueSticker(photo.id) }
                } else {
                    Image(uiImage: photo.image)
                        .resizable()
                        .scaledToFit()
                        .onAppear { onEnqueueSticker(photo.id) }
                        .frame(maxWidth: .infinity)
                }
            }
            .id(photo.imageVersion)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: QiShiMotion.transitionDuration), value: photo.imageVersion)
        }
    }
}

/// 贴纸底部白色模切菜名标签。
struct MealNameSticker: View {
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

/// 洞洞墙贴纸长按浮起与拖动 UIKit 手势桥接器。
struct MealStickerPress: UIGestureRecognizerRepresentable {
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
