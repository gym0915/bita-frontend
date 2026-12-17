import SwiftUI
import UIKit

/// 固定点击时的几何位置，滚动与后续布局变化不改变本次飞行终点。
struct RecipeCookingFlight: Identifiable {
    let id = UUID()
    let source: CGRect
    let target: CGRect
    let imagePath: String?
    let placeholderImageName: String
    let previousCount: Int

    var size: CGFloat { max(source.width, source.height) * 0.675 }
}

struct RecipeCookingFlightOverlay: View {
    let flight: RecipeCookingFlight
    let onArrival: () -> Void

    @State private var image: UIImage?
    @State private var isReady = false
    @State private var isTravelling = false

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(flight.placeholderImageName).resizable().scaledToFill()
                }
            }
            .frame(width: flight.size, height: flight.size)
            .clipShape(Circle())
            .qiShiShadow(.imageSoft)
            .opacity(isReady ? (isTravelling ? 0 : 1) : 0)
            .animation(
                .linear(duration: QiShiMotion.cookingFlightFadeDuration)
                    .delay(QiShiMotion.cookingFlightDuration - QiShiMotion.cookingFlightFadeDuration),
                value: isTravelling
            )
            .scaleEffect(isTravelling ? 0.12 : 1)
            .position(
                x: (isTravelling ? flight.target.midX : flight.source.midX) - origin.x,
                y: (isTravelling ? flight.target.midY : flight.source.midY) - origin.y
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            if let path = flight.imagePath {
                // 文件读取、解码与缩略图准备都在后台完成，动画逐帧只改变变换属性。
                image = await Task.detached(priority: .userInitiated) {
                    UIImage(contentsOfFile: RecipeImageReference.url(for: path).path)?
                        .preparingThumbnail(of: CGSize(width: 240, height: 240))
                }.value
            }
            guard !Task.isCancelled else { return }
            isReady = true
            withAnimation(QiShiMotion.cookingFlight, completionCriteria: .removed) {
                isTravelling = true
            } completion: {
                onArrival()
            }
        }
    }
}
