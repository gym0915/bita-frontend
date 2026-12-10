/**
 * [INPUT]: 依赖食谱盘面、场景状态和 SwiftUI。
 * [OUTPUT]: 提供完成轻提示的显示条件和顶部胶囊。
 * [POS]: 显示刚完成的食谱。盘面取自食谱已保存的盘面 ID。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct RecipeCompletionToastView: View {
    let recipe: Recipe
    let onOpen: () -> Void
    let onDismiss: () -> Void

    static func shouldShow(scenePhase: ScenePhase, isCapturing: Bool) -> Bool {
        scenePhase == .active && !isCapturing
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: QiShiSpacing.small) {
                Image(RecipeOrganizingPlateCatalog.assetName(for: recipe.effectivePlateID))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                let format = QiShiFormat.localizedString("recipeGeneration.toast.completed", locale: locale)
                Text(String(format: format, locale: locale, recipe.name))
                    .font(.subheadline)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                HStack(spacing: QiShiSpacing.xxSmall) {
                    Text("recipeGeneration.toast.view")
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(QiShiColor.brandPrimary)
                .fixedSize()
            }
            .padding(.horizontal, QiShiSpacing.regular)
            .padding(.vertical, QiShiSpacing.small)
            .frame(minHeight: QiShiTouchTarget.minimum)
            .background(QiShiColor.surfaceRaised, in: Capsule())
            .overlay {
                Capsule().strokeBorder(QiShiColor.borderSubtle.opacity(0.6), lineWidth: 0.5)
            }
            .contentShape(Capsule())
            .qiShiShadow(.surfaceFloating)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(DragGesture().onEnded { value in
            if value.translation.height < -20 { onDismiss() }
        })
        .accessibilityIdentifier("recipe-completion-toast")
    }

    @Environment(\.locale) private var locale
}
