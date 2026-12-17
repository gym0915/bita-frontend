/**
 * [INPUT]: 依赖 MealBalanceSummary 与 QiShiDesign 令牌。
 * [OUTPUT]: 提供 MealBalanceSwatchPill（食记顶部瓷釉叠色浮岛胶囊）、CeramicSwatchBead 与 MealBalanceSheetView（今日/本周饮食色谱详情 Sheet）。
 * [POS]: 食记页顶部饮食色谱入口及详情弹窗，遵循零焦虑「做加法不做打卡」设计原则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 瓷釉微光色珠（白边 + 顶部高光 + 柔影，与食记白边贴纸保持视觉同构）。
struct CeramicSwatchBead: View {
    let color: Color
    var size: CGFloat = 16
    var borderWidth: CGFloat = 1.8

    var body: some View {
        ZStack {
            Circle()
                .fill(color)

            // 底部微暗收口，增强瓷釉立体圆润感
            Circle()
                .fill(
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.14)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // 顶部月牙瓷釉高光
            Ellipse()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.62), Color.white.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: size * 0.64, height: size * 0.44)
                .offset(y: -size * 0.16)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle()
                .stroke(QiShiColor.surfaceRaised, lineWidth: borderWidth)
        }
        .shadow(color: QiShiColor.shadowPrimary.opacity(0.16), radius: 2.5, x: 0, y: 1.5)
    }
}

/// 叠色瓷釉色珠队列（新类别以弹簧动画自然并入）。
struct CeramicSwatchStack: View {
    let groups: [MealBalanceGroup]
    var beadSize: CGFloat = 16
    var overlap: CGFloat = -4.5
    var borderWidth: CGFloat = 1.8

    var body: some View {
        HStack(spacing: overlap) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                CeramicSwatchBead(
                    color: group.paletteColor,
                    size: beadSize,
                    borderWidth: borderWidth
                )
                .zIndex(Double(groups.count - index))
                .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.36, bounce: 0.28), value: groups)
    }
}

/// 食记页顶部居中浮岛胶囊（Ceramic Swatch Pill），空白日由调用方隐藏。
struct MealBalanceSwatchPill: View {
    let selectedDate: Date
    let summary: MealBalanceSummary
    let action: () -> Void

    private var datePrefix: String {
        Calendar.autoupdatingCurrent.isDateInToday(selectedDate) ? "今日" : "当日"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                CeramicSwatchStack(
                    groups: summary.coveredGroups.map(\.group),
                    beadSize: 16,
                    overlap: -4.5,
                    borderWidth: 1.8
                )

                HStack(spacing: 3) {
                    (
                        Text("\(datePrefix) ")
                        + Text("\(summary.coveredGroupCount)").fontWeight(.semibold).foregroundStyle(QiShiColor.textPrimary)
                        + Text(" 类 · ")
                        + Text("\(summary.uniqueIngredientCount)").fontWeight(.semibold).foregroundStyle(QiShiColor.textPrimary)
                        + Text(" 种食材")
                    )
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(QiShiColor.textSecondary)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(QiShiColor.textMuted)
                }
            }
            .padding(.leading, 9)
            .padding(.trailing, 13)
            .padding(.vertical, 7)
            .background(QiShiColor.surfaceRaised, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
            }
            .shadow(color: QiShiColor.shadowPrimary.opacity(0.06), radius: 12, x: 0, y: 4)
            .shadow(color: QiShiColor.shadowPrimary.opacity(0.04), radius: 2, x: 0, y: 1)
            .contentShape(Capsule())
        }
        .buttonStyle(CeramicPillPressStyle())
        .accessibilityLabel("\(datePrefix) \(summary.coveredGroupCount) 类，\(summary.uniqueIngredientCount) 种食材，点击查看详情")
        .accessibilityIdentifier("meal-archive-balance-pill")
    }
}

private struct CeramicPillPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.22, bounce: 0.25), value: configuration.isPressed)
    }
}

struct MealBalanceSheetView: View {
    enum Scope: String, CaseIterable, Identifiable {
        case day = "今日"
        case week = "本周"
        var id: String { rawValue }
    }

    let selectedDate: Date
    let dailySummary: MealBalanceSummary
    let loadWeeklySummary: () -> MealBalanceSummary

    @State private var scope: Scope = .day
    @State private var weeklySummary: MealBalanceSummary?
    @State private var expandedGroups: Set<MealBalanceGroup> = []

    private var activeSummary: MealBalanceSummary {
        switch scope {
        case .day: dailySummary
        case .week: weeklySummary ?? dailySummary
        }
    }

    private var scopeTitlePrefix: String {
        switch scope {
        case .day:
            Calendar.autoupdatingCurrent.isDateInToday(selectedDate) ? "今日" : "当日"
        case .week:
            "本周"
        }
    }

    private var navigationDateTitle: String {
        let calendar = Calendar.autoupdatingCurrent
        switch scope {
        case .day:
            return Self.monthDayFormatter.string(from: selectedDate)
        case .week:
            let dates = WeeklyCalendarDates(calendar: calendar)
            let start = dates.week(selectedDate)
            let end = dates.adding(6, to: start)
            return "\(Self.monthDayFormatter.string(from: start)) – \(Self.monthDayFormatter.string(from: end))"
        }
    }

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: QiShiSpacing.medium) {
                    scopePicker
                        .padding(.top, QiShiSpacing.xSmall)

                    summaryHeaderCard

                    if !activeSummary.coveredGroups.isEmpty {
                        coveredGroupsSection
                    }

                    if !activeSummary.bonusStats.isEmpty {
                        bonusSection
                    }

                    if !activeSummary.missingGroups.isEmpty && !activeSummary.isEmpty {
                        missingHintSection
                    }
                }
                .padding(.horizontal, QiShiSpacing.medium)
                .padding(.bottom, QiShiSpacing.xLarge)
            }
            .scrollIndicators(.hidden)
            .background(QiShiPaperTextureBackground())
            .navigationTitle(navigationDateTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: scope) { _, newScope in
            if newScope == .week && weeklySummary == nil {
                weeklySummary = loadWeeklySummary()
            }
        }
        .accessibilityIdentifier("meal-balance-sheet")
    }

    // MARK: - 顶部范围切换

    private var scopePicker: some View {
        HStack(spacing: 4) {
            ForEach(Scope.allCases) { item in
                let isSelected = scope == item
                Button {
                    withAnimation(.spring(duration: 0.32, bounce: 0.25)) {
                        scope = item
                    }
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? QiShiColor.textInverse : QiShiColor.textSecondary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background {
                            if isSelected {
                                Capsule().fill(QiShiColor.brandPrimary)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(QiShiColor.surfaceSubtle, in: Capsule())
    }

    // MARK: - 顶部色谱摘要卡（换行展示连续瓷釉横条，种类越多越长）

    private var summaryHeaderCard: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            if activeSummary.isEmpty {
                Text(scope == .day ? "这一天还没有识别到食材分类。" : "这一周还没有识别到食材分类。")
                    .font(.subheadline)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, QiShiSpacing.small)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(scopeTitlePrefix) \(activeSummary.coveredGroupCount) 类 · \(activeSummary.uniqueIngredientCount) 种食材")
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(QiShiColor.textPrimary)

                    Text("主料与辅料去重统计，不含调味料")
                        .font(.caption)
                        .foregroundStyle(QiShiColor.textSecondary)
                }

                GlazedSpectrumRibbon(
                    segments: activeSummary.coveredGroups.map {
                        (color: $0.group.paletteColor, weight: $0.uniqueIngredientCount)
                    },
                    coveredCount: activeSummary.coveredGroupCount
                )
                .padding(.top, 2)
            }
        }
        .padding(QiShiSpacing.regular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(QiShiColor.reliefFace, in: RoundedRectangle(cornerRadius: QiShiRadius.controlLarge))
        .overlay {
            RoundedRectangle(cornerRadius: QiShiRadius.controlLarge)
                .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
        }
    }

    // MARK: - 7 大类 → 18 细分明细

    private var coveredGroupsSection: some View {
        VStack(spacing: QiShiSpacing.small) {
            ForEach(activeSummary.coveredGroups) { stat in
                let isExpanded = expandedGroups.contains(stat.group)
                let previewText = uniqueIngredientPreview(for: stat)

                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.spring(duration: 0.3, bounce: 0.2)) {
                            if isExpanded {
                                expandedGroups.remove(stat.group)
                            } else {
                                expandedGroups.insert(stat.group)
                            }
                        }
                    } label: {
                        HStack(spacing: QiShiSpacing.small) {
                            CeramicSwatchBead(
                                color: stat.group.paletteColor,
                                size: 13,
                                borderWidth: 1.4
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(stat.group.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(QiShiColor.textPrimary)

                                if !previewText.isEmpty {
                                    Text(previewText)
                                        .font(.caption)
                                        .foregroundStyle(QiShiColor.textSecondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 0)

                            Text("\(stat.uniqueIngredientCount) 种")
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(QiShiColor.textSecondary)

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(QiShiColor.textMuted)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        }
                        .padding(.horizontal, QiShiSpacing.regular)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        Divider()
                            .overlay(QiShiColor.borderSubtle)
                            .padding(.horizontal, QiShiSpacing.regular)

                        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                            ForEach(stat.subcategories) { sub in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Text(sub.emoji)
                                            .font(.footnote)
                                        Text(sub.title)
                                            .font(.footnote.weight(.medium))
                                            .foregroundStyle(QiShiColor.textSecondary)
                                        Spacer(minLength: 0)
                                        Text("\(sub.dishCount) 道")
                                            .font(.caption)
                                            .foregroundStyle(QiShiColor.textMuted)
                                    }

                                    FlowIngredientTags(entries: sub.ingredients)
                                }
                            }
                        }
                        .padding(.horizontal, QiShiSpacing.regular)
                        .padding(.vertical, QiShiSpacing.small)
                    }
                }
                .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: QiShiRadius.controlLarge))
                .overlay {
                    RoundedRectangle(cornerRadius: QiShiRadius.controlLarge)
                        .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                }
            }
        }
    }

    // MARK: - 彩蛋品类（坚果 / 茶咖，吃了才展示）

    private var bonusSection: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            Text("餐桌小点缀")
                .font(.footnote.weight(.medium))
                .foregroundStyle(QiShiColor.textSecondary)
                .padding(.horizontal, 4)

            HStack(spacing: QiShiSpacing.xSmall) {
                ForEach(activeSummary.bonusStats) { item in
                    HStack(spacing: 6) {
                        Text(item.bonus.emoji)
                        Text(item.bonus.title)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(QiShiColor.textPrimary)
                        Text("×\(item.dishCount)")
                            .font(.caption)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(QiShiColor.surfaceRaised, in: Capsule())
                    .overlay {
                        Capsule().stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - 温和未遇到提示（绝不打叉、绝不标红）

    private var missingHintSection: some View {
        let names = activeSummary.missingGroups.map(\.shortTitle).joined(separator: " · ")
        return Text("\(scopeTitlePrefix)还没遇到：\(names)")
            .font(.footnote)
            .foregroundStyle(QiShiColor.textMuted)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, QiShiSpacing.xSmall)
    }
    private func uniqueIngredientPreview(for stat: MealBalanceGroupStat) -> String {
        var seen: Set<String> = []
        var names: [String] = []
        for sub in stat.subcategories {
            for entry in sub.ingredients {
                let key = entry.ingredientName.lowercased()
                if seen.insert(key).inserted {
                    names.append(entry.ingredientName)
                }
            }
        }
        return names.joined(separator: "、")
    }
}

/// 连续瓷釉渐变横条：总长度随覆盖大类数（1…7）生长，内部色段宽度按食材种数加权分配。
private struct GlazedSpectrumRibbon: View {
    let segments: [(color: Color, weight: Int)]
    let coveredCount: Int

    private var fillRatio: CGFloat {
        guard coveredCount > 0 else { return 0 }
        let clamped = min(max(coveredCount, 1), MealBalanceGroup.allCases.count)
        return min(1, 0.22 + CGFloat(clamped) * 0.111)
    }

    private var gradientStops: [Gradient.Stop] {
        guard !segments.isEmpty else {
            return [
                Gradient.Stop(color: QiShiColor.brandPrimary, location: 0),
                Gradient.Stop(color: QiShiColor.brandPrimary, location: 1)
            ]
        }
        if segments.count == 1 {
            let color = segments[0].color
            return [
                Gradient.Stop(color: color, location: 0),
                Gradient.Stop(color: color, location: 1)
            ]
        }

        // 先按食材种数算原始比例，再给极少种数保底 8% 最小宽度并重新归一化
        let totalWeight = segments.reduce(0) { $0 + max(1, $1.weight) }
        let floored = segments.map { max(0.08, Double(max(1, $0.weight)) / Double(totalWeight)) }
        let flooredSum = floored.reduce(0, +)
        let widths = floored.map { $0 / flooredSum }

        var stops: [Gradient.Stop] = []
        var cursor: Double = 0
        for (index, segment) in segments.enumerated() {
            let width = widths[index]
            let start = cursor
            let end = index == segments.count - 1 ? 1.0 : cursor + width
            let feather = min(0.025, width * 0.25)

            let innerStart = index == 0 ? 0.0 : start + feather
            let innerEnd = index == segments.count - 1 ? 1.0 : end - feather

            stops.append(Gradient.Stop(color: segment.color, location: innerStart))
            if innerEnd > innerStart {
                stops.append(Gradient.Stop(color: segment.color, location: innerEnd))
            }
            cursor = end
        }
        return stops
    }

    var body: some View {
        GeometryReader { proxy in
            let targetWidth = max(24, proxy.size.width * fillRatio)

            ZStack(alignment: .top) {
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: gradientStops,
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.42), Color.white.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 4.5)
            }
            .frame(width: targetWidth, height: 9)
            .clipShape(Capsule())
            .shadow(color: QiShiColor.brandPrimary.opacity(0.16), radius: 5, x: 0, y: 2)
            .animation(.spring(duration: 0.4, bounce: 0.22), value: coveredCount)
        }
        .frame(height: 9)
    }
}

/// 轻量的食材溯源胶囊列表（食材名 + 来自某道菜）。
private struct FlowIngredientTags: View {
    let entries: [MealBalanceIngredientEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                HStack(spacing: 6) {
                    Text(entry.emoji)
                        .font(.caption)
                    Text(entry.ingredientName)
                        .font(.subheadline)
                        .foregroundStyle(QiShiColor.textPrimary)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(QiShiColor.textMuted)
                    Text(entry.dishName)
                        .font(.caption)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(QiShiColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: QiShiRadius.controlSmall))
            }
        }
    }
}
