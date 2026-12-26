/**
 * [INPUT]: 使用 AppMasonryLayout 的布局结果。
 * [OUTPUT]: 验证列归属、视口裁剪和边界尺寸。
 * [POS]: AppIntegrationTests 检查设计系统的纯布局契约。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import Bita

struct AppMasonryLayoutTests {
    private typealias Layout = AppMasonryLayout<Int>

    private func layout(_ heights: [CGFloat], width: CGFloat = 208, columns: Int = 2,
                        saved: [Int: Int] = [:]) -> Layout {
        Layout(entries: heights.enumerated().map { Layout.Entry(id: $0.offset, height: $0.element) },
               width: width, columns: columns, columnSpacing: 8, rowSpacing: 10, preservedColumns: saved)
    }

    @Test func shortestColumnAndLeftTie() {
        let grid = layout([100, 20, 30, 30, 40])
        #expect(grid.items.map(\.column) == [0, 1, 1, 1, 0])
        #expect(grid.items.map(\.frame.minY) == [0, 0, 30, 70, 110])
        #expect(grid.columnWidth == 100)
        #expect(grid.items[1].frame.minX == 108)
        #expect(grid.height == 150)
        #expect(layout([100.5, 100, 20]).items.last?.column == 0)
    }

    @Test func correctedHeightKeepsColumns() {
        let original = layout([100, 20, 30, 30])
        let corrected = layout([100, 200, 30, 30], saved: original.columnAssignments)
        #expect(corrected.columnAssignments == original.columnAssignments)
        #expect(corrected.items[0].frame == original.items[0].frame)
        #expect(corrected.items.map(\.frame.minY) == [0, 0, 210, 250])
    }

    @Test func appendUsesCorrectedColumnBottoms() {
        let original = layout([100, 20, 30])
        let next = layout([100, 200, 30, 30], saved: original.columnAssignments)
        #expect(next.items.map(\.column) == [0, 1, 1, 0])
        #expect(next.items[3].frame.minY == 110)
    }

    @Test func pinsOffscreenCardInDataOrder() {
        let grid = layout(Array(repeating: 100, count: 100))
        let visible = grid.visibleItems(top: 330, height: 110, pinnedIDs: [0, 99, 999])
        #expect(visible.map(\.index) == [0] + Array(4...11) + [99])
    }

    @Test func emptyNarrowAndSingleColumn() {
        #expect(layout([]).height == 0)
        #expect(layout([20, 40], width: -1).columnWidth == 0)
        let single = layout([10, 20, 30], columns: 1, saved: [1: 5])
        #expect(single.items.map(\.column) == [0, 0, 0])
        #expect(single.items.map(\.frame.minY) == [0, 20, 50])
        #expect(single.columnWidth == 208)
        #expect(single.height == 80)
    }

    @Test func sanitizesNonFiniteAndNegativeInputs() {
        let invalid = Layout(
            entries: [
                Layout.Entry(id: 0, height: .nan),
                Layout.Entry(id: 1, height: .infinity),
                Layout.Entry(id: 2, height: -20),
                Layout.Entry(id: 3, height: 40)
            ],
            width: 200, columns: 2, columnSpacing: -8, rowSpacing: -10
        )
        #expect(invalid.columnWidth == 100)
        #expect(invalid.height == 40)
        #expect(invalid.items.allSatisfy {
            $0.frame.minX.isFinite && $0.frame.minY.isFinite &&
            $0.frame.width.isFinite && $0.frame.height.isFinite &&
            $0.frame.minX >= 0 && $0.frame.minY >= 0 && $0.frame.height >= 0
        })
        #expect(Layout(entries: [Layout.Entry(id: 0, height: 30)], width: .nan, columns: 2,
                       columnSpacing: 8, rowSpacing: 10).columnWidth == 0)
        let grid = layout([50, 60, 70])
        let clamped = grid.visibleItems(top: 0, height: -100, overscan: -2, pinnedIDs: [2])
        #expect(clamped.map(\.id) == [0, 1, 2])
    }
}
