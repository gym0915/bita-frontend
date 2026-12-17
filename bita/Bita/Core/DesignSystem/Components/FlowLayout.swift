/**
 * [INPUT]: 依赖 SwiftUI Layout。
 * [OUTPUT]: 提供 QiShiFlowLayout。
 * [POS]: 按可用宽度排列并换行子视图。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 通用水平流式换行布局；限制单项宽度以支持长标签与辅助大字号内部换行。
struct QiShiFlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        arrange(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let result = arrange(
            proposal: ProposedViewSize(width: bounds.width, height: proposal.height),
            subviews: subviews
        )
        for (index, point) in result.points.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                proposal: ProposedViewSize(result.sizes[index])
            )
        }
    }

    private func arrange(
        proposal: ProposedViewSize,
        subviews: Subviews
    ) -> (size: CGSize, points: [CGPoint], sizes: [CGSize]) {
        let maxWidth = proposal.width ?? .infinity
        var points: [CGPoint] = []
        var sizes: [CGSize] = []
        var cursor = CGPoint.zero
        var rowHeight: CGFloat = 0

        for subview in subviews {
            // 限制单个标签宽度，让长标签和辅助大字号在标签内部换行。
            let size = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            sizes.append(size)
            if cursor.x > 0, cursor.x + size.width > maxWidth {
                cursor.x = 0
                cursor.y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(cursor)
            cursor.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return (CGSize(width: proposal.width ?? cursor.x, height: cursor.y + rowHeight), points, sizes)
    }
}
