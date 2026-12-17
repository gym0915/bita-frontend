/**
 * [INPUT]: 依赖 SwiftUI、食记营养快照、编辑结果和语音状态。
 * [OUTPUT]: 提供编辑状态模型、营养对比、语音输入按钮和无变更提示。
 * [POS]: 食记详情使用语音按钮提交分量调整。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import AVFoundation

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
    let status: Status
    let canRetry: Bool
    let failureMessage: String?
    let outcome: String

    var unchangedToast: String {
        let text = feedback.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "未识别到分量调整信息" : text
    }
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

    init?(before: MealNutritionSnapshot, after: MealNutritionSnapshot) {
        let previous = Totals(snapshot: before)
        let current = Totals(snapshot: after)
        guard previous != current || Self.consumption(in: before) != Self.consumption(in: after) else { return nil }
        totals = current
    }
}

/// 食记修改输入与反馈。消息和保存由调用方负责。
struct MealEditComposer: View {
    let isProcessing: Bool
    let items: [MealEditChatItem]
    let onSubmit: (String) -> Bool
    let onCamera: () -> Void
    let cameraPresentationNamespace: Namespace.ID
    @StateObject private var voice = MealVoiceInputController()
    @State private var tracking = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: QiShiSpacing.xxSmall) {
            HStack {
                Spacer()
                if isProcessing || voice.state == .finishing {
                    ProgressView().controlSize(.small)
                    Text("正在更新数据...")
                } else if voice.state == .preparing {
                    ProgressView().controlSize(.small)
                    Text("正在准备语音模型...")
                } else {
                    Text("按住语音调整分量")
                }
                Spacer()
            }
            .qiShiTypography(.body)
            .frame(height: 48)
            .contentShape(Capsule())
            .qiShiNavigationCapsuleSurface(interactive: true)
            .scaleEffect(voice.state == .recording ? 0.97 : 1)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !tracking {
                        tracking = true
                        if !isProcessing { voice.press() }
                    }
                    voice.drag(value.translation.height)
                }
                .onEnded { _ in tracking = false; voice.release() })
            .overlay(alignment: .bottom) {
                if voice.state == .recording {
                    VStack(spacing: 6) {
                        HStack(spacing: 3) {
                            ForEach(0..<7) { index in
                                Capsule().frame(width: 3, height: 5 + CGFloat(voice.level) * CGFloat(14 + index % 3 * 5))
                            }
                            Text(voice.text.isEmpty ? "正在聆听..." : voice.text)
                                .lineLimit(2).truncationMode(.head).font(.caption)
                        }
                        Text(voice.cancelling ? "松手取消调整" : (voice.secondsRemaining <= 5 ? "还可说 \(voice.secondsRemaining) 秒" : "松手更新分量 · 上滑取消"))
                            .font(.caption2)
                    }
                    .padding(12)
                    .background(voice.cancelling ? Color.orange.opacity(0.3) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    .offset(y: -58)
                }
            }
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
        .overlay(alignment: .top) {
            if let toast = voice.toast {
                Text(toast).font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.1)
                    .padding(10)
                    .background(.regularMaterial, in: Capsule()).offset(y: -55)
                    .task(id: toast) {
                        try? await Task.sleep(for: .seconds(2))
                        if voice.toast == toast { voice.toast = nil }
                    }
            }
        }
        .onChange(of: items) { previous, current in
            guard previous.contains(where: { $0.status == .processing }),
                  !current.contains(where: { $0.status == .processing }),
                  let item = current.last else { return }
            switch item.outcome {
            case "succeeded": voice.toast = "已更新分量记录"
            case "unchanged": voice.toast = item.unchangedToast
            case "failed": voice.toast = item.failureMessage ?? "服务繁忙，请稍后重试"
            default: break
            }
        }
        .onAppear { voice.onSubmit = { [weak voice] text in if !onSubmit(text) { voice?.toast = "服务繁忙，请稍后重试" } } }
        .onDisappear { voice.cancel() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { voice.cancel() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in voice.cancel() }
        .alert("需要麦克风权限才能通过语音调整分量", isPresented: $voice.showSettings) {
            Button("去设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("取消", role: .cancel) { }
        }
    }
}

/// 食记详情页的结构化分量调整记录（非对话气泡，仅展示已生效的变更明细与失败重试）。
struct MealAdjustmentLogView: View {
    let items: [MealEditChatItem]
    let onRetry: (UUID) -> Void

    private var visibleItems: [MealEditChatItem] {
        items.filter { item in
            switch item.status {
            case .completed:
                return item.outcome != "unchanged" && !item.feedback.isEmpty
            case .failed:
                return item.canRetry
            case .processing:
                return false
            }
        }
    }

    var body: some View {
        if !visibleItems.isEmpty {
            VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                Text("调整记录")
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.textSecondary)

                ForEach(visibleItems) { item in
                    if item.status == .failed {
                        HStack(spacing: QiShiSpacing.small) {
                            Text(item.failureMessage ?? "更新失败，请重试")
                                .qiShiTypography(.body)
                                .foregroundStyle(QiShiColor.textSecondary)
                            Spacer()
                            Button("重试") { onRetry(item.id) }
                                .qiShiTypography(.caption)
                                .foregroundStyle(QiShiColor.textPrimary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                            ForEach(Array(item.feedback.enumerated()), id: \.offset) { _, row in
                                HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.small) {
                                    Text("·")
                                        .qiShiTypography(.body)
                                        .foregroundStyle(QiShiColor.textSecondary)
                                    Text(row.text)
                                        .qiShiTypography(.body)
                                        .foregroundStyle(row.isWarning ? QiShiColor.textSecondary : QiShiColor.textPrimary)
                                }
                            }
                        }
                    }
                    if item.id != visibleItems.last?.id {
                        Divider()
                    }
                }
            }
            .padding(QiShiSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(QiShiColor.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card))
            .qiShiShadow(.surfaceFloating)
        }
    }
}
