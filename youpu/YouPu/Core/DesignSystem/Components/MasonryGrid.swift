/**
 * [INPUT]: 读取数据标识、估算高度、卡片实测高度和滚动视口。
 * [OUTPUT]: 提供 QiShiMasonryLayout 和 QiShiMasonryGrid。
 * [POS]: 设计系统计算列坐标，页面提供滚动容器和卡片。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct QiShiMasonryLayout<ID: Hashable>: Equatable {
    struct Entry: Equatable {
        let id: ID
        let height: CGFloat
    }

    struct Item: Identifiable, Equatable {
        let id: ID
        let index: Int
        let column: Int
        let frame: CGRect
    }

    let columnWidth: CGFloat
    let items: [Item]
    let height: CGFloat
    let columnAssignments: [ID: Int]

    static func columnWidth(width: CGFloat, count: Int, spacing: CGFloat) -> CGFloat {
        let safeCount = max(1, count)
        let safeWidth = width.isFinite ? max(0, width) : 0
        let safeSpacing = spacing.isFinite ? max(0, spacing) : 0
        return max(0, (safeWidth - CGFloat(safeCount - 1) * safeSpacing) / CGFloat(safeCount))
    }

    init(entries: [Entry], width: CGFloat, columns: Int, columnSpacing: CGFloat,
         rowSpacing: CGFloat, preservedColumns: [ID: Int] = [:]) {
        let count = max(1, columns)
        let safeColumnSpacing = columnSpacing.isFinite ? max(0, columnSpacing) : 0
        let safeRowSpacing = rowSpacing.isFinite ? max(0, rowSpacing) : 0
        columnWidth = Self.columnWidth(width: width, count: count, spacing: safeColumnSpacing)
        var bottoms = Array(repeating: CGFloat.zero, count: count)
        var occupied = Array(repeating: false, count: count)
        var items: [Item] = []
        var assignments: [ID: Int] = [:]
        for (index, entry) in entries.enumerated() {
            let column: Int
            if let saved = preservedColumns[entry.id], bottoms.indices.contains(saved) {
                column = saved
            } else {
                let shortest = bottoms.min() ?? 0
                column = bottoms.firstIndex { $0 <= shortest + 0.5 } ?? 0
            }
            let safeHeight = entry.height.isFinite ? max(0, entry.height) : 0
            let frame = CGRect(x: CGFloat(column) * (columnWidth + safeColumnSpacing),
                               y: bottoms[column] + (occupied[column] ? safeRowSpacing : 0),
                               width: columnWidth, height: safeHeight)
            items.append(Item(id: entry.id, index: index, column: column, frame: frame))
            assignments[entry.id] = column
            bottoms[column] = frame.maxY
            occupied[column] = true
        }
        self.items = items
        columnAssignments = assignments
        height = bottoms.max() ?? 0
    }

    func visibleItems(top: CGFloat, height viewportHeight: CGFloat, overscan: CGFloat = 1,
                      pinnedIDs: Set<ID> = []) -> [Item] {
        let safeTop = top.isFinite ? top : 0
        let safeViewportHeight = viewportHeight.isFinite ? max(0, viewportHeight) : 0
        let safeOverscan = overscan.isFinite ? max(0, overscan) : 0
        let buffer = safeViewportHeight * safeOverscan
        return items.filter {
            pinnedIDs.contains($0.id) || ($0.frame.maxY >= safeTop - buffer &&
                $0.frame.minY <= safeTop + safeViewportHeight + buffer)
        }
    }
}

private struct MasonryMetrics: Equatable {
    let width: CGFloat
    let type: DynamicTypeSize

    func matches(_ other: Self) -> Bool {
        type == other.type && abs(width - other.width) <= 0.5
    }
}

private struct MasonryMeasurement: Equatable {
    let metrics: MasonryMetrics
    let resolvedHeight: CGFloat
    let actualHeight: CGFloat
}

private struct MasonryColumnHistory<ID: Hashable>: Equatable {
    var count = 0
    var ids: [ID] = []
    var assignments: [ID: Int] = [:]
}

struct QiShiMasonryGrid<Data: RandomAccessCollection, ID: Hashable, Content: View>: View {
    let data: Data
    let id: KeyPath<Data.Element, ID>
    let availableWidth: CGFloat
    let viewportHeight: CGFloat
    var columns: Int = 2
    var collapsesToSingleColumnForAccessibility = true
    var columnSpacing: CGFloat = QiShiSpacing.medium
    var rowSpacing: CGFloat = QiShiSpacing.regular
    var pinnedIDs: Set<ID> = []
    var onReachEnd: (() -> Void)? = nil
    let estimatedHeight: (Data.Element, CGFloat) -> CGFloat
    @ViewBuilder let content: (Data.Element, Int, CGFloat) -> Content

    @Environment(\.dynamicTypeSize) private var type
    @State private var metrics: MasonryMetrics?
    @State private var heights: [ID: CGFloat] = [:]
    @State private var history = MasonryColumnHistory<ID>()

    var body: some View {
        let count = collapsesToSingleColumnForAccessibility && type.isAccessibilitySize ? 1 : max(1, columns)
        let width = QiShiMasonryLayout<ID>.columnWidth(width: availableWidth, count: count, spacing: columnSpacing)
        let current = MasonryMetrics(width: width, type: type)
        let valid = metrics?.matches(current) == true
        let entries = data.map { element in
            let key = element[keyPath: id]
            let h = (valid ? heights[key] : nil) ?? estimatedHeight(element, width)
            return QiShiMasonryLayout<ID>.Entry(id: key, height: h.isFinite && h > 0 ? h : 1)
        }
        let ids = entries.map(\.id)
        let preserve = history.count == count && ids.starts(with: history.ids)
        let layout = QiShiMasonryLayout(entries: entries, width: availableWidth, columns: count,
                                        columnSpacing: columnSpacing, rowSpacing: rowSpacing,
                                        preservedColumns: preserve ? history.assignments : [:])
        let next = MasonryColumnHistory(count: count, ids: ids, assignments: layout.columnAssignments)
        MasonryWindow(layout: layout, width: max(0, availableWidth), viewportHeight: viewportHeight,
                      pinnedIDs: pinnedIDs, onReachEnd: onReachEnd) { item in
            let element = data[data.index(data.startIndex, offsetBy: item.index)]
            let resolved = item.frame.height
            content(element, item.index, width)
                .frame(width: width, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: MasonryMeasurement.self) { geometry in
                    MasonryMeasurement(metrics: current, resolvedHeight: resolved, actualHeight: geometry.size.height)
                } action: { sample in
                    let measured = sample.actualHeight
                    guard measured.isFinite, measured > 0, abs(measured - sample.resolvedHeight) > 1 else { return }
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        resetMetricsIfNeeded(current)
                        if history != next { history = next }
                        heights[item.id] = measured
                    }
                }
        }
        .onChange(of: current, initial: true) { _, value in resetMetricsIfNeeded(value) }
        .onChange(of: next, initial: true) { _, value in
            history = value
            heights = heights.filter { value.assignments[$0.key] != nil }
        }
    }

    private func resetMetricsIfNeeded(_ current: MasonryMetrics) {
        guard metrics?.matches(current) != true else { return }
        heights.removeAll()
        metrics = current
    }
}

private struct MasonryWindow<ID: Hashable, Cell: View>: View {
    let layout: QiShiMasonryLayout<ID>
    let width: CGFloat
    let viewportHeight: CGFloat
    let pinnedIDs: Set<ID>
    let onReachEnd: (() -> Void)?
    @ViewBuilder let cell: (QiShiMasonryLayout<ID>.Item) -> Cell
    @State private var top: CGFloat = 0
    @State private var notifiedLastID: ID?

    var body: some View {
        let step = max(1, viewportHeight / 2)
        let items = layout.visibleItems(top: top, height: viewportHeight, pinnedIDs: pinnedIDs)
        let last = layout.items.last
        let lastInWindow = last.map {
            $0.frame.minY <= top + viewportHeight * 2 && $0.frame.maxY >= top - viewportHeight
        } ?? false
        let nearEnd = viewportHeight > 0 && (top + viewportHeight * 1.5 >= layout.height || lastInWindow)
        ZStack(alignment: .topLeading) {
            ForEach(items) { item in
                cell(item)
                    .accessibilitySortPriority(-Double(item.index))
                    .offset(x: item.frame.minX, y: item.frame.minY)
            }
        }
        .frame(width: width, height: layout.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .onGeometryChange(for: CGFloat.self) { geometry in
            floor(-geometry.frame(in: .scrollView(axis: .vertical)).minY / step) * step
        } action: { top = $0 }
        .onChange(of: last?.id, initial: true) { _, lastID in
            notifiedLastID = nil
            notifyIfNeeded(nearEnd, lastID: lastID)
        }
        .onChange(of: nearEnd) { _, ready in
            if ready {
                notifyIfNeeded(true, lastID: last?.id)
            } else {
                notifiedLastID = nil
            }
        }
    }

    private func notifyIfNeeded(_ ready: Bool, lastID: ID?) {
        guard ready, let lastID, let onReachEnd, notifiedLastID != lastID else { return }
        notifiedLastID = lastID
        onReachEnd()
    }
}
