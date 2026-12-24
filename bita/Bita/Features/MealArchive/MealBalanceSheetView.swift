/**
 * [INPUT]: 依赖 MealBalanceSummary、WeeklyCalendarDates、QiShiIconView 与设计系统令牌。
 * [OUTPUT]: 提供 CeramicSwatchBead、CeramicSwatchStack 与现代编辑感 MealBalanceSheetView（今日/本周四大营养素重点卡片、彩虹色带、7 日节奏柱与食材溯源）。
 * [POS]: 点击洞洞墙右上角彩虹贴纸进入的营养统计 Sheet，采用现代重点数据层级，摒弃传统表单风。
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
            return mealCount > 0 ? "\(scopeTitlePrefix)记录 \(mealCount) 餐" : "\(scopeTitlePrefix)暂无营养记录"
        }
        let days = max(activeSummary.macros.recordedDayCount, activeSummary.dailyPoints.count)
        return mealCount > 0 ? "累计 \(days) 天 · \(mealCount) 餐" : "本周暂无营养记录"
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

                        if !activeSummary.missingGroups.isEmpty {
                            missingHintCard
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
    // 重点数据区 1：总能量焦点 + 供能彩虹比例带 + 四大营养素 2×2 Bento 卡片
    // =========================================================================

    private var macroSpotlightSection: some View {
        let macros = activeSummary.macros
        let activeDays = max(1, macros.recordedDayCount)

        return VStack(alignment: .leading, spacing: 12) {
            // 1. 焦点总热量与三大供能结构横幅
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            QiShiIconView(icon: .calorieLog, size: 15, isDecorative: true, tint: QiShiColor.brandPrimary)
                            Text("\(scopeTitlePrefix)摄入能量")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(QiShiColor.textSecondary)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(formattedEnergy(macros.energyKcal))
                                .font(QiShiTypography.font(.displayMedium, locale: Locale(identifier: "zh-Hans"), scaledSize: 34).weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(QiShiColor.textPrimary)
                                .contentTransition(.numericText())
                            Text("kcal")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(QiShiColor.textMuted)
                        }
                    }

                    Spacer(minLength: 0)

                    if scope == .week && macros.hasNutritionData {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("记录日均")
                                .font(.caption2)
                                .foregroundStyle(QiShiColor.textMuted)
                            Text("\(formattedEnergy(macros.energyKcal / Double(activeDays))) kcal")
                                .font(.footnote.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(QiShiColor.brandPrimary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                        }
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

            // 2. 四大营养素 2×2 现代 Bento 重点卡片
            let columns = [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ]
            LazyVGrid(columns: columns, spacing: 10) {
                MacroBentoCard(
                    title: "蛋白质",
                    grams: macros.proteinG,
                    accentColor: QiShiColor.mealBalanceMeat, // 陶釉橘红 #D88973
                    badgeText: shareBadgeText(macros.proteinEnergyRatio),
                    progress: min(1, macros.proteinG / (65.0 * Double(scope == .week ? activeDays : 1))),
                    subcaption: scope == .week ? "日均 \(formattedGrams(macros.proteinG / Double(activeDays))) g" : "构筑肌体活力"
                )

                MacroBentoCard(
                    title: "碳水",
                    grams: macros.carbsG,
                    accentColor: QiShiColor.mealBalanceGrains, // 紫薯釉紫 #A28DBA
                    badgeText: shareBadgeText(macros.carbsEnergyRatio),
                    progress: min(1, macros.carbsG / (220.0 * Double(scope == .week ? activeDays : 1))),
                    subcaption: scope == .week ? "日均 \(formattedGrams(macros.carbsG / Double(activeDays))) g" : "日常脑力供能"
                )

                MacroBentoCard(
                    title: "脂肪",
                    grams: macros.fatG,
                    accentColor: QiShiColor.mealBalanceEggs, // 蜜釉暖黄 #D8AF62
                    badgeText: shareBadgeText(macros.fatEnergyRatio),
                    progress: min(1, macros.fatG / (60.0 * Double(scope == .week ? activeDays : 1))),
                    subcaption: scope == .week ? "日均 \(formattedGrams(macros.fatG / Double(activeDays))) g" : "脂溶营养载体"
                )

                MacroBentoCard(
                    title: "膳食纤维",
                    grams: macros.fiberG,
                    accentColor: QiShiColor.mealBalanceVegetables, // 鼠尾草绿 #79A58A
                    badgeText: "植物纤维",
                    progress: min(1, macros.fiberG / (25.0 * Double(scope == .week ? activeDays : 1))),
                    subcaption: scope == .week ? "日均 \(formattedGrams(macros.fiberG / Double(activeDays))) g" : "轻盈肠道节律"
                )
            }
        }
    }

    // =========================================================================
    // 重点数据区 2：彩虹饮食色谱摘要卡（模仿右上彩虹色带 + 本周 7 日节奏柱）
    // =========================================================================

    private var rainbowDiversityCard: some View {
        let ordered = activeSummary.rainbowCoveredGroups

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(activeSummary.coveredGroupCount)")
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

                    Text("主料与辅料去重统计，不含调味料")
                        .font(.caption)
                        .foregroundStyle(QiShiColor.textMuted)
                }

                Spacer(minLength: 0)

                if !ordered.isEmpty {
                    CeramicSwatchStack(
                        groups: ordered.map(\.group),
                        beadSize: 15,
                        overlap: -4,
                        borderWidth: 1.6
                    )
                }
            }

            if !ordered.isEmpty {
                RainbowSpectrumRibbon(stats: ordered)
            }

            if scope == .week {
                WeeklyDiversityRhythmStrip(
                    selectedDate: selectedDate,
                    points: activeSummary.dailyPoints
                )
                .padding(.top, 4)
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

    private var missingHintCard: some View {
        let names = activeSummary.missingGroups
            .sorted { $0.rainbowOrder < $1.rainbowOrder }
            .map(\.shortTitle)
            .joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 4) {
            (
                Text("\(scopeTitlePrefix)还没遇到：")
                    .fontWeight(.medium)
                    .foregroundStyle(QiShiColor.textPrimary)
                + Text(names)
                    .foregroundStyle(QiShiColor.textSecondary)
            )
            .font(.footnote)

            Text("下一餐随手搭一点，彩虹色带会自然亮起新的一层。")
                .font(.caption)
                .foregroundStyle(QiShiColor.textMuted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(QiShiColor.reliefFace, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(QiShiColor.borderSubtle, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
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

    private func shareBadgeText(_ ratio: Double) -> String {
        guard ratio > 0 else { return "0%" }
        return "\(Int((ratio * 100).rounded()))%"
    }
}

// =========================================================================
// 子组件：三大供能比例色带、Bento 营养卡、彩虹分段色谱条、7 日节奏柱
// =========================================================================

private struct MacroEnergyRatioBar: View {
    let macros: MealMacroSummary

    private struct Segment: Identifiable {
        let id: String
        let label: String
        let ratio: Double
        let color: Color
    }

    private var segments: [Segment] {
        [
            Segment(id: "protein", label: "蛋白质", ratio: macros.proteinEnergyRatio, color: QiShiColor.mealBalanceMeat),
            Segment(id: "carbs", label: "碳水", ratio: macros.carbsEnergyRatio, color: QiShiColor.mealBalanceGrains),
            Segment(id: "fat", label: "脂肪", ratio: macros.fatEnergyRatio, color: QiShiColor.mealBalanceEggs)
        ]
    }

    var body: some View {
        let hasEnergy = macros.macroEnergySum > 0

        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { proxy in
                let gap: CGFloat = 3
                let activeSegments = segments.filter { $0.ratio > 0.005 }
                let totalGap = CGFloat(max(0, activeSegments.count - 1)) * gap
                let usableWidth = max(0, proxy.size.width - totalGap)

                if hasEnergy && !activeSegments.isEmpty {
                    HStack(spacing: gap) {
                        ForEach(activeSegments) { seg in
                            Capsule()
                                .fill(seg.color)
                                .overlay(alignment: .top) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.28))
                                        .frame(height: 3)
                                }
                                .frame(width: max(8, usableWidth * CGFloat(seg.ratio)))
                        }
                    }
                } else {
                    Capsule()
                        .fill(QiShiColor.borderSubtle)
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
                        Text("\(Int((seg.ratio * 100).rounded()))%")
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
    let grams: Double
    let accentColor: Color
    let badgeText: String
    let progress: Double
    let subcaption: String

    private var formattedValue: String {
        if grams >= 100 || abs(grams.rounded() - grams) < 0.05 {
            return Int(grams.rounded()).formatted(.number)
        }
        return grams.formatted(.number.precision(.fractionLength(1)))
    }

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
                Text(badgeText)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(accentColor.opacity(0.13), in: Capsule())
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(formattedValue)
                    .font(QiShiTypography.font(.titleEditorial, locale: Locale(identifier: "zh-Hans"), scaledSize: 25).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(QiShiColor.textPrimary)
                    .contentTransition(.numericText())
                Text("g")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(QiShiColor.textMuted)
            }

            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { proxy in
                    let clamped = min(1, max(0, progress))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(QiShiColor.surfaceSubtle)
                        if grams > 0 {
                            Capsule()
                                .fill(accentColor)
                                .frame(width: max(10, proxy.size.width * CGFloat(clamped)))
                        }
                    }
                }
                .frame(height: 5)

                Text(subcaption)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(QiShiColor.textMuted)
                    .lineLimit(1)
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

/// 本周 7 日（周一至周日）食材丰富度节奏柱。
private struct WeeklyDiversityRhythmStrip: View {
    let selectedDate: Date
    let points: [MealDailyDiversityPoint]

    private static let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]

    private var weekDays: [(label: String, key: String, count: Int, isSelected: Bool)] {
        var cal = Calendar.autoupdatingCurrent
        cal.firstWeekday = 2
        let dates = WeeklyCalendarDates(calendar: cal)
        let start = dates.week(selectedDate)
        let selectedKey = MealLocalDateFormatter.localDateString(from: selectedDate, in: cal)
        let map = Dictionary(uniqueKeysWithValues: points.map { ($0.localDate, $0.uniqueIngredientCount) })

        return (0..<7).map { offset in
            let day = dates.adding(offset, to: start)
            let key = MealLocalDateFormatter.localDateString(from: day, in: cal)
            return (
                label: Self.weekdayLabels[offset],
                key: key,
                count: map[key] ?? 0,
                isSelected: key == selectedKey
            )
        }
    }

    var body: some View {
        let items = weekDays
        let maxCount = max(items.map(\.count).max() ?? 1, 1)

        HStack(alignment: .bottom, spacing: 8) {
            ForEach(items, id: \.key) { item in
                let barHeight: CGFloat = item.count == 0
                    ? 6
                    : 10 + (CGFloat(item.count) / CGFloat(maxCount)) * 28

                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            item.count == 0
                                ? QiShiColor.borderSubtle.opacity(0.8)
                                : (item.isSelected ? QiShiColor.brandPrimary : QiShiColor.mealBalanceVegetables.opacity(0.65))
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: barHeight)

                    Text(item.label)
                        .font(.system(size: 10.5, weight: item.isSelected ? .semibold : .regular))
                        .foregroundStyle(item.isSelected ? QiShiColor.brandPrimary : QiShiColor.textMuted)
                }
            }
        }
        .frame(height: 56, alignment: .bottom)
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
                .background(QiShiColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: QiShiRadius.controlSmall, style: .continuous))
            }
        }
    }
}
