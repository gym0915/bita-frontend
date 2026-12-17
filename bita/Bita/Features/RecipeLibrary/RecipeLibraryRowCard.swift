/**
 * [INPUT]: 依赖食谱快照、可见区域和展示图下载回调。
 * [OUTPUT]: 提供食谱库列表卡片和可见卡片的按需加载。
 * [POS]: 卡片进入视口时请求展示图，退出视口时取消任务。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct RecipeLibraryRowCard: View {
    let recipe: Recipe
    let index: Int
    let isInCookingList: Bool
    let isSectionActive: Bool
    let mediaRefresh: Int
    let loadDisplay: (Bool) async -> Void
    let onDisplayLoadFailure: () -> Void
    let action: () -> Void
    let onToggleCookingList: () -> Void
    @State private var isVisible = false
    @State private var visibleRefresh = 0
    @State private var handledRefresh = 0
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var metadataTags: [String] {
        [
            RecipeDisplayFormat.totalTime(recipe.time, locale: locale),
            recipe.difficulty
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    }

    private struct DisplayRequest: Equatable {
        let assetID: UUID?
        let isVisible: Bool
        let refresh: Int
    }

    private var displayRequest: DisplayRequest {
        let source = ServerRecipeMapper.displaySource(for: recipe)
        return DisplayRequest(
            assetID: source == .edible ? nil : recipe.syncedImages.first { $0.role == source?.rawValue }?.assetId,
            isVisible: isSectionActive && isVisible,
            refresh: visibleRefresh
        )
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: action) {
                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                    RecipeArtworkView(recipe: recipe, variant: .card, retryLoad: visibleRefresh) {
                            if isSectionActive && isVisible { onDisplayLoadFailure() }
                        }
                        .frame(width: 136, height: 136)
                        .padding(.leading, -8)
                        .padding(.top, -44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                        Text(recipe.name)
                            .qiShiTypography(.recipeCardTitle)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .accessibilityIdentifier("home-recipe-title-\(index)")
                        if !metadataTags.isEmpty {
                            QiShiFlowLayout(spacing: QiShiSpacing.xxSmall + 2) {
                                ForEach(Array(metadataTags.enumerated()), id: \.offset) { _, value in
                                    Text(verbatim: value)
                                        .qiShiTypography(.caption, lineSpacing: 0)
                                        .foregroundStyle(QiShiColor.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.horizontal, QiShiSpacing.xSmall + 2)
                                        .padding(.vertical, QiShiSpacing.xxSmall)
                                        .background(QiShiColor.surfaceSubtle, in: Capsule())
                                }
                            }
                        }
                        Spacer(minLength: 36)
                    }
                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(recipe.name)
            .accessibilityValue(Text(verbatim: metadataTags.joined(separator: ", ")))
            .accessibilityHint("recipeLibrary.card.hint")
            .accessibilityIdentifier("recipe-library-card-\(recipe.id.uuidString)")

            Button(action: onToggleCookingList) {
                HStack(spacing: QiShiSpacing.xxSmall) {
                    QiShiIconView(
                        icon: isInCookingList ? .minus : .plus,
                        size: 12,
                        isDecorative: true,
                        tint: isInCookingList ? QiShiColor.iconSecondary : QiShiColor.textInverse
                    )
                    Text(LocalizedStringKey(isInCookingList
                        ? "recipeLibrary.cookingList.added"
                        : "recipeLibrary.cookingList.add"))
                        .qiShiTypography(.caption, lineSpacing: 0)
                        .fontWeight(.medium)
                        .foregroundStyle(isInCookingList ? QiShiColor.textSecondary : QiShiColor.textInverse)
                }
                .padding(.horizontal, QiShiSpacing.small)
                .frame(height: 30)
                .background(
                    isInCookingList
                        ? QiShiColor.surfaceSubtle.opacity(0.75)
                        : QiShiColor.brandPrimary,
                    in: Capsule()
                )
                .overlay {
                    if isInCookingList {
                        Capsule().strokeBorder(
                            QiShiColor.borderSubtle,
                            lineWidth: QiShiBorder.hairline
                        )
                    }
                }
                .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: isInCookingList)
                .frame(minHeight: 44, alignment: .bottom)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(LocalizedStringKey(isInCookingList
                ? "cookingList.remove"
                : "icon.addToCookingList.label")))
            .accessibilityIdentifier("recipe-library-cooking-list-\(recipe.id.uuidString)")
        }
        .padding(.horizontal, QiShiSpacing.medium)
        .padding(.top, QiShiSpacing.medium)
        .padding(.bottom, QiShiSpacing.small + 2)
        .background {
            let cardShape = RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
            cardShape
                .fill(QiShiColor.surfaceRaised)
                .overlay {
                    cardShape.strokeBorder(QiShiColor.borderSubtle.opacity(0.55), lineWidth: QiShiBorder.hairline)
                }
                .qiShiShadow(.surfaceFloating)
        }
        .padding(.top, 24)
        .onScrollVisibilityChange(threshold: 0.01) { isVisible = $0 }
        .onChange(of: mediaRefresh) { _, refresh in
            if isSectionActive && isVisible { visibleRefresh = refresh }
        }
        .task(id: displayRequest) {
            let request = displayRequest
            guard request.isVisible, request.assetID != nil else { return }
            let retryFailed = request.refresh != handledRefresh
            handledRefresh = request.refresh
            await loadDisplay(retryFailed)
        }
    }
}
