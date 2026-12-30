/**
 * [INPUT]: 依赖 MealBalanceSummary、WeeklyCalendarDates、MealLocalDateFormatter、SubscriptionManager、Swift Charts、ProgressiveSheet 与设计系统令牌。
 * [OUTPUT]: 提供 MealBalanceSheetView，遵循渐进披露抽屉规范，以八类环形图、食材明细、交互式周图及非 Pro 周趋势模糊门控展示摄入与食材来源。
 * [POS]: 洞洞墙手账索引贴呼出的营养统计面板。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import Charts

struct MealBalanceSheetView: View {
    enum Scope: String, CaseIterable, Identifiable {
        case day = "今日"
        case week = "本周"
        var id: String { rawValue }
    }

    let selectedDate: Date
    let dailySummary: MealBalanceSummary
    let loadWeeklySummary: () -> MealBalanceSummary

    @State private var sheetStage: ProgressiveSheetStage = .peek
    @State private var metric: MealNutritionMetric?
    @State private var scope: Scope = .day
    @State private var weeklySummary: MealBalanceSummary?
    @State private var selectedGroup: MealBalanceGroup?
    @State private var expandedItem: String?
    @State private var showsPaywall = false
    @Namespace private var scopeNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SubscriptionManager.self) private var subscriptions: SubscriptionManager?

    private var isWeeklyLocked: Bool {
        scope == .week && subscriptions?.hasFullNutritionHistory == false
    }

    private var activeSummary: MealBalanceSummary {
        switch scope {
        case .day: dailySummary
        case .week: weeklySummary ?? dailySummary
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
                VStack(spacing: AppSpacing.regular) {
                    if !activeSummary.coveredGroups.isEmpty {
                        diversity
                        if let selectedGroup, let stat = activeSummary.coveredGroups.first(where: { $0.group == selectedGroup }) {
                            details(stat)
                        }
                        if !activeSummary.missingGroups.isEmpty {
                            let prefix = scope == .day ? "今日还没遇到：" : "本周还没遇到："
                            Text(prefix + activeSummary.missingGroups.map(\.shortTitle).joined(separator: "、"))
                                .font(.subheadline).foregroundStyle(.primary)
                                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(AppColor.mealBalanceVegetables.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
                        }
                    } else {
                        Text("暂无可统计的食材").foregroundStyle(.secondary).padding()
                    }
                    if activeSummary.macros.hasNutritionData { nutrition }
                }
                .padding(.horizontal, AppSpacing.medium)
                .padding(.top, AppSpacing.xSmall)
                .padding(.bottom, AppSpacing.xLarge)
            }
            .id(scope)
            .scrollIndicators(.hidden)
            .blur(radius: isWeeklyLocked ? 8 : 0)
            .allowsHitTesting(!isWeeklyLocked)
            .accessibilityHidden(isWeeklyLocked)
            .overlay {
                if isWeeklyLocked {
                    weeklyLockedOverlay
                        .transition(.opacity)
                }
            }
        }
        .background(AppColor.surfaceCanvas.ignoresSafeArea())
        .onAppear {
            if scope == .week {
                weeklySummary = loadWeeklySummary()
            }
        }
        .onChange(of: scope) { _, newScope in
            if newScope == .week {
                subscriptions?.requestNutritionHistory()
                weeklySummary = loadWeeklySummary()
            } else if subscriptions?.prompt?.reason == .nutritionHistory {
                subscriptions?.prompt = nil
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
            resetSelection()
            weeklySummary = scope == .week ? loadWeeklySummary() : nil
        }
        .onDisappear {
            if subscriptions?.prompt?.reason == .nutritionHistory {
                subscriptions?.prompt = nil
            }
        }
        .sheet(isPresented: $showsPaywall) {
            if let subscriptions {
                MembershipPaywallView(contextMessage: weeklyPromptMessage)
                    .environment(subscriptions)
            }
        }
        .membershipPromptHost(
            isSuppressed: showsPaywall,
            suppressedReasons: isWeeklyLocked ? [.nutritionHistory] : []
        )
        .progressiveSheet(stage: $sheetStage)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meal-balance-sheet")
    }

    // =========================================================================
    // 非 Pro 周趋势模糊解锁浮层卡
    // =========================================================================

    private var weeklyPromptMessage: String {
        if let prompt = subscriptions?.prompt, prompt.reason == .nutritionHistory {
            return prompt.message
        }
        return "升级 Pro 查看完整营养趋势与周饮食均衡复盘"
    }

    private var weeklyUnlockButtonTitle: String {
        if let offer = subscriptions?.trialOffer {
            let span = MembershipFormatting.periodDescription(offer.period)
            if !span.isEmpty {
                return "开启 \(span)免费试用解锁完整趋势"
            }
            return "开启免费试用解锁完整趋势"
        }
        return "升级 Pro 解锁完整趋势"
    }

    private var weeklyLockedOverlay: some View {
        VStack(spacing: AppSpacing.regular) {
            AppIconView(
                icon: .starFour,
                size: AppIconSize.expressive,
                isDecorative: true,
                tint: AppColor.brandPrimary
            )
            .frame(width: 48, height: 48)
            .background(AppColor.brandPrimary.opacity(0.10), in: Circle())

            VStack(spacing: AppSpacing.xxSmall) {
                Text("完整营养趋势")
                    .appTypography(.title)
                    .foregroundStyle(AppColor.textPrimary)

                Text(verbatim: weeklyPromptMessage)
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            AppButton(role: .primary, background: .brand) {
                subscriptions?.requestNutritionHistory()
                if subscriptions?.prompt?.reason == .nutritionHistory {
                    subscriptions?.prompt = nil
                }
                showsPaywall = true
            } label: {
                Text(verbatim: weeklyUnlockButtonTitle)
            }
            .accessibilityIdentifier("meal-balance-weekly-unlock")

            Text("当日营养摘要免费开放 · 数据永不锁死")
                .appTypography(.caption)
                .foregroundStyle(AppColor.textMuted)
        }
        .padding(AppSpacing.large)
        .frame(maxWidth: 320)
        .background(AppColor.surfaceRaised.opacity(0.95), in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .strokeBorder(AppColor.borderSubtle, lineWidth: AppBorder.hairline)
        }
        .appShadow(.surfaceFloating)
        .padding(.horizontal, AppSpacing.large)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meal-balance-weekly-locked-card")
    }

    // =========================================================================
    // 顶部现代画廊粘性标题与分段胶囊
    // =========================================================================

    private var stickyHeader: some View {
        HStack(alignment: .center, spacing: AppSpacing.small) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: headerTitle)
                    .appTypography(.title)
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

            }

            Spacer(minLength: AppSpacing.xSmall)

            HStack(spacing: 2) {
                ForEach(Scope.allCases) { item in
                    let isSelected = scope == item
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                            if scope != item { resetSelection() }
                            scope = item
                        }
                    } label: {
                        Text(item.rawValue)
                            .appTypography(.controlLabel, lineSpacing: 0)
                            .foregroundStyle(isSelected ? AppColor.textInverse : AppColor.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(AppColor.brandPrimary)
                                        .matchedGeometryEffect(id: "scope-pill", in: scopeNamespace)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("meal-balance-scope-\(item == .day ? "day" : "week")")
                }
            }
            .padding(3)
            .background(AppColor.surfaceSubtle, in: Capsule())
        }
        .padding(.horizontal, AppSpacing.medium)
        .padding(.top, AppSpacing.medium + 4)
        .padding(.bottom, AppSpacing.small)
        .background(AppColor.surfaceCanvas)
    }

    private func resetSelection() {
        metric = nil
        selectedGroup = nil
        expandedItem = nil
    }

    private func toggle(_ group: MealBalanceGroup) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            selectedGroup = selectedGroup == group ? nil : group
            expandedItem = nil
            if selectedGroup != nil {
                sheetStage = .expanded
            }
        }
    }

    private var diversity: some View {
        let summary = activeSummary
        let groups = summary.coveredGroups
        let current = groups.first { $0.group == selectedGroup }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(summary.coveredGroupCount) 类 · \(summary.uniqueIngredientCount) 种食材").font(.headline)
                Spacer()
                if scope == .week {
                    Text("已记录 \(summary.dailyPoints.count) 天").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("主料与辅料去重统计，不含调味料").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Chart(groups) { stat in
                    SectorMark(angle: .value("种数", stat.uniqueIngredientCount),
                               innerRadius: .ratio(0.62), angularInset: groups.count > 1 ? 1 : 0)
                        .cornerRadius(2)
                        .foregroundStyle(stat.group.paletteColor)
                        .opacity(selectedGroup == nil || stat.group == selectedGroup ? 1 : 0.38)
                }
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    VStack(spacing: 2) {
                        Text("\(current?.uniqueIngredientCount ?? summary.uniqueIngredientCount)").font(.title2.weight(.medium))
                        Text(current?.group.shortTitle ?? "种食材").font(.caption2).foregroundStyle(.secondary)
                    }.allowsHitTesting(false)
                }
                .overlay {
                    GeometryReader { proxy in
                        Color.clear.contentShape(Circle()).onTapGesture { point in
                            let radius = min(proxy.size.width, proxy.size.height) / 2
                            let dx = point.x - proxy.size.width / 2
                            let dy = point.y - proxy.size.height / 2
                            guard hypot(dx, dy) >= radius * 0.62 else { return }
                            let turn = atan2(Double(dx), -Double(dy)) / (2 * Double.pi)
                            let position = (turn < 0 ? turn + 1 : turn) * Double(summary.uniqueIngredientCount)
                            var end = 0
                            for stat in groups {
                                end += stat.uniqueIngredientCount
                                if position < Double(end) { toggle(stat.group); break }
                            }
                        }
                    }
                }
                VStack(spacing: 0) {
                    ForEach(groups) { stat in
                        Button { toggle(stat.group) } label: {
                            HStack(spacing: 6) {
                                Circle().fill(stat.group.paletteColor).frame(width: 10, height: 10)
                                Text(stat.group.title).lineLimit(1).minimumScaleFactor(0.75)
                                Spacer(minLength: 1)
                                Text("\(stat.uniqueIngredientCount) 种").foregroundStyle(.secondary)
                            }
                            .font(.footnote).padding(.horizontal, 5).frame(minHeight: 32)
                            .background(AppColor.surfaceCanvas.opacity(selectedGroup == stat.group ? 1 : 0),
                                        in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selectedGroup == stat.group ? .isSelected : [])
                    }
                }.frame(maxWidth: .infinity)
            }
        }
        .padding(16).background(AppColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 20))
    }

    private func details(_ stat: MealBalanceGroupStat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(stat.group.title) · \(stat.uniqueIngredientCount) 种").font(.headline)
            ForEach(stat.subcategories) { sub in
                if stat.group == .meatPoultrySeafood {
                    Text(sub.title).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                }
                ForEach(sub.ingredients) { entry in
                    VStack(spacing: 0) {
                        Button {
                            expandedItem = expandedItem == entry.id ? nil : entry.id
                        } label: {
                            HStack {
                                Text(entry.emoji + " " + entry.ingredientName)
                                if scope == .week {
                                    Text("\(Set(entry.sources.map(\.date)).count) 天").foregroundStyle(.secondary)
                                } else if let dish = entry.dishNames.first, !dish.contains(entry.ingredientName) {
                                    Text(dish).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: expandedItem == entry.id ? "chevron.up" : "chevron.down")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if expandedItem == entry.id {
                            ForEach(Array(entry.sources.sorted { $0.date < $1.date }.enumerated()), id: \.offset) { _, source in
                                HStack {
                                    Text(String(source.date.suffix(5)) + " · " + source.dish)
                                    Spacer()
                                    if let grams = source.grams {
                                        Text("约 " + number(grams) + " g")
                                    }
                                }.font(.caption).foregroundStyle(.secondary).padding(.bottom, 10)
                            }
                        }
                    }.font(.subheadline).padding(.horizontal, 12)
                        .background(AppColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func average(_ key: MealNutritionMetric) -> String {
        let values = activeSummary.dailyPoints.compactMap { $0.nutrients[key] }
        guard !values.isEmpty else { return "—" }
        let mean = values.reduce(0, +) / Double(values.count)
        return key == .energy ? "约 " + number(mean.rounded()) + " kcal" : number(mean) + " g"
    }

    private var nutrition: some View {
        let week = scope == .week
        let brand = AppColor.brandPrimary
        let keys: [MealNutritionMetric] = [.protein, .carbs, .fat, .fiber]
        return VStack(spacing: 12) {
            HStack {
                Text(week ? "记录日均值" : "营养估算").font(.headline)
                Spacer()
                Button { if week { metric = nil } } label: {
                    Text(average(.energy)).font(.subheadline.weight(.medium)).foregroundStyle(brand)
                        .padding(8).background(brand.opacity(week && metric == nil ? 0.08 : 0), in: Capsule())
                }.buttonStyle(.plain).allowsHitTesting(week)
            }
            HStack(spacing: 3) {
                ForEach(keys, id: \.self) { key in
                    Button { if week { metric = metric == key ? nil : key } } label: {
                        VStack(spacing: 6) {
                            Text(key.rawValue).font(.caption).foregroundStyle(.secondary)
                            Text(average(key)).font(.body).foregroundStyle(metric == key ? brand : AppColor.textPrimary)
                        }.lineLimit(1).minimumScaleFactor(0.7).padding(.vertical, 9).frame(maxWidth: .infinity)
                            .background(brand.opacity(metric == key ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).allowsHitTesting(week).accessibilityAddTraits(metric == key ? .isSelected : [])
                    .accessibilityIdentifier("meal-metric-\(String(describing: key))")
                }
            }
            if week {
                Divider()
                weeklyChart(metric ?? .energy)
            }
        }.padding(16).overlay(RoundedRectangle(cornerRadius: 20).stroke(AppColor.borderSubtle))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: metric)
    }

    private func weeklyChart(_ key: MealNutritionMetric) -> some View {
        var cal = Calendar.autoupdatingCurrent
        cal.firstWeekday = 2
        let dates = WeeklyCalendarDates(calendar: cal)
        let start = dates.week(selectedDate)
        let values: [Double?] = (0..<7).map { index in
            let day = MealLocalDateFormatter.localDateString(from: dates.adding(index, to: start), in: cal)
            return activeSummary.dailyPoints.first { $0.localDate == day }?.nutrients[key]
        }
        let peak = max(1, values.compactMap { $0 }.max() ?? 0)
        let title = key == .energy ? "每日热量（kcal）" : "每日" + key.rawValue + "（g）"
        return VStack(spacing: 10) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Text("— 未记录").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    VStack(spacing: 5) {
                        if let value = values[i] {
                            Text(number(key == .energy ? value.rounded() : value)).lineLimit(1).minimumScaleFactor(0.65)
                            UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5)
                                .fill(AppColor.brandPrimary.opacity(0.72))
                                .frame(width: 15, height: CGFloat(value / peak) * 72)
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                        Divider()
                        Text(["一","二","三","四","五","六","日"][i]).foregroundStyle(.secondary)
                    }.font(.caption2).frame(maxWidth: .infinity)
                }
            }.frame(height: 116, alignment: .bottom)
        }
    }
}
