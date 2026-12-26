/**
 * [INPUT]: 依赖 SwiftUI、Recipe 领域模型、本地食谱图片元数据、设计系统令牌与 RecipeArtworkView。
 * [OUTPUT]: 提供食谱库视口裁剪瀑布流容器 RecipeLibraryMasonry、纯几何布局引擎 RecipeMasonryLayout 及卡片子视图。
 * [POS]: 从 RecipeLibraryView 抽离瀑布流排版与卡片渲染，保持主视图聚焦搜索与分类控制。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 固定全量布局尺寸，只创建视口与前后一屏内的卡片，避免懒列估算高度改变滚动位置。
struct RecipeLibraryMasonry: View {
    let recipes: [Recipe]
    let allRecipes: [Recipe]
    let width: CGFloat
    let viewportHeight: CGFloat
    let usesSingleColumn: Bool
    let onOpenRecipe: (UUID) -> Void

    @ScaledMetric(relativeTo: .headline) private var titleLineHeight = QiShiTypography.recipeCardTitleLineHeight
    @ScaledMetric(relativeTo: .caption) private var metadataLineHeight = QiShiTypography.metadataLineHeight
    @State private var aspectRatios: [String: CGFloat] = [:]
    @State private var viewportTop: CGFloat = 0

    private var paths: [String] {
        Array(Set(recipes.compactMap(\.imagePath).filter { !$0.isEmpty })).sorted()
    }

    var body: some View {
        Group {
            if paths.allSatisfy({ aspectRatios[$0] != nil }) {
                let layout = RecipeMasonryLayout(
                    recipes: recipes, width: width, columns: usesSingleColumn ? 1 : 2,
                    aspectRatios: aspectRatios, titleHeight: titleLineHeight, metadataHeight: metadataLineHeight
                )
                let visible = layout.visibleItems(top: viewportTop, height: viewportHeight)
                ZStack(alignment: .topLeading) {
                    ForEach(visible) { item in
                        let recipe = recipes[item.index]
                        RecipeLibraryCard(
                            recipe: recipe,
                            index: allRecipes.firstIndex(where: { $0.id == recipe.id }) ?? item.index,
                            action: { onOpenRecipe(recipe.id) },
                            layoutAspectRatio: item.aspectRatio, imageWidth: item.frame.width
                        )
                        .frame(width: item.frame.width, height: item.frame.height, alignment: .top)
                        .offset(x: item.frame.minX, y: item.frame.minY)
                    }
                }
                .frame(width: width, height: layout.height, alignment: .topLeading)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    // 每半屏更新一次预加载窗口，避免每个滚动像素都重建卡片树。
                    let step = max(1, viewportHeight / 2)
                    return floor(-geometry.frame(in: .scrollView(axis: .vertical)).minY / step) * step
                } action: { viewportTop = $0 }
            } else {
                ProgressView()
                    .frame(width: width, height: viewportHeight)
            }
        }
        .task(id: paths) {
            let requestedPaths = paths.filter { aspectRatios[$0] == nil }
            guard !requestedPaths.isEmpty else { return }
            let directory = RecipeImageReference.defaultDirectory
            let result = await Task.detached(priority: .userInitiated) {
                RecipeImageMetadata.aspectRatios(paths: requestedPaths, directory: directory)
            }.value
            guard !Task.isCancelled else { return }
            for path in requestedPaths {
                aspectRatios[path] = result[path] ?? 1
            }
        }
    }
}

/// 图片尺寸与文字行高决定绝对位置，滚动和图片读取都不参与布局计算。
struct RecipeMasonryLayout {
    struct Item: Identifiable {
        let id: UUID
        let index: Int
        let aspectRatio: CGFloat
        let frame: CGRect
    }

    let items: [Item]
    let height: CGFloat

    init(recipes: [Recipe], width: CGFloat, columns: Int, aspectRatios: [String: CGFloat],
         titleHeight: CGFloat, metadataHeight: CGFloat) {
        let count = max(1, columns)
        let gap = QiShiSpacing.medium
        let columnWidth = max(0, (width - CGFloat(count - 1) * gap) / CGFloat(count))
        let verticalGap = count == 1 ? QiShiSpacing.large : QiShiSpacing.xLarge
        var bottoms = Array(repeating: CGFloat.zero, count: count)
        var result: [Item] = []
        for (index, recipe) in recipes.enumerated() {
            // 延续首页左右交替顺序；列高不同仍保留瀑布流的视觉语义。
            let column = index % count
            let value = recipe.imagePath.flatMap { aspectRatios[$0] } ?? 1
            let ratio = value.isFinite && value > 0 ? value : 1
            let cardHeight = columnWidth / ratio + QiShiSpacing.large + QiShiSpacing.small
                + max(titleHeight, metadataHeight)
            let frame = CGRect(x: CGFloat(column) * (columnWidth + gap), y: bottoms[column],
                               width: columnWidth, height: cardHeight)
            result.append(Item(id: recipe.id, index: index, aspectRatio: ratio, frame: frame))
            bottoms[column] = frame.maxY + verticalGap
        }
        items = result
        height = result.isEmpty ? 0 : max(0, (bottoms.max() ?? 0) - verticalGap)
    }

    func visibleItems(top: CGFloat, height: CGFloat) -> [Item] {
        let viewportHeight = max(1, height)
        let lower = top - viewportHeight
        let upper = top + viewportHeight * 2
        return items.filter { $0.frame.maxY >= lower && $0.frame.minY <= upper }
    }
}

private struct RecipeLibraryCard: View {
    let recipe: Recipe
    let index: Int
    let action: () -> Void
    var layoutAspectRatio: CGFloat? = nil
    let imageWidth: CGFloat

    @ScaledMetric(relativeTo: .headline) private var titleLineHeight = QiShiTypography.recipeCardTitleLineHeight
    @ScaledMetric(relativeTo: .caption) private var metadataLineHeight = QiShiTypography.metadataLineHeight
    private let masonryArtworkScale: CGFloat = 0.95

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                FoodImageView(size: .small, available: CGSize(width: imageWidth, height: 0),
                              aspectRatio: layoutAspectRatio ?? 1) {
                    RecipeArtworkView(recipe: recipe, variant: .card, layoutAspectRatio: layoutAspectRatio)
                }
                    .scaleEffect(masonryArtworkScale)
                    .qiShiHomeCardGroundShadow()
                    .padding(.bottom, QiShiSpacing.large)
                    .accessibilityHidden(true)

                HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.xSmall) {
                    Text(verbatim: String(format: "%02d", index + 1))
                        .qiShiTypography(.metadata)
                        .foregroundStyle(QiShiColor.textSecondary)
                        // 补偿等宽数字与菜名衬线字体的字形顶部差异。
                        .offset(y: -QiShiSpacing.xxSmall)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                        Text(cardTitle)
                            .qiShiTypography(.recipeCardTitle)
                            .lineLimit(1)
                            .frame(height: titleLineHeight, alignment: .top)
                            .accessibilityIdentifier("home-recipe-title-\(index)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("recipeLibrary.card.hint")
        .accessibilityIdentifier("recipe-library-card-\(recipe.id.uuidString)")
    }

    private var accessibilityLabel: String { recipe.name }

    private var cardTitle: String {
        String(recipe.name.prefix(6))
    }
}
