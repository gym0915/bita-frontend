/**
 * [INPUT]: 依赖 MealBalanceSummary、WeeklyCalendarDates、QiShiIconView 与设计系统令牌。
 * [OUTPUT]: 提供 CeramicSwatchBead、CeramicSwatchStack 与 MealBalanceSheetView（当日摄入、记录日均、七类覆盖、每日营养趋势与食材来源）。
 * [POS]: 洞洞墙彩虹入口的营养统计面板。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 瓷釉微光色珠（白边 + 顶部高光 + 柔影，与食记白边贴纸保持视觉同构）。
struct CeramicSwatchBead: View {
    let color: Color
    var size: CGFloat = 14
    var borderWidth: CGFloat = 1.6

    var body: some View {
        ZStack {
            Circle()
                .fill(color)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            Ellipse()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.58), Color.white.opacity(0.05)],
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
        .shadow(color: QiShiColor.shadowPrimary.opacity(0.14), radius: 2, x: 0, y: 1)
    }
}

/// 叠色瓷釉色珠队列。
struct CeramicSwatchStack: View {
    let groups: [MealBalanceGroup]
    var beadSize: CGFloat = 15
    var overlap: CGFloat = -4
    var borderWidth: CGFloat = 1.6

    var body: some View {
        HStack(spacing: overlap) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                CeramicSwatchBead(
                    color: group.paletteColor,
                    size: beadSize,
                    borderWidth: borderWidth
                )
                .zIndex(Double(groups.count - index))
            }
            ForEach(groups.count..<MealBalanceGroup.allCases.count, id: \.self) { _ in
                Circle()
                    .fill(QiShiColor.borderSubtle)
                    .frame(width: beadSize, height: beadSize)
                    .overlay(Circle().stroke(QiShiColor.surfaceRaised, lineWidth: borderWidth))
            }
        }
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

    @State private var detent: PresentationDetent = .medium
    @State private var metric: MealNutritionMetric?
    @State private var scope: Scope = .day
    @State private var weeklySummary: MealBalanceSummary?
    @State private var expandedGroups: Set<MealBalanceGroup> = []
    @Namespace private var scopeNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    private var headerTitle: String {
        let calendar = Calendar.autoupdatingCurrent
        switch scope {
        case .day:
            return Self.monthDayFormatter.string(from: selectedDate)
        case .week:
            var cal = calendar
            cal.firstWeekday = 2
            let dates = WeeklyCalendarDates(calendar: cal)
            let start = dates.week(selectedDate)
            let end = dates.adding(6, to: start)
            return "\(Self.monthDayFormatter.string(from: start)) – \(Self.monthDayFormatter.string(from: end))"
        }
    }

    private var headerSubtitle: String {
        let mealCount = activeSummary.mealCount
        if scope == .day {
            return mealCount > 0 ? "\(scopeTitlePrefix)记录 \(mealCount) 道" : "\(scopeTitlePrefix)暂无营养记录"
        }
        let days = max(activeSummary.macros.recordedDayCount, activeSummary.dailyPoints.count)
        return mealCount > 0 ? "累计 \(days) 天 · \(mealCount) 道" : "本周暂无营养记录"
    }

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            stickyHeader

            ScrollView {
                VStack(spacing: QiShiSpacing.regular) {
                    if activeSummary.isEmpty {
                        emptyCard
                    } else {
                        macroSpotlightSection
                        rainbowDiversityCard

                        if !activeSummary.rainbowCoveredGroups.isEmpty {
                            coveredGroupsSection
                        }

                        if !activeSummary.bonusStats.isEmpty {
                            bonusSection
                        }

                    }
                }
                .padding(.horizontal, QiShiSpacing.medium)
                .padding(.top, QiShiSpacing.xSmall)
                .padding(.bottom, QiShiSpacing.xLarge)
            }
            .scrollIndicators(.hidden)
        }
        .background(QiShiColor.surfaceCanvas.ignoresSafeArea())
        .onAppear {
            if scope == .week {
                weeklySummary = loadWeeklySummary()
            }
        }
        .onChange(of: scope) { _, newScope in
            if newScope == .week {
                weeklySummary = loadWeeklySummary()
            }
        }
        .onChange(of: dailySummary) { _, _ in
            if scope == .week {
                weeklySummary = loadWeeklySummary()
            } else {
                weeklySummary = nil
            }
        }
        .onChange(of: selectedDate) { _, _ in
            weeklySummary = scope == .week ? loadWeeklySummary() : nil
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .accessibilityIdentifier("meal-balance-sheet")
    }

    // =========================================================================
    // 顶部现代画廊粘性标题与分段胶囊
    // =========================================================================

    private var stickyHeader: some View {
        HStack(alignment: .center, spacing: QiShiSpacing.small) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: headerTitle)
                    .qiShiTypography(.title)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(verbatim: headerSubtitle)
                    .qiShiTypography(.caption, lineSpacing: 0)
                    .foregroundStyle(QiShiColor.textMuted)
            }

            Spacer(minLength: QiShiSpacing.xSmall)

            HStack(spacing: 2) {
                ForEach(Scope.allCases) { item in
                    let isSelected = scope == item
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                            if scope != item { metric = nil }
                            scope = item
                        }
                    } label: {
                        Text(item.rawValue)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? QiShiColor.textPrimary : QiShiColor.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(QiShiColor.surfaceRaised)
                                        .shadow(color: QiShiColor.shadowPrimary.opacity(0.08), radius: 3, x: 0, y: 1)
                                        .matchedGeometryEffect(id: "scope-pill", in: scopeNamespace)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("meal-balance-scope-\(item == .day ? "day" : "week")")
                }
            }
            .padding(3)
            .background(QiShiColor.surfaceSubtle, in: Capsule())
        }
        .padding(.horizontal, QiShiSpacing.medium)
        .padding(.top, QiShiSpacing.medium + 4)
        .padding(.bottom, QiShiSpacing.small)
        .background(QiShiColor.surfaceCanvas)
    }

    // =========================================================================
    // 能量、供能比例与四大营养素。周均值按记录天数计算。
    // =========================================================================

    private var macroSpotlightSection: some View {
        let macros = activeSummary.macros
        let isWeek = scope == .week
        let divisor = isWeek ? Double(max(1, macros.recordedDayCount)) : 1

        func nutrient(_ kind: MealNutritionMetric, total: Double) -> some View {
            selectable(kind) {
                MacroBentoCard(
                    title: kind.rawValue,
                    value: macros.hasNutritionData ? formattedGrams(total / divisor) : "—",
                    accentColor: kind.tint,
                    weeklyTotal: isWeek && macros.hasNutritionData ? formattedGrams(total) : nil
                )
            }
        }

        return VStack(alignment: .leading, spacing: 12) {
            selectable(.energy) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                QiShiIconView(icon: .calorieLog, size: 15, isDecorative: true, tint: QiShiColor.brandPrimary)
                                Text(isWeek ? "本周日均能量" : "\(scopeTitlePrefix)摄入能量")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(QiShiColor.textSecondary)
                            }

                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(macros.hasNutritionData ? formattedEnergy(macros.energyKcal / divisor) : "—")
                                    .font(QiShiTypography.font(.displayMedium, locale: Locale(identifier: "zh-Hans"), scaledSize: 34).weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(QiShiColor.textPrimary)
                                    .contentTransition(.numericText())
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text("kcal")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(QiShiColor.textMuted)
                            }
                        }

                        Spacer(minLength: 0)

                        if macros.hasNutritionData {
                            HStack(spacing: 4) {
                                Circle().fill(QiShiColor.mealBalanceVegetables).frame(width: 7, height: 7)
                                Text("膳食纤维")
                                Text("\(formattedGrams(macros.fiberG / divisor)) g").fontWeight(.medium)
                            }
                            .font(.caption2)
                            .foregroundStyle(QiShiColor.textSecondary)
                        }
                    }

                    MacroEnergyRatioBar(macros: macros)
                }
                .padding(16)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.992, green: 0.986, blue: 0.976),
                            QiShiColor.reliefFace
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                }
            }

            let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)
            LazyVGrid(columns: columns, spacing: 10) {
                nutrient(.protein, total: macros.proteinG)
                nutrient(.carbs, total: macros.carbsG)
                nutrient(.fat, total: macros.fatG)
                nutrient(.fiber, total: macros.fiberG)
            }
            if isWeek, let metric {
                VStack(alignment: .leading, spacing: 8) {
                    Text("每日\(metric.rawValue)（\(metric == .energy ? "kcal" : "g")）")
                        .font(.footnote.weight(.medium))
                    WeeklyNutritionStrip(selectedDate: selectedDate, points: activeSummary.dailyPoints, metric: metric)
                }
                .padding(16)
                .background(QiShiColor.reliefFace, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private func selectable<Content: View>(_ kind: MealNutritionMetric, @ViewBuilder content: () -> Content) -> some View {
        if scope == .week {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                    metric = metric == kind ? nil : kind
                    if metric != nil { detent = .large }
                }
            } label: {
                content()
                    .contentShape(Rectangle())
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(kind.tint.opacity(metric == kind ? 0.85 : 0), lineWidth: 1.5)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(metric == kind ? .isSelected : [])
            .accessibilityHint(metric == kind ? "收起每日数值" : "查看每日数值")
        } else {
            content()
        }
    }

    // =========================================================================
    // 重点数据区 2：彩虹饮食色谱摘要卡
    // =========================================================================

    private var rainbowDiversityCard: some View {
        let ordered = activeSummary.rainbowCoveredGroups

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(activeSummary.coveredGroupCount)/\(MealBalanceGroup.allCases.count)")
                            .font(QiShiTypography.font(.titleEditorial, locale: Locale(identifier: "zh-Hans"), scaledSize: 24).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(QiShiColor.textPrimary)
                            .contentTransition(.numericText())
                        Text("类 ·")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(QiShiColor.textSecondary)
                        Text("\(activeSummary.uniqueIngredientCount)")
                            .font(QiShiTypography.font(.titleEditorial, locale: Locale(identifier: "zh-Hans"), scaledSize: 24).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(QiShiColor.textPrimary)
                            .contentTransition(.numericText())
                        Text("种食材")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(QiShiColor.textSecondary)
                    }

                }

                Spacer(minLength: 0)

                CeramicSwatchStack(groups: ordered.map(\.group))
                    .accessibilityHidden(true)
            }

            if !ordered.isEmpty {
                RainbowSpectrumRibbon(stats: ordered)
            }

            if !activeSummary.missingGroups.isEmpty {
                missingHint
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(QiShiColor.reliefFace, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
        }
    }

    // =========================================================================
    // 7 大类 → 18 细分可展开食材溯源列表（按彩虹从外到内排序）
    // =========================================================================

    private var coveredGroupsSection: some View {
        let ordered = activeSummary.rainbowCoveredGroups

        return VStack(alignment: .leading, spacing: 8) {
            Text("食材色谱明细")
                .font(.footnote.weight(.medium))
                .foregroundStyle(QiShiColor.textMuted)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, stat in
                    let isExpanded = expandedGroups.contains(stat.group)
                    let previewText = uniqueIngredientPreview(for: stat)

                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                                if isExpanded {
                                    expandedGroups.remove(stat.group)
                                } else {
                                    expandedGroups.insert(stat.group)
                                }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                CeramicSwatchBead(
                                    color: stat.group.paletteColor,
                                    size: 13,
                                    borderWidth: 1.5
                                )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(stat.group.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(QiShiColor.textPrimary)

                                    if !previewText.isEmpty {
                                        Text(previewText)
                                            .font(.caption)
                                            .foregroundStyle(QiShiColor.textMuted)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer(minLength: 8)

                                Text("\(stat.uniqueIngredientCount) 种")
                                    .font(.footnote.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(QiShiColor.textSecondary)

                                QiShiIconView(
                                    icon: .disclosure,
                                    size: 14,
                                    isDecorative: true,
                                    tint: QiShiColor.textMuted
                                )
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(stat.subcategories) { sub in
                                    VStack(alignment: .leading, spacing: 6) {
                                        if stat.subcategories.count > 1 {
                                            HStack(spacing: 6) {
                                                Text(sub.emoji)
                                                    .font(.caption)
                                                Text(sub.title)
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(QiShiColor.textSecondary)
                                                Spacer(minLength: 0)
                                                Text("\(sub.dishCount) 道")
                                                    .font(.caption2)
                                                    .monospacedDigit()
                                                    .foregroundStyle(QiShiColor.textMuted)
                                            }
                                        }

                                        FlowIngredientTags(entries: sub.ingredients)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 14)
                        }

                        if index < ordered.count - 1 {
                            Divider()
                                .overlay(QiShiColor.borderSubtle)
                                .padding(.leading, 41)
                                .padding(.trailing, 16)
                        }
                    }
                }
            }
            .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
            }
            .qiShiShadow(.surfaceFloating)
        }
    }

    // =========================================================================
    // 餐桌小点缀 & 温和未遇到提示 & 空状态
    // =========================================================================

    private var bonusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("餐桌小点缀")
                .font(.footnote.weight(.medium))
                .foregroundStyle(QiShiColor.textMuted)
                .padding(.horizontal, 4)

            HStack(spacing: 8) {
                ForEach(activeSummary.bonusStats) { item in
                    HStack(spacing: 6) {
                        Text(item.bonus.emoji)
                        Text(item.bonus.title)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(QiShiColor.textPrimary)
                        Text("×\(item.dishCount)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(QiShiColor.textMuted)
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

    private var missingHint: some View {
        let names = activeSummary.missingGroups
            .sorted { $0.rainbowOrder < $1.rainbowOrder }
            .map(\.shortTitle)
            .joined(separator: " · ")

        return Text("\(scopeTitlePrefix)还没遇到：\(names)")
            .font(.caption)
            .foregroundStyle(QiShiColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Text(scope == .day ? "这一天还没有营养记录" : "这一周还没有营养记录")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(QiShiColor.textPrimary)
            Text("拍下一餐并完成识别后，这里会呈现四大营养素与彩虹饮食色谱。")
                .font(.caption)
                .foregroundStyle(QiShiColor.textMuted)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .background(QiShiColor.reliefFace, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
        }
    }

    // =========================================================================
    // 格式化辅助
    // =========================================================================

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

    private func formattedEnergy(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number)
    }

    private func formattedGrams(_ value: Double) -> String {
        if value >= 100 || abs(value.rounded() - value) < 0.05 {
            return Int(value.rounded()).formatted(.number)
        }
        return value.formatted(.number.precision(.fractionLength(1)))
    }

}

// =========================================================================
// 子组件：三大供能比例色带、Bento 营养卡、彩虹分段色谱条、7 日节奏柱
// =========================================================================

private struct MacroEnergyRatioBar: View {
    let macros: MealMacroSummary

    private struct Segment: Identifiable {
        let label: String
        let percent: Int
        let color: Color

        var id: String { label }
    }

    var body: some View {
        let percentages = macros.energyPercentages
        if percentages.count == 3 {
            let segments = [
                Segment(label: "蛋白质", percent: percentages[0], color: QiShiColor.mealBalanceMeat),
                Segment(label: "碳水", percent: percentages[1], color: QiShiColor.mealBalanceGrains),
                Segment(label: "脂肪", percent: percentages[2], color: QiShiColor.mealBalanceEggs)
            ]
            ratioBar(segments)
        }
    }

    private func ratioBar(_ segments: [Segment]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { proxy in
                let gap: CGFloat = 3
                let activeSegments = segments.filter { $0.percent > 0 }
                let totalGap = CGFloat(max(0, activeSegments.count - 1)) * gap
                let usableWidth = max(0, proxy.size.width - totalGap)

                HStack(spacing: gap) {
                    ForEach(activeSegments) { seg in
                        Capsule()
                            .fill(seg.color)
                            .overlay(alignment: .top) {
                                Capsule()
                                    .fill(Color.white.opacity(0.28))
                                    .frame(height: 3)
                            }
                            .frame(width: usableWidth * CGFloat(seg.percent) / 100)
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())

            HStack(spacing: 14) {
                ForEach(segments) { seg in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(seg.color)
                            .frame(width: 6.5, height: 6.5)
                        Text(seg.label)
                            .foregroundStyle(QiShiColor.textSecondary)
                        Text("\(seg.percent)%")
                            .monospacedDigit()
                            .fontWeight(.medium)
                            .foregroundStyle(QiShiColor.textPrimary)
                    }
                    .font(.caption2)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct MacroBentoCard: View {
    let title: String
    let value: String
    let accentColor: Color
    let weeklyTotal: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 8, height: 8)
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(QiShiColor.textSecondary)
                Spacer(minLength: 4)
                if weeklyTotal != nil {
                    Text("日均")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(0.13), in: Capsule())
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(QiShiTypography.font(.titleEditorial, locale: Locale(identifier: "zh-Hans"), scaledSize: 25).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(QiShiColor.textPrimary)
                    .contentTransition(.numericText())
                Text("g")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(QiShiColor.textMuted)
            }

            if let weeklyTotal {
                Text("本周累计 \(weeklyTotal) g")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(QiShiColor.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
        }
        .qiShiShadow(.surfaceFloating)
    }
}

/// 模仿右上角彩虹贴纸配色的多色分段条，段宽按食材种数动态加权。
private struct RainbowSpectrumRibbon: View {
    let stats: [MealBalanceGroupStat]

    var body: some View {
        let totalWeight = max(1, stats.reduce(0) { $0 + max(1, $1.uniqueIngredientCount) })

        GeometryReader { proxy in
            let gap: CGFloat = 3.5
            let totalGap = CGFloat(max(0, stats.count - 1)) * gap
            let usableWidth = max(0, proxy.size.width - totalGap)

            HStack(spacing: gap) {
                ForEach(stats) { stat in
                    let ratio = CGFloat(max(1, stat.uniqueIngredientCount)) / CGFloat(totalWeight)
                    Capsule()
                        .fill(stat.group.paletteColor)
                        .overlay(alignment: .top) {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.38), .clear],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(height: 4)
                        }
                        .frame(width: max(12, usableWidth * ratio))
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .animation(.spring(response: 0.34, dampingFraction: 0.8), value: stats.map(\.uniqueIngredientCount))
    }
}

private extension MealNutritionMetric {
    var tint: Color {
        switch self {
        case .energy: QiShiColor.brandPrimary
        case .protein: QiShiColor.mealBalanceMeat
        case .carbs: QiShiColor.mealBalanceGrains
        case .fat: QiShiColor.mealBalanceEggs
        case .fiber: QiShiColor.mealBalanceVegetables
        }
    }
}

private struct WeeklyNutritionStrip: View {
    let selectedDate: Date
    let points: [MealDailyDiversityPoint]
    let metric: MealNutritionMetric

    private static let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]

    private var weekDays: [(label: String, key: String, value: Double?, isSelected: Bool)] {
        var cal = Calendar.autoupdatingCurrent
        cal.firstWeekday = 2
        let dates = WeeklyCalendarDates(calendar: cal)
        let start = dates.week(selectedDate)
        let selectedKey = MealLocalDateFormatter.localDateString(from: selectedDate, in: cal)
        let map = Dictionary(uniqueKeysWithValues: points.map { ($0.localDate, $0) })

        return (0..<7).map { offset in
            let day = dates.adding(offset, to: start)
            let key = MealLocalDateFormatter.localDateString(from: day, in: cal)
            return (
                label: Self.weekdayLabels[offset],
                key: key,
                value: map[key]?.nutrients[metric],
                isSelected: key == selectedKey
            )
        }
    }

    var body: some View {
        let items = weekDays
        let peak = items.compactMap(\.value).max() ?? 0

        HStack(alignment: .bottom, spacing: 8) {
            ForEach(items, id: \.key) { item in
                let fraction = peak > 0 ? (item.value ?? 0) / peak : 0
                VStack(spacing: 5) {
                    Text(item.value.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                        .foregroundStyle(item.value == nil ? QiShiColor.textMuted : QiShiColor.textPrimary)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(item.value == nil ? QiShiColor.borderSubtle : metric.tint.opacity(item.isSelected ? 1 : 0.65))
                        .frame(maxWidth: .infinity)
                        .frame(height: 3 + 36 * CGFloat(fraction))

                    Text(item.label)
                        .font(.system(size: 10.5, weight: item.isSelected ? .semibold : .regular))
                        .foregroundStyle(item.isSelected ? QiShiColor.brandPrimary : QiShiColor.textMuted)
                }
            }
        }
        .frame(minHeight: 72, alignment: .bottom)
    }
}

/// 轻量的食材溯源标签列表（食材名 + 来自某道菜）。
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
                    if entry.occurrences > 1 {
                        Text("×\(entry.occurrences)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(QiShiColor.textMuted)
                    Text(entry.dishNames.joined(separator: "、"))
                        .font(.caption)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(QiShiColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: QiShiRadius.controlSmall, style: .continuous))
            }
        }
    }
}
