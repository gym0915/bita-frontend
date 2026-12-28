/**
 * [INPUT]: 依赖 AppConfirmSheet、AppSession 和营养估算本地化文案。
 * [OUTPUT]: 提供食记营养免责声明入口与三条估算说明。
 * [POS]: MealDetailView 在食物列表底部展示此入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct MealNutritionEstimateInfoSheet: View {
    @Environment(AppSession.self) private var session: AppSession?
    @State private var presented = false
    @State private var contentHeight: CGFloat = 240

    var body: some View {
        Button {
            session?.emitFeedback(.selection)
            presented = true
        } label: {
            HStack(spacing: AppSpacing.xxSmall) {
                Text("mealDetail.nutritionEstimateDisclaimer")
                    .appTypography(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "info.circle")
                    .font(AppTypography.symbolFont(13))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(AppColor.textMuted)
            .frame(maxWidth: .infinity, minHeight: AppTouchTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DisclaimerStyle())
        .accessibilityIdentifier(MealDetailView.nutritionDisclaimerAccessibilityIdentifier)
        .accessibilityHint("mealDetail.nutritionEstimateInfo.hint")
        .sheet(isPresented: $presented) {
            AppConfirmSheet(title: "mealDetail.nutritionEstimateInfo.title",
                            primaryTitle: "mealDetail.nutritionEstimateInfo.done",
                            primaryBackground: .brand, primaryAction: {}) {
                ScrollView {
                    VStack(alignment: .leading, spacing: AppSpacing.small) {
                        item(1, "mealDetail.nutritionEstimateInfo.energy")
                        item(2, "mealDetail.nutritionEstimateInfo.portions")
                        item(3, "mealDetail.nutritionEstimateInfo.reference")
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0.rounded(.up) }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight, 360))
            }
        }
    }

    private func item(_ number: Int, _ key: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.small) {
            Text(verbatim: String(number))
                .font(AppTypography.microLabel(weight: .semibold))
                .foregroundStyle(AppColor.brandPrimary)
                .frame(width: AppIconSize.regular, height: AppIconSize.regular)
                .background(AppColor.surfaceSubtle, in: Circle())
            Text(key)
                .appTypography(.callout, lineSpacing: AppSpacing.xxSmall)
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DisclaimerStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
