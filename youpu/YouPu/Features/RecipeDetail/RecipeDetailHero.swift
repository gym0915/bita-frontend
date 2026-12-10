/**
 * [INPUT]: 依赖食谱有效盘面 ID、盘面目录、器皿样式和设计系统。
 * [OUTPUT]: 提供详情顶部菜盘舞台和滚动度量。
 * [POS]: 实拍图缺失时使用与正式卡相同的盘面。保留下拉微放与摆盘按钮。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

enum RecipeDetailHeroMetrics {
    static let pullScaleDivisor: CGFloat = 900
    static let maxPullScaleDelta: CGFloat = 0.10
    static let pullRotationPerPoint: Double = 0.035
    static let maxPullRotationDegrees: Double = 4.5
    static let maxRetreatScaleDelta: CGFloat = 0.08
    static let maxRetreatOpacityDelta: Double = 0.65
    static let maxRetreatBlurRadius: CGFloat = 10
    static let navRevealStartY: CGFloat = 28
    static let navRevealEndY: CGFloat = -12

    static func heroHeight(viewportSize: CGSize, safeAreaInsets: EdgeInsets, pageTopInset: CGFloat) -> CGFloat {
        let fullHeight = viewportSize.height + safeAreaInsets.top + safeAreaInsets.bottom
        let imageSize = FoodImageSize.xLarge.dimensions(
            in: CGSize(width: viewportSize.width, height: fullHeight)
        ).width
        return pageTopInset + QiShiDetailHeroLayout.imageNavigationGap
            + imageSize * QiShiDetailHeroLayout.imageVisibleRatio + QiShiDetailHeroLayout.overlap
    }

    static func pullScale(overscroll: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion, overscroll > 0 else { return 1 }
        return 1 + min(overscroll / pullScaleDivisor, maxPullScaleDelta)
    }

    static func pullRotationDegrees(overscroll: CGFloat, reduceMotion: Bool) -> Double {
        guard !reduceMotion, overscroll > 0 else { return 0 }
        return -min(Double(overscroll) * pullRotationPerPoint, maxPullRotationDegrees)
    }

    static func retreatProgress(scrollDown: CGFloat, heroHeight: CGFloat) -> CGFloat {
        min(max(scrollDown / max(heroHeight, 1), 0), 1)
    }

    static func navigationRevealProgress(titleMinY: CGFloat) -> CGFloat {
        let span = max(1, navRevealStartY - navRevealEndY)
        return min(max((navRevealStartY - titleMinY) / span, 0), 1)
    }

    static func hexColor(_ hex: String?) -> Color? {
        guard let hex else { return nil }
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

struct RecipeDetailHeroStage: View {
    let recipe: Recipe
    let vesselTheme: VesselTemplate.ThemeColor?
    let viewportSize: CGSize
    let safeAreaInsets: EdgeInsets
    let pageTopInset: CGFloat
    let rawScrollOffset: CGFloat
    let photoLanding: PhotoLanding?
    @ObservedObject var imageHandoff: PhotoImageHandoff
    let onStartPlating: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let fullHeight = viewportSize.height + safeAreaInsets.top + safeAreaInsets.bottom
        let availableSize = CGSize(width: viewportSize.width, height: fullHeight)
        let imageSize = FoodImageSize.xLarge.dimensions(in: availableSize).width
        let imageTop = pageTopInset + QiShiDetailHeroLayout.imageNavigationGap
        let height = RecipeDetailHeroMetrics.heroHeight(
            viewportSize: viewportSize,
            safeAreaInsets: safeAreaInsets,
            pageTopInset: pageTopInset
        )

        let scrollDown = max(0, rawScrollOffset)
        let pullDown = max(0, -rawScrollOffset)
        let motionOffset = reduceMotion ? 0 : min(scrollDown, fullHeight * QiShiDetailHeroLayout.viewportRatio)
        let retreat = RecipeDetailHeroMetrics.retreatProgress(scrollDown: scrollDown, heroHeight: height)
        let pullScale = RecipeDetailHeroMetrics.pullScale(overscroll: pullDown, reduceMotion: reduceMotion)
        let pullRotation = RecipeDetailHeroMetrics.pullRotationDegrees(overscroll: pullDown, reduceMotion: reduceMotion)
        let retreatScale: CGFloat = reduceMotion ? 1 : (1 - retreat * RecipeDetailHeroMetrics.maxRetreatScaleDelta)
        let dishScale = pullScale * retreatScale
        let dishRotation = Double(motionOffset * QiShiDetailHeroLayout.rotationPerPoint) + pullRotation
        let dishOffsetY = imageTop
            + motionOffset * QiShiDetailHeroLayout.parallaxRatio
            - (reduceMotion ? 0 : pullDown * 0.12)
        let glowColor = RecipeDetailHeroMetrics.hexColor(vesselTheme?.light) ?? QiShiColor.surfaceSubtle
        let platingVisibility = max(0, 1 - Double(retreat) * 1.8)

        ZStack(alignment: .top) {
            ambientVesselGlow(
                color: glowColor,
                imageSize: imageSize,
                height: height,
                pullScale: pullScale,
                retreat: retreat
            )

            // 盘底柔影将漂浮的瓷盘锚定在暖纸舞台上，下拉放大时阴影轻微扩散。
            Ellipse()
                .fill(QiShiColor.shadowPrimary.opacity(0.14 * (1 - Double(retreat) * 0.7)))
                .frame(width: imageSize * 0.48 * pullScale, height: imageSize * 0.065)
                .blur(radius: imageSize * 0.045 * pullScale)
                .offset(y: dishOffsetY + imageSize * 0.90)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            FoodImageView(size: .xLarge, available: availableSize) {
                dishArtwork(imageSize: imageSize)
            }
            .opacity(imageHandoff.isActive ? 0 : (1 - Double(retreat) * RecipeDetailHeroMetrics.maxRetreatOpacityDelta))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                imageHandoff.destination = $0
            }
            .scaleEffect(dishScale)
            .rotationEffect(.degrees(dishRotation))
            .offset(y: dishOffsetY)
        }
        .frame(width: viewportSize.width, height: height)
        .blur(radius: reduceMotion ? 0 : retreat * RecipeDetailHeroMetrics.maxRetreatBlurRadius)
        .overlay(alignment: .bottomTrailing) {
            if recipe.platableAnalysis?.isPlatable == true {
                QiShiIconButton(icon: .palette, role: .navigation, action: onStartPlating)
                    .accessibilityLabel("recipeDetail.platable.result")
                    .accessibilityIdentifier("recipe-detail-platable-button")
                    .padding(.trailing, QiShiDetailHeroLayout.platingButtonTrailingInset)
                    .padding(.bottom, QiShiDetailHeroLayout.overlap + QiShiSpacing.small)
                    .offset(y: motionOffset * QiShiDetailHeroLayout.parallaxRatio)
                    .opacity(platingVisibility)
                    .allowsHitTesting(platingVisibility > 0.25)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(
            recipe.imagePath?.isEmpty == false
                ? "recipe-detail-saved-photo" : "recipe-detail-hero"
        )
    }

    private func ambientVesselGlow(
        color: Color,
        imageSize: CGFloat,
        height: CGFloat,
        pullScale: CGFloat,
        retreat: CGFloat
    ) -> some View {
        let radius = imageSize * QiShiDetailHeroLayout.glowRadiusFraction * pullScale
        return RadialGradient(
            stops: [
                .init(color: color.opacity(0.62), location: 0),
                .init(color: color.opacity(0.28), location: 0.52),
                .init(color: color.opacity(0), location: 1)
            ],
            center: UnitPoint(
                x: QiShiDetailHeroLayout.glowCenterX,
                y: QiShiDetailHeroLayout.glowCenterY
            ),
            startRadius: 8,
            endRadius: max(1, radius)
        )
        .frame(width: viewportSize.width, height: height + QiShiSpacing.screen)
        .opacity(max(0, 1 - Double(retreat) * 0.85))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func dishArtwork(imageSize: CGFloat) -> some View {
        if let photoLanding {
            ZStack {
                Image(uiImage: photoLanding.subject)
                    .resizable()
                    .scaledToFit()
                    .opacity(photoLanding.styled ? 0 : 1)
                if let sticker = photoLanding.sticker {
                    Image(uiImage: sticker)
                        .resizable()
                        .scaledToFit()
                        .opacity(photoLanding.styled ? 1 : 0)
                }
            }
            .frame(width: imageSize, height: imageSize)
            .accessibilityIdentifier(photoLanding.styled
                ? "recipe-detail-sticker-styled" : "recipe-detail-subject-landing")
        } else {
            Group {
                if recipe.imagePath?.isEmpty == false {
                    LocalImageView(
                        imagePath: recipe.imagePath,
                        placeholderImageName: RecipeOrganizingPlateCatalog.assetName(for: recipe.effectivePlateID),
                        showsPlaceholderBackground: false,
                        fitsTransparentImage: true,
                        showsTransparentImageShadow: false,
                        maxPixelDimension: 1200
                    )
                } else {
                    RecipeEmptyPlateArtworkView(recipeID: recipe.effectivePlateID, showsAwaitingTag: false)
                }
            }
            .frame(width: imageSize, height: imageSize)
            .id(recipe.imagePath)
            .transition(.opacity)
            .animation(
                reduceMotion ? nil : .easeOut(duration: QiShiMotion.transitionDuration),
                value: recipe.imagePath
            )
        }
    }
}
