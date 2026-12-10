/**
 * [INPUT]: 依赖 SwiftUI、食记分析文案和 QiShi 设计系统。
 * [OUTPUT]: 提供食记分析的加载骨架和失败重试卡。
 * [POS]: 食记详情在分析期间显示骨架，失败时转发重试操作。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 营养分析失败态卡片：与营养汇总卡、骨架卡共用同一圆角浮卡位，保持极简文案与克制次级玻璃重试按钮。
struct MealAnalysisRetryCard: View {
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: QiShiSpacing.regular) {
            QiShiIconView(icon: .warning, size: 18, isDecorative: true, tint: QiShiColor.iconSecondary)
                .frame(width: 40, height: 40)
                .background(QiShiColor.surfaceSubtle, in: Circle())

            Text("mealDetail.analysisRetryMessage")
                .qiShiTypography(.callout)
                .foregroundStyle(QiShiColor.textSecondary)
                .multilineTextAlignment(.center)

            QiShiButton(role: .secondary, background: .glass, fillsWidth: false, action: onRetry) {
                HStack(spacing: QiShiSpacing.xSmall) {
                    QiShiIconView(icon: .retry, size: QiShiIconSize.small, isDecorative: true, tint: QiShiColor.iconPrimary)
                    Text("mealEdit.retry")
                }
            }
            .accessibilityIdentifier("meal-detail-retry")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, QiShiSpacing.xLarge)
        .padding(.horizontal, QiShiSpacing.large)
        .background(QiShiColor.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
                .strokeBorder(QiShiColor.borderSubtle.opacity(0.55), lineWidth: QiShiBorder.hairline)
        }
        .qiShiShadow(.surfaceFloating)
    }
}

struct MealAnalysisSkeletonView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()

    private enum Style {
        static let cycleDuration: TimeInterval = 1.85
        static let sweepDuration: TimeInterval = 1.35
        static let frameInterval: TimeInterval = 1.0 / 30.0
    }

    private var isAnimating: Bool {
        !reduceMotion && scenePhase == .active
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: Style.frameInterval, paused: !isAnimating)) { context in
            let progress = sweepProgress(at: context.date)
            VStack(alignment: .leading, spacing: QiShiSpacing.large) {
                nutritionCard(progress: progress)
                summaryCard(progress: progress)
            }
        }
    }

    private func nutritionCard(progress: CGFloat?) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
                HStack(alignment: .center, spacing: QiShiSpacing.small) {
                    skeletonBar(width: 138, height: 22, emphasized: true)
                    Spacer(minLength: QiShiSpacing.small)
                    skeletonBar(width: 66, height: 15)
                }
                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                    ForEach(0..<4, id: \.self) { index in
                        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                            skeletonBar(width: index == 2 ? 40 : 32, height: 11)
                            skeletonBar(width: 48, height: 15, emphasized: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(QiShiSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(QiShiColor.borderSubtle.opacity(0.45))
                .frame(height: QiShiBorder.hairline)
                .padding(.horizontal, QiShiSpacing.regular)

            VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
                foodSkeletonRow(titleWidth: 116, energyWidth: 54, showsNutrients: true)
                foodSkeletonRow(titleWidth: 88, energyWidth: 48, showsNutrients: false)
            }
            .padding(QiShiSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(VelvetSkeletonShimmer(progress: progress))
        .background(QiShiColor.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
                .strokeBorder(QiShiColor.borderSubtle.opacity(0.55), lineWidth: QiShiBorder.hairline)
        }
        .qiShiShadow(.surfaceFloating)
    }

    private func foodSkeletonRow(titleWidth: CGFloat, energyWidth: CGFloat, showsNutrients: Bool) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            HStack(spacing: QiShiSpacing.xSmall) {
                Circle()
                    .fill(QiShiColor.surfaceSubtle)
                    .frame(width: 18, height: 18)
                skeletonBar(width: titleWidth, height: 16, emphasized: true)
                Spacer(minLength: QiShiSpacing.small)
                skeletonBar(width: energyWidth, height: 13)
            }
            if showsNutrients {
                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                    ForEach(0..<4, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                            skeletonBar(width: 28, height: 10)
                            skeletonBar(width: 38, height: 13)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func summaryCard(progress: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            skeletonBar(height: 14)
            skeletonBar(height: 14)
                .padding(.trailing, QiShiSpacing.large)
            skeletonBar(width: 168, height: 14)
        }
        .padding(QiShiSpacing.regular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(VelvetSkeletonShimmer(progress: progress))
        .background(QiShiColor.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
                .strokeBorder(QiShiColor.borderSubtle.opacity(0.55), lineWidth: QiShiBorder.hairline)
        }
        .qiShiShadow(.surfaceFloating)
    }

    private func skeletonBar(width: CGFloat? = nil, height: CGFloat, emphasized: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
            .fill(emphasized ? QiShiColor.borderSubtle.opacity(0.68) : QiShiColor.surfaceSubtle)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    private func sweepProgress(at date: Date) -> CGFloat? {
        guard isAnimating else { return nil }
        let elapsed = max(0, date.timeIntervalSince(startedAt))
        let phase = elapsed.truncatingRemainder(dividingBy: Style.cycleDuration)
        guard phase <= Style.sweepDuration else { return nil }
        let t = phase / Style.sweepDuration
        // 五次平滑缓动，让丝绒暖光起落自然无机械感。
        let eased = t * t * t * (t * (t * 6 - 15) + 10)
        return CGFloat(eased)
    }
}

/// 仅对骨架条自身生效的 45° 暖象牙丝绒扫光，纯白卡片背景保持绝对洁净。
private struct VelvetSkeletonShimmer: ViewModifier {
    let progress: CGFloat?

    func body(content: Content) -> some View {
        content.overlay {
            if let progress {
                GeometryReader { geometry in
                    let span = geometry.size.width + geometry.size.height
                    let bandWidth = max(120, geometry.size.width * 0.52)
                    let offset = -bandWidth + (span + bandWidth * 2) * progress

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: QiShiColor.brandPrimary.opacity(0.055), location: 0.25),
                            .init(color: Color(.sRGB, red: 1.00, green: 0.988, blue: 0.960, opacity: 0.88), location: 0.50),
                            .init(color: QiShiColor.brandPrimary.opacity(0.045), location: 0.75),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: bandWidth, height: span)
                    .rotationEffect(.degrees(22))
                    .offset(x: offset - geometry.size.height * 0.25, y: -geometry.size.height * 0.25)
                }
                .mask { content }
                .allowsHitTesting(false)
            }
        }
    }
}
