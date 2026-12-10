/**
 * [INPUT]: 依赖通用布局 Token； depends on SwiftUI, UIKit, MealNutritionSnapshot, MealEditResult, MealSummaryView, ShaderLibrary.latticeOrbit, and QiShi design system tokens/components
 * [OUTPUT]: provides MealEditChatItem, MealNutritionUpdate, MealEditChatView, MealRetryButton, and MealEditComposer
 * [POS]: conversational meal edit history, latticeOrbit thinking indicator, and bottom input composer within Features/MealArchive
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct MealEditChatItem: Identifiable, Equatable {
    enum Status: Equatable {
        case processing
        case completed
        case failed
    }

    let id: UUID
    let userText: String
    let sentAt: Date
    let repliedAt: Date?
    struct Feedback: Equatable {
        let text: String
        let isWarning: Bool

        static func rows(from result: MealEditResult) -> [Feedback] {
            var shown = Set<String>()
            let completed = result.changes.compactMap { change -> Feedback? in
                guard change.status != "keep" else { return nil }
                let text = change.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, shown.insert(text).inserted else { return nil }
                return Feedback(text: text, isWarning: false)
            }
            return completed + result.unresolved.map { Feedback(text: $0, isWarning: true) }
        }
    }

    static func verifiedFeedback(before: MealNutritionSnapshot, after: MealNutritionSnapshot, unresolved: [String]) -> [Feedback] {
        func grams(_ value: Double?) -> String {
            value.map { " \($0.formatted(.number.precision(.fractionLength(0...2)))) g" } ?? ""
        }
        func foodLabel(_ food: MealNutritionSnapshot.Food) -> String {
            (food.quantityText ?? "") + food.name
        }
        func ingredientLabel(_ ingredient: MealNutritionSnapshot.Ingredient) -> String {
            ingredient.name + grams(ingredient.estimatedEatenGrams)
        }
        var rows: [Feedback] = []
        if before.name != after.name {
            rows.append(Feedback(text: "\(before.name) → \(after.name)", isWarning: false))
        }
        for current in after.foods {
            guard let old = before.foods.first(where: { $0.id == current.id }) else {
                if !current.isDeleted {
                    rows.append(Feedback(text: String(localized: "mealEdit.addedPrefix") + foodLabel(current), isWarning: false))
                }
                continue
            }
            guard old != current else { continue }
            let foodChanged = old.name != current.name || old.quantityText != current.quantityText ||
                old.eaten != current.eaten || old.isDeleted != current.isDeleted
            if foodChanged {
                let text: String
                if current.isDeleted {
                    text = String(localized: "mealEdit.removedPrefix") + old.name
                } else if !current.eaten {
                    text = current.name + String(localized: "mealEdit.notEatenSuffix")
                } else {
                    text = "\(foodLabel(old)) → \(foodLabel(current))"
                }
                rows.append(Feedback(text: text, isWarning: false))
            }
            for ingredient in current.eaten && !current.isDeleted ? current.ingredients : [] {
                guard let previous = old.ingredients.first(where: { $0.id == ingredient.id }) else {
                    if !ingredient.isDeleted {
                        rows.append(Feedback(text: String(localized: "mealEdit.addedPrefix") + ingredientLabel(ingredient), isWarning: false))
                    }
                    continue
                }
                guard previous.name != ingredient.name || previous.estimatedEatenGrams != ingredient.estimatedEatenGrams ||
                    previous.eaten != ingredient.eaten || previous.isDeleted != ingredient.isDeleted else { continue }
                let text: String
                if ingredient.isDeleted {
                    text = String(localized: "mealEdit.removedPrefix") + previous.name
                } else if !ingredient.eaten {
                    text = ingredient.name + String(localized: "mealEdit.notEatenSuffix")
                } else {
                    text = "\(ingredientLabel(previous)) → \(ingredientLabel(ingredient))"
                }
                rows.append(Feedback(text: text, isWarning: false))
            }
            if !foodChanged && old.ingredients == current.ingredients &&
                (old.estimatedEatenGrams != current.estimatedEatenGrams || old.nutrition != current.nutrition) {
                let text = old.estimatedEatenGrams != current.estimatedEatenGrams
                    ? "\(old.name)\(grams(old.estimatedEatenGrams)) → \(current.name)\(grams(current.estimatedEatenGrams))"
                    : current.name + String(localized: "mealEdit.updatedSuffix")
                rows.append(Feedback(text: text, isWarning: false))
            }
        }
        return rows + unresolved.map { Feedback(text: $0, isWarning: true) }
    }

    let feedback: [Feedback]
    let nutritionUpdate: MealNutritionUpdate?
    let summary: String?
    let status: Status
    let canRetry: Bool
}

struct MealNutritionUpdate: Equatable {
    struct Totals: Equatable {
        let energy: Double?
        let protein: Double?
        let fat: Double?
        let carbs: Double?
        let fiber: Double?
        let isPartial: Bool

        init(snapshot: MealNutritionSnapshot) {
            let foods = snapshot.foods.filter { !$0.isDeleted && $0.eaten }
            func total(_ values: [Double?]) -> Double? {
                if values.isEmpty { return 0 }
                let known = values.compactMap { $0 }
                return known.isEmpty ? nil : known.reduce(0, +)
            }
            energy = total(foods.map { $0.nutrition.energyKcal })
            protein = total(foods.map { $0.nutrition.proteinG })
            fat = total(foods.map { $0.nutrition.fatG })
            carbs = total(foods.map { $0.nutrition.carbsG })
            fiber = total(foods.map { $0.nutrition.fiberG })
            isPartial = foods.contains { food in
                [food.nutrition.energyKcal, food.nutrition.proteinG, food.nutrition.fatG,
                 food.nutrition.carbsG, food.nutrition.fiberG].contains { $0 == nil }
            }
        }
    }

    private struct IngredientConsumption: Equatable {
        let id: UUID
        let name: String
        let eaten: Bool
        let isDeleted: Bool
        let grams: Double?
    }

    private struct FoodConsumption: Equatable {
        let id: UUID
        let name: String
        let quantity: String?
        let eaten: Bool
        let isDeleted: Bool
        let grams: Double?
        let ingredients: [IngredientConsumption]
    }

    private static func consumption(in snapshot: MealNutritionSnapshot) -> [FoodConsumption] {
        snapshot.foods.map { food in
            FoodConsumption(id: food.id, name: food.name, quantity: food.quantityText, eaten: food.eaten, isDeleted: food.isDeleted,
                            grams: food.estimatedEatenGrams,
                            ingredients: food.ingredients.map { ingredient in
                IngredientConsumption(id: ingredient.id, name: ingredient.name, eaten: ingredient.eaten,
                                      isDeleted: ingredient.isDeleted, grams: ingredient.estimatedEatenGrams)
            })
        }
    }

    let totals: Totals
    let summary: String

    init?(before: MealNutritionSnapshot, after: MealNutritionSnapshot) {
        let previous = Totals(snapshot: before)
        let current = Totals(snapshot: after)
        guard previous != current || Self.consumption(in: before) != Self.consumption(in: after) else { return nil }
        totals = current
        summary = after.summary
    }
}

/// 食记修改输入与反馈。消息和保存由调用方负责。
struct MealEditChatView: View {
    let items: [MealEditChatItem]
    let isProcessing: Bool
    let onRetry: (UUID) -> Void
    @State private var animatedReplyID: UUID?
    @State private var initialItemIDs: Set<UUID>
    @State private var showsThinkingIndicator: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        items: [MealEditChatItem],
        isProcessing: Bool,
        onRetry: @escaping (UUID) -> Void
    ) {
        self.items = items
        self.isProcessing = isProcessing
        self.onRetry = onRetry
        _initialItemIDs = State(initialValue: Set(items.map(\.id)))
        _showsThinkingIndicator = State(initialValue: isProcessing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
            ForEach(items) { item in
                chatItem(item)
            }

            if isProcessing && showsThinkingIndicator {
                MealEditThinkingIndicator()
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92, anchor: .topLeading)))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("mealEdit.updating"))
                    .accessibilityIdentifier("meal-edit-progress")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: showsThinkingIndicator)
        .task(id: isProcessing) {
            guard isProcessing else {
                showsThinkingIndicator = false
                return
            }
            guard !showsThinkingIndicator else { return }
            // 新发送气泡先落位 130ms，再轻柔浮现左下角焙茶微点阵，形成自然对话停顿。
            if !reduceMotion {
                do { try await Task.sleep(for: .milliseconds(130)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            showsThinkingIndicator = true
        }
        .onChange(of: items) { previous, current in
            animatedReplyID = current.last(where: { item in
                item.status == .completed && previous.contains { $0.id == item.id && $0.status == .processing }
            })?.id
        }
    }

    private func chatItem(_ item: MealEditChatItem) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            HStack {
                Spacer(minLength: QiShiSpacing.large)
                MealEditUserBubble(
                    text: item.userText,
                    animateEntrance: item.status == .processing && !initialItemIDs.contains(item.id)
                )
            }
            if item.repliedAt != nil {
                Color.clear
                    .frame(height: 0)
                    .id("meal-edit-reply-\(item.id)")
            }
            ForEach(Array(item.feedback.enumerated()), id: \.offset) { _, feedback in
                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                    QiShiIconView(icon: feedback.isWarning ? .sealWarning : .sealCheck,
                                  size: QiShiIconSize.regular, isDecorative: true,
                                  tint: feedback.isWarning ? QiShiColor.statusWarning : QiShiColor.statusSuccess)
                    Text(verbatim: feedback.text)
                        .qiShiTypography(.body)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("meal-edit-feedback")
                }
            }
            if let update = item.nutritionUpdate {
                VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                    Text("mealEdit.nutritionNow")
                        .qiShiTypography(.body)
                    HStack(alignment: .top, spacing: QiShiSpacing.small) {
                        nutritionValue("mealDetail.protein", update.totals.protein)
                        nutritionValue("mealDetail.fat", update.totals.fat)
                        nutritionValue("mealDetail.carbs", update.totals.carbs)
                        nutritionValue("mealDetail.fiber", update.totals.fiber)
                    }
                    if update.totals.isPartial {
                        Text("mealEdit.partialNutrition")
                            .qiShiTypography(.detailStepNumber)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                }
                .padding(.bottom, QiShiSpacing.xSmall)
                .accessibilityIdentifier("meal-edit-nutrition-update")
            }
            if let summary = item.summary, !summary.isEmpty {
                MealSummaryView(summary: summary, animate: animatedReplyID == item.id)
                    .accessibilityIdentifier("meal-edit-summary")
            }
            if item.status == .failed {
                HStack(spacing: QiShiSpacing.small) {
                    Text("mealEdit.failed")
                        .qiShiTypography(.detailStepNumber)
                        .foregroundStyle(QiShiColor.textSecondary)
                    if item.canRetry {
                        MealRetryButton {
                            onRetry(item.id)
                        }
                        .disabled(isProcessing)
                        .accessibilityIdentifier("meal-edit-retry")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nutritionValue(_ title: LocalizedStringKey, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            Text(title)
                .qiShiTypography(.caption)
            Text(value.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) g" } ?? "—")
                .qiShiTypography(.quantity)
                .fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}

/// 右侧用户发送气泡：仅对本次新发出的消息播放「右下锚点弹升入位」动效，历史消息静默展示。
private struct MealEditUserBubble: View {
    let text: String
    let animateEntrance: Bool

    @State private var hasAppeared: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(text: String, animateEntrance: Bool) {
        self.text = text
        self.animateEntrance = animateEntrance
        _hasAppeared = State(initialValue: !animateEntrance)
    }

    var body: some View {
        Text(verbatim: text)
            .qiShiTypography(.body)
            .foregroundStyle(QiShiColor.textPrimary)
            .padding(QiShiSpacing.regular)
            .background(QiShiColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: QiShiRadius.card))
            .textSelection(.enabled)
            .scaleEffect(hasAppeared || reduceMotion ? 1 : 0.86, anchor: .bottomTrailing)
            .offset(y: hasAppeared || reduceMotion ? 0 : 22)
            .opacity(hasAppeared ? 1 : 0)
            .onAppear {
                guard !hasAppeared else { return }
                let animation: Animation = reduceMotion
                    ? .easeOut(duration: QiShiMotion.feedbackDuration)
                    : .spring(response: 0.34, dampingFraction: 0.80)
                withAnimation(animation) {
                    hasAppeared = true
                }
            }
    }
}

/// 对话修改加载态：复用 Metal `latticeOrbit` 3×3 焙茶微点阵星轨，无文字、轻盈承接左侧回复位。
private struct MealEditThinkingIndicator: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()

    private enum Style {
        // latticeOrbit 3×3 单元格步长 8pt、圆点直径 6pt，完整无裁切外框严格为 22×22pt。
        static let gridSide: CGFloat = 22
        static let frameInterval: TimeInterval = 1.0 / 30.0
    }

    private var isAnimating: Bool {
        !reduceMotion && scenePhase == .active
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: Style.frameInterval, paused: !isAnimating)) { context in
            let elapsed = isAnimating ? max(0, context.date.timeIntervalSince(startedAt)) : 0
            Rectangle()
                .fill(QiShiColor.brandPrimary)
                .frame(width: Style.gridSide, height: Style.gridSide)
                .colorEffect(
                    ShaderLibrary.latticeOrbit(
                        .float(elapsed),
                        .float(reduceMotion ? 1 : 0)
                    )
                )
        }
        .padding(.horizontal, QiShiSpacing.regular)
        .padding(.vertical, QiShiSpacing.small)
        .background {
            RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
                .fill(QiShiColor.surfaceRaised)
                .overlay {
                    RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
                        .strokeBorder(QiShiColor.borderSubtle.opacity(0.55), lineWidth: QiShiBorder.hairline)
                }
                .qiShiShadow(.surfaceFloating)
        }
    }
}

struct MealRetryButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("mealEdit.retry")
                .qiShiTypography(.detailStepNumber)
                .foregroundStyle(QiShiColor.textPrimary)
                .padding(.horizontal, QiShiSpacing.regular)
                .frame(minHeight: 44)
                .background(QiShiColor.surfaceSubtle, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct MealEditComposer: View {
    let isProcessing: Bool
    var isFocused: FocusState<Bool>.Binding
    let canSubmit: Bool
    let onSubmit: (String) -> Bool
    let onCamera: () -> Void
    let cameraPresentationNamespace: Namespace.ID

    @State private var input = ""
    @State private var sendImpulse = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSession.self) private var session: AppSession?

    private var canSend: Bool {
        canSubmit && !isProcessing && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: QiShiSpacing.xxSmall) {
            HStack(alignment: .bottom, spacing: QiShiSpacing.small) {
                TextField("mealEdit.placeholder", text: $input, axis: .vertical)
                    .focused(isFocused)
                    .lineLimit(1...4)
                    .qiShiTypography(.body)
                    .frame(minHeight: 40, alignment: .center)
                    .disabled(!canSubmit)
                    .allowsHitTesting(!isProcessing)
                    .accessibilityIdentifier("meal-edit-input")
                    .onSubmit(submit)

                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(canSend ? QiShiColor.textInverse : QiShiColor.textSecondary)
                        .phaseAnimator([0.0, -5.0, 0.0], trigger: sendImpulse) { content, lift in
                            content.offset(y: reduceMotion ? 0 : lift)
                        } animation: { lift in
                            lift < 0 ? .easeOut(duration: 0.11) : .spring(response: 0.26, dampingFraction: 0.72)
                        }
                        .frame(width: 36, height: 36)
                        .background(canSend ? QiShiColor.brandPrimary : QiShiColor.textSecondary.opacity(0.1), in: Circle())
                        .phaseAnimator([1.0, 0.88, 1.0], trigger: sendImpulse) { content, scale in
                            content.scaleEffect(reduceMotion ? 1 : scale)
                        } animation: { scale in
                            scale < 1 ? .easeOut(duration: 0.10) : .spring(response: 0.26, dampingFraction: 0.72)
                        }
                        .frame(width: 44, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel(Text("mealEdit.send"))
                .accessibilityIdentifier("meal-edit-send")
            }
            .padding(.leading, QiShiSpacing.regular)
            .padding(.trailing, QiShiSpacing.xxSmall)
            .padding(.vertical, QiShiSpacing.xSmall)
            .qiShiNavigationCapsuleSurface(interactive: true)
            QiShiCircularNavigationControl {
                Button(action: onCamera) {
                    QiShiIconView(icon: .capture, size: QiShiIconSize.medium, isDecorative: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("action.mealCapture"))
                .accessibilityIdentifier("meal-edit-camera")
            }
            .qiShiCameraTransitionSource(id: "meal-replacement-camera", in: cameraPresentationNamespace)
        }
        .padding(.horizontal, QiShiSpacing.regular)
        .padding(.vertical, QiShiSpacing.xSmall)
        .qiShiBottomBarBackdrop()
    }

    private func submit() {
        guard canSend else { return }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        isFocused.wrappedValue = false
        if onSubmit(text) {
            sendImpulse += 1
            if let session {
                session.emitFeedback(.impactLight)
            } else {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            input = ""
        }
    }
}
