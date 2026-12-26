/**
 * [INPUT]: 依赖 MealBalanceSummary、MealBalanceGroup、QiShiColor 与 SwiftUI/UIKit 触觉与弹簧动效能力。
 * [OUTPUT]: 提供 MealIndexTabsView（洞洞墙右上角顶边垂挂的 8 条手账彩纸索引贴，支持切日波浪翻页、新类解锁过冲、同类轻呼吸、轻点/下拉阻尼呼出统计页、按住横向拨动速览与拖拽礼貌退让）。
 * [POS]: 贴合洞洞墙顶部右上角作为营养统计 Sheet 的实体手账拉手入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct MealIndexTabsView: View {
    let summary: MealBalanceSummary
    let dateKey: String
    var isReceding: Bool = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // =========================================================================
    // 布局与物理常量
    // =========================================================================

    private let orderedGroups = MealBalanceGroup.rainbowOrderedCases
    private let tabWidth: CGFloat = 19
    private let tabSpacing: CGFloat = 4
    private let unlitHeight: CGFloat = 8
    private let litHeight: CGFloat = 18
    private let pullThreshold: CGFloat = 44

    private var stripWidth: CGFloat {
        CGFloat(orderedGroups.count) * tabWidth + CGFloat(orderedGroups.count - 1) * tabSpacing
    }

    // =========================================================================
    // 交互与动效状态
    // =========================================================================

    private enum GestureMode {
        case idle
        case pull
        case scrub
    }

    @State private var gestureMode: GestureMode = .idle
    @State private var pullOffset: CGFloat = 0
    @State private var thresholdReached = false
    @State private var scrubIndex: Int?
    @State private var tapNudge = false

    // 切日波浪（展示高度与点亮态的逐条 stagger 驱动）
    @State private var displayedLitGroups: Set<MealBalanceGroup> = []
    @State private var pulseExtra: [MealBalanceGroup: CGFloat] = [:]
    @State private var previousDateKey: String = ""
    @State private var previousCounts: [MealBalanceGroup: Int] = [:]

    // 礼貌退让延迟恢复任务
    @State private var effectiveReceding = false
    @State private var recedeTask: Task<Void, Never>?

    private var currentCounts: [MealBalanceGroup: Int] {
        var map: [MealBalanceGroup: Int] = [:]
        for stat in summary.coveredGroups {
            map[stat.group] = stat.uniqueIngredientCount
        }
        return map
    }

    var body: some View {
        let counts = currentCounts

        VStack(alignment: .trailing, spacing: 6) {
            HStack(alignment: .top, spacing: tabSpacing) {
                ForEach(Array(orderedGroups.enumerated()), id: \.element.id) { index, group in
                    let isLit = displayedLitGroups.contains(group)
                    let isScrubbed = scrubIndex == index
                    let isNeighbor = scrubIndex.map { abs($0 - index) == 1 } ?? false
                    let baseHeight = isLit ? litHeight : unlitHeight
                    let extraHeight = tabExtraHeight(
                        for: group,
                        isLit: isLit,
                        isScrubbed: isScrubbed,
                        isNeighbor: isNeighbor
                    )

                    washiIndexTab(
                        group: group,
                        isLit: isLit,
                        isScrubbed: isScrubbed,
                        height: max(6, baseHeight + extraHeight)
                    )
                }
            }
            .frame(width: stripWidth, alignment: .top)

            // 下拉抽拉提示胶囊
            if pullOffset > 14 {
                pullHintCapsule
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
            } else if let idx = scrubIndex, orderedGroups.indices.contains(idx) {
                scrubPreviewCapsule(for: orderedGroups[idx], count: counts[orderedGroups[idx]] ?? 0)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 16)
        .frame(minHeight: 46, alignment: .topTrailing)
        .contentShape(Rectangle())
        .opacity(effectiveReceding ? 0.5 : 1)
        .offset(y: effectiveReceding ? -4 : 0)
        .animation(
            reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84),
            value: effectiveReceding
        )
        .highPriorityGesture(indexTabGesture)
        .padding(.trailing, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("查看营养统计")
        .accessibilityValue("已点亮 \(summary.coveredGroupCount) 类，共 \(summary.uniqueIngredientCount) 种食材")
        .accessibilityHint("轻点或向下拉展开今日与本周营养统计")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("meal-archive-rainbow-sticker")
        .onAppear {
            syncInitialState()
        }
        .onChange(of: dateKey) { _, newKey in
            handleDateChange(to: newKey)
        }
        .onChange(of: currentCounts) { _, newCounts in
            handleCountsChange(newCounts)
        }
        .onChange(of: isReceding) { _, receding in
            handleRecedingChange(receding)
        }
        .onDisappear {
            recedeTask?.cancel()
        }
    }

    // =========================================================================
    // 单条手账和纸索引贴
    // =========================================================================

    private func washiIndexTab(
        group: MealBalanceGroup,
        isLit: Bool,
        isScrubbed: Bool,
        height: CGFloat
    ) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: 5,
            bottomTrailingRadius: 5,
            topTrailingRadius: 0,
            style: .continuous
        )

        return ZStack {
            if isLit {
                shape
                    .fill(group.paletteColor)
                    .overlay {
                        // 和纸表面斜向极轻纸质微光
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.24),
                                    Color.white.opacity(0.03),
                                    QiShiColor.brandPrimary.opacity(0.06)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                    .overlay {
                        shape.stroke(Color.white.opacity(0.32), lineWidth: 0.5)
                    }
                    .shadow(
                        color: QiShiColor.shadowPrimary.opacity(isScrubbed ? 0.14 : 0.08),
                        radius: isScrubbed ? 5 : 2.5,
                        x: 0,
                        y: isScrubbed ? 2.5 : 1.2
                    )
            } else {
                // 未点亮：半透明硫酸纸质感
                shape
                    .fill(QiShiColor.surfaceCanvas.opacity(0.84))
                    .overlay {
                        shape.stroke(QiShiColor.borderSubtle.opacity(0.95), lineWidth: 0.6)
                    }
            }
        }
        .frame(width: tabWidth, height: height)
    }

    private func tabExtraHeight(
        for group: MealBalanceGroup,
        isLit: Bool,
        isScrubbed: Bool,
        isNeighbor: Bool
    ) -> CGFloat {
        let pulse = pulseExtra[group] ?? 0
        if isScrubbed {
            return 14 + pulse
        }
        if isNeighbor {
            return 4 + pulse
        }
        if tapNudge {
            return 6 + pulse
        }
        if pullOffset > 0 {
            return pullOffset * (isLit ? 0.85 : 0.45) + pulse
        }
        return pulse
    }

    // =========================================================================
    // 浮层胶囊（下拉提示 & 拨动速览）
    // =========================================================================

    private var pullHintCapsule: some View {
        let progress = min(1, max(0, (pullOffset - 14) / 16))
        return Text(thresholdReached ? "松手展开统计" : "继续下拉")
            .font(QiShiTypography.microLabel(size: 10, weight: .medium))
            .foregroundStyle(QiShiColor.brandPrimary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(QiShiColor.surfaceRaised.opacity(0.96), in: Capsule())
            .overlay {
                Capsule().stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
            }
            .shadow(color: QiShiColor.shadowPrimary.opacity(0.08), radius: 5, x: 0, y: 2)
            .opacity(progress)
            .allowsHitTesting(false)
    }

    private func scrubPreviewCapsule(for group: MealBalanceGroup, count: Int) -> some View {
        let isLit = count > 0
        return HStack(spacing: 5) {
            Circle()
                .fill(isLit ? group.paletteColor : QiShiColor.borderSubtle)
                .frame(width: 7, height: 7)
            Text(isLit ? "\(group.shortTitle) \(count)" : "\(group.shortTitle) · 未遇")
                .font(QiShiTypography.microLabel(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(QiShiColor.textPrimary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(QiShiColor.surfaceRaised.opacity(0.96), in: Capsule())
        .overlay {
            Capsule().stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
        }
        .shadow(color: QiShiColor.shadowPrimary.opacity(0.09), radius: 6, x: 0, y: 2)
        .allowsHitTesting(false)
    }

    // =========================================================================
    // 触控手势：轻点预备 / 下拉阻尼抽拉 / 横向拨动速览
    // =========================================================================

    private var indexTabGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                let distance = hypot(dx, dy)

                if gestureMode == .idle, distance > 6 {
                    if dy > 0, abs(dy) >= abs(dx) {
                        gestureMode = .pull
                    } else if abs(dx) > abs(dy) {
                        gestureMode = .scrub
                    }
                }

                switch gestureMode {
                case .idle:
                    break
                case .pull:
                    let rawDown = max(0, dy)
                    let damped: CGFloat = rawDown <= pullThreshold
                        ? rawDown * 0.72
                        : pullThreshold * 0.72 + (rawDown - pullThreshold) * 0.25
                    let nextOffset = min(58, damped)
                    let crossed = rawDown >= pullThreshold

                    if crossed != thresholdReached {
                        thresholdReached = crossed
                        if crossed {
                            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.5)
                        }
                    }
                    withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.20, dampingFraction: 0.88)) {
                        pullOffset = nextOffset
                        scrubIndex = nil
                    }
                case .scrub:
                    let resolved = tabIndex(atLocalX: value.location.x - 6)
                    if resolved != scrubIndex {
                        if resolved != nil {
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                        withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.80)) {
                            scrubIndex = resolved
                            pullOffset = 0
                            thresholdReached = false
                        }
                    }
                }
            }
            .onEnded { value in
                let distance = hypot(value.translation.width, value.translation.height)
                let mode = gestureMode
                let shouldOpenFromPull = mode == .pull && thresholdReached

                gestureMode = .idle
                withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.86)) {
                    pullOffset = 0
                    thresholdReached = false
                    scrubIndex = nil
                }

                if shouldOpenFromPull {
                    action()
                } else if mode == .idle && distance <= 8 {
                    triggerTapOpen()
                }
            }
    }

    private func tabIndex(atLocalX x: CGFloat) -> Int? {
        guard x >= -10, x <= stripWidth + 10 else { return nil }
        let step = tabWidth + tabSpacing
        let raw = Int(floor(max(0, x) / step))
        return max(0, min(orderedGroups.count - 1, raw))
    }

    private func triggerTapOpen() {
        guard !reduceMotion else {
            action()
            return
        }
        withAnimation(.spring(response: 0.18, dampingFraction: 0.82)) {
            tapNudge = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(85))
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                tapNudge = false
            }
            action()
        }
    }

    // =========================================================================
    // 状态同步：切日波浪、新类贴签过冲、同类轻呼吸、礼貌退让
    // =========================================================================

    private func syncInitialState() {
        let counts = currentCounts
        previousDateKey = dateKey
        previousCounts = counts
        displayedLitGroups = Set(counts.keys)
        effectiveReceding = isReceding
    }

    private func handleDateChange(to newKey: String) {
        let counts = currentCounts
        let targetLit = Set(counts.keys)
        previousDateKey = newKey
        previousCounts = counts
        pulseExtra.removeAll()

        if reduceMotion {
            displayedLitGroups = targetLit
            return
        }

        // 从左到右按 26ms stagger 依次伸缩，呈现手账波浪翻页感（无触觉避免吵闹）
        for (index, group) in orderedGroups.enumerated() {
            let shouldLit = targetLit.contains(group)
            let delay = Double(index) * 0.026
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82).delay(delay)) {
                if shouldLit {
                    displayedLitGroups.insert(group)
                } else {
                    displayedLitGroups.remove(group)
                }
            }
        }
    }

    private func handleCountsChange(_ newCounts: [MealBalanceGroup: Int]) {
        guard previousDateKey == dateKey else {
            previousDateKey = dateKey
            previousCounts = newCounts
            displayedLitGroups = Set(newCounts.keys)
            return
        }

        let oldCounts = previousCounts
        previousCounts = newCounts

        let newlyUnlocked = orderedGroups.filter { (oldCounts[$0] ?? 0) == 0 && (newCounts[$0] ?? 0) > 0 }
        let incremented = orderedGroups.filter {
            let old = oldCounts[$0] ?? 0
            let now = newCounts[$0] ?? 0
            return old > 0 && now > old
        }
        let removed = orderedGroups.filter { (oldCounts[$0] ?? 0) > 0 && (newCounts[$0] ?? 0) == 0 }

        if !removed.isEmpty {
            withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82)) {
                for group in removed {
                    displayedLitGroups.remove(group)
                }
            }
        }

        if reduceMotion {
            displayedLitGroups = Set(newCounts.keys)
            return
        }

        // 解锁全新大类：停顿 150ms 后过冲 +5.5pt 贴签并伴随柔和 .soft 触觉
        if !newlyUnlocked.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                for (offset, group) in newlyUnlocked.enumerated() {
                    if offset > 0 {
                        try? await Task.sleep(for: .milliseconds(45))
                    }
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) {
                        displayedLitGroups.insert(group)
                        pulseExtra[group] = 5.5
                    }
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6)
                    try? await Task.sleep(for: .milliseconds(210))
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                        pulseExtra[group] = 0
                    }
                }
            }
        }

        // 重复同类食材：原地轻轻向下“呼吸” 3.5pt 再缩回
        if !incremented.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                    for group in incremented {
                        pulseExtra[group] = 3.5
                    }
                }
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                    for group in incremented {
                        pulseExtra[group] = 0
                    }
                }
            }
        }
    }

    private func handleRecedingChange(_ receding: Bool) {
        recedeTask?.cancel()
        if receding {
            effectiveReceding = true
        } else {
            recedeTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                effectiveReceding = false
            }
        }
    }
}
