/**
 * [INPUT]: 依赖 SwiftUI、食记分析文案和 设计系统。
 * [OUTPUT]: 提供食记分析的加载骨架和失败重试卡。
 * [POS]: 食记详情在分析期间显示骨架，失败时转发重试操作。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 营养分析失败态卡片：与营养汇总卡、骨架卡共用同一圆角浮卡位，保持极简文案与克制次级玻璃重试按钮。
struct MealAnalysisRetryCard: View {
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: AppSpacing.regular) {
            AppIconView(icon: .warning, size: 18, isDecorative: true, tint: AppColor.iconSecondary)
                .frame(width: 40, height: 40)
                .background(AppColor.surfaceSubtle, in: Circle())

            Text("mealDetail.analysisRetryMessage")
                .appTypography(.callout)
                .foregroundStyle(AppColor.textSecondary)
                .multilineTextAlignment(.center)

            AppButton(role: .secondary, background: .glass, fillsWidth: false, action: onRetry) {
                HStack(spacing: AppSpacing.xSmall) {
                    AppIconView(icon: .retry, size: AppIconSize.small, isDecorative: true, tint: AppColor.iconPrimary)
                    Text("mealEdit.retry")
                }
            }
            .accessibilityIdentifier("meal-detail-retry")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.xLarge)
        .padding(.horizontal, AppSpacing.large)
        .background(AppColor.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .strokeBorder(AppColor.borderSubtle.opacity(0.55), lineWidth: AppBorder.hairline)
        }
        .appShadow(.surfaceFloating)
    }
}

struct MealAnalysisSkeletonView: View {
    var body: some View {
        AppSkeletonSweep { progress in
            VStack(alignment: .leading, spacing: AppSpacing.large) {
                nutritionCard(progress: progress)
            }
        }
    }

    private func nutritionCard(progress: CGFloat?) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: AppSpacing.regular) {
                HStack(alignment: .center, spacing: AppSpacing.small) {
                    skeletonBar(width: 138, height: 22, emphasized: true)
                    Spacer(minLength: AppSpacing.small)
                    skeletonBar(width: 66, height: 15)
                }
                HStack(alignment: .top, spacing: AppSpacing.small) {
                    ForEach(0..<4, id: \.self) { index in
                        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                            skeletonBar(width: index == 2 ? 40 : 32, height: 11)
                            skeletonBar(width: 48, height: 15, emphasized: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(AppSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(AppColor.borderSubtle.opacity(0.45))
                .frame(height: AppBorder.hairline)
                .padding(.horizontal, AppSpacing.regular)

            VStack(alignment: .leading, spacing: AppSpacing.regular) {
                foodSkeletonRow(titleWidth: 116, energyWidth: 54, showsNutrients: true)
                foodSkeletonRow(titleWidth: 88, energyWidth: 48, showsNutrients: false)
            }
            .padding(AppSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appSkeletonShimmer(progress: progress)
        .background(AppColor.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .strokeBorder(AppColor.borderSubtle.opacity(0.55), lineWidth: AppBorder.hairline)
        }
        .appShadow(.surfaceFloating)
    }

    private func foodSkeletonRow(titleWidth: CGFloat, energyWidth: CGFloat, showsNutrients: Bool) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            HStack(spacing: AppSpacing.xSmall) {
                Circle()
                    .fill(AppColor.surfaceSubtle)
                    .frame(width: 18, height: 18)
                skeletonBar(width: titleWidth, height: 16, emphasized: true)
                Spacer(minLength: AppSpacing.small)
                skeletonBar(width: energyWidth, height: 13)
            }
            if showsNutrients {
                HStack(alignment: .top, spacing: AppSpacing.small) {
                    ForEach(0..<4, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                            skeletonBar(width: 28, height: 10)
                            skeletonBar(width: 38, height: 13)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func skeletonBar(width: CGFloat? = nil, height: CGFloat, emphasized: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
            .fill(emphasized ? AppColor.borderSubtle.opacity(0.68) : AppColor.surfaceSubtle)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}
